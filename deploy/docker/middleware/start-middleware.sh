#!/usr/bin/env bash
# Start local dependency middleware and initialize databases
# Usage: bash start-middleware.sh
set -e

# Project root (single path anchor, overridable via env var)
ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"
COMPOSE_FILE="$ROOT/deploy/docker/middleware/docker-compose.yml"
USER_SCHEMA="$ROOT/cloud-service/user-service/src/main/resources/sql/schema.sql"
ORDER_SCHEMA="$ROOT/cloud-service/order-service/src/main/resources/sql/schema.sql"

echo "==> Starting MySQL / Zookeeper / Kafka / Nacos / Redis / Zipkin"
docker compose -f "$COMPOSE_FILE" up -d || echo "warn: docker compose up returned non-zero (likely Zipkin image pull failure); already-running middleware still runs"

echo "==> Waiting for MySQL"
for i in $(seq 1 40); do
  if docker exec cloud-mysql mysqladmin ping -h localhost -proot123 >/dev/null 2>&1; then
    echo "MySQL ready"; break
  fi
  sleep 3
done

echo "==> Running schema.sql to initialize databases"
docker exec -i cloud-mysql mysql -uroot -proot123 < "$USER_SCHEMA"
docker exec -i cloud-mysql mysql -uroot -proot123 < "$ORDER_SCHEMA"
echo "Database initialization done (cloud_user / cloud_order)"

echo "==> Waiting for Kafka"
KAFKA_OK=0
for i in $(seq 1 40); do
  if docker exec cloud-kafka /opt/bitnami/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --list >/dev/null 2>&1; then
    echo "Kafka ready"; KAFKA_OK=1; break
  fi
  sleep 3
done
if [ "$KAFKA_OK" != "1" ]; then
  echo "ERROR: Kafka not ready within timeout. Container status and logs:"
  docker ps -a --filter name=cloud-kafka --format '{{.Names}} {{.Status}}'
  docker logs cloud-kafka 2>&1 | tail -20
  exit 1
fi

echo "==> Waiting for Nacos"
for i in $(seq 1 60); do
  if curl -sf http://localhost:8848/nacos/ >/dev/null 2>&1; then
    echo "Nacos ready"; break
  fi
  sleep 3
done

echo "==> Waiting for Redis"
for i in $(seq 1 20); do
  if docker exec cloud-redis redis-cli ping >/dev/null 2>&1; then
    echo "Redis ready"; break
  fi
  sleep 2
done

echo "==> Waiting for Zipkin (trace UI, optional)"
for i in $(seq 1 20); do
  if curl -sf http://localhost:9411/health >/dev/null 2>&1; then
    echo "Zipkin ready"; break
  fi
  sleep 3
done

echo "==> Middleware status"
docker compose -f "$COMPOSE_FILE" ps
echo "All done."
