#!/usr/bin/env bash
# run-loadtest.sh — 业务服务容量压测统一入口（纯测量，不扩容）
#
# 只测量“当前集群状态”：读 deploy/$service 的实际副本数，校验与声明的 <replicas> 一致后，
# 对网关跑 k6 梯度加压，逐档保存参数与 k6 日志，并在 results/INDEX.md 追加汇总行。
# 扩容（改副本数）是部署/编排层职责，交 Headlamp UI 或 kubectl scale 完成，本脚本不碰集群拓扑。
#
# 用法:
#   bash test/loadtest/run-loadtest.sh --help
#   bash test/loadtest/run-loadtest.sh <service> <replicas...> [--scenario S] [--rates R...] [--vus N] [--maxvus N] [--duration S]
#
# 参数:
#   service      <deployment-name>              任意业务服务 Deployment 名（如 user-service），可多个（空格分隔）；脚本不认识具体服务，纯作 kubectl 目标
#   replicas     1-4（可多个，空格分隔）          “期望副本数”（声明，不主动改）：脚本读实际值并校验一致，不一致则报错退出
#   --scenario   order | user | mixed            默认按 service 推断：user->user, order->order, consumer->order
#   --rates      RATE 梯度（空格，置于 --rates 后）默认 "200 500 1000 2000"
#   --vus / --maxvus / --duration                加压参数，可被环境变量或此处覆盖
#
# 扩容（编排层，脚本外置）:
#   Headlamp UI: Workloads → Deployments → $service → Scale（改 replicas）
#   kubectl:     kubectl -n cloud-platform scale deploy/$service --replicas=N
# 多档全量示例（编排层逐档扩+测，脚本保持纯净）:
#   for svc in user-service order-service; do for r in 1 2 3 4; do
#     kubectl -n cloud-platform scale deploy/$svc --replicas=$r
#     kubectl -n cloud-platform rollout status deploy/$svc
#     bash test/loadtest/run-loadtest.sh $svc $r
#   done; done
#
# 示例:
#   bash test/loadtest/run-loadtest.sh user 3                 # 测 user @ 实际需为 3 副本
#   bash test/loadtest/run-loadtest.sh user 1 2 3 4           # user 各副本数逐档测（每档需先扩好）
#   bash test/loadtest/run-loadtest.sh user order 1 2 3 4     # user/order 各 1..4 副本
#   bash test/loadtest/run-loadtest.sh order 2 --rates 500 1000 1500
#
# 依赖: kubectl 已连 k3d-cloud-platform；业务 + 可观测栈已起（start-k3d.sh）；
#       限流由 k8s 压测脚本自动放开/恢复（单 k6 Job = 单源 IP，否则整轮被 per-IP 100/s 钉死）。
# 产物:
#   test/loadtest/results/<service>-r<actualReplicas>-<scenario>-R<rate>-<ts>.log  每档完整 k6 日志
#   test/loadtest/results/INDEX.md                                               汇总表（追加一行，记实际副本数）
set -uo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
source "$ROOT/test/loadtest/loadtest-common.sh"

usage() {
  sed -n '2,40p' "$0" | sed 's/^# \{0,1\}//'
  exit "${1:-0}"
}
[ "${1:-}" = "--help" ] && usage 0
[ "${1:-}" = "-h" ] && usage 0
[ $# -eq 0 ] && usage 2

# ---- 解析：service 可多个；replicas（期望）必须 1-4；--flags 覆盖 ----
SERVICES=()
EXPECTS=()
SCENARIO_OVERRIDE=""
RATES_OVERRIDE=()
while [ $# -gt 0 ]; do
  case "$1" in
    --scenario) SCENARIO_OVERRIDE="$2"; shift 2 ;;
    --rates)    shift; while [ $# -gt 0 ] && [[ "$1" != --* ]]; do RATES_OVERRIDE+=("$1"); shift; done ;;
    --vus)      export VUS="$2"; shift 2 ;;
    --maxvus)   export MAXVUS="$2"; shift 2 ;;
    --duration) export DURATION="$2"; shift 2 ;;
    --help|-h)  usage 0 ;;
    -*)         echo "unknown flag: $1" >&2; usage 2 ;;
    *)
      if [[ "$1" =~ ^[0-9]+$ ]]; then EXPECTS+=("$1"); else SERVICES+=("$1"); fi
      shift ;;
  esac
done

