# Web 控制台使用手册

Web 控制台把 `start-k3d.sh` / `run-loadtest.sh` / `kubectl` 等流程做成 Web UI：**启动集群 / 看状态 / 跑压测(含结果) / 访问地址** 四大页签。后端 Node(Express) 真实 `exec` 脚本并通过 SSE 流式回传输出，所有控制逻辑都在 `*.sh` 里，控制台只是脚本的 UI 壳。

> 设计原则：控制逻辑只在 sh；sh 可脱离控制台独立运行；后端只做薄封装（exec + 转发 + 只读状态聚合）；前端只做展示与触发。详见 `deploy/web-console/README.md`。

## 启动控制台

```bash
cd deploy/web-console
npm install

# 开发模式：后端(8787) + 前端(5173)，前端 /api 自动代理
npm run dev
# 打开 http://localhost:5173

# 生产模式：构建前端后由后端托管
npm run build && npm start
# 打开 http://localhost:8787

# 容器方式（推荐，见仓库 README 快速开始）
docker compose -f deploy/web-console/docker-compose.yaml up -d
```

环境变量：

- `CLOUD_PLATFORM_ROOT`：工程根目录（默认 `/home/zw/projects/java/cloud-platform`）。**必须指向本仓库根**，否则启动集群/构建脚本找不到路径。
- `CONSOLE_PORT`：后端端口（默认 `8787`）。

## 四大面板

### 1. 集群

- **构建镜像** `POST /api/build`：等价 `bash build-images.sh`（构建 5 个业务镜像 gateway/user/order/consumer/job）。面板顶部「构建镜像」卡片，复用下方「构建策略」(`BUILD_MODE`)；构建日志实时回传，可中止。启动集群前请先确保镜像就绪。
- **启动集群** `POST /api/cluster/start`：等价 `bash deploy/kubernetes/start-k3d.sh [--with-governance --with-k6 --with-webui]`，支持选项：
  - `agents`：k3d agent 节点数
  - `buildMode`：`image`（构建并导入镜像）/ `process`（仅启动集群，用宿主进程模式）
  - 附加组件：`--with-k6`（压测 Job）/ `--with-webui`（Headlamp）/ `--with-governance`（Nacos/Sentinel 治理栈）
- **停集群** `POST /api/cluster/stop`：等价 `stop-k3d.sh`；停集群后自动回收已建立的 port-forward，释放宿主机端口。
- **启动集群成功后自动转发**：后端在 `start-k3d.sh` 退出码为 0 时，按实际部署的组件自动 `port-forward.sh` 关键 Web 服务（nacos:8848、zipkin:9411；若含 webui 再加 headlamp:8080；若含 governance 再加 grafana:3000、prometheus:9090），无需逐个手动点。「访问」页会直接渲染这些可点链接（见 §4）。
- 实时回传脚本日志，可断开重连回放（后台任务模型）。

### 2. 状态

`GET /api/status`：聚合 `kubectl -n cloud-platform get pods/deployments/hpa/resourcequota/limitrange -o json`。

- 按类型 chips 过滤（Pod / Deployment / HPA / ResourceQuota / LimitRange）。
- 组件健康灯：探测 `kubectl get` 判断资源是否存在，与 sh 的部署/移除命名一致（Job `k6-loadtest`、Deploy `headlamp` 等）。
- **扩缩**：`POST /api/scale` 等价 `scale.sh <x> <N> --ns cloud-platform`。

### 3. 压测（含结果）

`POST /api/loadtest/run`（SSE）+ `GET /api/results` / `GET /api/results/:file`。

- 勾选 service + replicas + scenario + 梯度，跑 `run-loadtest.sh <svc> <replicas...> [--scenario ...]`。
- 实时回传压测日志；跑完自动刷新 `results/INDEX.md` 汇总表与逐档 `*.log`。
- 注意：`run-loadtest` 仅测量不扩容，压测前请在「状态」页先把目标 Deployment 扩到期望副本。

### 4. 访问

`POST /api/portforward`（SSE）/ `POST /api/portforward/stop`；`GET /api/status` 的 `portForwards` 给出当前已建立的转发。

- **启动集群后自动出现**：nacos / zipkin /（含 webui）headlamp /（含 governance）grafana、prometheus 在「访问」页直接显示为可点链接（后端自动建转发，`running:true`），无需手动操作。
- **手动转发**：对任意服务点「转发端口」，等价 `port-forward.sh <ns> <svc> <lport> <rport>`（支持 gateway / Headlamp / Grafana / 等）。
- 转发是按需启停的常驻进程，用完点「停止转发」回收宿主机端口；停集群会由后端自动回收全部转发。
- 仅在集群可达时可用。

## 后台任务模型（运维须知）

- 执行类接口走 SSE，后端 `spawnRun` 维护后台任务；浏览器断开时后端会终止对应脚本。
- 可重连回放：任务进行中断开，重连后仍能回看已产出输出，不重复触发脚本。

## 排障

- **控制台连不上集群**：确认 `CLOUD_PLATFORM_ROOT` 指向正确仓库根、本机有 `kubectl`/`k3d`/`docker` 权限、`kubectl config current-context` 为 `k3d-cloud-platform`。
- **端口占用**：8787 被占用改 `CONSOLE_PORT`；转发端口被占用先在「访问」页停止转发再重开。
- **状态空白**：集群未起或 context 不对，先到「集群」页启动集群。
