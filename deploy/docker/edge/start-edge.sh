#!/usr/bin/env bash
# Start edge gateway: standalone Nginx (host network, 80 -> cloud-gateway:8080)
# Prereq: business services already running (gateway on host 8080, this script proxies to it)
set -e

# Project root (single path anchor, overridable via env var)
ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"

echo "==> Starting edge gateway Nginx (host network, 80 -> gateway:8080)"
docker compose -f "$ROOT/deploy/docker/edge/docker-compose.yml" up -d

echo "Edge gateway started:"
echo "  Entry      http://localhost/          (via Nginx reverse proxy to gateway:8080)"
echo "  Health     http://localhost/nginx-health"
echo "  Note: Nginx only does edge proxy (no rate limit); fine-grained governance (circuit break / JWT / rate limit) is in the internal SCG"
