#!/usr/bin/env bash
# Bring up the whole local environment: middleware + business services + edge gateway + observability
# Usage: bash deploy/docker/start-docker.sh
# Order rationale:
#   - The build (mvn package + docker build) does NOT depend on middleware; it only needs source + JDK.
#   - Middleware container init (MySQL schema, Kafka readiness) also takes tens of seconds.
#   So we start the build and middleware IN PARALLEL to overlap build time with middleware warm-up,
#   then start business services (with BUILD_MODE=skip, build already done) only after middleware is ready.
# Steps:
#   - build-images.sh          build business images (image mode only), runs in background, overlaps middleware
#   - start-middleware.sh      middleware (MySQL/Kafka/Nacos/Redis/Zipkin) + init schema.sql
#   - services/start-services.sh   business services (readiness-gated start + e2e verify), BUILD_MODE=skip
#   - edge/start-edge.sh       edge gateway (standalone Nginx, host network, 80 -> gateway:8080)
#   - start-observability.sh   observability (Prometheus/Grafana/Loki/Promtail/Sentinel Dashboard, host network)
set -e

# Project root (single path anchor, overridable via env var)
ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"

# --with-k6 : also pull the k6 load-test image (deploy k6 infra). Off by default since k6 is a
# separate ad-hoc test tool; the actual load test is driven from test/loadtest/docker/start-loadtest-docker.sh.
WITH_K6=0
for _a in "$@"; do
  [ "$_a" = "--with-k6" ] && WITH_K6=1
done

# Read MODE (image/process) from build-images.sh without triggering a build (it only defines vars when sourced)
source "$ROOT/build-images.sh"

echo "########## [1/5] Build business services (parallel with middleware warm-up) ##########"
# Unified build policy via ensure_images (from build-images.sh):
#   BUILD_MODE=rebuild -> full rebuild | BUILD_MODE=skip -> reuse only | BUILD_MODE=incremental (default) -> build if missing/stale.
# The build runs in the background to overlap with middleware warm-up; if ensure_images decides no
# build is needed (images fresh), the background job returns immediately with no time lost.
BUILD_PID=""
BUILD_LOG="/tmp/start-docker-build.log"
if [ "$MODE" = "image" ]; then
  echo "==> Ensuring images in background (BUILD_MODE honored; log: $BUILD_LOG)"
  ( ensure_images ) > "$BUILD_LOG" 2>&1 &
  BUILD_PID=$!
elif [ "${BUILD_MODE:-incremental}" = "skip" ]; then
  echo "==> Process mode: BUILD_MODE=skip, reuse existing jars, skip Maven package"
else
  echo "==> Process mode: Maven full package in background (log: $BUILD_LOG)"
  ( export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-17-openjdk}"; PATH="$JAVA_HOME/bin:$PATH"; \
    mvn -f "$ROOT/pom.xml" clean package -DskipTests ) > "$BUILD_LOG" 2>&1 &
  BUILD_PID=$!
fi

echo "########## [2/5] Middleware (MySQL/Kafka/Nacos/Redis/Zipkin) ##########"
bash "$ROOT/deploy/docker/middleware/start-middleware.sh"

# Wait for the background build to finish before starting business services (which need the artifacts/images)
if [ -n "$BUILD_PID" ]; then
  echo "==> Waiting for background build to finish (PID $BUILD_PID)"
  if wait "$BUILD_PID"; then
    echo "Build finished OK"
  else
    echo "Build FAILED, aborting. Last 30 lines of $BUILD_LOG:"; tail -30 "$BUILD_LOG"; exit 1
  fi
fi

echo "########## [3/5] Business services (gateway/user/order/consumer/job) ##########"
BUILD_MODE=skip bash "$ROOT/deploy/docker/services/start-services.sh"

echo "########## [4/5] Edge gateway (Nginx, 80 -> gateway:8080) ##########"
bash "$ROOT/deploy/docker/edge/start-edge.sh"

echo "########## [5/5] Observability (Prometheus/Grafana/Loki/Promtail/Sentinel) ##########"
bash "$ROOT/deploy/docker/observability/start-observability.sh"

# Optional: deploy k6 load-test infra (pull the image). Test env prep + run live in test/loadtest/docker/.
if [ "$WITH_K6" = "1" ]; then
  echo "########## [+ ] Deploy k6 load-test image (--with-k6) ##########"
  docker compose -f "$ROOT/deploy/docker/loadtest/docker-compose.yml" pull k6 \
    && echo "==> k6 image pulled. Run a load test via: bash test/loadtest/docker/start-loadtest-docker.sh <order|user|mixed>" \
    || echo "  (k6 image pull failed; run the test script which will pull on first 'docker compose run')"
fi

echo
echo "########## All ready ##########"
echo "Edge entry:     http://localhost/        (Nginx reverse proxy -> gateway:8080)"
echo "Edge health:    http://localhost/nginx-health"
echo "Gateway (direct): http://localhost:8080"
echo "Nacos console:  http://localhost:8849"
echo "Zipkin:         http://localhost:9411"
echo "Prometheus:     http://localhost:9090   (targets should all be up)"
echo "Grafana:        http://localhost:3000   (admin/admin)"
echo "Loki:           http://localhost:3100   (log backend, no UI; query {job=\"cloud-platform\"} in Grafana Explore)"
echo "Sentinel:       http://localhost:8858   (sentinel/sentinel)"
mq-1784998047832-fc64p3