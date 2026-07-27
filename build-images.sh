#!/usr/bin/env bash
# 构建脚本：整体打包 + 构建全部业务镜像
set -e
cd "$(dirname "$0")"

VERSION=${VERSION:-1.0.0}

echo "==> 1. Maven 整体打包"
mvn clean package -DskipTests

echo "==> 2. 构建 Docker 镜像"
declare -A MODULES=(
  [cloud-gateway]="cloud-gateway/target/cloud-gateway.jar"
  [user-service]="cloud-service/user-service/target/user-service.jar"
  [order-service]="cloud-service/order-service/target/order-service.jar"
  [consumer-service]="cloud-service/consumer-service/target/consumer-service.jar"
  [cloud-job]="cloud-job/target/cloud-job.jar"
)

for name in "${!MODULES[@]}"; do
  echo "  -> cloud/${name}:${VERSION}"
  docker build -f deploy/docker/Dockerfile \
    --build-arg JAR_FILE="${MODULES[$name]}" \
    -t "cloud/${name}:${VERSION}" .
done

echo "==> 完成。部署: kubectl apply -f deploy/kubernetes/"
