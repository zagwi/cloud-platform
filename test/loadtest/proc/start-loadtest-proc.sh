#!/usr/bin/env bash
# Service load test (k6) — PROCESS (host) form
# Runs k6 directly on the host (no docker, no k8s). Requires `k6` on PATH.
# Prereq: 1) business services up (section 5, gateway :8080 reachable); 2) observability stack up (section 5.4, Prometheus with --web.enable-remote-write-receiver)
# Usage:
#   bash start-loadtest-proc.sh order            # full order chain (POST /api/order -> Feign/Kafka/DB/Redis)
#   bash start-loadtest-proc.sh user             # user query (GET /api/user/{id}, with cache hit)
#   bash start-loadtest-proc.sh mixed            # mixed 80% read / 20% write
#   RATE=500 VUS=200 DURATION=120s bash start-loadtest-proc.sh mixed
#
# Before test, open the gateway rate limit via Actuator endpoint (avoid 429 drowning real throughput), and auto-restore after run (incl. on error):
#   POST /actuator/ratelimit {"enabled":false}  -> open (no restart / no rebuild)
#   POST /actuator/ratelimit {"enabled":true}   -> restore (guaranteed by trap EXIT)
# Scripts live in test/loadtest/script/ (single source of truth, shared with the docker + k8s forms); this proc form
# runs them with the host k6 binary directly against BASE_URL (default http://localhost:8080, i.e. the gateway on the same host).
# NOTE: proc 形态下 k6 与被测网关同机，BASE_URL 只能取宿主 loopback —— 这是单主机 dev/demo 形态，
#   生产不应让加压机与被测服务同机（会互相争抢 CPU/网络）。生产用法见 README §5.6：用 k8s 形态（Service DNS，
#   非 loopback）或在独立加压机上跑 k6 并把 BASE_URL 覆盖为 Ingress / LB 域名。
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
source "$ROOT/test/loadtest/loadtest-common.sh"

BASE_URL=${BASE_URL:-http://localhost:8080}
RATELIMIT_ENDPOINT="http://localhost:8080/actuator/ratelimit"

validate_scenario

# host-direct curl to the gateway actuator
ratelimit_post() {
  if ! curl -s -o /dev/null --max-time 3 "$RATELIMIT_ENDPOINT" 2>/dev/null; then
    echo "==> Warning: rate-limit endpoint $RATELIMIT_ENDPOINT not detected (confirm gateway up and exposes ratelimit), skip opening limit"
    return 0
  fi
  curl -s --max-time 5 -X POST "$RATELIMIT_ENDPOINT" \
    -H 'Content-Type: application/json' -d "{\"enabled\":$1}" 2>/dev/null || true
}
register_ratelimit_trap
toggle_ratelimit false

print_banner
echo "==> Metrics: k6 experimental-prometheus-rw -> Prometheus(127.0.0.1:9090/api/v1/write) -> Grafana (k6 Load Test dashboard)"
echo

RC=0
PROM_FLAG=""
if [ -n "${K6_PROMETHEUS_RW_SERVER_URL:-}" ]; then
  PROM_FLAG="--out experimental-prometheus-rw"
fi
k6 run $PROM_FLAG "$ROOT/test/loadtest/script/$(scenario_to_script "$SCENARIO")" \
  -e RATE="$RATE" -e VUS="$VUS" -e MAXVUS="$MAXVUS" -e DURATION="$DURATION" -e BASE_URL="$BASE_URL" \
  || RC=$?

exit $RC
