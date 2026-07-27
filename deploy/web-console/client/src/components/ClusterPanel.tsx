import { useEffect, useState } from 'react'
import { api, type ClusterInfo, type ClusterComponents } from '@/lib/api'
import { usePersisted, useRunState } from '@/lib/consoleStore'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Badge } from '@/components/ui/badge'
import { Switch } from '@/components/ui/switch'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select'
import {
  Tooltip,
  TooltipContent,
  TooltipProvider,
  TooltipTrigger,
} from '@/components/ui/tooltip'
import {
  AlertDialogContent,
  AlertDialogHeader,
  AlertDialogTitle,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogCancel,
  AlertDialogAction,
} from '@/components/ui/alert-dialog'
import { LogView } from '@/components/LogView'

const FLAG_OPTIONS = [
  { key: 'with-governance', comp: 'governance' as const, label: '弹性/治理层', desc: 'metrics-server + HPA + PDB + ResourceQuota + LimitRange (40~44)' },
  { key: 'with-k6-operator', comp: 'k6Operator' as const, label: 'k6-operator', desc: 'TestRun CRD 自托管压测（Headlamp UI 可触发）' },
  { key: 'with-k6', comp: 'k6' as const, label: 'k6 Job', desc: '部署 k6 压测 Job (30-loadtest-k6.yaml)' },
  { key: 'with-webui', comp: 'webui' as const, label: 'Headlamp', desc: 'CNCF Web UI（集群管理）' },
] as const

const RUN_KEY = 'clusterRunId'

