// Web 控制台后端：exec k3d/kubectl/k6 脚本，SSE 流式回传输出，并聚合集群状态、读取压测结果。
// 设计定位：本地 dev 工具（非生产暴露）；运行者需有 kubectl/k3d/docker 权限。
//
// 关键设计：脚本进程与 SSE 连接解耦。进程作为“后台任务(runner)”常驻运行，输出缓冲到内存并广播给
// 所有已连接的 SSE 客户端；浏览器断开(切页/刷新/网络抖动)只移除该客户端，绝不杀进程。只有显式
// POST /api/abort 才终止。这样启动集群(好几分钟)中途断开也不会留下“集群在、命名空间没建”的半残状态。
import express from 'express'
import cors from 'cors'
import { spawn, execFile } from 'child_process'
import { promisify } from 'util'
import path from 'path'
import fs from 'fs'
import { fileURLToPath } from 'url'

const __dirname = path.dirname(fileURLToPath(import.meta.url))
const ROOT = process.env.CLOUD_PLATFORM_ROOT || '/home/zw/projects/java/cloud-platform'
const PORT = parseInt(process.env.CONSOLE_PORT || '8787', 10)
const NS = 'cloud-platform'

const execFileP = promisify(execFile)
const KDIR = path.join(ROOT, 'deploy', 'kubernetes')
const TDIR = path.join(ROOT, 'test', 'loadtest')
const RESULTS_DIR = path.join(TDIR, 'results')

const app = express()
app.use(cors())
app.use(express.json())

// ---- kubectl 助手：成功返回解析后的 JSON，失败返回 null（不抛错，便于“集群未起”时优雅降级） ----
// context: 锁定要操作的 kubeconfig context（默认用当前 context）。状态探测必须锁定 k3d 集群的
//   context（k3d-<cluster>），否则一旦当前 context 不是本集群就会误报“未创建/不可达”。
async function kubectl(args, { json = true, context } = {}) {
  try {
    const a = [...(context ? ['--context', context] : []), ...args]
    if (json) a.push('-o', 'json')
    const { stdout } = await execFileP('kubectl', a, { cwd: ROOT, env: process.env, maxBuffer: 64 * 1024 * 1024 })
    return json ? JSON.parse(stdout) : stdout
  } catch {
    return null
  }
}

// 仅判断资源是否存在（返回布尔，用于探测可选组件是否已部署）
async function kubectlExists(args, context) {
  try {
    const a = [...(context ? ['--context', context] : []), ...args]
    await execFileP('kubectl', a, { cwd: ROOT, env: process.env })
    return true
  } catch {
    return false
  }
}

// 可达性探测：开机/刚创建后 apiserver 可能尚未就绪，做几次重试避免瞬时误报“不可达”。
async function kubectlReachable(args, context, attempts = 4, delayMs = 1500) {
  for (let i = 0; i < attempts; i++) {
    const r = await kubectl(args, { context })
    if (r) return r
    if (i < attempts - 1) await new Promise((r) => setTimeout(r, delayMs))
  }
  return null
}

// 精确判断 k3d 集群是否存在（与 start-k3d.sh 中的 `k3d cluster list | awk 'NR>1{print $1}' | grep -qx "$CLUSTER"` 一致），
// 避免 k3dList.includes(NAME) 的子串误判（如 cloud-platform-2 也会命中 cloud-platform）。
function k3dClusterExists(k3dList, cluster) {
  return k3dList
    .split('\n')
    .slice(1)
    .some((l) => l.trim().split(/\s+/)[0] === cluster)
}

// ---------------- 后台任务(runner)模型 ----------------
// id -> { id, label, child, log:[{stream,line}], clients:Set<res>, done, exitCode, startedAt }
const runners = new Map()
let runSeq = 0

function writeSSE(res, type, data) {
  res.write(`event: ${type}\n`)
  res.write(`data: ${JSON.stringify(data)}\n\n`)
}

function sendSSE(res) {
  res.writeHead(200, {
    'Content-Type': 'text/event-stream',
    'Cache-Control': 'no-cache, no-transform',
    'Connection': 'keep-alive',
    'X-Accel-Buffering': 'no',
  })
  res.write('retry: 3000\n\n')
}

