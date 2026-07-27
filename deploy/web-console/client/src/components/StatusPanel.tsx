import { useCallback, useEffect, useState } from 'react'
import { RefreshCw } from 'lucide-react'
import { api, type StatusResp, type K8sItem } from '@/lib/api'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardHeader, CardTitle, CardDescription } from '@/components/ui/card'
import { Badge } from '@/components/ui/badge'
import { Input } from '@/components/ui/input'
import { Switch } from '@/components/ui/switch'
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from '@/components/ui/table'
import { ScrollArea } from '@/components/ui/scroll-area'

function podStatus(pod: K8sItem): { text: string; variant: 'success' | 'warning' | 'destructive' | 'secondary' } {
  const cs = pod.status?.containerStatuses || []
  const ready = cs.filter((c: any) => c.ready).length
  const total = cs.length
  const phase = pod.status?.phase
  if (phase === 'Running' && ready === total) return { text: 'Running', variant: 'success' }
  if (phase === 'Succeeded') return { text: 'Succeeded', variant: 'secondary' }
  if (phase === 'Failed') return { text: 'Failed', variant: 'destructive' }
  const reason: string =
    cs[0]?.state?.waiting?.reason || pod.status?.reason || phase || 'Pending'
  if (['CrashLoopBackOff', 'ImagePullBackOff', 'ErrImagePull', 'CreateContainerConfigError'].includes(reason))
    return { text: reason, variant: 'destructive' }
  return { text: reason || 'Pending', variant: 'warning' }
}

// 解析 Pod 所属的工作负载类型与名称（用于展示）。
// ReplicaSet 一般由 Deployment 托管，去掉末尾 pod-template-hash 还原 Deployment 名。
function podGroup(pod: K8sItem): { kind: string; name: string } {
  const owner = (pod.metadata as any)?.ownerReferences?.[0]
  if (!owner) return { kind: 'Pod', name: pod.metadata.name }
  if (owner.kind === 'ReplicaSet') {
    const name = owner.name.replace(/-[a-z0-9]{8,10}$/, '') || owner.name
    return { kind: 'Deployment', name }
  }
  if (owner.kind === 'Job') return { kind: 'Job', name: owner.name }
  return { kind: owner.kind, name: owner.name }
}

// 按粗粒度类别聚合：业务服务 / 中间件 / 平台组件。依据 workload 名分类（manifest 中 app 标签）。
const BUSINESS = new Set(['cloud-gateway', 'user-service', 'order-service', 'consumer-service', 'cloud-job'])
const MIDDLEWARE = new Set(['nacos', 'kafka', 'redis', 'zipkin', 'mysql', 'sentinel'])
function podCategory(name: string): string {
  if (BUSINESS.has(name)) return '业务服务'
  if (MIDDLEWARE.has(name)) return '中间件'
  return '平台组件'
}
const CATEGORY_ORDER = ['业务服务', '中间件', '平台组件']

