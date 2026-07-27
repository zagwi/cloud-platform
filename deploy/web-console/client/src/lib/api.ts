// 前端 API 封装：REST 调用 + SSE（用 fetch + ReadableStream 手动解析，支持 POST 流式）。

export interface ClusterInfo {
  currentContext: string
  k3dList: string
  cluster: string
  clusterExists: boolean
  running: boolean
  nsExists: boolean
}

export interface SSEHandlers {
  onLog?: (line: string, stream: 'stdout' | 'stderr') => void
  onDone?: (exitCode: number | null) => void
  onMeta?: (id: string) => void
  onError?: (message: string) => void
}

// 手动解析 SSE 流，按 "\n\n" 切分 event/data，回调 handlers
async function consumeSSE(resp: Response, handlers: SSEHandlers): Promise<void> {
  if (!resp.body) {
    handlers.onDone?.(null)
    return
  }
  const reader = resp.body.getReader()
  const dec = new TextDecoder()
  let buf = ''
  // 是否已收到服务端明确的 done 事件；避免流关闭后再补一次 onDone(null) 把真实退出码覆盖掉
  let doneFired = false
  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    buf += dec.decode(value, { stream: true })
    let idx: number
    while ((idx = buf.indexOf('\n\n')) >= 0) {
      const chunk = buf.slice(0, idx)
      buf = buf.slice(idx + 2)
      let ev = 'message'
      const dataLines: string[] = []
      for (const l of chunk.split('\n')) {
        if (l.startsWith('event:')) ev = l.slice(6).trim()
        else if (l.startsWith('data:')) dataLines.push(l.slice(5).trim())
      }
      if (!dataLines.length) continue
      try {
        const data = JSON.parse(dataLines.join('\n'))
        if (ev === 'log') handlers.onLog?.(data.line, data.stream)
        else if (ev === 'done') {
          doneFired = true
          handlers.onDone?.(data.exitCode)
        } else if (ev === 'meta') handlers.onMeta?.(data.id)
        else if (ev === 'error') handlers.onError?.(data.message)
      } catch {
        /* ignore malformed */
      }
    }
  }
  if (!doneFired) handlers.onDone?.(null)
}

// POST 流式（启动集群/停集群/跑压测）
export function streamPost(url: string, body: unknown, handlers: SSEHandlers): Promise<void> {
  return fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  }).then((resp) => consumeSSE(resp, handlers))
}

// GET 流式（重连已有任务，回放历史日志 + 续接实时）
export function streamGet(url: string, handlers: SSEHandlers): Promise<void> {
  return fetch(url).then((resp) => consumeSSE(resp, handlers))
}

async function getJson<T>(url: string): Promise<T> {
  const r = await fetch(url)
  if (!r.ok) throw new Error(`HTTP ${r.status}`)
  return (await r.json()) as T
}

async function postJson<T>(url: string, body: unknown): Promise<T> {
  const r = await fetch(url, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
  })
  if (!r.ok) throw new Error(`HTTP ${r.status}`)
  return (await r.json()) as T
}

export const api = {
  health: () => getJson<{ ok: boolean; root: string; ns: string }>('/api/health'),
  clusterInfo: (cluster = 'cloud-platform') =>
    getJson<ClusterInfo>(`/api/cluster/info?cluster=${encodeURIComponent(cluster)}`),
  startCluster: (
    opts: {
      flags: string[]
      agents: number
      buildMode: 'incremental' | 'rebuild' | 'skip'
      cluster: string
    },
    handlers: SSEHandlers,
  ) => streamPost('/api/cluster/start', opts, handlers),
  // 构建业务镜像（委托 build-images.sh）
  build: (
    opts: { buildMode?: 'incremental' | 'rebuild' | 'skip'; version?: string },
    handlers: SSEHandlers,
  ) => streamPost('/api/build', opts, handlers),
  stopCluster: (cluster: string, handlers: SSEHandlers) =>
    streamPost('/api/cluster/stop', { cluster }, handlers),
  // 运行中集群单独增删可选组件（add/remove + with-<component>）
  manageComponent: (
    opts: { action: 'add' | 'remove'; component: string; cluster: string },
    handlers: SSEHandlers,
  ) => streamPost('/api/cluster/component', opts, handlers),
  // 重连已有后台任务：回放历史日志 + 续接实时输出（刷新/切页后恢复进度）
  attachRun: (id: string, handlers: SSEHandlers) =>
    streamGet(`/api/run/${encodeURIComponent(id)}/stream`, handlers),
  abortRun: (id: string) => postJson<{ ok: boolean }>('/api/abort', { id }),
  runStatus: (id: string) => getJson<RunStatus>(`/api/run/${encodeURIComponent(id)}`),
  runExists: (id: string) =>
    fetch(`/api/run/${encodeURIComponent(id)}`).then((r) => r.ok).catch(() => false),
  status: (cluster = 'cloud-platform') =>
    getJson<StatusResp>(`/api/status?cluster=${encodeURIComponent(cluster)}`),
  scale: (deployment: string, replicas: number) =>
    postJson<{ ok: boolean; error?: string; output?: string }>('/api/scale', { deployment, replicas }),
  runLoadTest: (
    opts: {
      services: string[]
      replicas: number[]
      scenario?: string
      rates?: number[]
      vus?: string
      maxvus?: string
      duration?: string
    },
    handlers: SSEHandlers,
  ) => streamPost('/api/loadtest/run', opts, handlers),
  results: () => getJson<{ indexMd: string; files: string[] }>('/api/results'),
  resultFile: async (file: string) => (await fetch(`/api/results/${encodeURIComponent(file)}`)).text(),
  portForward: (
    opts: { ns?: string; svc: string; lport: number | string; rport?: number | string },
    handlers: SSEHandlers,
  ) => streamPost('/api/portforward', opts, handlers),
  portForwardStop: async (lport: number | string) =>
    (await fetch('/api/portforward/stop', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ lport }),
    })).json() as Promise<{ ok: boolean; killed?: boolean }>,
}

export interface StatusResp {
  clusterReachable: boolean
  currentContext: string
  k3dExists: boolean
  nsExists: boolean
  pods: K8sItem[]
  deployments: K8sItem[]
  hpa: K8sItem[]
  resourcequota: K8sItem[]
  limitrange: K8sItem[]
  // 各可选组件（with-xxx）的实际部署状态，供前端动态增删
  components: ClusterComponents
  // 启动集群后自动建立的 port-forward（running 表示后台转发仍在运行）
  portForwards?: PortForwardInfo[]
}

export interface PortForwardInfo {
  svc: string
  ns: string
  lport: number
  rport: number
  running: boolean
}

export interface ClusterComponents {
  k6: boolean
  k6Operator: boolean
  webui: boolean
  governance: boolean
}

export interface RunStatus {
  ok: boolean
  id?: string
  label?: string
  done?: boolean
  exitCode?: number | null
  logLines?: number
}

export interface K8sItem {
  metadata: { name: string; namespace?: string }
  status?: any
  spec?: any
  [k: string]: any
}
