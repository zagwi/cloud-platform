// 跨标签页持久化 store：把“启动集群 / 跑压测”的表单配置、运行态、日志抽离到模块级，
// 避免 shadcn Tabs 切换时卸载组件导致 useState 被重置。日志也持久化，配合后端
// attachRun 重连可完整回放历史输出。
import { useEffect, useState } from 'react'

export interface LogLine {
  line: string
  stream: 'stdout' | 'stderr'
}

export interface RunState {
  runId: string | null
  running: boolean
  aborting: boolean
  exitCode: number | null
  lines: LogLine[]
  lastLogAt: number | null
}

function load(key: string, fallback: unknown) {
  try {
    const v = sessionStorage.getItem(key)
    return v == null ? fallback : JSON.parse(v)
  } catch {
    return fallback
  }
}

function save(key: string, val: unknown) {
  try {
    sessionStorage.setItem(key, JSON.stringify(val))
  } catch {
    /* noop */
  }
}

export function usePersisted<T>(key: string, initial: T) {
  const [val, setVal] = useState<T>(() => load(key, initial))
  useEffect(() => {
    save(key, val)
  }, [key, val])
  return [val, setVal] as const
}

export function useRunState(key: string) {
  const [runId, setRunId] = useState<string | null>(() => load(`${key}.runId`, null))
  const [running, setRunning] = useState(false)
  const [aborting, setAborting] = useState(false)
  const [exitCode, setExitCode] = useState<number | null>(null)
  const [lines, setLines] = useState<LogLine[]>(() => load(`${key}.lines`, []))
  const [lastLogAt, setLastLogAt] = useState<number | null>(null)

  // 持久化 runId / lines（运行态 running/aborting 不必持久化）
  useEffect(() => save(`${key}.runId`, runId), [key, runId])
  useEffect(() => save(`${key}.lines`, lines), [key, lines])

  // 任务结束：停止运行态、记录退出码，仅清理 runId（重连凭据）；
  // 保留 lines 与 exitCode —— 否则脚本秒退（如副本数校验失败）时日志被瞬间清空，界面上看不到任何输出。
  const finishRun = (code: number | null) => {
    setRunning(false)
    setAborting(false)
    setExitCode(code)
    setRunId(null)
    try {
      sessionStorage.removeItem(`${key}.runId`)
    } catch {
      /* noop */
    }
  }

  const clearRun = () => {
    setRunId(null)
    setRunning(false)
    setAborting(false)
    setExitCode(null)
    setLines([])
    setLastLogAt(null)
    try {
      sessionStorage.removeItem(`${key}.runId`)
      sessionStorage.removeItem(`${key}.lines`)
    } catch {
      /* noop */
    }
  }

  return {
    runId,
    running,
    aborting,
    exitCode,
    lines,
    lastLogAt,
    setRunId,
    setRunning,
    setAborting,
    setExitCode,
    setLines,
    setLastLogAt,
    finishRun,
    clearRun,
  }
}
