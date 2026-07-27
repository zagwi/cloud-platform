#!/usr/bin/env bash
# Bring up the whole stack in k3d (k3s-in-Docker): build images -> create cluster -> import images -> apply manifests
# Usage:
#   bash deploy/kubernetes/start-k3d.sh                          # default: BUILD_MODE=incremental (build only if images missing/stale), then start
#   BUILD_MODE=rebuild bash deploy/kubernetes/start-k3d.sh       # full rebuild (mvn clean package + docker build), then start
#   BUILD_MODE=skip bash deploy/kubernetes/start-k3d.sh          # reuse existing local images only (never build; fail if missing)
#   CLUSTER=cp2 bash deploy/kubernetes/start-k3d.sh  # custom cluster name
#   AGENTS=2 bash deploy/kubernetes/start-k3d.sh     # multi-node: 1 server + 2 agents (images imported into ALL nodes)
# Prereq: docker / k3d / kubectl installed; middleware images pullable on this machine (or imported offline)
# Notes:
#   - Business images cloud/* are local, must be imported into cluster nodes via k3d image import
#   - k3s sandbox image rancher/mirrored-pause:3.6 and middleware (kafka/mysql/nacos/zipkin/redis) are
#     ALSO imported from local docker at step [3/5] so the stack works fully OFFLINE (no internet in node).
#     If a middleware image is missing locally, [3/5] warns and that pod stays in ContainerCreating.
#   - Gateway exposed via NodePort 30080, mapped to host localhost:30080 by k3d loadbalancer
set -u

# 子命令（仅影响可选组件的处理方式，不影响镜像/集群创建）：
#   full  （默认）完整构建 + 启动集群；with-xxx 在 [+] 阶段一并部署。
#   add   集群已在运行时，单独“追加”指定的 with-xxx 组件（跳过构建/建集群/全量 apply，只导入该组件镜像并 apply）。
#   remove集群已在运行时，单独“移除”指定的 with-xxx 组件（只 delete 对应资源，不动业务栈）。
# 用法：
#   bash start-k3d.sh add    --with-k6            # 运行中集群追加 k6 Job
#   bash start-k3d.sh remove --with-governance    # 运行中集群移除治理层
MODE="full"
case "${1:-}" in
  add|remove) MODE="$1"; shift ;;
esac

ROOT="${CLOUD_PLATFORM_ROOT:-/home/zw/projects/java/cloud-platform}"
CLUSTER="${CLUSTER:-cloud-platform}"
AGENTS="${AGENTS:-0}"          # worker (agent) node count; 0 = single all-in-one node (default)
VERSION="${VERSION:-1.0.0}"
KDIR="$ROOT/deploy/kubernetes"

# --with-k6 : also deploy the k6 load-test Job (import k6 image + apply deploy/kubernetes/30-loadtest-k6.yaml).
# Off by default since k6 is a separate ad-hoc test tool; the actual load test (scenario + rate-limit) is
# driven from test/loadtest/k8s/start-loadtest-k8s.sh.
WITH_K6=0
for _a in "$@"; do
  [ "$_a" = "--with-k6" ] && WITH_K6=1
done

# --with-webui : also deploy Headlamp (CNCF-maintained K8s Web UI; the official Dashboard is deprecated and
# Helm-only). Off by default since the Web UI is an ops tool; staging + SA/metrics handled by start-webui.sh.
WITH_WEBUI=0
for _a in "$@"; do
  [ "$_a" = "--with-webui" ] && WITH_WEBUI=1
done

# --with-k6-operator : also install k6-operator (CRD + controller) so load tests run as self-hosted TestRun
# resources (triggerable from Headlamp UI: Custom Resources -> TestRun -> Create). Off by default; the k6
# runner/starter image is grafana/k6:0.52.0 (shared with the Job path), the controller is ghcr.io/grafana/k6-operator.
WITH_K6_OPERATOR=0
for _a in "$@"; do
  [ "$_a" = "--with-k6-operator" ] && WITH_K6_OPERATOR=1
done

# --with-governance : also install resilience layer (40-44) — metrics-server + HPA + PDB + ResourceQuota + LimitRange.
# Off by default because HPA自动伸缩会与本工程“手动 kubectl/Headlamp 扩副本测量”的压测流程互相覆盖；
# 仅在需要生产级弹性/高可用时开启。
WITH_GOVERNANCE=0
for _a in "$@"; do
  [ "$_a" = "--with-governance" ] && WITH_GOVERNANCE=1
