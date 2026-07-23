#!/usr/bin/env bash
# 一键拉起整套本地环境：中间件 + 业务服务 + 可观测栈
# 用法: bash deploy/docker/start-all.sh
# 依次调用三类组件的启动脚本:
#   - start-middleware.sh     中间件 (MySQL/Kafka/Nacos/Redis/Zipkin) + 初始化 schema.sql
#   - services/start-services.sh  业务服务 (gateway/user/order/consumer/job, JDK17 构建) + 端到端验证
#   - start-observability.sh  可观测栈 (Prometheus/Grafana/Loki/Promtail, host 网络)
# 注: Sentinel Dashboard 不含在内(治理配套, 需另行 docker pull bladex/sentinel-dashboard:1.8.6 后 up -d sentinel-dashboard)
set -e

DIR="$(dirname "$0")"

echo "########## [1/3] 中间件 (MySQL/Kafka/Nacos/Redis/Zipkin) ##########"
bash "$DIR/middleware/start-middleware.sh"

echo "########## [2/3] 业务服务 (gateway/user/order/consumer/job) ##########"
bash "$DIR/services/start-services.sh"

echo "########## [3/3] 可观测栈 (Prometheus/Grafana/Loki/Promtail) ##########"
bash "$DIR/observability/start-observability.sh"

echo
echo "########## 全部就绪 ##########"
echo "网关:         http://localhost:8080"
echo "Nacos 控制台:  http://localhost:8849"
echo "Zipkin:        http://localhost:9411"
echo "Prometheus:    http://localhost:9090   (targets 应全 up)"
echo "Grafana:       http://localhost:3000   (admin/admin)"
echo "Loki:          http://localhost:3100"
echo "注: Sentinel Dashboard 未包含，需另行 docker pull bladex/sentinel-dashboard:1.8.6 后 docker compose up -d sentinel-dashboard"
