#!/usr/bin/env bash
# Start observability stack: Prometheus / Grafana / Loki / Promtail / Sentinel Dashboard (host network mode)
# Prereq: business services already running (this stack connects back to host services via host network to scrape metrics/logs)
set -e

# Project root (single path anchor, overridable via env var)
ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"

echo "==> Starting observability stack (host network)"
docker compose -f "$ROOT/deploy/docker/observability/docker-compose.yml" up -d

echo "Observability stack started:"
echo "  Prometheus  http://localhost:9090  (targets should all be up)"
echo "  Grafana     http://localhost:3000  (admin/admin, Prometheus/Loki datasources + overview dashboards provisioned)"
echo "  Loki        http://localhost:3100  (log backend, no UI; query {job=\"cloud-platform\"} in Grafana Explore)"
echo "  Sentinel    http://localhost:8858  (sentinel/sentinel)"