function spawnRun({ script, args, env, label, onClose }) {
  const id = `r${++runSeq}`
  const childEnv = { ...process.env, ...(env || {}) }
  // detached:true 让 bash 成为新的进程组组长，abort 时可对整个组发信号，
  // 一并终止其子孙进程(k3d/docker/mvn 等)，否则只杀 bash 会导致集群继续建起。
  const child = spawn('bash', [script, ...args], { cwd: ROOT, env: childEnv, detached: true })
  const rec = { id, label, child, log: [], clients: new Set(), done: false, exitCode: null, startedAt: Date.now() }
  runners.set(id, rec)

  const broadcast = (type, data) => {
    for (const r of rec.clients) writeSSE(r, type, data)
  }
  const pump = (stream, name) => {
    stream.on('data', (d) => {
      d.toString()
        .split('\n')
        .forEach((line) => {
          if (!line.length) return
          const e = { stream: name, line }
          rec.log.push(e)
          broadcast('log', e)
        })
    })
  }
  pump(child.stdout, 'stdout')
  pump(child.stderr, 'stderr')
  child.on('error', (e) => {
    const ev = { stream: 'stderr', line: `spawn error: ${e.message}` }
    rec.log.push(ev)
    broadcast('log', ev)
  })
  child.on('close', (code) => {
    rec.done = true
    rec.exitCode = code ?? null
    broadcast('done', { exitCode: rec.exitCode, id })
    if (onClose) onClose(code ?? null)
  })

  // 仅保留最近 20 个任务，避免内存无限增长（旧任务早已 detached）
  if (runners.size > 20) {
    for (const [k, v] of runners) {
      if (k !== id && !v.clients.size && v.done) {
        runners.delete(k)
        break
      }
    }
  }
  return rec
}

// 让一个 SSE 客户端接入已有 runner：先回放缓冲日志，再继续接收实时输出。
// 客户端断开只从 clients 移除；runner 进程继续跑（直到自身结束或显式 abort）。
function attachRun(res, id) {
  sendSSE(res)
  const rec = runners.get(id)
  if (!rec) {
    writeSSE(res, 'error', { message: 'unknown run id' })
    res.end()
    return
  }
  writeSSE(res, 'meta', { id: rec.id, label: rec.label, done: rec.done, exitCode: rec.exitCode, replay: true })
  for (const e of rec.log) writeSSE(res, 'log', e)
  if (rec.done) {
    writeSSE(res, 'done', { exitCode: rec.exitCode, id })
    res.end()
    return
  }
  rec.clients.add(res)
  // 心跳，避免代理/浏览器在长时间无输出时断开
  const hb = setInterval(() => res.write(': ping\n\n'), 15000)
  res.on('close', () => {
    clearInterval(hb)
    rec.clients.delete(res)
  })
}

function startRunRoute(req, res, { script, args, env, label, onClose }) {
  const rec = spawnRun({ script, args, env, label, onClose })
  sendSSE(res)
  writeSSE(res, 'meta', { id: rec.id, label: rec.label })
  rec.clients.add(res)
  const hb = setInterval(() => res.write(': ping\n\n'), 15000)
  res.on('close', () => {
    clearInterval(hb)
    // 注意：不 kill 子进程，让它后台跑完；仅移除本客户端。
    rec.clients.delete(res)
  })
}

// ---------------- 路由 ----------------

// 启动集群成功后自动为关键 Web 服务建立 port-forward，免去手动逐个转发。
const AUTO_PF = [
  { svc: 'nacos', ns: 'cloud-platform', lport: 8848, rport: 8848 },
  { svc: 'zipkin', ns: 'cloud-platform', lport: 9411, rport: 9411 },
  { svc: 'headlamp', ns: 'headlamp', lport: 8080, rport: 80, requiresComponent: 'webui' },
  { svc: 'grafana', ns: 'cloud-platform', lport: 3000, rport: 3000, requiresComponent: 'governance' },
  { svc: 'prometheus', ns: 'cloud-platform', lport: 9090, rport: 9090, requiresComponent: 'governance' },
]
const PF_SCRIPT = path.join(KDIR, 'port-forward.sh')

