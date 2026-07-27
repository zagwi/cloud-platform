#!/usr/bin/env bash
# Stop the whole local Docker environment: edge gateway + business services + observability + middleware
# Usage: bash deploy/docker/stop-docker.sh
# Notes:
#   - Symmetric with start-docker.sh: calls each component's stop sub-script in order
#       - edge/stop-edge.sh                   edge gateway (Nginx, host network)
#       - services/stop-services.sh          business services (image/process dual mode)
#       - observability/stop-observability.sh observability stack
#       - middleware/stop-middleware.sh      middleware (stopped last)
#   - Shutdown order = reverse of startup (reverse dependency order), principles:
#       1) Cut inbound traffic first (edge Nginx), no new external requests;
#       2) Then stop business services with a graceful-shutdown window (drain in-flight, close connections cleanly);
#       3) Middleware as base dependency stopped last, so DB/Kafka/Redis/Nacos stay available during business
#          shutdown, avoiding "Communications link failure / Connection refused".
#   - Named volumes always kept (no data loss); to wipe volumes use the separate reset-docker.sh
#   - Note: start-docker.sh does not include loadtest, so this script also excludes it; to stop the loadtest container:
#         docker compose -f deploy/docker/loadtest/docker-compose.yml down
set -u

# Project root (single path anchor, overridable via env var)
ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"
# Seconds to wait for in-flight requests to drain after stopping edge (graceful window), overridable
DRAIN_WAIT="${DRAIN_WAIT:-3}"

echo "########## [1/4] Edge gateway (cut external traffic first) ##########"
bash "$ROOT/deploy/docker/edge/stop-edge.sh"

if [ "${DRAIN_WAIT:-0}" -gt 0 ] 2>/dev/null; then
  echo "==> Waiting for in-flight requests to drain (${DRAIN_WAIT}s)"
  sleep "$DRAIN_WAIT"
fi

echo "########## [2/4] Business services (graceful shutdown, middleware still up) ##########"
bash "$ROOT/deploy/docker/services/stop-services.sh"

echo "########## [3/4] Observability stack (only collects, no strong dependency on business) ##########"
bash "$ROOT/deploy/docker/observability/stop-observability.sh"

echo "########## [4/4] Middleware (base dependency stopped last, business already down) ##########"
bash "$ROOT/deploy/docker/middleware/stop-middleware.sh"

echo
echo "########## Stop complete ##########"
echo "Remaining docker containers of this stack:"
docker ps -a --filter "name=cloud-" --format '  {{.Names}} {{.Status}}' 2>/dev/null || echo "  (docker unavailable)"
echo "Remaining business java processes:"
if pgrep -af "user-service\.jar|order-service\.jar|consumer-service\.jar|cloud-gateway\.jar|cloud-job\.jar" 2>/dev/null; then
  echo "  (still running)"
else
  echo "  none"
fi
echo
echo "To bring it back up: bash deploy/docker/start-docker.sh"
echo "To wipe data volumes (reset): bash deploy/docker/reset-docker.sh"