[ ${#SERVICES[@]} -eq 0 ] && { echo "service required (user|order|consumer)" >&2; usage 2; }
[ ${#EXPECTS[@]} -eq 0 ] && { echo "replicas(期望) required (1-4, one or more)" >&2; usage 2; }
for r in "${EXPECTS[@]}"; do
  case "$r" in 1|2|3|4) ;; *) echo "replicas must be 1-4: got $r" >&2; exit 2;; esac
done

# scenario 不按服务推断（脚本不认识具体业务）：默认 mixed，可用 --scenario 覆盖；
# 仅校验 k6 场景名合法（order|user|mixed），由 loadtest-common.sh 的 validate_scenario 保证。

# 加压参数（可被环境变量覆盖，已 export 的保留）
export VUS="${VUS:-500}"
export MAXVUS="${MAXVUS:-2000}"
export DURATION="${DURATION:-60s}"
RATES=("${RATES_OVERRIDE[@]}")
[ ${#RATES[@]} -eq 0 ] && RATES=(200 500 1000 2000)

NS=cloud-platform
KUBECTL="kubectl -n $NS"
kubectl config use-context k3d-cloud-platform >/dev/null 2>&1 || true
$KUBECTL get ns "$NS" >/dev/null 2>&1 || { echo "namespace $NS not found; run start-k3d.sh first" >&2; exit 1; }

# 集群内 Prometheus 可用则自动开启 k6 -> Prometheus Remote Write，Grafana(k6 Load Test 面板) 实时可见；
# 不可用时置空（k6 退化为纯本地日志，不影响测量本身）
if $KUBECTL get svc prometheus >/dev/null 2>&1; then
  K6_RW="http://prometheus:9090/api/v1/write"
else
  K6_RW=""
fi

# k6 后端：装了 k6-operator(CRD testruns.k6.io) 走 TestRun（自托管、可 Headlamp UI 触发），
# 否则回退到手写 Job(30-loadtest-k6.yaml)。可用 K6_BACKEND=operator|job 强制。
if [ "${K6_BACKEND:-auto}" = operator ]; then K6_MODE=operator
elif [ "${K6_BACKEND:-auto}" = job ]; then K6_MODE=job
elif kubectl get crd testruns.k6.io >/dev/null 2>&1; then K6_MODE=operator
else K6_MODE=job; fi
echo "==> k6 backend: $K6_MODE"

RESULTS_DIR="$DIR/results"; mkdir -p "$RESULTS_DIR"
INDEX="$RESULTS_DIR/INDEX.md"
if [ ! -f "$INDEX" ]; then
  cat > "$INDEX" <<'EOF'
# 容量压测结果汇总（业务服务 1-4 节点梯度）

> measured_rps 为 k6 实测吞吐（格式如 `204.6/s`）；failed% 为 `http_req_failed`；p95/p99 取自 `http_req_duration`。
> 判读：failed%<0.01 且 p95 在 SLO 内（user<300ms / order<500ms）的“最大 RATE”即该副本数下的可持续容量 C(r)。
> 副本数（replicas 列）为压测时 deploy 实际值，由调用方经 Headlamp / kubectl scale 设定，脚本只测量不扩容。

| timestamp | service | replicas | scenario | RATE | measured_rps | failed% | p95 | p99 | notes |
|---|---|---|---|---|---|---|---|---|---|
EOF
fi

TS="$(date +%Y%m%d-%H%M%S)"

# ---- 逐服务 × 逐期望副本 × 梯度 RATE（纯测量，校验实际副本后压测）----
for SVC in "${SERVICES[@]}"; do
  SCENARIO="${SCENARIO_OVERRIDE:-mixed}"
  validate_scenario
  for EXPECT in "${EXPECTS[@]}"; do
    # 读实际副本数（不主动 scale；扩容是编排层职责，见文件头说明）
    ACTUAL="$($KUBECTL get "deploy/$SVC" -o jsonpath='{.spec.replicas}' 2>/dev/null)"
    [ -z "$ACTUAL" ] && { echo "deploy/$SVC not found in ns $NS" >&2; exit 1; }
    if [ "$ACTUAL" != "$EXPECT" ]; then
      echo "!! expect $SVC replicas=$EXPECT but actual=$ACTUAL" >&2
      echo "   scale first (Headlamp UI: Workloads→Deployments→$SVC→Scale, or):" >&2
      echo "   kubectl -n $NS scale deploy/$SVC --replicas=$EXPECT" >&2
      exit 1
    fi
    echo
    echo "########## [+] Measuring deploy/$SVC @ $ACTUAL replicas (no scale performed) ##########"
    for RATE in "${RATES[@]}"; do
      echo
      echo "===== [$SVC r=$ACTUAL] scenario=$SCENARIO RATE=$RATE ====="
      LOG="$RESULTS_DIR/${SVC}-r${ACTUAL}-${SCENARIO}-R${RATE}-${TS}.log"
      if [ "$K6_MODE" = operator ]; then
        # k6-operator: TestRun 跑完由 start-loadtest-operator.sh 把 runner 日志落盘到 K6_LOG_FILE
        export K6_NAME="k6-${SVC}-r${ACTUAL}-${SCENARIO}-R${RATE}"
        export K6_LOG_FILE="$LOG"
        K6_PROMETHEUS_RW_SERVER_URL="$K6_RW" \
          SCENARIO="$SCENARIO" RATE="$RATE" \
          bash "$DIR/k8s/start-loadtest-operator.sh" "$SCENARIO" || true
      else
        K6_PROMETHEUS_RW_SERVER_URL="$K6_RW" \
          SCENARIO="$SCENARIO" RATE="$RATE" \
          bash "$DIR/k8s/start-loadtest-k8s.sh" "$SCENARIO" || true
        $KUBECTL logs job/k6-loadtest > "$LOG" 2>&1 || true
      fi
      MEASURED="$(grep -E '^\s*http_reqs' "$LOG" | awk '{print $NF}')"
      FAILED="$(grep -E '^\s*http_req_failed' "$LOG" | awk '{print $3}')"
      P95="$(grep -E '^\s*http_req_duration' "$LOG" | grep -oE 'p\(95\)=[0-9.]+[a-z]+' || true)"
      P99="$(grep -E '^\s*http_req_duration' "$LOG" | grep -oE 'p\(99\)=[0-9.]+[a-z]+' || true)"
      printf '| %s | %s | %s | %s | %s | %s | %s | %s | %s | |\n' \
        "$(date +%Y-%m-%dT%H:%M:%S)" "$SVC" "$ACTUAL" "$SCENARIO" "$RATE" \
        "${MEASURED:-?}" "${FAILED:-?}" "${P95:-?}" "${P99:-?}" >> "$INDEX"
      echo "==> logged: $LOG"
    done
  done
done

echo
echo "==> Done. Summary appended to $INDEX"