done

# Business image list (matches MODULES in build-images.sh; all 5 are used by the k8s manifests)
BIZ_IMAGES=(
  "cloud/cloud-gateway:$VERSION"
  "cloud/user-service:$VERSION"
  "cloud/order-service:$VERSION"
  "cloud/consumer-service:$VERSION"
  "cloud/cloud-job:$VERSION"
)

# k3s sandbox (pause) image — EVERY pod needs it for its sandbox; offline it MUST be imported
# into the k3d node or all pods stick in ContainerCreating (FailedCreatePodSandBox: i/o timeout).
PAUSE_IMAGE="rancher/mirrored-pause:3.6"

# k3s cluster DNS (CoreDNS) image — provides in-cluster DNS. Offline it is NOT auto-staged by k3d,
# so without importing it CoreDNS stays in ImagePullBackOff -> cluster DNS is dead -> business pods
# cannot resolve service names like "nacos" (UnknownHostException) and crash. Tag matches k3s v1.35.
# Re-pin if you bump the k3s/k3d version.
COREDNS_IMAGE="rancher/mirrored-coredns-coredns:1.14.3"

# Middleware images referenced by the manifests. k3s pulls these from a registry; on an OFFLINE
# host they must be imported from local docker. We import each only if it already exists locally,
# so online hosts still pull from the registry (no wasted import). Keep tags in sync with *.yaml.
MID_IMAGES=(
  "bitnami/kafka:3.7"
  "mysql:8.4"
  "nacos/nacos-server:v2.4.2"
  "openzipkin/zipkin:latest"
  "redis:7.2"
)

# k6 load-test image — needed only by the k8s load test (start-loadtest-k8s.sh). Imported from local
# docker so the k6 Job can run fully offline; skipped (and noted) if not present on the host.
LOADTEST_IMAGES=(
  "grafana/k6:0.52.0"
)

# k6-operator images — controller (ghcr.io/grafana/k6-operator) + runner/starter (grafana/k6). Imported
# from local docker so the operator runs fully offline; skipped (and noted) if not present on the host.
K6_OPERATOR_IMAGES=(
  "ghcr.io/grafana/k6-operator:controller-v1.5.0"
  "grafana/k6:0.52.0"
)

# governance images — metrics-server (for HPA). Imported from local docker so HPA works fully offline.
GOVERNANCE_IMAGES=(
  "registry.k8s.io/metrics-server/metrics-server:v0.7.2"
)

# Observability images — Prometheus + Grafana + Loki + Promtail + Sentinel for the k8s monitoring/
# governance stack (21-observability.yaml, 22-logging.yaml, 24-sentinel.yaml). Imported from local
# docker so the stack runs fully offline; skipped (and noted) if not present on the host.
OBS_IMAGES=(
  "prom/prometheus:main-distroless"
  "grafana/grafana:11.1.0"
  "grafana/loki:3.1.0"
  "grafana/promtail:3.1.0"
  "bladex/sentinel-dashboard:1.8.6"
  "nginx:1.27-alpine"
)

# Headlamp (K8s Web UI) image — used only when --with-webui. Imported from local docker if present
# (online hosts pull from ghcr.io registry). Actual tag is discovered from the applied manifest for offline import.
WEBUI_IMAGES=(
  "ghcr.io/headlamp-k8s/headlamp:v0.27.0"
)

# ---------- 通用助手：发现节点、导入镜像、各可选组件的 apply / remove ----------
discover_nodes() {
  mapfile -t ALL_NODES < <(docker ps --format '{{.Names}}' 2>/dev/null | grep -E "^k3d-${CLUSTER}-(server|agent)-[0-9]+\$")
  [ "${#ALL_NODES[@]}" -eq 0 ] && ALL_NODES=("k3d-$CLUSTER-server-0")
}

