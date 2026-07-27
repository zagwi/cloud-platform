import { useEffect, useState } from 'react'
import { Play } from 'lucide-react'
import { api } from '@/lib/api'
import { usePersisted, useRunState } from '@/lib/consoleStore'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import { Input } from '@/components/ui/input'
import { Label } from '@/components/ui/label'
import { Badge } from '@/components/ui/badge'
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select'
import { LogView } from '@/components/LogView'
import { ResultsPanel } from '@/components/ResultsPanel'

const BUSINESS = ['user-service', 'order-service', 'consumer-service', 'cloud-gateway', 'cloud-job']
const REPLICAS = [1, 2, 3, 4]
const SCENARIOS = ['mixed', 'user', 'order']
const RUN_KEY = 'loadtestRunId'

export function LoadTestPanel() {
  const [services, setServices] = usePersisted<string[]>('loadtest.services', ['user-service'])
  const [replicas, setReplicas] = usePersisted<number[]>('loadtest.replicas', [1])
  const [scenario, setScenario] = usePersisted<string>('loadtest.scenario', 'mixed')
  const [rates, setRates] = usePersisted<string>('loadtest.rates', '200 500 1000 2000')
  const [vus, setVus] = usePersisted<string>('loadtest.vus', '')
  const [maxvus, setMaxvus] = usePersisted<string>('loadtest.maxvus', '')
  const [duration, setDuration] = usePersisted<string>('loadtest.duration', '')
  const run = useRunState(RUN_KEY)
  const [now, setNow] = useState(() => Date.now())
  const [startAt, setStartAt] = useState<number | null>(null)
  const [resultRefresh, setResultRefresh] = useState(0)

  // 运行中每 1s 刷新一次“已运行时长 / 最后输出时间”，便于区分“慢但活着”与“真卡死”
  useEffect(() => {
    if (!run.running) return
    setNow(Date.now())
    const t = setInterval(() => setNow(Date.now()), 1000)
    return () => clearInterval(t)
  }, [run.running])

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
          onLog: (line, stream) => {
            run.setLines((prev) => [...prev, { line, stream }])
            run.setLastLogAt(Date.now())
          },
          onDone: (code) => {
            // finishRun 只清 runId，保留日志与退出码；否则脚本秒退时日志被清空，界面上什么都看不到
            run.finishRun(code)
            setResultRefresh((n) => n + 1)
          },
        })
      } catch {
        /* noop */
      }
    })()
    return () => { active = false }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const toggle = <T,>(arr: T[], v: T, set: (x: T[]) => void) => {
    set(arr.includes(v) ? arr.filter((x) => x !== v) : [...arr, v])
  }

  const runTest = () => {
    if (services.length === 0 || replicas.length === 0) return
    run.setRunning(true)
    run.setExitCode(null)
    run.setLines([])
    run.setLastLogAt(Date.now())
    setStartAt(Date.now())
    const rateArr = rates
      .split(/[\s,]+/)
      .map((s) => parseInt(s, 10))
      .filter((n) => !isNaN(n))
    api.runLoadTest(
      {
        services,
        replicas,
        scenario: scenario || undefined,
        rates: rateArr,
        vus: vus || undefined,
        maxvus: maxvus || undefined,
        duration: duration || undefined,
      },
      {
        onMeta: (id) => run.setRunId(id),
        onLog: (line, stream) => {
          run.setLines((prev) => [...prev, { line, stream }])
          run.setLastLogAt(Date.now())
        },
        onDone: (code) => {
          run.finishRun(code)
          setResultRefresh((n) => n + 1)
        },
      },
    )
  }

  const abort = () => {
    // 只要在运行中就允许中止；runId 可能尚未从后端 meta 回传，没有 id 时无法定位进程，直接给提示。
    if (!run.running) return
    if (!run.runId) {
      run.setLines((prev) => [...prev, { line: '尚未获取到任务 ID，稍候再试中止', stream: 'stderr' }])
      return
    }
    run.setAborting(true)
    api.abortRun(run.runId).finally(() => run.setAborting(false))
  }

  return (
    <div className="grid gap-4 lg:grid-cols-2">
      <Card>
        <CardHeader>
          <CardTitle>跑压测（run-loadtest.sh）</CardTitle>
          <CardDescription>
            纯测量当前集群：逐服务 × 逐副本 × 梯度 RATE，逐档保存日志并汇总到 results/INDEX.md。
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <div className="space-y-1.5">
            <Label>服务（可多选）</Label>
            <div className="flex flex-wrap gap-2">
              {BUSINESS.map((s) => (
                <Badge
                  key={s}
                  variant={services.includes(s) ? 'default' : 'outline'}
                  className="cursor-pointer select-none"
                  onClick={() => toggle(services, s, setServices)}
                >
                  {s}
                </Badge>
              ))}
            </div>
          </div>

          <div className="space-y-1.5">
            <Label>期望副本数（需与集群实际副本一致，否则报错）</Label>
            <div className="flex flex-wrap gap-2">
              {REPLICAS.map((r) => (
                <Badge
                  key={r}
                  variant={replicas.includes(r) ? 'default' : 'outline'}
                  className="cursor-pointer select-none"
                  onClick={() => toggle(replicas, r, setReplicas)}
                >
                  {r}
                </Badge>
              ))}
            </div>
            <p className="text-xs text-muted-foreground">
              提示：压测前先到“状态”页把副本扩到目标值；run-loadtest 只测量不扩容。
            </p>
          </div>

          <div className="grid gap-4 sm:grid-cols-2">
            <div className="space-y-1.5">
              <Label>场景</Label>
              <Select value={scenario} onValueChange={setScenario}>
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  {SCENARIOS.map((s) => (
                    <SelectItem key={s} value={s}>
                      {s}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
            <div className="space-y-1.5">
              <Label>RATE 梯度（空格/逗号分隔）</Label>
              <Input value={rates} onChange={(e) => setRates(e.target.value)} />
            </div>
          </div>

          <div className="grid gap-4 sm:grid-cols-3">
            <div className="space-y-1.5">
              <Label>VUS</Label>
              <Input value={vus} onChange={(e) => setVus(e.target.value)} placeholder="默认 500" />
            </div>
            <div className="space-y-1.5">
              <Label>MAXVUS</Label>
              <Input value={maxvus} onChange={(e) => setMaxvus(e.target.value)} placeholder="默认 2000" />
            </div>
            <div className="space-y-1.5">
              <Label>DURATION</Label>
              <Input value={duration} onChange={(e) => setDuration(e.target.value)} placeholder="默认 60s" />
            </div>
          </div>

          <div className="flex gap-2">
            <Button
              onClick={runTest}
              disabled={run.running || services.length === 0 || replicas.length === 0}
            >
              <Play className="mr-2 h-4 w-4" /> {run.running ? '压测中…' : '开始压测'}
            </Button>
            <Button variant="secondary" onClick={abort} disabled={!run.running || run.aborting}>
              {run.aborting ? '中止中…' : '中止压测'}
            </Button>
          </div>

          {run.running && (
            <div className="flex flex-wrap items-center gap-2 text-xs text-muted-foreground">
              <Badge variant="outline">已运行 {startAt ? Math.max(0, Math.round((now - startAt) / 1000)) : 0}s</Badge>
              <span>最后输出：</span>
              <Badge variant={run.lastLogAt && now - run.lastLogAt < 30000 ? 'success' : 'destructive'}>
                {run.lastLogAt ? `${Math.max(0, Math.round((now - run.lastLogAt) / 1000))}s 前` : '尚未收到'}
              </Badge>
              <span>
                {run.lastLogAt && now - run.lastLogAt >= 30000
                  ? '（超过 30s 无输出：脚本可能在等待 k6 runner Pod / TestRun 就绪，到“结果”或终端查看详情）'
                  : '（持续输出中）'}
              </span>
            </div>
          )}
          {run.exitCode != null && (
            <div className="text-xs">
              退出码：<Badge variant={run.exitCode === 0 ? 'success' : 'destructive'}>{run.exitCode}</Badge>
            </div>
          )}
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>压测日志</CardTitle>
          <CardDescription>k6 每档输出实时回传；结束后见下方「压测结果」汇总。切页/刷新后自动重连回放。</CardDescription>
        </CardHeader>
        <CardContent>
          <LogView lines={run.lines} className="h-[520px]" />
        </CardContent>
      </Card>

      <div className="lg:col-span-2">
        <div className="mb-3 flex items-center gap-3">
          <h2 className="text-base font-semibold">压测结果</h2>
          <span className="text-xs text-muted-foreground">跑完自动刷新；逐档汇总见下方汇总表与日志文件。</span>
        </div>
        <ResultsPanel refreshSignal={resultRefresh} />
      </div>
    </div>
  )
}
