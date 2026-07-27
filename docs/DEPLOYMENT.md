# 部署手册

本平台支持三种部署形态，统一由 `build-images.sh` 构建镜像 / 由编排脚本启动。

| 形态 | 入口 | 适用 |
|------|------|------|
| **Web 控制台** | `deploy/web-console`（浏览器可视化） | 推荐，一键启动集群 / 看状态 / 压测 / 访问 |
| Kubernetes (k3d) | `deploy/kubernetes/start-k3d.sh` | 最接近生产的编排，含 HPA / ResourceQuota / LimitRange |
| Docker Compose | `deploy/docker/`（各栈 `start-docker.sh`） | 本地轻量，中间件/业务/边缘/可观测分栈 |

## 0. 环境准备

| 工具 | 版本 | 用途 |
|------|------|------|
| JDK | 17 | 构建（toolchains 锁死，见 README §JDK 17） |
| Maven | 3.9+ | 打包 |
| Docker | 24+ | 镜像与 Compose |
| k3d | 5.x | 本地 K8s（k3d 自带 k3s，kubectl 另装） |

镜像：`docker pull` 或本地构建；离线环境需提前 `docker load`。

## 1. 推荐：Web 控制台部署

见 [WEB_CONSOLE.md](WEB_CONSOLE.md)。流程：起控制台 → 集群页【启动集群】→ 状态页看就绪 → 访问页一键转发。

## 2. Kubernetes (k3d) 部署

清单编号规则（`deploy/kubernetes/`）：

- `00-namespace.yaml` → `10-*`(中间件) → `20-*`(业务) → `30-*`(边缘/网关) → `40-*`(治理/可观测) → `50-*`(k6 Job)
- 每个 Deployment 含 `resources.requests/limits` + `readinessProbe`；关键服务挂 `PersistentVolumeClaim`（MySQL/Nacos/Zipkin）。
- 命名空间 `cloud-platform`，默认 context `k3d-cloud-platform`。

启动：

```bash
# 构建并导入镜像 + 起 k3d（buildMode=image），按需加组件
bash deploy/kubernetes/start-k3d.sh --with-k6 --with-webui --with-governance
# 仅启动集群（process 形态，用宿主进程模式，不构建镜像）
bash deploy/kubernetes/start-k3d.sh --with-governance --build-mode process

# 停集群
bash deploy/kubernetes/stop-k3d.sh

# 访问入口（等价控制台「访问」页）
bash deploy/kubernetes/port-forward.sh cloud-platform <svc> <lport> <rport>
```

说明：

- `start-k3d.sh` 通过 `ensure_images()` 决定构建策略（`BUILD_MODE=rebuild|skip|incremental`，默认增量）。
- 离线环境：脚本会自动把本地业务镜像 `k3d image import` 进节点；若镜像缺失会失败，需先 `build-images.sh` 或 `docker load`。

## 3. Docker Compose 部署

各栈入口（`deploy/docker/`）：

| 栈 | 脚本 | 内容 |
|----|------|------|
| 中间件 | `middleware/start-middleware.sh` | mysql / kafka / redis / nacos / zipkin |
| 业务 | `services/start-services.sh` | gateway / user / order / consumer / job |
| 边缘 | `edge/start-edge.sh` | headlamp |
| 可观测 | `observability/start-observability.sh` | prometheus / grafana / loki / promtail |

启动（顺序：中间件 → 业务 → 边缘 → 可观测）：

```bash
cd deploy/docker
bash middleware/start-middleware.sh
bash services/start-services.sh            # 默认 MODE=image
bash edge/start-edge.sh
bash observability/start-observability.sh
```

双运行形态（`MODE`，定义在 `build-images.sh` 顶部，**文件变量非 env**）：

- `MODE=process`：宿主 `java -jar` 启动，日志落 `/tmp/<name>.log`
- `MODE=image`（默认）：先构建镜像，再用 `docker compose` 起（`--network host`，日志 `docker compose logs`）

停止：`bash <栈>/stop-docker.sh`（反向顺序）。

## 4. 构建镜像

统一构建工具 `build-images.sh`（工程根），可单独跑或被子脚本 `source` 复用：

```bash
# 直接构建（mvn clean package + docker build 5 个业务镜像）
bash build-images.sh

# 通过环境变量控制
VERSION=1.0.0 MODE=image JAVA_HOME=/usr/lib/jvm/java-17-openjdk bash build-images.sh
```

参数：

- `VERSION`：镜像 tag（默认 `1.0.0`）
- `MODE`：`process` / `image`（仅影响 start-services.sh 的启动方式）
- `JAVA_HOME`：锁 JDK 17（找不到直接失败，不静默用错版本）
- `BUILD_MODE`（被 start-k3d/start-docker 透传）：`rebuild`（全量重构建）/ `skip`（仅校验已存在镜像）/ `incremental`（默认，缺镜像或源码更新才构建）

产物：`cloud/<module>:VERSION`（cloud-gateway / user-service / order-service / consumer-service / cloud-job），统一用 `deploy/docker/Dockerfile`。

## 5. 访问入口

| 组件 | 地址（宿主/端口转发后） |
|------|------------------------|
| 网关 cloud-gateway | `http://localhost:8080` |
| 业务服务 | user 8081 / order 8082 / consumer 8083 |
| Nacos | `http://localhost:8848/nacos` |
| Zipkin | `http://localhost:9411` |
| Grafana | `http://localhost:3000` |
| Prometheus | `http://localhost:9090` |
| Headlamp | `http://localhost:8086`（edge 栈） |

## 6. 定制

- **namespace**：默认 `cloud-platform`，改清单与 `start-services.sh` 的 `-n` 即可。
- **副本数**：k3d 用 `kubectl scale` 或控制台「状态」页；Docker 改 Compose `replicas`。
- **多环境**：Nacos namespace（命名空间 ID）+ 分组区分；配置在 `bootstrap.yml` / Nacos 配置中心。
- **镜像仓库**：把 `cloud/<module>` 推到私有仓库，改清单/Compose 的 `image` 字段。
