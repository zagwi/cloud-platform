#!/usr/bin/env bash
# scale-loadtest.sh — 业务服务 1-4 节点梯度压测（容量规划用）
# 把目标业务服务扩到 N 副本，对网关跑 k6 梯度加压，逐档保存参数与 k6 日志，并在 results/INDEX.md 记一行。
#
# 用法:
#   bash test/loadtest/scale-loadtest.sh <service> <replicas> [scenario] [rates...]
#     service  : user | order | consumer   (业务服务 Deployment 名)
#     replicas : 1-4                        (目标副本数)
#     scenario : order | user | mixed      (默认按 service 推断: user->user, order->order, consumer->order)
#     rates    : RATE 梯度，默认 "200 500 1000 2000"（空格分隔，可覆盖）
#
# 依赖: kubectl 已连 k3d-cloud-platform; 业务 + 可观测栈已起 (start-k3d.sh); 限流由 k8s 压测脚本自动放开/恢复。
# 产物:
#   test/loadtest/results/<service>-r<replicas>-<scenario>-R<rate>-<ts>.log  每档完整 k6 日志
#   test/loadtest/results/INDEX.md                                         汇总表（追加一行）
#
# 设计要点:
#   - 压测期间网关限流由 start-loadtest-k8s.sh 前置放开（单 k6 Job = 单源 IP，否则整轮被 per-IP 100/s 钉死，测不到真实容量）。
#   - 服务的副本扩容经由 kubectl scale + rollout status 等待就绪，确保读数是 N 副本下的真实值。
set -uo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
source "$ROOT/test/loadtest/loadtest-common.sh"

SERVICE="${1:-}"; REPLICAS="${2:-}"
[ -z "$SERVICE" ] && { echo "usage: $0 <service:user|order|consumer> <replicas:1-4> [scenario] [rates...]" >&2; exit 2; }
[ -z "$REPLICAS" ] && { echo "replicas required (1-4)" >&2; exit 2; }
case "$REPLICAS" in 1|2|3|4) ;; *) echo "replicas must be 1-4" >&2; exit 2;; esac

# scenario 推断（consumer 不直接接 HTTP，用 order 链路制造 Kafka 负载来观察其消费能力）
SCENARIO="${3:-}"
case "$SERVICE" in
  user)     SCENARIO="${SCENARIO:-user}" ;;
  order)    SCENARIO="${SCENARIO:-order}" ;;
  consumer) SCENARIO="${SCENARIO:-order}" ;;
  *) echo "unknown service: $SERVICE (user|order|consumer)" >&2; exit 2 ;;
esac
validate_scenario   # 来自 loadtest-common.sh：校验 SCENARIO ∈ {order,user,mixed}

# 其余位置参数作为 RATE 梯度
RATES=("${@:4}")
[ ${#RATES[@]} -eq 0 ] && RATES=(200 500 1000 2000)

# 压测参数（梯度加压需要更宽 VU 池；可被环境变量覆盖）
export VUS="${VUS:-500}"
export MAXVUS="${MAXVUS:-2000}"
export DURATION="${DURATION:-120s}"

NS=cloud-platform
KUBECTL="kubectl -n $NS"
kubectl config use-context k3d-cloud-platform >/dev/null 2>&1 || true
$KUBECTL get ns "$NS" >/dev/null 2>&1 || { echo "namespace $NS not found; run start-k3d.sh first" >&2; exit 1; }

# 1) 扩副本 + 等就绪
echo "==> Scaling deploy/$SERVICE -> $REPLICAS replicas"
$KUBECTL scale "deploy/$SERVICE" --replicas="$REPLICAS"
$KUBECTL rollout status "deploy/$SERVICE" --timeout=180s

# 2) 梯度加压：逐档复用 k8s 压测脚本，保存日志 + 汇总
RESULTS_DIR="$DIR/results"; mkdir -p "$RESULTS_DIR"
INDEX="$RESULTS_DIR/INDEX.md"
if [ ! -f "$INDEX" ]; then
  cat > "$INDEX" <<'EOF'
# 容量压测结果汇总（业务服务 1-4 节点梯度）

> measured_rps 为 k6 实测吞吐（格式如 `204.6/s`）；failed% 为 `http_req_failed`；p95/p99 取自 `http_req_duration`。
> 判读：failed%<0.01 且 p95 在 SLO 内（user<300ms / order<500ms）的“最大 RATE”即该副本数下的可持续容量 C(r)。

| timestamp | service | replicas | scenario | RATE | measured_rps | failed% | p95 | p99 | notes |
|---|---|---|---|---|---|---|---|---|---|
EOF
fi

TS="$(date +%Y%m%d-%H%M%S)"
for RATE in "${RATES[@]}"; do
  echo
  echo "===== [$SERVICE r=$REPLICAS] scenario=$SCENARIO RATE=$RATE ====="
  SCENARIO="$SCENARIO" RATE="$RATE" \
    bash "$DIR/k8s/start-loadtest-k8s.sh" "$SCENARIO" || true
  LOG="$RESULTS_DIR/${SERVICE}-r${REPLICAS}-${SCENARIO}-R${RATE}-${TS}.log"
  $KUBECTL logs job/k6-loadtest > "$LOG" 2>&1 || true
  # 解析关键指标（best-effort；解析不到显示 ?）
  MEASURED="$(grep -E '^\s*http_reqs' "$LOG" | awk '{print $NF}')"
  FAILED="$(grep -E '^\s*http_req_failed' "$LOG" | awk '{print $3}')"
  P95="$(grep -E '^\s*http_req_duration' "$LOG" | grep -oE 'p\(95\)=[0-9.]+[a-z]+' || true)"
  P99="$(grep -E '^\s*http_req_duration' "$LOG" | grep -oE 'p\(99\)=[0-9.]+[a-z]+' || true)"
  printf '| %s | %s | %s | %s | %s | %s | %s | %s | %s | |\n' \
    "$(date +%Y-%m-%dT%H:%M:%S)" "$SERVICE" "$REPLICAS" "$SCENARIO" "$RATE" \
    "${MEASURED:-?}" "${FAILED:-?}" "${P95:-?}" "${P99:-?}" >> "$INDEX"
  echo "==> logged: $LOG"
done

echo
echo "==> Done. Summary appended to $INDEX"
