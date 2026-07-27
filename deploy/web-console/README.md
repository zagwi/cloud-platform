# Cloud Platform Web 控制台

把 `start-k3d.sh` / `run-loadtest.sh` / `kubectl` 的部署与压测流程做成 **shadcn 风格** 的 Web 控制台：
**启动集群 / 看状态 / 跑压测（含结果） / 访问地址** 四大页签，后端 Node(Express) 真实 `exec` 脚本并 SSE 流式回传输出。

> “跑压测”与“看结果”是同一流程的上下游（跑完即看结果），故合并为一个页签：上半部分配置并运行 `run-loadtest.sh`、实时回传日志，下半部分展示 `results/INDEX.md` 汇总表与逐档日志文件，跑完自动刷新。

## 设计原则（强制）

**Web 控制台只负责“调用 sh + 最小必要的编排 + 状态展示”，所有控制逻辑下沉到 sh，sh 必须功能完备、可独立运行。**

1. **控制逻辑只在 sh**：业务判断、参数组装、组件增删、端口转发、错误处理、回退（`|| true` / `--ignore-not-found`）等一律写在 `*.sh` 里。控制台/后端不得重新实现脚本已有的决策逻辑。
2. **sh 功能自洽**：每个脚本都能脱离控制台在终端直接跑，且输入输出稳定（含 `--help`、明确的退出码、`[add|remove|full]` 等子命令）。控制台只是脚本的一个 UI 壳。
3. **后端只做薄封装**：`server/index.js` 仅 `exec` 脚本、转发参数、SSE 回传输出、聚合 `kubectl get -o json` 等只读状态——不写业务分支，不解析脚本内部语义。
4. **前端只做展示与触发**：UI 只收集参数 → 调接口 → 渲染日志/状态/徽章；不持有任何“如果…就…”的控制流（除非纯前端交互态，如展开/禁用按钮）。
5. **探测即状态，不改语义**：状态页的 `components` 等探测只读 `kubectl get` 判断资源是否存在，与 sh 的部署/移除保持命名一致（如 Job `k6-loadtest`、Deploy `headlamp`），探测项必须能被对应 sh 子命令正向/反向改变。
6. **新增能力先做 sh**：任何新功能先确保 sh 脚本在命令行可用，再暴露到控制台；不为了控制台便利性把控制流搬进 JS。

> 违反本原则的迹象：在 JS 里出现 `if (组件 == k6) ...` 一类的业务分支、对脚本输出做字符串解析以决定下一步、或脚本离开控制台就跑不通。

> 定位：本地开发工具（非生产暴露）。运行者需有 `kubectl` / `k3d` / `docker` 权限，且 `CLOUD_PLATFORM_ROOT` 指向本工程根目录。

## 目录结构

```
deploy/web-console/
├── package.json          # 前后端依赖 + dev/build/start 脚本
├── server/index.js       # Express 后端：SSE 流式 exec 脚本、聚合状态、读结果
├── vite.config.ts        # root=client，/api 代理到 8787
├── tailwind.config.js / postcss.config.js / tsconfig*.json / components.json
└── client/               # React + TS + shadcn 前端
    ├── index.html
    └── src/
        ├── App.tsx
        ├── lib/api.ts            # REST + SSE 封装
        ├── lib/utils.ts          # cn()
        ├── components/ui/*       # shadcn 组件
        └── components/           # ClusterPanel / StatusPanel / LoadTestPanel / ResultsPanel / LogView
```

## 运行

```bash
cd deploy/web-console
npm install

# 开发模式：同时起后端(8787) + 前端(5173)，前端 /api 自动代理
npm run dev
# 打开 http://localhost:5173

# 生产模式：构建前端后由后端托管
npm run build && npm start
# 打开 http://localhost:8787
```

可用环境变量：`CLOUD_PLATFORM_ROOT`（默认 `/home/zw/projects/java/cloud-platform`）、`CONSOLE_PORT`（默认 `8787`）。

## 功能对照

| 标签页 | 后端接口 | 等价命令 |
|---|---|---|
| 启动集群 | `POST /api/cluster/start` (SSE) | `bash deploy/kubernetes/start-k3d.sh [--with-governance ...]` |
| 启动集群(停) | `POST /api/cluster/stop` (SSE) | `bash deploy/kubernetes/stop-k3d.sh` |
| 看状态 | `GET /api/status` | `kubectl -n cloud-platform get pods/deployments/hpa/resourcequota/limitrange -o json` |
| 看状态(扩缩) | `POST /api/scale` | `bash deploy/kubernetes/scale.sh <x> <N> --ns cloud-platform` |
| 跑压测（含结果） | `POST /api/loadtest/run` (SSE) + `GET /api/results` / `GET /api/results/:file` | `bash test/loadtest/run-loadtest.sh <svc> <replicas...> [--scenario ...]`；结果读 `test/loadtest/results/INDEX.md` + `*.log` |
| 访问地址(转发) | `POST /api/portforward` (SSE) | `bash deploy/kubernetes/port-forward.sh <ns> <svc> <lport> <rport>` |
| 访问地址(停转发) | `POST /api/portforward/stop` | 按 `lport` 找到端口转发进程并 `kill`（回收宿主机端口） |

> 注：`run-loadtest` 仅测量不扩容，压测前请先在“看状态”页把目标 Deployment 扩到期望副本；SSE 流式输出会在前端“执行日志/压测日志”实时显示，浏览器断开时后端会终止对应脚本。
> 注：`portforward` 仅在集群可达时可用；转发是按需启停的常驻进程，用完点“停止转发”回收端口（停集群不会自动回收）。
