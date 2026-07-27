#!/usr/bin/env bash
# Stop the k3d cluster.
#   Default (SOFT):  `k3d cluster stop` -> Docker containers paused, volumes preserved,
#                    NOTHING deleted; resume anytime via `k3d cluster start` or re-run start-k3d.sh.
#   DELETE=1 (HARD): `k3d cluster delete` -> destroys the cluster + frees host port 30080 (data lost).
# Usage:
#   bash deploy/kubernetes/stop-k3d.sh
#   DELETE=1 bash deploy/kubernetes/stop-k3d.sh        # real delete, port 30080 freed
#   CLUSTER=cp2 bash deploy/kubernetes/stop-k3d.sh
set -u

CLUSTER="${CLUSTER:-cloud-platform}"
HARD="${DELETE:-0}"

if ! k3d cluster list 2>/dev/null | awk 'NR>1{print $1}' | grep -qx "$CLUSTER"; then
  echo "Cluster $CLUSTER does not exist, nothing to do"
  exit 0
fi

if [ "$HARD" = "1" ]; then
  echo "==> Deleting k3d cluster: $CLUSTER (hard stop; cluster + data destroyed, port 30080 freed)"
  k3d cluster delete "$CLUSTER"
  # Belt-and-suspenders: k3d cluster delete can leave a loadbalancer container behind (docker port
  # cleanup lag), which keeps host port 30080 bound. Force-remove any lingering k3d container still
  # holding 30080 so the port is reliably freed for the next `start-k3d.sh`.
  holders=$(docker ps -a --format '{{.Names}}' 2>/dev/null | while read -r n; do
    if docker port "$n" 2>/dev/null | grep -q "0.0.0.0:30080"; then echo "$n"; fi
  done)
  if [ -n "$holders" ]; then
    echo "  port 30080 still held by: $holders -> force removing"
    echo "$holders" | while read -r h; do docker rm -f "$h" >/dev/null 2>&1 || true; done
  else
    echo "  port 30080 is free"
  fi
  echo "Cluster $CLUSTER deleted"
else
  echo "==> Soft-stopping k3d cluster: $CLUSTER (containers paused, all state preserved)"
  k3d cluster stop "$CLUSTER"
  echo "Cluster $CLUSTER paused. Resume with: k3d cluster start $CLUSTER"
  echo "  (or just re-run start-k3d.sh -- it will detect the stopped cluster and resume it)"
fi
