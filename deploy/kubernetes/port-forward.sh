#!/usr/bin/env bash
# port-forward.sh — 把集群内 Service 转发到宿主机本地端口（按需访问隧道）
#
# 控制台“访问地址”页走本脚本启动转发；停止转发由后端按 lport 找到对应进程并
# SIGTERM 回收端口（停集群不会自动回收）。用 exec 让进程即 kubectl，信号直达。
#
# 用法:
#   bash deploy/kubernetes/port-forward.sh <ns> <svc> <lport> [rport]
#   rport 省略时等于 lport。
#
# 示例:
#   bash deploy/kubernetes/port-forward.sh cloud-platform grafana 3000
#   bash deploy/kubernetes/port-forward.sh kube-system headlamp 8080 80
set -uo pipefail

NS="${1:-}"; SVC="${2:-}"; LPORT="${3:-}"; RPORT="${4:-$LPORT}"
[ -z "$NS" ] && { echo "ns required" >&2; exit 2; }
[ -z "$SVC" ] && { echo "svc required" >&2; exit 2; }
[ -z "$LPORT" ] && { echo "lport required" >&2; exit 2; }

CLUSTER="${CLUSTER:-cloud-platform}"
kubectl config use-context "k3d-$CLUSTER" >/dev/null 2>&1 || true
echo "==> forwarding svc/$SVC (ns $NS) -> localhost:$LPORT:$RPORT"
echo "    (浏览器访问 http://localhost:$LPORT ；停止：后端按 lport=$LPORT 杀本进程)"
exec kubectl -n "$NS" port-forward "svc/$SVC" "${LPORT}:${RPORT}"
