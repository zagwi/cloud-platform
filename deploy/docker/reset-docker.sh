#!/usr/bin/env bash
# Reset the whole local Docker environment: stop all stacks + remove all named volumes (destructive)
# Usage: bash deploy/docker/reset-docker.sh
# Notes:
#   - Symmetric with start-docker.sh but responsibility-separated from stop-docker.sh:
#       - stop-docker.sh  : stop only, always keeps data volumes (safe daily operation)
#       - reset-docker.sh : full reset, stop + remove named volumes together (destructive, rebuild/demo-data-reset only)
#   - Covers named volumes of all four stacks: middleware (MySQL/Redis/Kafka/ZK) + business + observability (Prometheus/Grafana/Loki)
#   - Shutdown order same as stop: reverse dependency order (edge -> business -> observability -> middleware)
#   - Anonymous volumes kept by default (images not removed); set CLEAN_IMAGES=1 to also remove business images
set -u

ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"
CLEAN_IMAGES="${CLEAN_IMAGES:-0}"

echo "########## Reset Docker environment (stop + remove volumes) ##########"
echo "WARNING: destructive operation. The following data will be permanently deleted: MySQL / Redis / Kafka / Zookeeper / Prometheus / Grafana / Loki data volumes"
echo

echo "########## [1/4] Edge gateway ##########"
bash "$ROOT/deploy/docker/edge/stop-edge.sh"

echo "########## [2/4] Business services ##########"
bash "$ROOT/deploy/docker/services/stop-services.sh"

echo "########## [3/4] Observability stack ##########"
bash "$ROOT/deploy/docker/observability/stop-observability.sh"

echo "########## [4/4] Middleware (remove volumes) ##########"
docker compose -f "$ROOT/deploy/docker/middleware/docker-compose.yml" down -v 2>&1 | sed 's/^/    /' || true

# Business services stack: remove its named volumes if any (stateless usually none, remove anyway for completeness)
docker compose -f "$ROOT/deploy/docker/services/docker-compose.yml" down -v 2>&1 | sed 's/^/    /' || true
# Observability stack holds Prometheus/Grafana/Loki data volumes, remove them too
docker compose -f "$ROOT/deploy/docker/observability/docker-compose.yml" down -v 2>&1 | sed 's/^/    /' || true
# Edge Nginx usually has no volumes, but run once for completeness
docker compose -f "$ROOT/deploy/docker/edge/docker-compose.yml" down -v 2>&1 | sed 's/^/    /' || true

if [ "${CLEAN_IMAGES:-0}" = "1" ]; then
  echo "==> Clean business images (CLEAN_IMAGES=1)"
  for img in cloud/cloud-gateway cloud/user-service cloud/order-service cloud/consumer-service cloud/cloud-job; do
    docker image rm "$img:1.0.0" 2>/dev/null && echo "    removed $img:1.0.0" || echo "    (no $img:1.0.0)"
  done
fi

echo
echo "########## Reset complete ##########"
echo "Remaining named volumes:"
docker volume ls --format '  {{.Name}}' 2>/dev/null | grep -i cloud || echo "   none (all removed)"
echo
echo "To bring it back up: bash deploy/docker/start-docker.sh"
