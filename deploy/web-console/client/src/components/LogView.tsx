import { useEffect, useMemo, useRef } from 'react'
import { cn } from '@/lib/utils'

export interface LogLine {
  stream: 'stdout' | 'stderr'
  line: string
}

// 终端式日志视图：等宽、自动滚到底部，stderr 标红。
// 用上一条 line 内容去重，便于从持久化日志重挂时 append 新行而不重复渲染整段。
export function LogView({ lines, className }: { lines: LogLine[]; className?: string }) {
  const ref = useRef<HTMLDivElement>(null)
  useEffect(() => {
    const el = ref.current
    if (el) el.scrollTop = el.scrollHeight
  }, [lines])
  const rendered = useMemo(() => {
    const out: LogLine[] = []
    let last = ''
    for (const l of lines) {
      const sig = l.line
      if (sig === last) continue // 跳过与上一条相同内容，避免重挂时整段重复
      out.push(l)
      last = sig
    }
    return out
  }, [lines])
  return (
    <div
      ref={ref}
      className={cn(
        'h-full w-full overflow-auto rounded-md border bg-zinc-950 p-3 font-mono text-xs leading-relaxed text-zinc-100',
        className,
      )}
    >
      {rendered.length === 0 ? (
        <div className="text-zinc-500">（暂无输出）</div>
      ) : (
        rendered.map((l, i) => (
          <div key={i} className={cn('whitespace-pre-wrap break-words', l.stream === 'stderr' && 'text-red-400')}>
            {l.line}
          </div>
        ))
      )}
    </div>
  )
}
