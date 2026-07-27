#!/usr/bin/env bash
# Stop business services: supports both image mode (docker containers) and process mode (host java -jar)
# Usage: bash stop-services.sh
# Note: pairs with start-services.sh; named volumes always kept (use reset-docker.sh to wipe)
#   - image mode (MODE=image): containers from services/docker-compose.yml
#   - process mode (default)  : host java -jar processes (logs in /tmp/<name>.log)
#   Both forms are attempted, idempotent; only a notice if no matching runtime
set -u

ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"

# image mode: docker compose down (notice only if no container, volumes kept by default)
#   -t 35: send SIGTERM first, give Spring Boot graceful-shutdown window (drain in-flight / close connections cleanly);
#          35s is 5s more than app-side timeout-per-shutdown-phase (30s) to avoid early SIGKILL
echo "==> Stopping business service containers (docker compose down -t 35, volumes kept)"
docker compose -f "$ROOT/deploy/docker/services/docker-compose.yml" down -t 35 2>&1 | sed 's/^/    /' || true

# process mode: clean host java processes by jar name
SERVICES=(user-service order-service consumer-service cloud-gateway cloud-job)
echo "==> Stopping business processes (java -jar, process mode)"
for name in "${SERVICES[@]}"; do
  pids=$(pgrep -f "$name\.jar" 2>/dev/null || true)
  if [ -n "$pids" ]; then
    echo "    $name process (pid: $pids) -> SIGTERM"
    kill $pids 2>/dev/null || true
  else
    echo "    $name: no host java process"
  fi
done

# Wait for graceful exit (up to 15s), force SIGKILL on leftover
for _ in $(seq 1 15); do
  pgrep -f "user-service\.jar|order-service\.jar|consumer-service\.jar|cloud-gateway\.jar|cloud-job\.jar" >/dev/null 2>&1 || break
  sleep 1
done
leftover=$(pgrep -f "user-service\.jar|order-service\.jar|consumer-service\.jar|cloud-gateway\.jar|cloud-job\.jar" 2>/dev/null || true)
if [ -n "$leftover" ]; then
  echo "    Force-killing leftover processes: $leftover"
  kill -9 $leftover 2>/dev/null || true
fi