// 聚合集群状态；/api/status 与启动集群后自动转发共用同一实现，保证状态一致。
async function getStatus(cluster) {
  const ctx = 'k3d-' + cluster
  let currentContext = ''
  try {
    currentContext = (await execFileP('kubectl', ['config', 'current-context'], { cwd: ROOT, env: process.env })).stdout.trim()
  } catch { /* noop */ }

  let k3dList = ''
  try {
    k3dList = (await execFileP('k3d', ['cluster', 'list'], { cwd: ROOT, env: process.env })).stdout
  } catch { /* noop */ }
  const k3dExists = k3dClusterExists(k3dList, cluster)

  const nodes = await kubectlReachable(['get', 'nodes'], ctx)
  const clusterReachable = !!nodes

  if (!clusterReachable) {
    return {
      clusterReachable: false,
      currentContext,
      k3dExists,
      nsExists: false,
      pods: [],
      deployments: [],
      hpa: [],
      resourcequota: [],
      limitrange: [],
      components: { k6: false, k6Operator: false, webui: false, governance: false },
      portForwards: [],
    }
  }

  const [pods, deps, hpa, rq, lr, nsOK, compK6, compK6Op, compWebui] = await Promise.all([
    kubectl(['get', 'pods', '-n', NS], { context: ctx }),
    kubectl(['get', 'deployments', '-n', NS], { context: ctx }),
    kubectl(['get', 'hpa', '-n', NS], { context: ctx }),
    kubectl(['get', 'resourcequota', '-n', NS], { context: ctx }),
    kubectl(['get', 'limitrange', '-n', NS], { context: ctx }),
    kubectl(['get', 'ns', NS], { context: ctx }),
    kubectlExists(['-n', NS, 'get', 'job', 'k6-loadtest', '-o', 'name'], ctx),
    kubectlExists(['get', 'crd', 'testruns.k6.io', '-o', 'name'], ctx),
    kubectlExists(['-n', 'headlamp', 'get', 'deploy', 'headlamp', '-o', 'name'], ctx),
  ])
  const components = {
    k6: compK6,
    k6Operator: compK6Op,
    webui: compWebui,
    governance: (rq?.items?.length || 0) > 0,
  }
  // 已自动建立的 port-forward：根据后台 runner 是否仍在运行判定。
  const portForwards = AUTO_PF
    .filter((it) => !it.requiresComponent || components[it.requiresComponent])
    .map((it) => {
      const label = `pf:${it.lport}`
      const running = [...runners.values()].some((r) => r.label === label && !r.done)
      return { svc: it.svc, ns: it.ns, lport: it.lport, rport: it.rport, running }
    })
  return {
    clusterReachable: true,
    currentContext,
    k3dExists,
    nsExists: !!nsOK,
    pods: pods?.items || [],
    deployments: deps?.items || [],
    hpa: hpa?.items || [],
    resourcequota: rq?.items || [],
    limitrange: lr?.items || [],
    components,
    portForwards,
  }
}

// 启动集群成功后，按组件实际部署情况自动建立 port-forward 后台任务。
async function scheduleAutoPortForwards(cluster) {
  const s = await getStatus(cluster)
  if (!s.clusterReachable) return
  for (const it of AUTO_PF) {
    if (it.requiresComponent && !s.components[it.requiresComponent]) continue
    const label = `pf:${it.lport}`
    if ([...runners.values()].some((r) => r.label === label && !r.done)) continue
    spawnRun({
      script: PF_SCRIPT,
      args: [it.ns, it.svc, String(it.lport), String(it.rport)],
      env: { CLOUD_PLATFORM_ROOT: ROOT, CLUSTER: cluster },
      label,
    })
  }
}

app.get('/api/health', (_req, res) => res.json({ ok: true, root: ROOT, ns: NS }))

// 集群/上下文信息（供“启动集群”前预检）
app.get('/api/cluster/info', async (req, res) => {
  const cluster = String(req.query.cluster || 'cloud-platform')
  const ctx = 'k3d-' + cluster
  let currentContext = ''
  try {
    currentContext = (await execFileP('kubectl', ['config', 'current-context'], { cwd: ROOT, env: process.env })).stdout.trim()
  } catch { /* noop */ }
  let k3dList = ''
  try {
    k3dList = (await execFileP('k3d', ['cluster', 'list'], { cwd: ROOT, env: process.env })).stdout
  } catch { /* noop */ }
  const clusterExists = k3dClusterExists(k3dList, cluster)
  // 锁定 k3d context 探测 apiserver 与命名空间，并做重试，避免开机/刚启动瞬间误报。
  // 关键：apiserver 是否真能连通，才代表集群"在跑"——k3d cluster list 里存在只是"已建"，
  // 软停止或启动中的集群也会出现在列表里，不能据此判定为运行中。
  const nodes = await kubectlReachable(['get', 'nodes'], ctx)
  const running = clusterExists && !!nodes
  const nsOK = running ? await kubectlReachable(['get', 'ns', NS], ctx) : null
  res.json({
    currentContext,
    k3dList,
    cluster,
    clusterExists,
    running,
    nsExists: !!nsOK,
  })
})

