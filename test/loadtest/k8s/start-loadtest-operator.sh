#!/usr/bin/env bash
# k8s load-test orchestration via k6-operator (TestRun CRD) — K8S 分布式形态，自托管（不上 Grafana Cloud）。
# 触发入口：本脚本自动 apply TestRun；也可在 Headlamp UI（Custom Resources -> TestRun -> Create）手动贴 YAML 触发。
# 镜像约定：runner/starter 用 grafana/k6:0.52.0（与 30-loadtest-k6.yaml 同版本，离线已导入）；
#           控制器由 start-k3d.sh --with-k6-operator 安装的 31-k6-operator.yaml 提供。
#
# Usage:
#   bash start-loadtest-operator.sh mixed            # order | user | mixed
#   RATE=500 VUS=200 DURATION=120s bash start-loadtest-operator.sh mixed
#   K6_PROMETHEUS_RW_SERVER_URL=http://prometheus:9090/api/v1/write bash start-loadtest-operator.sh mixed
#   K6_PARALLELISM=2 bash start-loadtest-operator.sh mixed     # 2 个 runner 分片合力加压
#   K6_NAME=k6-order-r500-0701 bash ...                       # 指定 TestRun 名（run-loadtest.sh 用它定位日志）
#   K6_LOG_FILE=/path/to.log bash ...                         # 跑完把 runner 日志落盘到该文件（run-loadtest.sh 用）
#
# Notes:
#   - TestRun 落在 ns cloud-platform，脚本从 ConfigMap k6-scripts（单源，test/loadtest/script/）挂载。
#   - Prometheus remote-write 可选：仅当 K6_PROMETHEUS_RW_SERVER_URL 非空时加 --out experimental-prometheus-rw。
#   - 网关限流在跑前放开、跑后恢复（best-effort，经 actuator 端点）。
#   - 完成判定看 status.stage == finished（CRD 取值：created/started/finished）；stage 结束后 runner Pod 被自动回收，
#     故日志用 kubectl logs -f 边跑边收，落盘在回收前完成。
set -uo pipefail
KDIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$KDIR/../../.." && pwd)"
source "$ROOT/test/loadtest/loadtest-common.sh"

