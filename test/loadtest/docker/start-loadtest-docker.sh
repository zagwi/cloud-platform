#!/usr/bin/env bash
# Service load test orchestration (k6) — DOCKER form
# Prereq: 1) business services up (section 5, gateway :8080 reachable); 2) observability stack up (section 5.4, Prometheus with --web.enable-remote-write-receiver)
# Usage:
#   bash start-loadtest-docker.sh order            # full order chain (POST /api/order -> Feign/Kafka/DB/Redis)
#   bash start-loadtest-docker.sh user             # user query (GET /api/user/{id}, with cache hit)
#   bash start-loadtest-docker.sh mixed            # mixed 80% read / 20% write
#   RATE=500 VUS=200 DURATION=120s bash start-loadtest-docker.sh mixed
#
# Before test, open the gateway rate limit via Actuator endpoint (avoid 429 drowning real throughput), and auto-restore after run (incl. on error):
#   POST /actuator/ratelimit {"enabled":false}  -> open (no restart / no rebuild)
#   POST /actuator/ratelimit {"enabled":true}   -> restore (guaranteed by trap EXIT)
# Scripts live in test/loadtest/script/ (single source of truth, shared with the k8s + proc forms); this docker form only
# supplies the docker-specific parts (docker compose run + curl to the gateway).
# 寻址：k6 容器走 bridge 网络 + extra_hosts(host.docker.internal:host-gateway)，以"宿主地址"
#   host.docker.internal:8080 访问宿主上的 gateway（deploy/docker/loadtest/docker-compose.yml 配置）。
#   这是"独立加压机打宿主服务"的姿态，NOT 容器自身 loopback（不再用 network_mode: host）。
#   真实多主机生产：把 BASE_URL / K6_PROMETHEUS_RW_SERVER_URL 覆盖为 Ingress / LB 域名（见 README §6.1）。
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../../.." && pwd)"
source "$ROOT/test/loadtest/loadtest-common.sh"

# k6 容器以宿主地址访问 gateway（bridge + extra_hosts），非容器 loopback
BASE_URL=${BASE_URL:-http://host.docker.internal:8080}
RATELIMIT_ENDPOINT="http://host.docker.internal:8080/actuator/ratelimit"

validate_scenario

# docker 直连宿主网关；端点不可达则仅警告并跳过限流开关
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
echo "==> Metrics: k6 experimental-prometheus-rw -> Prometheus(host.docker.internal:9090/api/v1/write) -> Grafana (k6 Load Test dashboard)"
echo

RC=0
docker compose -f "$ROOT/deploy/docker/loadtest/docker-compose.yml" run --rm \
  -v "$ROOT/test/loadtest/script:/scripts:ro" \
  -e RATE="$RATE" -e VUS="$VUS" -e MAXVUS="$MAXVUS" -e DURATION="$DURATION" -e BASE_URL="$BASE_URL" \
  -e K6_PROMETHEUS_RW_SERVER_URL="${K6_PROMETHEUS_RW_SERVER_URL:-http://host.docker.internal:9090/api/v1/write}" \
  k6 run --out experimental-prometheus-rw "/scripts/$(scenario_to_script "$SCENARIO")" || RC=$?

exit $RC
