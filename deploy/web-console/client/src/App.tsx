import { useCallback, useEffect, useState } from 'react'
import { Server, Activity, Play, Link2 } from 'lucide-react'
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs'
import { ClusterPanel } from '@/components/ClusterPanel'
import { StatusPanel } from '@/components/StatusPanel'
import { LoadTestPanel } from '@/components/LoadTestPanel'
import { AccessUrlsPanel } from '@/components/AccessUrlsPanel'
import { api, type StatusResp } from '@/lib/api'
import { usePersisted } from '@/lib/consoleStore'

function TabIcon({ children }: { children: React.ReactNode }) {
  return <span className="mr-2 inline-flex">{children}</span>
}

export default function App() {
  const [info, setInfo] = useState<StatusResp | null>(null)
  // 与 ClusterPanel 共享同一持久化 key，保证状态探测锁定的是用户实际操作的 k3d 集群
  const [cluster] = usePersisted<string>('cluster.name', 'cloud-platform')

  const refreshStatus = useCallback(async () => {
    try {
      setInfo(await api.status(cluster))
    } catch {
      setInfo(null)
    }
  }, [cluster])

  useEffect(() => {
    refreshStatus()
  }, [refreshStatus])

  return (
    <div className="min-h-screen bg-muted/30">
      <header className="border-b bg-background">
        <div className="mx-auto flex max-w-7xl items-center gap-3 px-6 py-4">
          <div className="flex h-9 w-9 items-center justify-center rounded-md bg-primary text-primary-foreground">
            <Server className="h-5 w-5" />
          </div>
          <div>
            <h1 className="text-lg font-semibold leading-tight">Cloud Platform 控制台</h1>
            <p className="text-xs text-muted-foreground">集群 · 状态 · 压测（含结果） · 访问（k3d / kubectl / k6）</p>
          </div>
        </div>
      </header>

      <main className="mx-auto max-w-7xl px-6 py-6">
        <Tabs defaultValue="cluster">
          <TabsList>
            <TabsTrigger value="cluster">
              <TabIcon><Server className="h-4 w-4" /></TabIcon>集群
            </TabsTrigger>
            <TabsTrigger value="status">
              <TabIcon><Activity className="h-4 w-4" /></TabIcon>状态
            </TabsTrigger>
            <TabsTrigger value="loadtest">
              <TabIcon><Play className="h-4 w-4" /></TabIcon>压测
            </TabsTrigger>
            <TabsTrigger value="access">
              <TabIcon><Link2 className="h-4 w-4" /></TabIcon>访问
            </TabsTrigger>
          </TabsList>

          <TabsContent value="cluster">
            <ClusterPanel />
          </TabsContent>
          <TabsContent value="status">
            <StatusPanel info={info} onRefresh={refreshStatus} />
          </TabsContent>
          <TabsContent value="loadtest">
            <LoadTestPanel />
          </TabsContent>
          <TabsContent value="access">
            <AccessUrlsPanel info={info} />
          </TabsContent>
        </Tabs>
      </main>
    </div>
  )
}