// 构建业务镜像（SSE 流式；委托 build-images.sh，控制逻辑只在 sh 内）
// body: { buildMode?: 'rebuild'|'skip'|'incremental', version?: string }
app.post('/api/build', (req, res) => {
  const { buildMode = 'incremental', version } = req.body || {}
  const env = { CLOUD_PLATFORM_ROOT: ROOT, BUILD_MODE: buildMode }
  if (version) env.VERSION = String(version)
  startRunRoute(req, res, {
    script: path.join(ROOT, 'build-images.sh'),
    args: [],
    env,
    label: 'build',
  })
})

// 启动集群（SSE 流式；进程后台常驻，断开不杀）
app.post('/api/cluster/start', (req, res) => {
  const { flags = [], agents = 0, buildMode = 'incremental', cluster = 'cloud-platform' } = req.body || {}
  const env = { CLOUD_PLATFORM_ROOT: ROOT, CLUSTER: cluster, AGENTS: String(agents || 0) }
  if (buildMode === 'rebuild' || buildMode === 'skip') env.BUILD_MODE = buildMode
  startRunRoute(req, res, {
    script: path.join(KDIR, 'start-k3d.sh'),
    args: flags,
    env,
    label: 'cluster:start',
    onClose: (code) => { if (code === 0) scheduleAutoPortForwards(cluster) },
  })
})

// 停集群（SSE 流式；同样后台常驻）
app.post('/api/cluster/stop', (req, res) => {
  const { cluster = 'cloud-platform' } = req.body || {}
  startRunRoute(req, res, {
    script: path.join(KDIR, 'stop-k3d.sh'),
    args: [],
    env: { CLUSTER: cluster },
    label: 'cluster:stop',
    onClose: () => {
      // 停集群后 port-forward 失效，回收对应后台任务，释放宿主机端口
      for (const rec of runners.values()) {
        if (rec.label.startsWith('pf:') && !rec.done) killRun(rec)
      }
    },
  })
})

// 运行中集群单独增删可选组件（start-k3d.sh add/remove 子命令）：
// body: { action: 'add'|'remove', component: 'k6'|'k6-operator'|'webui'|'governance', cluster? }
app.post('/api/cluster/component', (req, res) => {
  const { action, component, cluster = 'cloud-platform' } = req.body || {}
  if (!['add', 'remove'].includes(action) || !component) {
    return res.status(400).json({ ok: false, error: 'action(add|remove) & component required' })
  }
  startRunRoute(req, res, {
    script: path.join(KDIR, 'start-k3d.sh'),
    args: [action, `--with-${component}`],
    env: { CLOUD_PLATFORM_ROOT: ROOT, CLUSTER: cluster },
    label: `cluster:${action}:${component}`,
  })
})

// 中止一个 runner：向整个进程组发 SIGTERM（detached 后 bash 即进程组组长，
// -pid 会同时命中 k3d/docker/mvn 等子孙进程），失败则退化为只杀直接子进程。
function killRun(rec) {
  const pid = rec.child.pid
  if (pid) {
    try { process.kill(-pid, 'SIGTERM'); return } catch { /* 进程组已不存在，走退化 */ }
  }
  try { rec.child.kill('SIGTERM') } catch { /* noop */ }
}

// 显式中止某后台任务（仅此路径会杀进程）
app.post('/api/abort', (req, res) => {
  const { id } = req.body || {}
  const rec = runners.get(id)
  if (!rec) return res.status(404).json({ ok: false, error: 'unknown run id' })
  killRun(rec)
  res.json({ ok: true })
})

// 停止 port-forward：按 本地端口(lport) 找到对应的 pf 任务并杀掉，回收宿主机端口。
// body: { lport: number|string }
app.post('/api/portforward/stop', (req, res) => {
  const { lport } = req.body || {}
  if (!lport) return res.status(400).json({ ok: false, error: 'lport required' })
  const target = `pf:${lport}`
  let killed = false
  for (const rec of runners.values()) {
    if (rec.label === target && !rec.done) {
      killRun(rec); killed = true
    }
  }
  res.json({ ok: true, killed })
})

// 任务元信息（前端刷新后据此判断是否还在跑、能否重连回放日志）
app.get('/api/run/:id', (req, res) => {
  const rec = runners.get(req.params.id)
  if (!rec) return res.status(404).json({ ok: false })
  res.json({ ok: true, id: rec.id, label: rec.label, done: rec.done, exitCode: rec.exitCode, logLines: rec.log.length })
})