import_one_image_to_all() {
  local img="$1" safe
  safe=$(echo "$img" | tr '/:' '__')
  docker save "$img" -o "/tmp/$safe.tar" || { echo "  FAILED to save $img"; return 1; }
  for node in "${ALL_NODES[@]}"; do
    docker cp "/tmp/$safe.tar" "$node:/tmp/$safe.tar" \
      && docker exec "$node" ctr -n k8s.io images import "/tmp/$safe.tar" >/dev/null 2>&1 \
      && echo "  imported (ctr) -> $img on $node" \
      || echo "  FAILED to import $img on $node"
  done
}

node_has_image() {
  local node="$1" img="$2" refs
  refs=$(docker exec "$node" ctr -n k8s.io images ls -q 2>/dev/null)
  # ctr stores refs as docker.io/<org>/<img> (or docker.io/library/<img> when the image has no
  # org, e.g. redis:7.2 -> docker.io/library/redis:7.2). Match with or without those prefixes so
  # verification never false-fails just because of the registry prefix.
  echo "$refs" | grep -qx "$img" && return 0
  echo "$refs" | grep -qx "docker.io/$img" && return 0
  case "$img" in
    */*) : ;;                                    # has an org component already
    *) echo "$refs" | grep -qx "docker.io/library/$img" && return 0 ;;
  esac
  return 1
}

# 把给定镜像导入全部节点（缺失则跳过，便于在线主机直接从 registry 拉取）
import_images_to_all() {
  discover_nodes
  for img in "$@"; do
    if docker image inspect "$img" >/dev/null 2>&1; then
      import_one_image_to_all "$img"
    else
      echo "  (skip import, not on host: $img)"
    fi
  done
}

apply_k6() {
  echo "########## Deploy k6 load-test Job (--with-k6) ##########"
  kubectl -n cloud-platform create configmap k6-scripts \
    --from-file="$ROOT/test/loadtest/script" --dry-run=client -o yaml | kubectl apply -f - || true
  SCENARIO=mixed SCRIPT=mixed.js RATE=200 VUS=100 MAXVUS=1000 DURATION=120s \
    BASE_URL=http://cloud-gateway:8080 PROM_URL= K6_PROMETHEUS_RW_SERVER_URL= \
    envsubst '${SCENARIO} ${VUS} ${RATE} ${MAXVUS} ${DURATION} ${BASE_URL} ${PROM_URL} ${SCRIPT}' \
    < "$ROOT/deploy/kubernetes/30-loadtest-k6.yaml" | kubectl apply -f - \
    && echo "==> k6 Job deployed (default scenario=mixed). Re-run with a scenario via: bash test/loadtest/k8s/start-loadtest-k8s.sh <order|user|mixed>" \
    || echo "  (k6 Job apply failed; ensure the cluster is up and re-run the test script)"
}
remove_k6() {
  echo "########## Remove k6 load-test Job (--with-k6) ##########"
  kubectl -n cloud-platform delete job k6-loadtest --ignore-not-found
  kubectl -n cloud-platform delete cm k6-scripts --ignore-not-found
  echo "==> k6 removed"
}

apply_k6_operator() {
  echo "########## Install k6-operator (--with-k6-operator) ##########"
  kubectl apply -f "$KDIR/31-k6-operator.yaml" \
    && echo "==> k6-operator installed (CRD testruns.k6.io; controller in ns k6-operator-system)" \
    || echo "  (k6-operator apply failed; ensure images imported and re-run)"
  kubectl -n cloud-platform create configmap k6-scripts \
    --from-file="$ROOT/test/loadtest/script" --dry-run=client -o yaml | kubectl apply -f - || true
  echo "==> k6-scripts ConfigMap staged. Trigger a TestRun via:"
  echo "      Headlamp UI: Custom Resources -> k6.io/TestRun -> Create (paste test/loadtest/k6-operator/testrun-example.yaml)"
  echo "      or:          bash test/loadtest/k8s/start-loadtest-operator.sh mixed"
}
remove_k6_operator() {
  echo "########## Remove k6-operator (--with-k6-operator) ##########"
  kubectl delete -f "$KDIR/31-k6-operator.yaml" --ignore-not-found
  kubectl -n cloud-platform delete cm k6-scripts --ignore-not-found
  echo "==> k6-operator removed"
}

apply_webui() {
  echo "########## Deploy Headlamp Web UI (--with-webui) ##########"
  bash "$KDIR/start-webui.sh" || echo "  (Headlamp apply failed; ensure internet or a cached deploy/kubernetes/25-webui.yaml)"
}
remove_webui() {
  echo "########## Remove Headlamp (--with-webui) ##########"
  [ -f "$KDIR/25-webui.yaml" ] && kubectl delete -f "$KDIR/25-webui.yaml" --ignore-not-found
  kubectl delete clusterrolebinding headlamp-admin --ignore-not-found
  kubectl delete ns headlamp --ignore-not-found
  echo "==> Headlamp removed"
}

apply_governance() {
  echo "########## Install resilience layer (--with-governance) ##########"
  kubectl apply -f "$KDIR/41-metrics-server.yaml" \
    && echo "==> metrics-server installed (HPA 指标来源)" \
    || echo "  (metrics-server apply failed)"
  kubectl apply -f "$KDIR/40-hpa.yaml" \
    && echo "==> HPA installed (gateway/user/order/consumer, CPU 70%, 2-4 副本)" \
    || echo "  (HPA apply failed; 需先有 metrics-server)"
  kubectl apply -f "$KDIR/42-pdb.yaml" \
    && echo "==> PDB installed (各服务至少 1 副本可用)" \
    || echo "  (PDB apply failed)"
  kubectl apply -f "$KDIR/44-limitrange.yaml" \
    && echo "==> LimitRange installed (临时/未声明 Pod 自动补默认 requests/limits)" \
    || echo "  (LimitRange apply failed)"
  kubectl apply -f "$KDIR/43-resourcequota.yaml" \
    && echo "==> ResourceQuota installed (Pod 数上限 40；CPU 12/32 核、内存 20/32Gi 配额)" \
    || echo "  (ResourceQuota apply failed)"
}
remove_governance() {
  echo "########## Remove resilience layer (--with-governance) ##########"
  kubectl delete -f "$KDIR/43-resourcequota.yaml" --ignore-not-found
  kubectl delete -f "$KDIR/44-limitrange.yaml" --ignore-not-found
  kubectl delete -f "$KDIR/42-pdb.yaml" --ignore-not-found
  kubectl delete -f "$KDIR/40-hpa.yaml" --ignore-not-found
  kubectl delete -f "$KDIR/41-metrics-server.yaml" --ignore-not-found
  echo "==> governance removed"
}

# ---------- 子命令：add / remove（集群已在运行时单独增删可选组件） ----------
if [ "$MODE" != "full" ]; then
  echo "########## $MODE mode: ${MODE} optional components on running cluster ##########"
  kubectl config use-context "k3d-$CLUSTER" >/dev/null 2>&1 || true
  kubectl get ns cloud-platform >/dev/null 2>&1 || { echo "namespace cloud-platform not found; start the cluster first" >&2; exit 1; }
  if [ "$MODE" = "remove" ]; then
    [ "$WITH_K6" = "1" ] && remove_k6
    [ "$WITH_K6_OPERATOR" = "1" ] && remove_k6_operator
    [ "$WITH_WEBUI" = "1" ] && remove_webui
    [ "$WITH_GOVERNANCE" = "1" ] && remove_governance
  else
    [ "$WITH_K6" = "1" ] && { import_images_to_all "${LOADTEST_IMAGES[@]}"; apply_k6; }
    [ "$WITH_K6_OPERATOR" = "1" ] && { import_images_to_all "${K6_OPERATOR_IMAGES[@]}"; apply_k6_operator; }
    [ "$WITH_WEBUI" = "1" ] && { import_images_to_all "${WEBUI_IMAGES[@]}"; apply_webui; }
    [ "$WITH_GOVERNANCE" = "1" ] && { import_images_to_all "${GOVERNANCE_IMAGES[@]}"; apply_governance; }
  fi
  echo "########## $MODE done ##########"
  exit 0
fi

echo "########## [1/5] Ensure business images (BUILD_MODE: rebuild / skip / incremental) ##########"
# Source build-images.sh (defines vars + build_images + ensure_images, no auto-build when sourced),
# then use the SHARED ensure_images so k3d follows the exact same build policy as the docker stack.
# Only the 4 images the k8s manifests actually use are required/verified here.
source "$ROOT/build-images.sh"
ensure_images "${BIZ_IMAGES[@]}" || { echo "image build/verify failed, aborting"; exit 1; }

echo "########## [2/5] Create k3d cluster: $CLUSTER (servers=1 agents=$AGENTS) ##########"
# --registry-create: stand up a *persistent* in-cluster registry (k3d-<CLUSTER>-registry) and
# mirror docker.io through it. This is the ROOT fix for offline image import: `k3d image import`
# pushes images into this registry and nodes pull from it (no internet needed), instead of the
# fragile race where a missing registry makes k3d image import silently fail and pods stay in
# ImagePullBackOff. Host port 5000 is mapped so you can also `docker push` pre-built images.
CREATE_ARGS=(-p "30080:30080@loadbalancer" --registry-create "k3d-${CLUSTER}-registry:0.0.0.0:5000")
[ "$AGENTS" -gt 0 ] && CREATE_ARGS+=(--agents "$AGENTS")

# Ensure host port 30080 is free for the loadbalancer. A *foreign* k3d cluster (e.g. a leftover from
# a previous `k3d cluster create "$CLUSTER"` run with CLUSTER unset, which defaults to "k3s-default")
# may already hold it and cause an obscure "Bind for 0.0.0.0:30080 failed: port is already allocated".
free_host_port_30080() {
  local holder fc
  holder=$(docker ps --format '{{.Names}}' 2>/dev/null | while read -r n; do
    if docker port "$n" 2>/dev/null | grep -q "0.0.0.0:30080"; then echo "$n"; break; fi
  done)
  [ -z "$holder" ] && return 0
  [ "$holder" = "k3d-$CLUSTER-serverlb" ] && return 0
  echo "  host port 30080 held by foreign container $holder; removing its k3d cluster to free the port"
  fc=$(echo "$holder" | sed -E 's/^k3d-//; s/-serverlb$//; s/-server-[0-9]+$//; s/-agent-[0-9]+$//; s/-tools$//')
  k3d cluster delete "$fc" >/dev/null 2>&1 || docker rm -f "$holder" >/dev/null 2>&1 || true
}
free_host_port_30080

if k3d cluster list 2>/dev/null | awk 'NR>1{print $1}' | grep -qx "$CLUSTER"; then
  # A cluster may exist but be *stopped* (e.g. via `k3d cluster stop` / soft stop-k3d.sh). If so,
  # just resume it -- all Pods/state come back without a rebuild.
  SERVER_RUNNING=$(docker ps --format '{{.Names}}' 2>/dev/null | grep -qx "k3d-${CLUSTER}-server-0" && echo 1 || echo 0)
  if [ "$SERVER_RUNNING" = "0" ]; then
    echo "Cluster $CLUSTER exists but is stopped; resuming (k3d cluster start)"
    k3d cluster start "$CLUSTER"
  fi
  # k3d cannot add port mappings / agents to an *existing* cluster. If the gateway port 30080 is
  # not exposed to the host, or the agent count differs from the requested AGENTS, recreate.
  EXISTING_AGENTS=$(docker ps --format '{{.Names}}' 2>/dev/null | grep -cE "^k3d-${CLUSTER}-agent-[0-9]+\$")
  PORT_OK=$(docker port "k3d-$CLUSTER-serverlb" 2>/dev/null | grep -q "0.0.0.0:30080" && echo 1 || echo 0)
  if [ "$PORT_OK" = "1" ] && [ "$EXISTING_AGENTS" = "$AGENTS" ]; then
    echo "Cluster $CLUSTER already exists (port 30080 exposed, agents=$EXISTING_AGENTS), skip creation"
  else
    echo "Cluster $CLUSTER exists but topology/port differs (agents=$EXISTING_AGENTS want=$AGENTS, port=$PORT_OK); recreating"
    k3d cluster delete "$CLUSTER"
    k3d cluster create "$CLUSTER" "${CREATE_ARGS[@]}"
  fi
else
  k3d cluster create "$CLUSTER" "${CREATE_ARGS[@]}"
fi

# ensure kubectl points to this cluster
kubectl config use-context "k3d-$CLUSTER" >/dev/null 2>&1 || true

echo "########## [3/5] Import images into k3d (business + pause + middleware) ##########"
# k3d nodes cannot reach the internet in an offline sandbox, so every image the node needs must be
# pre-staged from local docker: business images, the k3s pause (sandbox) image, and middleware.
# Middleware is imported only when present locally (online hosts pull from registry instead).
#
# Strategy (general + self-healing):
#   1. Prefer the official `k3d image import` (works on most k3d/docker versions).
#   2. Verify the critical pause image actually landed in the node's containerd. Some k3d versions
#      (e.g. 5.9.0 on certain host docker) corrupt the exported tar (ctr: content digest ... not found)
#      yet still report "Successfully imported" -> pods stick in ContainerCreating.
#   3. If verification fails, fall back to the reliable docker save -> docker cp -> ctr import path.
NODE_CTR="k3d-$CLUSTER-server-0"   # control-plane node (always present)
# Discover EVERY k3s node (server + agents) so images land on ALL nodes. A multi-node cluster
# needs pause/coredns/business images on each node, otherwise pods scheduled on an agent stick in
# ImagePullBackOff / ContainerCreating.
mapfile -t ALL_NODES < <(docker ps --format '{{.Names}}' 2>/dev/null | grep -E "^k3d-${CLUSTER}-(server|agent)-[0-9]+\$")
[ "${#ALL_NODES[@]}" -eq 0 ] && ALL_NODES=("$NODE_CTR")
echo "  target nodes: ${ALL_NODES[*]}"
IMPORT_IMAGES=("${BIZ_IMAGES[@]}" "$PAUSE_IMAGE" "$COREDNS_IMAGE")
missing_mid=0
IMPORT_EXTRA=()
[ "$WITH_K6" = "1" ] && IMPORT_EXTRA+=("${LOADTEST_IMAGES[@]}")
[ "$WITH_WEBUI" = "1" ] && IMPORT_EXTRA+=("${WEBUI_IMAGES[@]}")
[ "$WITH_K6_OPERATOR" = "1" ] && IMPORT_EXTRA+=("${K6_OPERATOR_IMAGES[@]}")
[ "$WITH_GOVERNANCE" = "1" ] && IMPORT_EXTRA+=("${GOVERNANCE_IMAGES[@]}")
for m in "${MID_IMAGES[@]}" "${IMPORT_EXTRA[@]}" "${OBS_IMAGES[@]}"; do
  if docker image inspect "$m" >/dev/null 2>&1; then
    IMPORT_IMAGES+=("$m")
  else
    echo "  (skip import, not on host: $m)"
    missing_mid=1
  fi
done
[ "$missing_mid" = "1" ] && echo "  NOTE: some middleware images are missing locally; on an offline host those pods will stay in ContainerCreating until imported."

# Reliable fallback: docker save each image ONCE, then ctr import into EVERY node (multi-node safe,
# avoids re-saving the same large image once per node). (import_one_image_to_all / node_has_image
# 已在文件顶部“通用助手”段定义，add/remove 子命令与 [3/5] 共用。)

echo "  primary: k3d image import ${IMPORT_IMAGES[*]}"
k3d image import "${IMPORT_IMAGES[@]}" -c "$CLUSTER" 2>&1 | tail -2

# Verify EVERY imported image landed on EVERY node. With a persistent registry (--registry-create),
# `k3d image import` usually succeeds, but k3d versions have been seen to silently skip an image or
# report success while containerd never received it. So we check each IMPORT_IMAGES entry per node and
# fall back to docker save -> ctr import for ONLY the missing ones (precise, not all-or-nothing).
# This is the catch-all that keeps OBS/middleware pods from ever silently staying in ImagePullBackOff.
for node in "${ALL_NODES[@]}"; do
  for img in "${IMPORT_IMAGES[@]}"; do
    if node_has_image "$node" "$img"; then
      :
    else
      echo "  WARN: $img missing on $node after k3d import; falling back to ctr import"
      import_one_image_to_all "$img"
    fi
  done
done
# Final hard gate on the critical pause image: without it every pod is stuck in ContainerCreating
# (dead cluster DNS / sandbox), so abort loudly rather than leaving a half-broken cluster.
for node in "${ALL_NODES[@]}"; do
  node_has_image "$node" "$PAUSE_IMAGE" || { echo "  FATAL: pause image still missing on $node, aborting"; exit 1; }
done

echo "########## [4/5] Apply Kubernetes manifests (middleware first, then business + edge + observability) ##########"
kubectl apply -f "$KDIR/00-namespace.yaml"
kubectl apply -f "$KDIR/01-configmap.yaml"
kubectl apply -f "$KDIR/02-middleware.yaml"
kubectl apply -f "$KDIR/10-gateway.yaml" \
              -f "$KDIR/11-user-service.yaml" \
              -f "$KDIR/12-order-service.yaml" \
              -f "$KDIR/13-consumer-service.yaml" \
              -f "$KDIR/14-job.yaml"
# edge + observability（独立组件，apply 失败不影响业务栈）
kubectl apply -f "$KDIR/23-edge.yaml" || echo "  (edge apply failed, see above)"
kubectl apply -f "$KDIR/21-observability.yaml" || echo "  (observability apply failed, see above)"
kubectl apply -f "$KDIR/22-logging.yaml" || echo "  (logging apply failed, see above)"
kubectl apply -f "$KDIR/24-sentinel.yaml" || echo "  (sentinel apply failed, see above)"

echo "########## [5/5] Wait for readiness ##########"
kubectl -n cloud-platform rollout status deploy/cloud-gateway --timeout=180s || true
kubectl -n cloud-platform rollout status deploy/user-service --timeout=180s || true
kubectl -n cloud-platform rollout status deploy/order-service --timeout=180s || true
kubectl -n cloud-platform rollout status deploy/consumer-service --timeout=180s || true
kubectl -n cloud-platform rollout status deploy/cloud-job --timeout=180s || true

# Optional: deploy k6 load-test Job (--with-k6). Imports the k6 image (above) and applies the Job
# manifest. Staging the k6-scripts ConfigMap from test/loadtest/script is part of deploying k6;
# scenario-level control + rate-limit live in test/loadtest/k8s/start-loadtest-k8s.sh.
if [ "$WITH_K6" = "1" ]; then
  apply_k6
fi

# Optional: install k6-operator (--with-k6-operator). Vendored bundle (CRD + RBAC + controller) at
# deploy/kubernetes/31-k6-operator.yaml. Also stages the k6-scripts ConfigMap so TestRuns (and the
# Headlamp example at test/loadtest/k6-operator/testrun-example.yaml) work immediately.
if [ "$WITH_K6_OPERATOR" = "1" ]; then
  apply_k6_operator
fi

# Optional: deploy Headlamp Web UI (--with-webui). Staging + SA/metrics handled by start-webui.sh.
if [ "$WITH_WEBUI" = "1" ]; then
  apply_webui
fi

kubectl -n cloud-platform get pods

echo
echo "########## Ready ##########"
echo "Gateway entry (NodePort): http://localhost:30080"
echo "  Create order: curl -X POST http://localhost:30080/api/order -H 'Content-Type: application/json' -d '{\"userId\":1,\"amount\":99.99}'"
echo "  Query user:   curl http://localhost:30080/api/user/1"
echo "Edge (Nginx 80->gateway, 健康检查): kubectl -n cloud-platform port-forward svc/edge 8080:80  -> http://localhost:8080/"
echo "Observability: prometheus 9090 / grafana 3000(admin/admin) / loki 3100 / sentinel 8858  (均用 port-forward svc/<name> 访问)"
echo "Web UI (Headlamp, 管理集群): bash deploy/kubernetes/start-webui.sh  -> kubectl -n headlamp port-forward svc/headlamp 8080:80 -> http://localhost:8080"
echo "压测: 部署时加 --with-k6 即部署 k6 Job；或直接跑场景: bash test/loadtest/k8s/start-loadtest-k8s.sh mixed"
echo "      自托管 UI 触发(推荐): 部署时加 --with-k6-operator，随后 Headlamp UI(Custom Resources->TestRun->Create) 点触发；脚本入口: bash test/loadtest/k8s/start-loadtest-operator.sh mixed"

# Optional: install resilience layer (--with-governance): metrics-server + HPA + PDB + ResourceQuota + LimitRange.
# Off by default: HPA自动伸缩会与“手动扩副本测量”的压测流程互相覆盖。测量前如需固定副本，
# 先 kubectl delete hpa --all -n cloud-platform；或本次部署不加 --with-governance。
if [ "$WITH_GOVERNANCE" = "1" ]; then
  apply_governance
fi
echo "Stop: bash deploy/kubernetes/stop-k3d.sh"
