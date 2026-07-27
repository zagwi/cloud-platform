import { useEffect, useState } from 'react'
import { api } from '@/lib/api'
import { Button } from '@/components/ui/button'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card'
import { Badge } from '@/components/ui/badge'
import { ScrollArea } from '@/components/ui/scroll-area'
import { LogView } from '@/components/LogView'

function splitRow(l: string): string[] {
  return l.replace(/^\||\|$/g, '').split('|').map((s) => s.trim())
}

function parseMdTable(md: string): { header: string[]; rows: string[][] } | null {
  const lines = md.split('\n').filter((l) => l.trim().startsWith('|'))
  if (lines.length < 2) return null
  return { header: splitRow(lines[0]), rows: lines.slice(2).map(splitRow) }
}

export function ResultsPanel({ refreshSignal = 0 }: { refreshSignal?: number }) {
  const [indexMd, setIndexMd] = useState('')
  const [files, setFiles] = useState<string[]>([])
  const [selected, setSelected] = useState<string | null>(null)
  const [content, setContent] = useState('')
  const [loading, setLoading] = useState(false)

  const refresh = async () => {
    setLoading(true)
    try {
      const r = await api.results()
      setIndexMd(r.indexMd)
      setFiles(r.files)
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    refresh()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [refreshSignal])

  const openFile = async (f: string) => {
    setSelected(f)
    setContent(await api.resultFile(f))
  }

  const table = parseMdTable(indexMd)

  return (
    <div className="grid gap-4 lg:grid-cols-2">
      <div className="space-y-4">
        <Card>
          <CardHeader className="flex-row items-center justify-between space-y-0">
            <div>
              <CardTitle>结果汇总（INDEX.md）</CardTitle>
              <CardDescription>逐档实测吞吐 / 失败率 / p95 / p99。</CardDescription>
            </div>
            <Button variant="outline" size="sm" onClick={refresh} disabled={loading}>
              刷新
            </Button>
          </CardHeader>
          <CardContent>
            {table ? (
              <ScrollArea className="max-h-[360px]">
                <table className="w-full text-xs">
                  <thead>
                    <tr className="border-b text-left text-muted-foreground">
                      {table.header.map((h, i) => (
                        <th key={i} className="p-1.5 font-medium">
                          {h}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {table.rows.map((row, i) => (
                      <tr key={i} className="border-b">
                        {row.map((c, j) => (
                          <td key={j} className="p-1.5">
                            {c}
                          </td>
                        ))}
                      </tr>
                    ))}
                  </tbody>
                </table>
              </ScrollArea>
            ) : (
              <div className="text-sm text-muted-foreground">暂无数据，先跑一次压测。</div>
            )}
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle>日志文件</CardTitle>
            <CardDescription>每档完整 k6 日志，点击查看。</CardDescription>
          </CardHeader>
          <CardContent>
            <ScrollArea className="h-[200px]">
              <div className="flex flex-col gap-1">
                {files.length === 0 ? (
                  <div className="text-sm text-muted-foreground">暂无日志文件。</div>
                ) : (
                  files.map((f) => (
                    <button
                      key={f}
                      onClick={() => openFile(f)}
                      className={`truncate rounded-md border px-2 py-1.5 text-left text-xs hover:bg-accent ${
                        selected === f ? 'border-primary bg-accent' : ''
                      }`}
                      title={f}
                    >
                      {f}
                    </button>
                  ))
                )}
              </div>
            </ScrollArea>
          </CardContent>
        </Card>
      </div>

      <Card>
        <CardHeader>
          <CardTitle>
            日志内容
            {selected && <Badge variant="outline" className="ml-2">{selected}</Badge>}
          </CardTitle>
          <CardDescription>来自 results/*.log。</CardDescription>
        </CardHeader>
        <CardContent>
          {selected ? (
            <LogView lines={content.split('\n').map((l) => ({ stream: 'stdout' as const, line: l }))} className="h-[560px]" />
          ) : (
            <div className="text-sm text-muted-foreground">选择左侧日志文件查看。</div>
          )}
        </CardContent>
      </Card>
    </div>
  )
}
