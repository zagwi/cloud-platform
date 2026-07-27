#!/usr/bin/env bash
# loadtest-common.sh — 三种形态 (proc / docker / k8s) 压测脚本共用的部署无关逻辑。
# 由 test/loadtest/{docker,k8s,proc}/start-loadtest*.sh source（docker 用容器、k8s 用 Job、proc 用宿主 k6）。
# 仅包含与部署形态无关的部分：加压参数默认值、场景校验与脚本名映射、网关限流开关骨架、横幅打印。
# 部署相关动作（docker compose / kubectl create configmap + apply Job / 宿主 k6 run）由各脚本自行实现，
# 并通过定义 ratelimit_post(enabled) 函数注入“如何调用网关 actuator”的差异。

# ---- 加压参数默认值（BASE_URL 由调用方设定，docker/k8s 寻址不同）----
SCENARIO=${SCENARIO:-mixed}
VUS=${VUS:-100}
RATE=${RATE:-200}
MAXVUS=${MAXVUS:-1000}
DURATION=${DURATION:-120s}

# ---- 场景名 -> k6 脚本文件名（docker/k8s 共用同一映射，避免两侧不一致）----
scenario_to_script() {
  case "$1" in
    order) echo order-flow.js ;;
    user)  echo user-read.js ;;
    mixed) echo mixed.js ;;
    *) return 1 ;;
  esac
}

# ---- 校验场景合法性（不合法则报错退出）----
validate_scenario() {
  if ! scenario_to_script "$SCENARIO" >/dev/null; then
    echo "Unknown scenario: $SCENARIO (choices: order | user | mixed)" >&2
    exit 1
  fi
}

# ---- 网关限流开关 ----
# 调用方须提供 ratelimit_post(enabled) 函数（enabled: true=开启防护, false=放开）。
# 未定义该函数时 toggle_ratelimit 为 no-op，避免脚本因缺实现而中断。
toggle_ratelimit() {
  if declare -F ratelimit_post >/dev/null; then
    ratelimit_post "$1"
  fi
}
# 退出（含异常）时恢复限流，保持网关正常防护态
register_ratelimit_trap() {
  trap 'toggle_ratelimit true' EXIT
}

# ---- 统一压测横幅 ----
print_banner() {
  echo
  echo "==> Load test scenario: $SCENARIO    target RATE=${RATE}/s    preAllocVUs=$VUS    maxVUs=$MAXVUS    duration=$DURATION    target=$BASE_URL"
}
