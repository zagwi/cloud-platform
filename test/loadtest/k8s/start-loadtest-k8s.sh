#!/usr/bin/env bash
# k8s load-test orchestration (k6) — K8S form (runs INSIDE the cloud-platform cluster against the in-cluster gateway)
# Mirror of test/loadtest/docker/start-loadtest-docker.sh, but the k6 worker is a Kubernetes Job instead of a host container.
# k6 scripts live in test/loadtest/script/ (SINGLE SOURCE OF TRUTH, shared by docker + proc); this script
# builds the k6-scripts ConfigMap from that dir so docker/k8s/proc never drift.
# Usage:
#   bash start-loadtest-k8s.sh mixed            # order | user | mixed
#   RATE=500 VUS=200 DURATION=120s bash start-loadtest-k8s.sh mixed
#   K6_PROMETHEUS_RW_SERVER_URL=http://prometheus:9090/api/v1/write bash start-loadtest-k8s.sh mixed
#
# Notes:
#   - k6 runs as Job k6-loadtest in ns cloud-platform, hitting http://cloud-gateway:8080 (in-cluster DNS).
#   - 采用 constant-arrival-rate 执行器：RATE 直接指定目标 rps（默认 200），不再受 VUS/sleep 限制；VUS 为预分配 VU 数、MAXVUS 为上限。
#   - Scripts are built into ConfigMap k6-scripts from test/loadtest/script/ (single source of truth); sleep removed, throughput driven by RATE.
#   - Prometheus remote-write is OPTIONAL; only set K6_PROMETHEUS_RW_SERVER_URL when a Prometheus exists in-cluster.
#   - Gateway rate limit is auto-opened before the run and restored afterwards (best-effort, via actuator endpoint).
set -e
KDIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$KDIR/../../.." && pwd)"
source "$ROOT/test/loadtest/loadtest-common.sh"

BASE_URL=${BASE_URL:-http://cloud-gateway:8080}
PROM_URL=${K6_PROMETHEUS_RW_SERVER_URL:-}
# 仅当 PROM_URL 非空时给 k6 加 --out experimental-prometheus-rw（k6 -> Prometheus Remote Write -> Grafana）
if [ -n "$PROM_URL" ]; then K6_OUT="--out experimental-prometheus-rw"; else K6_OUT=""; fi

validate_scenario

kubectl config use-context k3d-cloud-platform >/dev/null 2>&1 || true
kubectl -n cloud-platform get ns cloud-platform >/dev/null 2>&1 \
  || { echo "namespace cloud-platform not found; run start-k3d.sh first"; exit 1; }

# mount scripts (ConfigMap) — built from the single source of truth test/loadtest/script/
kubectl -n cloud-platform create configmap k6-scripts \
  --from-file="$ROOT/test/loadtest/script" \
  --dry-run=client -o yaml | kubectl apply -f -

# Open gateway rate limit so real throughput isn't drowned by 429 (restore on exit).
GW_POD=$(kubectl -n cloud-platform get pod -l app=cloud-gateway -o name 2>/dev/null | head -1)
ratelimit_post() {
  [ -z "$GW_POD" ] && return 0
  kubectl -n cloud-platform exec "$GW_POD" -- curl -s -o /dev/null --max-time 5 -X POST \
    "http://localhost:8080/actuator/ratelimit" -H 'Content-Type: application/json' \
    -d "{\"enabled\":$1}" 2>/dev/null || true
}
register_ratelimit_trap
toggle_ratelimit false

# Render + submit the k6 Job from the manifest in deploy/ (envsubst fills vars; scenario -> script name resolved on host).
# Mirrors docker form: deploy/docker/loadtest/docker-compose.yml holds the k6 workload, this script orchestrates;
# here deploy/kubernetes/30-loadtest-k6.yaml holds it, this script does test-env prep (build k6-scripts ConfigMap)
# + test logic (scenario/rate-limit) and applies the Job (build configmap + apply + wait/logs).
SCRIPT="$(scenario_to_script "$SCENARIO")"
export SCENARIO VUS RATE MAXVUS DURATION BASE_URL PROM_URL SCRIPT K6_OUT
# 中止时（web-console /api/abort 发 SIGTERM，或 Ctrl-C）删除 Job，否则 k6 Pod 会跑完整个 DURATION
cleanup_job() {
  echo "==> abort/exit: deleting Job k6-loadtest (stops in-cluster k6)"
  kubectl -n cloud-platform delete job k6-loadtest --ignore-not-found >/dev/null 2>&1 || true
  pkill -f "kubectl -n cloud-platform logs -f job/k6-loadtest" 2>/dev/null || true
}
trap cleanup_job SIGTERM SIGINT EXIT
kubectl -n cloud-platform delete job k6-loadtest --ignore-not-found >/dev/null 2>&1 || true
envsubst '${SCENARIO} ${VUS} ${RATE} ${MAXVUS} ${DURATION} ${BASE_URL} ${PROM_URL} ${SCRIPT} ${K6_OUT}' \
  < "$ROOT/deploy/kubernetes/30-loadtest-k6.yaml" | kubectl apply -f -

print_banner
echo "==> Prometheus RW: ${PROM_URL:-<disabled>}"
echo
# 边跑边收日志：先等 runner Pod 起来，再后台 logs -f 实时输出；
# 否则 wait --for=condition=complete 会在整个 DURATION 期间静默无输出（web-console 里像“没在跑”）。
kubectl -n cloud-platform wait --for=condition=ready pod -l job-name=k6-loadtest --timeout=120s 2>/dev/null || true
kubectl -n cloud-platform logs -f job/k6-loadtest &
LOGPID=$!
kubectl -n cloud-platform wait --for=condition=complete job/k6-loadtest --timeout=600s || true
kill "$LOGPID" 2>/dev/null || true
wait "$LOGPID" 2>/dev/null || true
