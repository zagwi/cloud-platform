import { useState } from 'react'
import { ExternalLink, Link2, Loader2, Plug, Unplug } from 'lucide-react'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import { Badge } from '@/components/ui/badge'
import { api, type StatusResp } from '@/lib/api'

interface UrlItem {
  key: string
  title: string
  desc: string
  url: string
  /** 是否需要先 port-forward 才能访问（网关 NodePort 直连无需） */
  needsPf: boolean
  svc: string
  ns: string
  lport: number
  rport: number
  /** 仅当对应可选组件已部署时才可用 */
  requiresComponent?: 'webui' | 'k6Operator'
  /** 纯说明项：无 Web 地址 */
  noteOnly?: boolean
}

const URLS: UrlItem[] = [
  {
    key: 'gateway',
    title: '业务网关 cloud-gateway',
    desc: 'Spring Cloud Gateway，NodePort 已映射到宿主机，可直接访问。',
    url: 'http://localhost:30080',
    needsPf: false,
    svc: 'cloud-gateway',
    ns: 'cloud-platform',
    lport: 30080,
    rport: 30080,
  },
  {
    key: 'nacos',
    title: 'Nacos 注册/配置中心',
    desc: '服务注册与配置中心，启动集群后自动转发。',
    url: 'http://localhost:8848/nacos',
    needsPf: true,
    svc: 'nacos',
    ns: 'cloud-platform',
    lport: 8848,
    rport: 8848,
  },
  {
    key: 'zipkin',
    title: 'Zipkin 链路追踪',
    desc: '调用链追踪，启动集群后自动转发。',
    url: 'http://localhost:9411',
    needsPf: true,
    svc: 'zipkin',
    ns: 'cloud-platform',
    lport: 9411,
    rport: 9411,
  },
  {
    key: 'webui',
    title: 'Headlamp Web 控制台',
    desc: 'Kubernetes 可视化面板（with-webui）。',
    url: 'http://localhost:8080',
    needsPf: true,
    svc: 'headlamp',
    ns: 'headlamp',
    lport: 8080,
    rport: 80,
    requiresComponent: 'webui',
  },
  {
    key: 'edge',
    title: 'Edge（Nginx 网关面板）',
    desc: 'Nginx Ingress 对外入口面板。',
    url: 'http://localhost:8080',
    needsPf: true,
    svc: 'edge',
    ns: 'cloud-platform',
    lport: 8080,
    rport: 80,
  },
  {
    key: 'grafana',
    title: 'Grafana',
    desc: '指标可视化（with-governance，依赖 metrics-server）。',
    url: 'http://localhost:3000',
    needsPf: true,
    svc: 'grafana',
    ns: 'cloud-platform',
    lport: 3000,
    rport: 3000,
  },
  {
    key: 'prometheus',
    title: 'Prometheus',
    desc: '指标采集（with-governance）。',
    url: 'http://localhost:9090',
    needsPf: true,
    svc: 'prometheus',
    ns: 'cloud-platform',
    lport: 9090,
    rport: 9090,
  },
  {
    key: 'loki',
    title: 'Loki',
    desc: '日志聚合查询（with-logging）。',
    url: 'http://localhost:3100',
    needsPf: true,
    svc: 'loki',
    ns: 'cloud-platform',
    lport: 3100,
    rport: 3100,
  },
  {
    key: 'sentinel',
    title: 'Sentinel 控制台',
    desc: '熔断限流控制台（sentinel/sentinel）。',
    url: 'http://localhost:8858',
    needsPf: true,
    svc: 'sentinel',
    ns: 'cloud-platform',
    lport: 8858,
    rport: 8858,
  },
  {
    key: 'k6operator',
    title: 'k6-operator 控制器',
    desc: '仅运行 TestRun CRD 控制器，无 Web 界面；压测通过「压力测试」页签触发（with-k6-operator）。',
    url: '',
    needsPf: false,
    svc: '',
    ns: 'k6-operator-system',
    lport: 0,
    rport: 0,
    requiresComponent: 'k6Operator',
    noteOnly: true,
  },
]

