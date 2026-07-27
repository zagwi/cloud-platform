#!/usr/bin/env bash
# Build and start business services (gateway/user/order/consumer/job) and run end-to-end verification
# Prereq: middleware already started (middleware/start-middleware.sh)
# Two run modes (controlled by MODE variable at top of build-images.sh, not an env var):
#   MODE=process (default) -> run directly via java -jar on host (logs in /tmp/<name>.log)
#   MODE=image           -> build images via build-images.sh first, then start containers with services/docker-compose.yml (--network host, logs via docker compose logs)
# Note: set -e is intentionally NOT enabled, to avoid skipping the e2e verification block on a single failed step (e.g. wait timeout / non-2xx curl)
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
export MYSQL_PORT=3306
# Project root (single path anchor, overridable via env var)
ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"
# Reuse MODE/VERSION variables and build_images function from build-images.sh (MODE is a file variable there, not an env var)
source "$ROOT/build-images.sh"

# Service map: name -> full path of jar artifact (image name unified as cloud/<name>:$VERSION)
declare -A JARS=(
  [user-service]="$ROOT/cloud-service/user-service/target/user-service.jar"
  [order-service]="$ROOT/cloud-service/order-service/target/order-service.jar"
  [consumer-service]="$ROOT/cloud-service/consumer-service/target/consumer-service.jar"
  [cloud-gateway]="$ROOT/cloud-gateway/target/cloud-gateway.jar"
  [cloud-job]="$ROOT/cloud-job/target/cloud-job.jar"
)
SERVICES=(user-service order-service consumer-service cloud-gateway cloud-job)

# Readiness check: a listening port != a ready service (MySQL port open but schema not created,
# Kafka port open but controller not ready are common). Probe real readiness, not just the port,
# so business services do not start against a half-initialized dependency and fail to connect.
echo "==> Readiness check: MySQL / Kafka / Nacos / Redis (real readiness, not just port)"
wait_dep() {
  local name=$1 max=$2; shift 2
  for i in $(seq 1 "$max"); do
    if "$@" >/dev/null 2>&1; then echo "  $name ready"; return 0; fi
    sleep 3
  done
  echo "  ERROR: $name not ready within timeout; please run middleware/start-middleware.sh first"; return 1
}
wait_dep MySQL 20 docker exec cloud-mysql mysql -uroot -proot123 -N -e "SELECT 1;" || exit 1
wait_dep Kafka 20 docker exec cloud-kafka /opt/bitnami/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list || exit 1
wait_dep Nacos 20 curl -sf http://localhost:8848/nacos/ || exit 1
wait_dep Redis 10 docker exec cloud-redis redis-cli ping || exit 1

if [ "$MODE" = "image" ]; then
  # Unified build decision (BUILD_MODE: rebuild / skip / incremental) is centralized in build-images.sh's
  # ensure_images(), so all stacks (docker/k3d/services) behave identically. When invoked by
  # start-docker.sh the caller already ran the build (passing BUILD_MODE=skip), so this just verifies.
  IMGS=()
  for name in "${SERVICES[@]}"; do IMGS+=("cloud/${name}:${VERSION}"); done
  ensure_images "${IMGS[@]}" || { echo "image build/verify failed, aborting"; exit 1; }
  echo "==> Image mode: docker compose start business services (host network, see services/docker-compose.yml)"
  docker compose -f "$ROOT/deploy/docker/services/docker-compose.yml" up -d
else
  if [ "${BUILD_MODE:-incremental}" = "skip" ]; then
    echo "==> Process mode: BUILD_MODE=skip, package already built by caller, skip"
  else
    echo "==> Process mode: Maven full package (first run downloads dependencies)"
    mvn -f "$ROOT/pom.xml" clean package -DskipTests > /tmp/build.log 2>&1 && echo "build complete" || { echo "build failed"; tail -25 /tmp/build.log; exit 1; }
  fi

  start_svc() {
    local name=$1 jar=$2
    setsid nohup "$JAVA_HOME/bin/java" -jar "$jar" > "/tmp/$name.log" 2>&1 &
    echo "Started $name (pid $!) -> log /tmp/$name.log"
  }
  for name in "${SERVICES[@]}"; do
    start_svc "$name" "${JARS[$name]}"
  done
fi

wait_ready() {
  local name=$1 url=$2 max=${3:-40}
  echo "==> Waiting for $name (up to $((max*3))s)"
  for i in $(seq 1 "$max"); do
    local code
    code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "$url" 2>/dev/null)
    if [ "$code" = "200" ]; then echo "$name ready"; return 0; fi
    sleep 3
  done
  echo "$name not ready within timeout (continue, but e2e for this service may fail)"
}

wait_ready gateway          http://localhost:8080/actuator/health 40
wait_ready user-service     http://localhost:8081/actuator/health 40
wait_ready order-service    http://localhost:8082/actuator/health 40
wait_ready consumer-service http://localhost:8083/actuator/health 20

echo
echo "########## End-to-end verification ##########"
echo "[1] Create order (POST /api/order) -> should be 200 and contain orderNo"
RESP=$(curl -s -X POST http://localhost:8080/api/order -H 'Content-Type: application/json' -d '{"userId":1,"amount":99.99}')
echo "$RESP"
ORDER_ID=$(echo "$RESP" | grep -o '"id":[0-9]*' | head -1 | grep -o '[0-9]*$')
echo "Parsed ORDER_ID=$ORDER_ID"

echo "[2] Query user's order count (DB) -> should be >=1 (initial 0, incremented by Kafka event)"
docker exec cloud-mysql mysql -uroot -proot123 -N -e "SELECT order_count FROM cloud_user.t_user WHERE id=1;" 2>/dev/null

echo "[3] Query order (GET /api/order/$ORDER_ID)"
curl -s http://localhost:8080/api/order/$ORDER_ID; echo

echo "[4] Kafka topics created"
docker exec cloud-kafka /opt/bitnami/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null

echo "[5] consumer-service cumulative stats (GET /api/consumer/stats) -> orderCreatedCount/userCountChangedCount should be >=1"
curl -s http://localhost:8083/api/consumer/stats; echo

echo "[6] Verify Redis cache (user-service writes user:1 to cache after handling a request)"
curl -s http://localhost:8080/api/user/1 >/dev/null
docker exec cloud-redis redis-cli get user:1 2>/dev/null | head -c 200; echo

echo "[7] Trace verification (Zipkin UI: http://localhost:9411)"
ZIP=$(curl -s http://localhost:9411/api/v2/services 2>/dev/null)
echo "Zipkin registered service names: ${ZIP:-none (confirm cloud-zipkin container is up)}"
echo "gateway recent trace (truncated to 600 chars):"
curl -s "http://localhost:9411/api/v2/traces?serviceName=cloud-gateway&limit=2" 2>/dev/null | head -c 600
echo

echo
echo "########## Consumption chain logs ##########"
echo "user-service       should show: received order-created event / increaseOrderCount / received user-count-changed event"
echo "order-service      should show: received user-count-changed event"
echo "consumer-service   should show: [consumer-service] received order-created event / received user-count-changed event"
if [ "$MODE" = "image" ]; then
  echo "View container logs: docker compose -f $ROOT/deploy/docker/services/docker-compose.yml logs -f"
else
  echo "View: tail -f /tmp/user-service.log /tmp/order-service.log /tmp/consumer-service.log"
fi
