#!/usr/bin/env bash
# 构建并启动业务服务 (gateway/user/order/consumer/job) 并做端到端验证
# 前提: 中间件已启动 (middleware/start-middleware.sh)
# 两种运行模式 (通过环境变量 MODE 切换):
#   MODE=process (默认) -> 直接 java -jar 在宿主机跑 (日志 /tmp/<name>.log)
#   MODE=image           -> 先 build.sh 构建镜像, 再以 services/docker-compose.yml 启动容器 (--network host, 日志 docker compose logs)
# 注: 不启用 set -e，避免某一步(如等待超时/curl 非 2xx)导致端到端验证段被跳过
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk
export MYSQL_PORT=3306
ROOT=/home/zw/projects/java/cloud-platform
DIR="$(cd "$(dirname "$0")" && pwd)"
MODE=${MODE:-process}
VERSION=${VERSION:-1.0.0}
cd "$ROOT"

# 服务清单: name -> jar 产物路径 (镜像名统一为 cloud/<name>:$VERSION)
declare -A JARS=(
  [user-service]="cloud-service/user-service/target/user-service.jar"
  [order-service]="cloud-service/order-service/target/order-service.jar"
  [consumer-service]="cloud-service/consumer-service/target/consumer-service.jar"
  [cloud-gateway]="cloud-gateway/target/cloud-gateway.jar"
  [cloud-job]="cloud-job/target/cloud-job.jar"
)
SERVICES=(user-service order-service consumer-service cloud-gateway cloud-job)

echo "==> 前置检查: Nacos / Kafka / MySQL / Redis 端口"
for p in 8848 9092 3306 6379; do
  if ! (exec 3<>/dev/tcp/127.0.0.1/$p) 2>/dev/null; then echo "端口 $p 未监听，请先运行 middleware/start-middleware.sh"; exit 1; fi
  exec 3>&- 2>/dev/null
done

if [ "$MODE" = "image" ]; then
  echo "==> 镜像模式: 通过 build.sh 打包并构建全部业务镜像 (cloud/<name>:$VERSION)"
  bash "$ROOT/build.sh"
  echo "==> 镜像模式: docker compose 启动业务服务 (host 网络, 见 services/docker-compose.yml)"
  docker compose -f "$DIR/docker-compose.yml" up -d
else
  echo "==> 进程模式: Maven 整体打包 (首次会下载依赖)"
  mvn clean package -DskipTests > /tmp/build.log 2>&1 && echo "构建完成" || { echo "构建失败"; tail -25 /tmp/build.log; exit 1; }

  start_svc() {
    local name=$1 jar=$2
    setsid nohup "$JAVA_HOME/bin/java" -jar "$jar" > "/tmp/$name.log" 2>&1 &
    echo "已启动 $name (pid $!) -> 日志 /tmp/$name.log"
  }
  for name in "${SERVICES[@]}"; do
    start_svc "$name" "${JARS[$name]}"
  done
fi

wait_ready() {
  local name=$1 url=$2 max=${3:-40}
  echo "==> 等待 $name 就绪 (最多 $((max*3))s)"
  for i in $(seq 1 "$max"); do
    local code
    code=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "$url" 2>/dev/null)
    if [ "$code" = "200" ]; then echo "$name 就绪"; return 0; fi
    sleep 3
  done
  echo "$name 未在超时内就绪(继续, 但端到端该服务可能失败)"
}

wait_ready gateway          http://localhost:8080/actuator/health 40
wait_ready user-service     http://localhost:8081/actuator/health 40
wait_ready order-service    http://localhost:8082/actuator/health 40
wait_ready consumer-service http://localhost:8083/actuator/health 20

echo
echo "########## 端到端验证 ##########"
echo "[1] 创建订单 (POST /api/order) -> 应 200 且含 orderNo"
RESP=$(curl -s -X POST http://localhost:8080/api/order -H 'Content-Type: application/json' -d '{"userId":1,"amount":99.99}')
echo "$RESP"
ORDER_ID=$(echo "$RESP" | grep -o '"id":[0-9]*' | head -1 | grep -o '[0-9]*$')
echo "解析到 ORDER_ID=$ORDER_ID"

echo "[2] 查询该用户下单数 (DB) -> 应 >=1 (初始 0，被 Kafka 事件累加)"
docker exec cloud-mysql mysql -uroot -proot123 -N -e "SELECT order_count FROM cloud_user.t_user WHERE id=1;" 2>/dev/null

echo "[3] 查询订单 (GET /api/order/$ORDER_ID)"
curl -s http://localhost:8080/api/order/$ORDER_ID; echo

echo "[4] Kafka 已创建 topic"
docker exec cloud-kafka /opt/bitnami/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list 2>/dev/null

echo "[5] consumer-service 累计消费统计 (GET /api/consumer/stats) -> orderCreatedCount/userCountChangedCount 应 >=1"
curl -s http://localhost:8083/api/consumer/stats; echo

echo "[6] 验证 Redis 缓存 (user-service 处理请求后 user:1 应写入缓存)"
curl -s http://localhost:8080/api/user/1 >/dev/null
docker exec cloud-redis redis-cli get user:1 2>/dev/null | head -c 200; echo

echo "[7] 链路追踪验证 (Zipkin UI: http://localhost:9411)"
ZIP=$(curl -s http://localhost:9411/api/v2/services 2>/dev/null)
echo "Zipkin 已注册服务名: ${ZIP:-无(请确认 cloud-zipkin 容器已启动)}"
echo "gateway 最近 trace(限长 600 字符):"
curl -s "http://localhost:9411/api/v2/traces?serviceName=cloud-gateway&limit=2" 2>/dev/null | head -c 600
echo

echo
echo "########## 消费链路日志 ##########"
echo "user-service      应出现: 收到订单创建事件 / increaseOrderCount / 收到用户下单数变更事件"
echo "order-service     应出现: 收到用户下单数变更事件"
echo "consumer-service  应出现: [consumer-service] 收到订单创建事件 / 收到用户下单数变更事件"
if [ "$MODE" = "image" ]; then
  echo "查看容器日志: docker compose -f deploy/docker/services/docker-compose.yml logs -f"
else
  echo "查看: tail -f /tmp/user-service.log /tmp/order-service.log /tmp/consumer-service.log"
fi
