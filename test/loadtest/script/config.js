// k6 压测共享配置：加压参数通过环境变量覆盖（start-loadtest*.sh 透传）
// 执行器改为 constant-arrival-rate：直接指定目标吞吐 RATE(req/s)，不再受 VUS/sleep 限制。
//   RATE     目标吞吐（请求/秒），默认 200
//   VUS      VU 预分配数（preAllocatedVUs），默认 100
//   MAXVUS   VU 上限（maxVUs，k6 按需扩容到该值以满足 RATE），默认 1000
//   DURATION 持续时间，默认 120s
//   BASE_URL 目标网关。注意：此 fallback 仅用于"直接 k6 run 不带 -e"的本地 proc 调试（同机 loopback）。
//   三种形态的真实地址由 start-loadtest-{proc,docker,k8s}.sh 通过 -e BASE_URL 强制覆盖：
//     proc  -> http://localhost:8080            (宿主 k6 打同机网关；dev/demo 形态)
//     docker-> http://host.docker.internal:8080 (k6 容器 bridge+extra_hosts 以宿主地址打网关，非容器 loopback)
//     k8s   -> http://cloud-gateway:8080        (Job 内集群 Service DNS，生产参考姿态)
export const BASE_URL = __ENV.BASE_URL || 'http://localhost:8080';
export const RATE = parseInt(__ENV.RATE || '200');
export const VUS = parseInt(__ENV.VUS || '100');
export const MAXVUS = parseInt(__ENV.MAXVUS || '1000');
export const DURATION = __ENV.DURATION || '120s';
