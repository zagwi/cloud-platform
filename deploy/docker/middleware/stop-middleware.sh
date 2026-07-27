#!/usr/bin/env bash
# Stop local dependency middleware (MySQL/Zookeeper/Kafka/Nacos/Redis/Zipkin)
# Usage: bash stop-middleware.sh
# Note: pairs with start-middleware.sh; named volumes kept by default (no data loss); to wipe volumes use reset-docker.sh
set -u

ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"

echo "==> Stopping middleware (docker compose down, volumes kept)"
docker compose -f "$ROOT/deploy/docker/middleware/docker-compose.yml" down 2>&1 | sed 's/^/    /' || true
