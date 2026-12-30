import { decode } from '../shared/decode.mjs'
import { spawnSync } from 'node:child_process'
import { readFileSync } from 'node:fs'
import { randomUUID } from 'node:crypto'
import { dirname } from 'node:path'
import {
  Worker,
  MessageChannel,
  receiveMessageOnPort,
} from 'node:worker_threads'
import MarkdownIt from 'markdown-it'
import { documentSource, isDiagram } from '../shared/source.mjs'

const md = new MarkdownIt()
function execute(cmd, args, opts = {}) {
  const result = spawnSync(cmd, args, {
    encoding: 'utf8',
    stdio: 'inherit',
    ...opts,
  })
  if (result.error) throw result.error
  if (result.status !== 0 && result.signal !== 'SIGINT')
    throw Error(cmd + ' 退出异常 ' + (result.stderr || '').slice(0, 180))
  return result.stdout
}
const childOptions = {
  stdio: ['pipe', 'pipe', 'pipe'],
  maxBuffer: 32 * 1024 * 1024,
}
// 热缓存仅限进程生命周期，批量读取重复快照时不用反复排版。
const cache = new Map()
let thread
function start() {
  const { port1, port2 } = new MessageChannel()
  const signal = new Int32Array(new SharedArrayBuffer(4))
  const worker = new Worker(new URL('./diagram.mjs', import.meta.url), {
    workerData: { port: port2, signal },
    transferList: [port2],
    resourceLimits: { maxOldGenerationSizeMb: 256 },
    execArgv: [],
  })
  worker.on('error', () => {
    if (thread?.worker === worker) thread = null
  })
  worker.unref()
  port1.unref()
  return { worker, port: port1, signal }
}
function diagram(code, width) {
  const key = width + '\n' + code
  if (cache.has(key)) return cache.get(key)
  // 单个进程共享工作线程，重图超时后丢弃线程和专属消息队列。
  const { worker, port, signal } = (thread ??= start())
  Atomics.store(signal, 0, 0)
  port.postMessage({ code, width })
  if (Atomics.wait(signal, 0, 0, 3000) === 'timed-out') {
    thread = null
    worker.terminate()
    throw Object.assign(Error('图形超时'), { code: 'ETIMEDOUT' })
  }
  const result = receiveMessageOnPort(port)?.message
  if (!result) throw Error('图形无法转换')
  if (cache.size >= 1200) cache.delete(cache.keys().next().value)
  cache.set(key, result)
  return result
}
export function view(
  file,
  {
    columns = 100,
    theme = 'auto',
    print = false,
    fixed = false,
    raw,
    report = () => {},
  } = {},
) {
  const style = theme === 'paper' ? 'light' : theme === 'ink' ? 'dark' : theme
  const flags = ['--images=false', '-s', style]
  const text = (raw ?? decode(readFileSync(file))).replace(/[\x1b\x9b]/g, '')
  if (text.includes('\0')) throw Error('无法预览二进制文件')
  const source = documentSource(file, text)
  const diagrams = []
  const lines = source.split('\n')
  let wide = false
  if (/mermaid/i.test(source)) {
    for (const token of md.parse(source, {}).filter(isDiagram)) {
      const [start, end] = token.map
      const indent = lines[start].match(/^ */)[0]
      if (!lines[start].trimStart().startsWith(token.markup)) continue
      try {
        const available = columns - 6 - indent.length
        const { art, width, missing, grouped } = diagram(
          token.content,
          available,
        )
        wide ||= width > available
        diagrams.push({ start, end, indent, art, marker: token.markup })
        report({ line: start + 1, width, missing, grouped })
      } catch (e) {
        const reason = e.code === 'ETIMEDOUT' ? '渲染超时' : '无法渲染'
        console.error(`pr: 第 ${start + 1} 行的图${reason}，保留源码`)
        report({ line: start + 1, reason })
      }
    }
  }
  const key = 'PR' + randomUUID().slice(0, 8)
  for (const [i, { start, end, art, marker, indent }] of diagrams.entries()) {
    lines[start] =
      wide || print
        ? '\n' + key + i + 'END\n'
        : [marker + 'text', ...art, marker].map((s) => indent + s).join('\n')
    lines.fill(null, start + 1, end)
  }
  const body = lines.filter((x) => x !== null).join('\n')
  const cwd = file ? dirname(file) : process.cwd()
  const plain =
    body.trim().startsWith('---') ||
    body.trim().startsWith('<') ||
    body.trim().startsWith('[')
  if (!wide && !print && !plain && body.length < 64000) {
    if (file && body === text)
      return execute('glow', [
        '-t',
        '-w',
        fixed ? String(columns) : '10000',
        ...flags,
        file,
      ])
    return execute(
      'glow',
      ['-t', '-w', fixed ? String(columns) : '10000', ...flags, '-'],
      { input: body, cwd, stdio: ['pipe', 'inherit', 'inherit'] },
    )
  }
  let result
  try {
    if (body.length > 2000000) throw Error('超大文档')
    result = execute('glow', ['-w', String(columns), ...flags, '-'], {
      ...childOptions,
      cwd,
      input: body,
      timeout: 700,
    })
    if (!result.trim() && body.trim()) throw Error('空预览')
  } catch (e) {
    // 纯文档头、只有 HTML 或异常大表格时不让阅读器白屏。
    report({ fallback: e.code || e.message })
    if (!print && body.length > 2000000)
      console.error('pr: 超大文档以原文打开，排版阅读可用 pr --app')
    result = body.replaceAll('\x1b', '') + '\n'
  }
  const formatted = result.replace(
    new RegExp('^.*' + key + '(\\d+)END.*$', 'gm'),
    (_, i) => diagrams[i].art.map((s) => '  ' + s).join('\n'),
  )
  if (diagrams.some((d, i) => !result.includes(key + i + 'END'))) {
    const safe = source.replaceAll('\x1b', '')
    if (print) return safe
    return execute('less', ['-S'], {
      input: safe,
      stdio: ['pipe', 'inherit', 'inherit'],
    })
  }
  if (print) return formatted
  execute(
    'less',
    ['-SR', `-P${columns} 列 · ← → 横移 · pr --app 查看图形 · q 退出`],
    { input: formatted, stdio: ['pipe', 'inherit', 'inherit'] },
  )
}