// 重连某任务，回放历史日志 + 继续接收实时输出
app.get('/api/run/:id/stream', (req, res) => attachRun(res, req.params.id))

// 聚合状态：区分“集群不可达 / k3d 未建 / 命名空间未建”，便于前端精准提示。
// 实现见上方 getStatus()（与启动集群后自动转发共用）。
app.get('/api/status', async (req, res) => {
  const cluster = String(req.query.cluster || 'cloud-platform')
  res.json(await getStatus(cluster))
})

// 手动扩/缩副本（让“跑压测”在指定副本数下可行；run-loadtest 仅测量不扩容）
// 委托 scale.sh，控制逻辑只在 sh 内（保持 JSON 响应，前端无需改动）。
app.post('/api/scale', async (req, res) => {
  const { deployment, replicas } = req.body || {}
  if (!deployment || replicas == null) return res.status(400).json({ ok: false, error: 'deployment & replicas required' })
  try {
    const { stdout, stderr } = await execFileP(path.join(KDIR, 'scale.sh'), [deployment, String(replicas), '--ns', NS], {
      cwd: ROOT,
      env: { ...process.env, CLOUD_PLATFORM_ROOT: ROOT },
    })
    res.json({ ok: true, output: (stdout + stderr).trim() })
  } catch (e) {
    res.status(500).json({ ok: false, error: String(e.stderr || e.message) })
  }
})

// 跑压测（SSE 流式；进程后台常驻）
app.post('/api/loadtest/run', (req, res) => {
  const { services = [], replicas = [], scenario, rates = [], vus, maxvus, duration } = req.body || {}
  const args = [...services, ...replicas.map(String)]
  if (scenario) args.push('--scenario', scenario)
  if (Array.isArray(rates) && rates.length) args.push('--rates', ...rates.map(String))
  if (vus != null && vus !== '') args.push('--vus', String(vus))
  if (maxvus != null && maxvus !== '') args.push('--maxvus', String(maxvus))
  if (duration) args.push('--duration', String(duration))
  startRunRoute(req, res, {
    script: path.join(TDIR, 'run-loadtest.sh'),
    args,
    env: { CLOUD_PLATFORM_ROOT: ROOT },
    label: 'loadtest:run',
  })
})

// 一键 port-forward：把某个 Service 转发到本地端口，作为后台常驻任务运行；
// 浏览器点「打开」即跳到 http://localhost:<lport>。需要集群已可达。
// 委托 port-forward.sh（exec kubectl port-forward）；停止由 /api/portforward/stop 按 lport 杀进程。
// body: { ns?, svc, lport, rport? }
app.post('/api/portforward', (req, res) => {
  const { ns = NS, svc, lport, rport } = req.body || {}
  if (!svc || !lport) return res.status(400).json({ ok: false, error: 'svc & lport required' })
  const rp = rport || lport
  startRunRoute(req, res, {
    script: path.join(KDIR, 'port-forward.sh'),
    args: [ns, svc, String(lport), String(rp)],
    env: { CLOUD_PLATFORM_ROOT: ROOT },
    label: `pf:${lport}`,
  })
})

// 压测结果：汇总表 + 日志文件清单
app.get('/api/results', (_req, res) => {
  let indexMd = ''
  try { indexMd = fs.readFileSync(path.join(RESULTS_DIR, 'INDEX.md'), 'utf8') } catch { /* noop */ }
  let files = []
  try {
    files = fs.readdirSync(RESULTS_DIR).filter((f) => f.endsWith('.log')).sort().reverse()
  } catch { /* noop */ }
  res.json({ indexMd, files })
})

// 单个日志文件内容
app.get('/api/results/:file', (req, res) => {
  const f = req.params.file
  if (!/^[A-Za-z0-9._-]+\.log$/.test(f)) return res.status(400).end()
  const p = path.join(RESULTS_DIR, f)
  if (!fs.existsSync(p)) return res.status(404).end()
  res.type('text/plain').send(fs.readFileSync(p, 'utf8'))
})

// 生产模式：托管已构建的前端
const distDir = path.join(__dirname, '..', 'dist')
if (fs.existsSync(distDir)) {
  app.use(express.static(distDir))
  app.get('*', (_req, res) => res.sendFile(path.join(distDir, 'index.html')))
}

app.listen(PORT, () => {
  console.log(`[console] server on http://localhost:${PORT}  (CLOUD_PLATFORM_ROOT=${ROOT})`)
})
