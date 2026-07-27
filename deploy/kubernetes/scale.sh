#!/usr/bin/env bash
# scale.sh <deployment> <replicas> [--ns <namespace>]
#
# 手动扩/缩 Deployment 副本数。web-console “状态”页的「手动改副本数」调用本脚本。
#
# 设计取舍：默认【保留 HPA 自主】——不删除同名 HPA，也不强改它的边界。
# 手动 scale 照常执行（本次设置立即生效），但若服务受 HPA 管控，HPA 随后可能把
# 副本数 reconcile 回它的目标区间 [min,max]。这里只给出提示，把决定权留给用户/HPA：
#   - 想固定副本数：先删对应 HPA（kubectl -n <ns> delete hpa <deployment>-hpa）
#   - 或临时调高 HPA 的 maxReplicas 到目标值
set -euo pipefail

DEPLOY=""
REPLICAS=""
NS="cloud-platform"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --ns) NS="$2"; shift 2 ;;
    *)
      if [[ -z "$DEPLOY" ]]; then DEPLOY="$1"
      else REPLICAS="$1"; fi
      shift
      ;;
  esac
done

if [[ -z "$DEPLOY" || -z "$REPLICAS" ]]; then
  echo "usage: scale.sh <deployment> <replicas> [--ns NS]" >&2
  exit 1
fi

echo "scaling deployment/$DEPLOY -> $REPLICAS replicas (ns=$NS)"
kubectl -n "$NS" scale deployment "$DEPLOY" --replicas="$REPLICAS"

# 若存在同名 HPA，手动设置可能被其拉回区间；给出提示，交由 HPA 自主管理。
HPA="${DEPLOY}-hpa"
if kubectl -n "$NS" get hpa "$HPA" >/dev/null 2>&1; then
  MIN=$(kubectl -n "$NS" get hpa "$HPA" -o jsonpath='{.spec.minReplicas}' 2>/dev/null || echo '?')
  MAX=$(kubectl -n "$NS" get hpa "$HPA" -o jsonpath='{.spec.maxReplicas}' 2>/dev/null || echo '?')
  echo "WARN: HPA $HPA exists (min=$MIN max=$MAX) and may reconcile replicas back into [$MIN,$MAX]."
  echo "      本次手动设置已生效，但 HPA 随后可能把它拉回区间内（交由 HPA 自主）。"
  echo "      如需固定副本数，请先删除该 HPA: kubectl -n $NS delete hpa $HPA"
fi
echo "done"
