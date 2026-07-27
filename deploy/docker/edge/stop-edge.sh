#!/usr/bin/env bash
# Stop edge gateway Nginx (host network)
# Usage: bash stop-edge.sh
# Note: pairs with start-edge.sh
set -u

ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"

echo "==> Stopping edge gateway Nginx (docker compose down)"
docker compose -f "$ROOT/deploy/docker/edge/docker-compose.yml" down 2>&1 | sed 's/^/    /' || true