export function StatusPanel({ info, onRefresh }: { info: StatusResp | null; onRefresh: () => void }) {
  const [loading, setLoading] = useState(false)
  const [auto, setAuto] = useState(false)
  const [scaleMap, setScaleMap] = useState<Record<string, number>>({})
  const [msg, setMsg] = useState('')
  const status = info

  const refresh = useCallback(() => {
    setLoading(true)
    try {
      onRefresh()
    } finally {
      setLoading(false)
    }
  }, [onRefresh])

  useEffect(() => {
    if (!auto) return
    const t = setInterval(onRefresh, 5000)
    return () => clearInterval(t)
  }, [auto, onRefresh])

  const doScale = async (name: string) => {
    const r = await api.scale(name, scaleMap[name])
    if (r?.output) setMsg(r.output)
    setTimeout(refresh, 800)
  }

  if (!status) {
    return (
      <Card>
        <CardHeader>
          <CardTitle>集群状态</CardTitle>
        </CardHeader>
        <CardContent className="text-sm text-muted-foreground">
          {loading ? '加载中…' : '无法连接集群（namespace 未就绪？先到“启动集群”拉起）。'}
          <div className="mt-3">
            <Button onClick={refresh} disabled={loading}>
              <RefreshCw className="mr-2 h-4 w-4" /> 重试
            </Button>
          </div>
        </CardContent>
      </Card>
    )
  }

  if (!status.nsExists) {
    const tip = !status.clusterReachable
      ? `集群不可达：kubectl 连不上 apiserver（current-context=${status.currentContext || '无'}）。请检查 k3d/kubelet 是否在运行。`
      : !status.k3dExists
          ? `尚未创建 k3d 集群。请到“启动集群”执行 start-k3d.sh。`
          : `集群在运行（current-context=${status.currentContext}）但命名空间 cloud-platform 未创建。多半是 start-k3d.sh 被中途中断——切页/刷新会断开 SSE，旧后端会直接 SIGTERM 杀掉脚本，导致集群建好但 apply 命名空间那步没跑。请去“启动集群”重新执行，并耐心等它完整跑完（含 apply 命名空间 + 5×rollout 等待）。`
    return (
      <Card>
        <CardHeader>
          <CardTitle>集群状态</CardTitle>
        </CardHeader>
        <CardContent className="space-y-2 text-sm text-muted-foreground">
          <div>
            命名空间 <code>cloud-platform</code> 不存在。
          </div>
          <div className="rounded-md border border-dashed p-3">{tip}</div>
          <div>
            <Button onClick={refresh} disabled={loading}>
              <RefreshCw className="mr-2 h-4 w-4" /> 重试
            </Button>
          </div>
        </CardContent>
      </Card>
    )
  }

  const readyPods = status.pods.filter((p) => podStatus(p).variant === 'success').length

  // Pods 类型筛选：chips 切换（全部 / 业务服务 / 中间件 / 平台组件）
  const [catFilter, setCatFilter] = useState<string>('全部')
  const catCounts: Record<string, number> = { 全部: status.pods.length }
  for (const p of status.pods) catCounts[podCategory(podGroup(p).name)] = (catCounts[podCategory(podGroup(p).name)] || 0) + 1
  const catTabs = ['全部', ...CATEGORY_ORDER]
  const visiblePods = catFilter === '全部' ? status.pods : status.pods.filter((p) => podCategory(podGroup(p).name) === catFilter)

  return (
    <div className="space-y-4">
      <div className="flex items-center justify-between">
        <div className="flex items-center gap-3">
          <Badge variant="outline">Pods {readyPods}/{status.pods.length} Ready</Badge>
          <Badge variant="outline">Deployments {status.deployments.length}</Badge>
          <Badge variant="outline">HPA {status.hpa.length}</Badge>
          <Badge variant={status.clusterReachable ? 'success' : 'destructive'}>
            {status.clusterReachable ? 'apiserver 可达' : 'apiserver 不可达'}
          </Badge>
          <Badge variant={status.k3dExists ? 'success' : 'warning'}>
            {status.k3dExists ? 'k3d 已建' : 'k3d 未建'}
          </Badge>
          {status.currentContext && (
            <span className="text-xs text-muted-foreground">ctx: {status.currentContext}</span>
          )}
        </div>
        <div className="flex items-center gap-3">
          <label className="flex items-center gap-2 text-sm text-muted-foreground">
            <Switch checked={auto} onCheckedChange={setAuto} /> 自动刷新 5s
          </label>
          <Button variant="outline" size="sm" onClick={refresh} disabled={loading}>
            <RefreshCw className={`mr-2 h-4 w-4 ${loading ? 'animate-spin' : ''}`} /> 刷新
          </Button>
        </div>
      </div>

      {/* 部署 + 扩缩副本 */}
      <Card>
        <CardHeader>
          <CardTitle>Deployments</CardTitle>
          <CardDescription>手动改副本数（run-loadtest 仅测量不扩容；压测前先把副本扩好）。注意：若服务受 HPA 管控，手动设置的副本可能被 HPA 自动拉回其区间，交由 HPA 自主；如需固定副本，请先删除对应 HPA。</CardDescription>
        </CardHeader>
        <CardContent>
          {msg && (
            <p className="mb-3 whitespace-pre-line rounded bg-amber-50 px-3 py-2 text-xs text-amber-700 border border-amber-200">
              {msg}
            </p>
          )}
          <ScrollArea className="max-h-[320px]">
            <Table>
              <TableHeader>
                <TableRow>
                  <TableHead>名称</TableHead>
                  <TableHead>副本 (期望/就绪)</TableHead>
                  <TableHead>镜像</TableHead>
                  <TableHead>扩缩</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {status.deployments.map((d) => (
                  <TableRow key={d.metadata.name}>
                    <TableCell className="font-medium">{d.metadata.name}</TableCell>
                    <TableCell>
                      {d.spec?.replicas ?? 0} / {d.status?.readyReplicas ?? 0}
                    </TableCell>
                    <TableCell className="max-w-[260px] truncate text-xs text-muted-foreground">
                      {d.spec?.template?.spec?.containers?.[0]?.image}
                    </TableCell>
                    <TableCell>
                      <div className="flex items-center gap-2">
                        <Input
                          type="number"
                          min={0}
                          max={10}
                          className="h-8 w-16"
                          value={scaleMap[d.metadata.name] ?? d.spec?.replicas ?? 1}
                          onChange={(e) =>
                            setScaleMap((m) => ({ ...m, [d.metadata.name]: parseInt(e.target.value || '0', 10) }))
                          }
                        />
                        <Button size="sm" variant="secondary" onClick={() => doScale(d.metadata.name)}>
                          应用
                        </Button>
                      </div>
                    </TableCell>
                  </TableRow>
                ))}
              </TableBody>
            </Table>
          </ScrollArea>
        </CardContent>
      </Card>

      {/* Pods - 按粗粒度类别(业务服务/中间件/平台组件)分组；顶部 chips 切换类型 */}
      <Card>
        <CardHeader>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <CardTitle>Pods</CardTitle>
            {/* chips 切换：全部 / 业务服务 / 中间件 / 平台组件 */}
            <div className="flex flex-wrap items-center gap-2">
              {catTabs.map((cat) => {
                const active = catFilter === cat
                return (
                  <button
                    key={cat}
                    type="button"
                    onClick={() => setCatFilter(cat)}
                    className={
                      'inline-flex items-center gap-1.5 rounded-full border px-3 py-1 text-xs font-medium transition-colors ' +
                      (active
                        ? 'border-primary bg-primary text-primary-foreground'
                        : 'border-border bg-background text-muted-foreground hover:bg-accent')
                    }
                  >
                    {cat}
                    <span className={active ? 'text-primary-foreground/80' : 'text-muted-foreground/70'}>
                      {catCounts[cat] ?? 0}
                    </span>
                  </button>
                )
              })}
            </div>
          </div>
        </CardHeader>
        <CardContent>
          <ScrollArea className="h-[360px] pr-3">
            <div className="space-y-4">
              {(() => {
                // 第一层按类别聚合，第二层按工作负载聚合
                const byCat = new Map<string, Map<string, { kind: string; name: string; pods: K8sItem[] }>>()
                for (const p of visiblePods) {
                  const g = podGroup(p)
                  const cat = podCategory(g.name)
                  if (!byCat.has(cat)) byCat.set(cat, new Map())
                  const wl = byCat.get(cat)!
                  const key = `${g.kind}/${g.name}`
                  if (!wl.has(key)) wl.set(key, { kind: g.kind, name: g.name, pods: [] })
                  wl.get(key)!.pods.push(p)
                }
                const categories = Array.from(byCat.keys()).sort(
                  (a, b) => CATEGORY_ORDER.indexOf(a) - CATEGORY_ORDER.indexOf(b),
                )
                if (categories.length === 0) {
                  return <div className="py-8 text-center text-sm text-muted-foreground">该类型下无 Pod。</div>
                }
                return categories.map((cat) => {
                  const wls = Array.from(byCat.get(cat)!.values()).sort((a, b) => a.name.localeCompare(b.name))
                  const total = wls.reduce((s, w) => s + w.pods.length, 0)
                  return (
                    <div key={cat}>
                      <div className="mb-2 flex items-center gap-2">
                        <span className="text-sm font-semibold">{cat}</span>
                        <span className="text-xs text-muted-foreground">· {total} pods</span>
                      </div>
                      <Table>
                        <TableHeader>
                          <TableRow>
                            <TableHead>工作负载</TableHead>
                            <TableHead>名称</TableHead>
                            <TableHead>状态</TableHead>
                            <TableHead>重启</TableHead>
                            <TableHead>节点</TableHead>
                          </TableRow>
                        </TableHeader>
                        <TableBody>
                          {wls.flatMap((w) =>
                            w.pods.map((p) => {
                              const st = podStatus(p)
                              return (
                                <TableRow key={p.metadata.name}>
                                  <TableCell className="whitespace-nowrap">
                                    <Badge variant="outline" className="mr-1">{w.kind}</Badge>
                                    {w.name}
                                  </TableCell>
                                  <TableCell className="max-w-[200px] truncate font-medium" title={p.metadata.name}>
                                    {p.metadata.name}
                                  </TableCell>
                                  <TableCell>
                                    <Badge variant={st.variant}>{st.text}</Badge>
                                  </TableCell>
                                  <TableCell>{p.status?.containerStatuses?.[0]?.restartCount ?? 0}</TableCell>
                                  <TableCell className="max-w-[140px] truncate text-xs text-muted-foreground" title={p.spec?.nodeName}>
                                    {p.spec?.nodeName || '-'}
                                  </TableCell>
                                </TableRow>
                              )
                            }),
                          )}
                        </TableBody>
                      </Table>
                    </div>
                  )
                })
              })()}
            </div>
          </ScrollArea>
        </CardContent>
      </Card>

      <div className="grid gap-4 lg:grid-cols-2">
        {/* 资源配额 / 限制（左列） */}
        <div className="space-y-4">
          <Card>
            <CardHeader>
              <CardTitle>ResourceQuota</CardTitle>
              <CardDescription>pods / cpu / memory 使用 vs 上限。</CardDescription>
            </CardHeader>
            <CardContent>
              {status.resourcequota.length === 0 ? (
                <div className="text-sm text-muted-foreground">未部署（需 --with-governance）。</div>
              ) : (
                status.resourcequota.map((q) => (
                  <div key={q.metadata.name} className="mb-3">
                    <div className="mb-1 text-xs font-medium text-muted-foreground">{q.metadata.name}</div>
                    <Table>
                      <TableHeader>
                        <TableRow>
                          <TableHead>资源</TableHead>
                          <TableHead>Used</TableHead>
                          <TableHead>Hard</TableHead>
                        </TableRow>
                      </TableHeader>
                      <TableBody>
                        {Object.keys(q.status?.hard || {}).map((k) => (
                          <TableRow key={k}>
                            <TableCell>{k}</TableCell>
                            <TableCell>{q.status?.used?.[k] ?? '-'}</TableCell>
                            <TableCell>{q.status?.hard?.[k] ?? '-'}</TableCell>
                          </TableRow>
                        ))}
                      </TableBody>
                    </Table>
                  </div>
                ))
              )}
            </CardContent>
          </Card>

          <Card>
            <CardHeader>
              <CardTitle>LimitRange</CardTitle>
              <CardDescription>未声明 requests/limits 的临时 Pod 自动兜底。</CardDescription>
            </CardHeader>
            <CardContent>
              {status.limitrange.length === 0 ? (
                <div className="text-sm text-muted-foreground">未部署。</div>
              ) : (
                <div className="space-y-2">
                  {status.limitrange.map((lr) => (
                    <div key={lr.metadata.name} className="rounded-md border p-2 text-xs">
                      <div className="mb-1 font-medium">{lr.metadata.name}</div>
                      {(lr.spec?.limits || []).map((l: any, i: number) => (
                        <div key={i} className="text-muted-foreground">
                          {l.type}: default(cpu={l.default?.cpu ?? '-'}, mem={l.default?.memory ?? '-'})
                        </div>
                      ))}
                    </div>
                  ))}
                </div>
              )}
            </CardContent>
          </Card>
        </div>

        {/* HPA（右列） */}
        <div className="space-y-4">
          {status.hpa.length > 0 && (
            <Card>
              <CardHeader>
                <CardTitle>HPA</CardTitle>
              </CardHeader>
              <CardContent>
                <Table>
                  <TableHeader>
                    <TableRow>
                      <TableHead>名称</TableHead>
                      <TableHead>目标</TableHead>
                      <TableHead>最小/最大</TableHead>
                      <TableHead>副本</TableHead>
                    </TableRow>
                  </TableHeader>
                  <TableBody>
                    {status.hpa.map((h) => (
                      <TableRow key={h.metadata.name}>
                        <TableCell className="font-medium">{h.metadata.name}</TableCell>
                        <TableCell>{h.spec?.metrics?.[0]?.resource?.target?.averageUtilization ?? '-'}%</TableCell>
                        <TableCell>
                          {h.spec?.minReplicas ?? '-'} / {h.spec?.maxReplicas ?? '-'}
                        </TableCell>
                        <TableCell>{h.status?.currentReplicas ?? '-'}</TableCell>
                      </TableRow>
                    ))}
                  </TableBody>
                </Table>
              </CardContent>
            </Card>
          )}
        </div>
      </div>
    </div>
  )
}
