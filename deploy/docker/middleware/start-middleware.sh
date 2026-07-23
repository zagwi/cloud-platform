#!/usr/bin/env bash
# 启动本地依赖中间件并初始化数据库
# 用法: bash start-middleware.sh
set -e

COMPOSE_FILE=/home/zw/projects/java/cloud-platform/deploy/docker/middleware/docker-compose.yml
USER_SCHEMA=/home/zw/projects/java/cloud-platform/cloud-service/user-service/src/main/resources/sql/schema.sql
ORDER_SCHEMA=/home/zw/projects/java/cloud-platform/cloud-service/order-service/src/main/resources/sql/schema.sql

echo "==> 启动 MySQL / Zookeeper / Kafka / Nacos / Redis / Zipkin"
docker compose -f "$COMPOSE_FILE" up -d || echo "warn: docker compose up 返回非0（可能为 Zipkin 镜像拉取失败），已存在的中间件仍会运行"

echo "==> 等待 MySQL 就绪"
for i in $(seq 1 40); do
  if docker exec cloud-mysql mysqladmin ping -h localhost -proot123 >/dev/null 2>&1; then
    echo "MySQL 已就绪"; break
  fi
  sleep 3
done

echo "==> 执行 schema.sql 初始化数据库"
docker exec -i cloud-mysql mysql -uroot -proot123 < "$USER_SCHEMA"
docker exec -i cloud-mysql mysql -uroot -proot123 < "$ORDER_SCHEMA"
echo "数据库初始化完成 (cloud_user / cloud_order)"

echo "==> 等待 Kafka 就绪"
for i in $(seq 1 40); do
  if docker exec cloud-kafka /opt/bitnami/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1; then
    echo "Kafka 已就绪"; break
  fi
  sleep 3
done

echo "==> 等待 Nacos 就绪"
for i in $(seq 1 60); do
  if curl -sf http://localhost:8848/nacos/ >/dev/null 2>&1; then
    echo "Nacos 已就绪"; break
  fi
  sleep 3
done

echo "==> 等待 Redis 就绪"
for i in $(seq 1 20); do
  if docker exec cloud-redis redis-cli ping >/dev/null 2>&1; then
    echo "Redis 已就绪"; break
  fi
  sleep 2
done

echo "==> 等待 Zipkin 就绪 (链路追踪 UI, 可选)"
for i in $(seq 1 20); do
  if curl -sf http://localhost:9411/health >/dev/null 2>&1; then
    echo "Zipkin 已就绪"; break
  fi
  sleep 3
done

echo "==> 中间件状态"
docker compose -f "$COMPOSE_FILE" ps
echo "全部完成。"