export function AccessUrlsPanel({ info }: { info: StatusResp | null }) {
  const [pf, setPf] = useState<Record<string, 'starting' | 'running'>>({})
  const reachable = info?.clusterReachable ?? false
  const components = info?.components

  const deployed = (it: UrlItem) =>
    !it.requiresComponent || (components?.[it.requiresComponent] ?? false)
  const enabled = (it: UrlItem) => reachable && deployed(it)

  // 启动集群后后端会自动建立 port-forward；用其运行状态覆盖手动 pf 状态，
  // 让自动转发的项直接显示「打开 / 停止转发」，无需手动点击。
  const autoPfByLport = new Set(
    (info?.portForwards || []).filter((p) => p.running).map((p) => p.lport),
  )
  const effectiveState = (it: UrlItem): 'starting' | 'running' | undefined =>
    pf[it.key] ?? (it.needsPf && autoPfByLport.has(it.lport) ? 'running' : undefined)

  const startPf = (it: UrlItem) => {
    if (it.noteOnly || !it.svc) return
    setPf((s) => ({ ...s, [it.key]: 'starting' }))
    api.portForward(
      { ns: it.ns, svc: it.svc, lport: it.lport, rport: it.rport },
      {
        onLog: () => {
          // 出现 Forwarding 即代表端口已就绪
          setPf((s) => ({ ...s, [it.key]: 'running' }))
        },
        onDone: () => {},
        onError: () => setPf((s) => ({ ...s, [it.key]: 'starting' === s[it.key] ? 'starting' : s[it.key] })),
      },
    )
  }

  const open = (it: UrlItem) => {
    if (it.noteOnly || !it.url) return
    if (it.needsPf && effectiveState(it) !== 'running') {
      startPf(it)
      // 给端口转发一点时间，然后尝试打开
      setTimeout(() => window.open(it.url, '_blank'), 1500)
      return
    }
    window.open(it.url, '_blank')
  }

  const stopPf = async (it: UrlItem) => {
    if (!it.lport) return
    setPf((s) => ({ ...s, [it.key]: 'starting' }))
    try {
      await api.portForwardStop(it.lport)
    } finally {
      setPf((s) => {
        const n = { ...s }
        delete n[it.key]
        return n
      })
    }
  }

  return (
    <div className="grid gap-4 lg:grid-cols-2">
      {URLS.map((it) => {
        const isDeployed = deployed(it)
        const isEnabled = enabled(it)
        const state = effectiveState(it)
        return (
          <Card key={it.key}>
            <CardHeader>
              <div className="flex items-center justify-between gap-2">
                <CardTitle className="text-base">{it.title}</CardTitle>
                {it.noteOnly ? (
                  <Badge variant="secondary">说明</Badge>
                ) : isDeployed ? (
                  <Badge variant="success">已部署</Badge>
                ) : (
                  <Badge variant="secondary">未部署</Badge>
                )}
              </div>
              <CardDescription>{it.desc}</CardDescription>
            </CardHeader>
            <CardContent className="space-y-2">
              {!it.noteOnly && (
                <div className="rounded-md bg-muted px-3 py-2 font-mono text-xs break-all">
                  {it.url || `${it.svc} (${it.ns})`}
                </div>
              )}
              {it.noteOnly ? (
                <div className="text-xs text-muted-foreground">
                  命令：<code className="text-xs">kubectl -n {it.ns} get pods</code>
                </div>
              ) : (
                <div className="flex items-center gap-2">
                  <Button
                    variant="secondary"
                    size="sm"
                    disabled={!isEnabled || state === 'starting'}
                    onClick={() => open(it)}
                  >
                    <ExternalLink className="mr-1 h-4 w-4" />
                    打开
                  </Button>
                  {it.needsPf && (
                    state === 'running' ? (
                      <Button variant="outline" size="sm" onClick={() => stopPf(it)}>
                        <Unplug className="mr-1 h-4 w-4" />
                        停止转发
                      </Button>
                    ) : (
                      <Button
                        variant="default"
                        size="sm"
                        disabled={!isEnabled || state === 'starting'}
                        onClick={() => startPf(it)}
                      >
                        {state === 'starting' ? (
                          <Loader2 className="mr-1 h-4 w-4 animate-spin" />
                        ) : (
                          <Plug className="mr-1 h-4 w-4" />
                        )}
                        {state === 'starting' ? '转发中' : '转发端口'}
                      </Button>
                    )
                  )}
                </div>
              )}
              {!isEnabled && !it.noteOnly && (
                <p className="text-xs text-muted-foreground">
                  {!reachable ? '集群不可达，请先启动集群。' : '该组件未部署，请在「集群」页签部署。'}
                </p>
              )}
            </CardContent>
          </Card>
        )
      })}
    </div>
  )
}
