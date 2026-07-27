#!/usr/bin/env bash
# start-webui.sh — 在 k3d 集群部署 Headlamp（CNCF 维护的 Kubernetes Web UI，替代已 deprecated 的官方 Dashboard），
# 作为“管理 k8s”的 Web 控制台。可选部署 metrics-server 以显示 CPU/内存图表。
#
# 用法:
#   bash deploy/kubernetes/start-webui.sh                 # 部署 Headlamp
#   bash deploy/kubernetes/start-webui.sh --with-metrics  # 同时部署 metrics-server（资源图表需要）
#
# 前置: kubectl 已连 k3d-cloud-platform（start-k3d.sh 已启动集群）。
# 鉴权: Headlamp in-cluster 模式用 ServiceAccount 自动鉴权，打开即管理，无需手动 token。
# 离线: 默认从官方 URL apply；也可把官方清单缓存为 deploy/kubernetes/25-webui.yaml（脚本优先用本地文件）。
#       脚本 apply 后会打印实际镜像 tag，供 docker pull + k3d image import 离线导入。
set -uo pipefail

ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"
KDIR="$ROOT/deploy/kubernetes"
NS=headlamp
CLUSTER="${CLUSTER:-cloud-platform}"
WITH_METRICS=0
for _a in "$@"; do
  [ "$_a" = "--with-metrics" ] && WITH_METRICS=1
done

kubectl config use-context "k3d-$CLUSTER" >/dev/null 2>&1 || true
kubectl get ns cloud-platform >/dev/null 2>&1 || { echo "cluster not found; run start-k3d.sh first" >&2; exit 1; }

echo "==> Applying Headlamp (managed K8s Web UI; succeeds the deprecated official Dashboard)"
URL="https://raw.githubusercontent.com/headlamp-k8s/headlamp/main/kubernetes/headlamp-deployment.yaml"
LOCAL="$KDIR/25-webui.yaml"
if [ -f "$LOCAL" ]; then
  kubectl apply -f "$LOCAL"
else
  # 在线拉取官方清单并缓存到本地，便于后续离线复用（本仓库已附带 25-webui.yaml，通常走上面分支）
  if curl -fsSL "$URL" -o "$LOCAL" 2>/dev/null; then
    kubectl apply -f "$LOCAL"
  else
    echo "  (failed to fetch Headlamp manifest from $URL; 离线环境请把官方清单缓存为 $LOCAL)" >&2
    exit 1
  fi
fi

# 确保 headlamp SA 拥有 cluster-admin（完整管理能力：deploy/edit/exec/logs）
kubectl -n "$NS" apply -f - <<'YAML'
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: headlamp-admin
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-admin
subjects:
- kind: ServiceAccount
  name: headlamp
  namespace: headlamp
YAML

if [ "$WITH_METRICS" = "1" ]; then
  echo "==> Applying metrics-server (--kubelet-insecure-tls for k3s self-signed certs)"
  kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
  kubectl -n kube-system patch deployment metrics-server --type=merge \
    -p '{"spec":{"template":{"spec":{"containers":[{"name":"metrics-server","args":["--cert-dir=/tmp","--secure-port=4443","--kubelet-insecure-tls","--kubelet-preferred-address-types=InternalIP,ExternalIP,Hostname"]}]}}}}'
fi

echo "==> Waiting for headlamp pod Ready"
kubectl -n "$NS" rollout status deploy/headlamp --timeout=180s || true
[ "$WITH_METRICS" = "1" ] && kubectl -n kube-system rollout status deploy/metrics-server --timeout=180s || true

IMG="$(kubectl -n "$NS" get deploy headlamp -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null)"
cat <<EOF

########## Headlamp (K8s Web UI) 就绪 ##########
访问地址: http://localhost:8080  （需先起 port-forward）
启动 port-forward（另开终端）:
  kubectl -n $NS port-forward svc/headlamp 8080:80

说明:
- Headlamp in-cluster 模式用 ServiceAccount 自动鉴权，浏览器打开即用，无需手动 token。
- 已为 headlamp SA 绑定 cluster-admin，可完整管理集群。
- 资源(CPU/内存)图表需 --with-metrics 部署 metrics-server 后才显示。
- 离线部署: 拉取镜像并导入 k3d ->
    docker pull $IMG
    k3d image import "$IMG" -c $CLUSTER
EOF
