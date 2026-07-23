#!/usr/bin/env bash
# 启动可观测性栈: Prometheus / Grafana / Loki / Promtail (host 网络模式)
# 前提: 业务服务已在运行(本栈通过 host 网络回连宿主服务抓取指标/日志)
# 注: Sentinel Dashboard 不在本脚本内(治理配套, 需另行 docker pull bladex/sentinel-dashboard:1.8.6 后 up -d sentinel-dashboard)
set -e
cd "$(dirname "$0")"

echo "==> 启动可观测性栈 (host 网络)"
docker compose up -d prometheus grafana loki promtail

echo "可观测栈已启动:"
echo "  Prometheus  http://localhost:9090  (targets 应全 up)"
echo "  Grafana     http://localhost:3000  (admin/admin, 已配 Prometheus/Loki 数据源 + 概览面板)"
echo "  Loki        http://localhost:3100"