BASE_URL=${BASE_URL:-http://cloud-gateway:8080}
PROM_URL=${K6_PROMETHEUS_RW_SERVER_URL:-}
# 仅当 PROM_URL 非空时给 k6 加 --out experimental-prometheus-rw（k6 -> Prometheus Remote Write -> Grafana）
if [ -n "$PROM_URL" ]; then K6_ARGS="--out experimental-prometheus-rw"; else K6_ARGS=""; fi

validate_scenario

kubectl config use-context k3d-cloud-platform >/dev/null 2>&1 || true
kubectl -n cloud-platform get ns cloud-platform >/dev/null 2>&1 \
  || { echo "namespace cloud-platform not found; run start-k3d.sh first"; exit 1; }
kubectl get crd testruns.k6.io >/dev/null 2>&1 \
  || { echo "k6-operator not installed; run: bash deploy/kubernetes/start-k3d.sh --with-k6-operator"; exit 1; }

# 挂载脚本（ConfigMap）——与 docker/k8s/proc 共用同一份单源 test/loadtest/script/
kubectl -n cloud-platform create configmap k6-scripts \
  --from-file="$ROOT/test/loadtest/script" \
  --dry-run=client -o yaml | kubectl apply -f -

# 放开网关限流，跑完恢复（best-effort）
GW_POD=$(kubectl -n cloud-platform get pod -l app=cloud-gateway -o name 2>/dev/null | head -1)
ratelimit_post() {
  [ -z "$GW_POD" ] && return 0
  kubectl -n cloud-platform exec "$GW_POD" -- curl -s -o /dev/null --max-time 5 -X POST \
    "http://localhost:8080/actuator/ratelimit" -H 'Content-Type: application/json' \
    -d "{\"enabled\":$1}" 2>/dev/null || true
}
register_ratelimit_trap
toggle_ratelimit false

SCRIPT="$(scenario_to_script "$SCENARIO")"
PARALLELISM=${K6_PARALLELISM:-1}
PAUSED=${K6_PAUSED:-false}
NAME="${K6_NAME:-k6-${SCENARIO}-r${RATE}-$(date +%m%d%H%M%S)}"
NS=cloud-platform
export NAME NS SCENARIO SCRIPT PARALLELISM PAUSED BASE_URL RATE VUS MAXVUS DURATION PROM_URL K6_ARGS

# 中止时（web-console 的 /api/abort 给本脚本发 SIGTERM，或用户 Ctrl-C）必须把集群里的 TestRun 删掉，
# 否则 k6 runner Pod 会继续跑完整个 DURATION，体感“中止没生效”。trap 覆盖 SIGTERM/SIGINT/EXIT 三路。
cleanup_testrun() {
  echo "==> abort/exit: deleting TestRun $NAME (stops in-cluster k6 runner)"
  kubectl -n "$NS" delete testrun "$NAME" --ignore-not-found >/dev/null 2>&1 || true
  pkill -f "kubectl -n cloud-platform logs -f -l testrun=$NAME" 2>/dev/null || true
}
trap cleanup_testrun SIGTERM SIGINT EXIT

# 同名的旧 TestRun 先清掉，保证可重复跑
kubectl -n "$NS" delete testrun "$NAME" --ignore-not-found >/dev/null 2>&1 || true

envsubst '${NAME} ${NS} ${SCENARIO} ${SCRIPT} ${PARALLELISM} ${PAUSED} ${BASE_URL} ${RATE} ${VUS} ${MAXVUS} ${DURATION} ${PROM_URL} ${K6_ARGS}' \
  < "$KDIR/testrun-template.yaml" | kubectl apply -f -

print_banner
echo "==> Prometheus RW: ${PROM_URL:-<disabled>}"
echo "==> TestRun: $NAME (parallelism=$PARALLELISM)"

# 边跑边收日志：等 runner Pod 起来后 kubectl logs -f，落盘到 K6_LOG_FILE（如设置）并实时输出到终端
LOGPID=""
capture_logs() {
  local name="$1" waited=0
  echo "==> waiting for runner pod (testrun=$name) ..."
  for _ in $(seq 1 60); do
    if kubectl -n cloud-platform get pods -l "testrun=$name" -o name 2>/dev/null | grep -q pod; then
      echo "==> runner pod appeared for $name"
      break
    fi
    waited=$((waited + 2))
    # 每 10s 打印一次等待进度 + 当前 TestRun stage，避免“无反应”观感并便于定位
    if [ $((waited % 10)) -eq 0 ]; then
      local st; st=$(kubectl -n cloud-platform get testrun "$name" -o jsonpath='{.status.stage}' 2>/dev/null)
      echo "==> still waiting ($waited s) ... TestRun stage=${st:-<none>}"
    fi
    sleep 2
  done
  kubectl -n cloud-platform logs -f -l "testrun=$name" 2>/dev/null
}
if [ -n "${K6_LOG_FILE:-}" ]; then
  # tee：既落盘到 K6_LOG_FILE，也实时输出到 stdout（供 web-console SSE / 终端观察进度，不再静默）
  capture_logs "$NAME" 2>&1 | tee -a "$K6_LOG_FILE" &
  LOGPID=$!
else
  capture_logs "$NAME" &
  LOGPID=$!
fi

# 轮询 status.stage 直到 finished（或超时）
wait_testrun() {
  local name="$1" end=$((SECONDS+600)) waited=0
  while [ $SECONDS -lt $end ]; do
    local stage; stage=$(kubectl -n cloud-platform get testrun "$name" -o jsonpath='{.status.stage}' 2>/dev/null)
    [ "$stage" = "finished" ] && { echo "==> TestRun $name finished"; return 0; }
    local err; err=$(kubectl -n cloud-platform get testrun "$name" -o jsonpath='{.status.conditions[?(@.type=="TestRunErrored")].status}' 2>/dev/null)
    [ "$err" = "True" ] && { echo "!! TestRun $name errored"; return 1; }
    waited=$((waited + 5))
    [ $((waited % 15)) -eq 0 ] && echo "==> TestRun $name stage=${stage:-<none>} (waited ${waited}s)"
    sleep 5
  done
  echo "!! timeout waiting for TestRun $name (stage=$(kubectl -n cloud-platform get testrun "$name" -o jsonpath='{.status.stage}' 2>/dev/null))"
  return 1
}
wait_testrun "$NAME" || true

# 停掉日志流（kubectl logs -f 进程）；TestRun 清理交由 EXIT trap 统一处理（含中止场景）
[ -n "$LOGPID" ] && kill "$LOGPID" 2>/dev/null || true
pkill -f "kubectl -n cloud-platform logs -f -l testrun=$NAME" 2>/dev/null || true
echo "==> TestRun $NAME finished (cleanup on EXIT)"
