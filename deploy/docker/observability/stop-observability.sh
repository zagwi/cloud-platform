#!/usr/bin/env bash
# Stop observability stack (Prometheus/Grafana/Loki/Promtail/Sentinel)
# Usage: bash stop-observability.sh
# Note: pairs with start-observability.sh
set -u

ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"

echo "==> Stopping observability stack (docker compose down)"
docker compose -f "$ROOT/deploy/docker/observability/docker-compose.yml" down 2>&1 | sed 's/^/    /' || true