export function ClusterPanel() {
  const [info, setInfo] = useState<ClusterInfo | null>(null)
  const [flags, setFlags] = usePersisted<Record<string, boolean>>('cluster.flags', {
    'with-governance': true,
    'with-k6-operator': true,
    'with-k6': true,
    'with-webui': true,
  })
  const [agents, setAgents] = usePersisted<number>('cluster.agents', 0)
  const [buildMode, setBuildMode] = usePersisted<'incremental' | 'rebuild' | 'skip'>('cluster.buildMode', 'incremental')
  const [cluster, setCluster] = usePersisted<string>('cluster.name', 'cloud-platform')
  const [confirmStop, setConfirmStop] = useState(false)
  const [components, setComponents] = useState<ClusterComponents | null>(null)
  const run = useRunState(RUN_KEY)
  const build = useRunState('buildRunId')

  // 拉取各可选组件实际部署状态（供“可选组件”区显示开关）
  const refreshComponents = async () => {
    try {
      const s = await api.status(cluster)
      setComponents(s.components)
    } catch {
      /* noop */
    }
  }

  // 强制从后端重查集群真实状态（启动/停止后、或切回页面时都必须以它为唯一真相）
  const refreshInfo = () => {
    api.clusterInfo(cluster).then(setInfo).catch(() => {})
    refreshComponents()
  }

  useEffect(() => {
    refreshInfo()
  }, [])

  // 定时轮询，自动同步集群真实状态。否则像“宿主机重启把集群停了 / 终端手动 start”
  // 这类外部变化，页面会一直停在旧快照，看起来像状态错乱。
  useEffect(() => {
    const id = setInterval(refreshInfo, 5000)
    // 切回该标签页也立即重查一次——从别的 Tab 切回来时，集群真实状态可能已变。
    const onVis = () => { if (document.visibilityState === 'visible') refreshInfo() }
    document.addEventListener('visibilitychange', onVis)
    return () => {
      clearInterval(id)
      document.removeEventListener('visibilitychange', onVis)
    }
  }, [cluster])

  // 切回此 tab 时若上次任务仍在跑，重连后端回放日志（脚本进程不会被断开杀掉）
  useEffect(() => {
    let active = true
    ;(async () => {
      const id = run.runId
      if (!id) return
      try {
        if (!(await api.runExists(id)) || !active) return
        run.setRunning(true)
        run.setLines([])
        api.attachRun(id, {
          onLog: (line, stream) => run.setLines((prev) => [...prev, { line, stream }]),
          onDone: (code) => {
            // finishRun 只清 runId，保留日志与退出码，脚本秒退时也能看到报错
            run.finishRun(code)
            refreshInfo()
          },
        })
      } catch {
        /* noop */
      }
    })()
    return () => { active = false }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const start = () => {
    run.setRunning(true)
    run.setExitCode(null)
    run.setLines([])
    const args = Object.entries(flags)
      .filter(([, v]) => v)
      .map(([k]) => `--${k}`)
    api.startCluster(
      { flags: args, agents, buildMode, cluster },
      {
        onMeta: (id) => run.setRunId(id),
        onLog: (line, stream) => run.setLines((prev) => [...prev, { line, stream }]),
        onDone: (code) => {
          run.finishRun(code)
          refreshInfo()
        },
      },
    )
  }

  const startBuild = () => {
    if (build.running) return
    build.setRunning(true)
    build.setExitCode(null)
    build.setLines([])
    api.build(
      { buildMode },
      {
        onMeta: (id) => build.setRunId(id),
        onLog: (line, stream) => build.setLines((prev) => [...prev, { line, stream }]),
        onDone: (code) => build.finishRun(code),
        onError: (m) => run.setLines((prev) => [...prev, { line: `构建失败: ${m}`, stream: 'stderr' }]),
      },
    )
  }

  const stop = () => {
    run.setLines([])
    api.stopCluster(cluster, {
      onMeta: (id) => run.setRunId(id),
      onLog: (line, stream) => run.setLines((prev) => [...prev, { line, stream }]),
      onDone: (code) => {
        run.finishRun(code)
        refreshInfo()
      },
    })
  }

  const abort = () => {
    if (!run.runId) return
    run.setAborting(true)
    api.abortRun(run.runId).finally(() => run.setAborting(false))
  }

  // 运行中集群单独增删可选组件（add/remove --with-xxx）
  const manage = (action: 'add' | 'remove', key: string) => {
    const component = key.replace(/^with-/, '')
    run.setRunning(true)
    run.setExitCode(null)
    run.setLines([])
    api.manageComponent(
      { action, component, cluster },
      {
        onMeta: (id) => run.setRunId(id),
        onLog: (line, stream) => run.setLines((prev) => [...prev, { line, stream }]),
        onDone: (code) => {
          run.finishRun(code)
          refreshInfo()
        },
      },
    )
  }

  return (
    <div className="space-y-4">
      {/* 构建镜像：部署链路第一步，等价于 bash build-images.sh */}
      <Card>
        <CardHeader>
          <CardTitle>构建镜像</CardTitle>
          <CardDescription>
            等价于 <code className="text-xs">bash build-images.sh</code>，构建 5 个业务镜像（gateway / user / order / consumer / job）。
            启动集群前请确保镜像已就绪（构建策略复用下方「构建策略」）。
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <div className="flex flex-wrap items-center gap-2">
            <Button onClick={startBuild} disabled={build.running || run.running}>
              {build.running ? '构建中…' : '构建镜像'}
            </Button>
            {build.running && build.runId && (
              <Button variant="outline" size="sm" onClick={() => api.abortRun(build.runId!)}>
                中止
              </Button>
            )}
            {!build.running && build.exitCode != null && (
              <span className={`text-xs ${build.exitCode === 0 ? 'text-green-600' : 'text-red-600'}`}>
                上次退出码 {build.exitCode}
              </span>
            )}
          </div>
          <LogView
            lines={build.lines.map((l) => ({ stream: l.stream, line: l.line }))}
            className="h-48"
          />
        </CardContent>
      </Card>

      {/* 启动集群：配置（输入）→ 操作 → 状态，可选组件作为启动参数并入本卡片 */}
      <Card>
        <CardHeader>
          <CardTitle>启动集群（k3d）</CardTitle>
          <CardDescription>
            等价于 <code className="text-xs">bash deploy/kubernetes/start-k3d.sh [flags]</code>，输出实时回传至下方「执行日志」。
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-5">
          {/* 1) 基础配置 */}
          <div className="grid gap-4 sm:grid-cols-3">
            <div className="space-y-1.5">
              <Label htmlFor="cluster">集群名 (CLUSTER)</Label>
              <Input id="cluster" value={cluster} onChange={(e) => setCluster(e.target.value)} />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="agents">Agent 节点数 (AGENTS)</Label>
              <Input
                id="agents"
                type="number"
                min={0}
                value={agents}
                onChange={(e) => setAgents(Math.max(0, parseInt(e.target.value || '0', 10)))}
              />
            </div>
            <div className="space-y-1.5">
              <Label className="text-sm">构建策略 (BUILD_MODE)</Label>
              <Select value={buildMode} onValueChange={(v) => setBuildMode(v as 'incremental' | 'rebuild' | 'skip')}>
                <SelectTrigger className="w-full">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="incremental">incremental（缺则构建）</SelectItem>
                  <SelectItem value="rebuild">rebuild（全量重构建）</SelectItem>
                  <SelectItem value="skip">skip（仅用本地镜像）</SelectItem>
                </SelectContent>
              </Select>
            </div>
          </div>

          {/* 2) 可选组件：本质就是 --with-xxx 启动参数，归入“要起什么”的输入区 */}
          <div className="space-y-2">
            <div className="text-sm font-medium">可选组件（--with-xxx）</div>
            <p className="text-xs text-muted-foreground">
              集群未启动时勾选「启动时启用」即纳入启动参数；集群运行中显示实际部署状态，可单独部署 / 移除，无需重跑整个 start-k3d.sh。
            </p>
            <div className="divide-y rounded-md border">
              {FLAG_OPTIONS.map((o) => {
                const deployed = components?.[o.comp] ?? false
                const planned = flags[o.key]
                return (
                  <div
                    key={o.key}
                    className="flex flex-wrap items-center justify-between gap-3 p-3"
                  >
                    <div className="space-y-0.5">
                      <div className="text-sm font-medium">--{o.key}</div>
                      <div className="text-xs text-muted-foreground">{o.desc}</div>
                    </div>
                    <div className="flex items-center gap-2">
                      {info?.clusterExists ? (
                        <>
                          <Badge variant={deployed ? 'success' : 'secondary'}>
                            {deployed ? '已部署' : '未部署'}
                          </Badge>
                          {deployed ? (
                            <Button
                              variant="destructive"
                              size="sm"
                              disabled={run.running}
                              onClick={() => manage('remove', o.key)}
                            >
                              移除
                            </Button>
                          ) : (
                            <Button
                              variant="secondary"
                              size="sm"
                              disabled={run.running}
                              onClick={() => manage('add', o.key)}
                            >
                              部署
                            </Button>
                          )}
                        </>
                      ) : (
                        <label className="flex items-center gap-2 text-sm">
                          <Switch
                            checked={planned}
                            disabled={run.running}
                            onCheckedChange={(v) => setFlags((f) => ({ ...f, [o.key]: v }))}
                          />
                          启动时启用
                        </label>
                      )}
                    </div>
                  </div>
                )
              })}
            </div>
          </div>

          {/* 3) 操作 */}
          <TooltipProvider delayDuration={150}>
            <div className="flex gap-2">
              {info?.running ? (
                <>
                  <Tooltip>
                    <TooltipTrigger asChild>
                      <Button variant="destructive" disabled={run.running} onClick={() => setConfirmStop(true)}>
                        {run.running ? '操作中…' : '停止集群（暂停）'}
                      </Button>
                    </TooltipTrigger>
                    <TooltipContent>
                      对<strong>集群本身</strong>的操作：执行 k3d cluster stop（软停止），暂停 k3d 容器、保留全部状态，随时可在「启动集群」一键恢复。
                    </TooltipContent>
                  </Tooltip>
                  {confirmStop && (
                    <AlertDialogContent open onOpenChange={setConfirmStop}>
                      <AlertDialogHeader>
                        <AlertDialogTitle>确认暂停集群？</AlertDialogTitle>
                        <AlertDialogDescription>
                          将暂停（停止）k3d 集群：容器暂停、所有 Pod / 服务 / 中间件状态保留，不删除任何东西，随时可在「启动集群」一键恢复。如需彻底销毁并释放端口，请在服务器上执行 DELETE=1 bash deploy/kubernetes/stop-k3d.sh。
                        </AlertDialogDescription>
                      </AlertDialogHeader>
                      <AlertDialogFooter>
                        <AlertDialogCancel onClick={() => setConfirmStop(false)}>取消</AlertDialogCancel>
                        <AlertDialogAction
                          onClick={() => {
                            setConfirmStop(false)
                            stop()
                          }}
                          className="bg-red-600 text-white hover:bg-red-700"
                        >
                          确认暂停
                        </AlertDialogAction>
                      </AlertDialogFooter>
                    </AlertDialogContent>
                  )}
                </>
              ) : (
                <Tooltip>
                  <TooltipTrigger asChild>
                    <Button onClick={start} disabled={run.running}>
                      {run.running ? '启动中…' : '启动集群'}
                    </Button>
                  </TooltipTrigger>
                  <TooltipContent>
                    对<strong>集群本身</strong>的操作：执行 start-k3d.sh 创建 / 恢复集群。等价于 k3d cluster start（若集群已建但未启动）。
                  </TooltipContent>
                </Tooltip>
              )}
              <Tooltip>
                <TooltipTrigger asChild>
                  <Button variant="secondary" onClick={abort} disabled={!run.runId || run.aborting}>
                    {run.aborting ? '取消中…' : '取消当前启动'}
                  </Button>
                </TooltipTrigger>
                <TooltipContent>
                  仅在<strong>「启动集群」正在执行、却卡住或想反悔</strong>时使用：取消这次正在进行的启动操作。<strong>不会停止已经正常运行的集群</strong>。注意：在启动进行到一半时点取消，可能留下「集群已建但还没完全就绪」的半残状态，需再点一次「启动集群」补齐。
                </TooltipContent>
              </Tooltip>
            </div>
            <p className="text-xs text-muted-foreground">
              提示：「停止集群」是暂停已运行的集群；「取消当前启动」只在启动过程卡住时用来中断这次启动，不影响已在跑的集群。
            </p>
          </TooltipProvider>

          {/* 4) 状态 */}
          <div className="flex flex-wrap gap-2 text-xs text-muted-foreground">
            <span>当前上下文：</span>
            <Badge variant="outline">{info?.currentContext || '未知'}</Badge>
            <span>集群状态：</span>
            {info?.running ? (
              <Badge variant="success">{cluster} 运行中</Badge>
            ) : info?.clusterExists ? (
              <Badge variant="secondary">{cluster} 已建未启动（暂停/启动中）</Badge>
            ) : (
              <Badge variant="secondary">未创建</Badge>
            )}
            <span>命名空间：</span>
            <Badge variant={info?.nsExists ? 'success' : 'secondary'}>
              {info?.nsExists ? 'cloud-platform 就绪' : '未就绪'}
            </Badge>
          </div>
          {run.exitCode != null && (
            <div className="text-xs">
              上次退出码：
              <Badge variant={run.exitCode === 0 ? 'success' : 'destructive'}>{run.exitCode}</Badge>
            </div>
          )}
        </CardContent>
      </Card>

      {/* 执行日志：操作的输出，单独全宽区块置于底部 */}
      <Card>
        <CardHeader>
          <CardTitle>执行日志</CardTitle>
          <CardDescription>stdout/stderr 实时流；stderr 标红。切页/刷新后自动重连回放。</CardDescription>
        </CardHeader>
        <CardContent>
          <LogView lines={run.lines} className="h-[560px]" />
        </CardContent>
      </Card>
    </div>
  )
}
