#!/usr/bin/env node
import { decode } from '../shared/decode.mjs'
import {
  existsSync,
  statSync,
  readFileSync,
  writeFileSync,
  mkdirSync,
} from 'node:fs'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'
import { pathToFileURL, fileURLToPath } from 'node:url'
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
process.stdout.on('error', (error) => {
  if (error.code === 'EPIPE') process.exit(0)
  throw error
})
const usage = `PenRead · 本地文档预览
pr [--app | --web | --print] [--theme auto|light|dark|paper|ink] 文件…
pr --width 120 文件.md     指定排版宽度
pr -                       读取标准输入
pr 目录                    在 Glow 中浏览目录
pr --app                   选择本地文档
pr --glow ...              原样传给 Glow`
const run = (cmd, args) => execFileSync(cmd, args, { stdio: 'inherit' })
async function main() {
  const args = process.argv.slice(2),
    files = []
  let fixed = false,
    mode = 'terminal',
    theme = 'auto',
    columns = process.stdout.columns || Number(process.env.COLUMNS) || 100
  if (args[0] === '--glow') return run('glow', args.slice(1))
  for (let i = 0; i < args.length; i++) {
    const a = args[i]
    if (a === '--help' || a === '-h') return console.log(usage)
    if (a === '--version') return console.log('PenRead 0.2.0')
    if (a === '--') {
      files.push(...args.slice(i + 1))
      break
    }
    if (['--app', '--web', '--print'].includes(a)) mode = a.slice(2)
    else if (a === '--theme' || a === '-s') theme = args[++i]
    else if (a === '-w' || a === '--width') {
      columns = Number(args[++i])
      fixed = true
    } else if (a.startsWith('-') && a !== '-' && mode === 'terminal')
      return run('glow', ['-t', '-w', '10000', ...args])
    else files.push(a)
  }
  if (
    ![
      'auto',
      'light',
      'dark',
      'paper',
      'ink',
      'notty',
      'dracula',
      'tokyo-night',
    ].includes(theme)
  )
    throw Error('主题不可用，参见 pr --help')
  if (
    (mode === 'app' || mode === 'web') &&
    !['auto', 'light', 'dark', 'paper', 'ink'].includes(theme)
  )
    throw Error('图形界面支持 auto、light、dark、paper 和 ink')
  if (!Number.isInteger(columns) || columns < 20 || columns > 10000)
    throw Error('宽度应为 20 至 10000 列')
  const openApp = (paths) =>
    run('open', [
      ...(theme === 'auto' ? [] : ['-n']),
      '-a',
      '/Applications/PenRead.app',
      ...paths,
      ...(theme === 'auto' ? [] : ['--args', '--penread-theme=' + theme]),
    ])
  if (mode === 'app' && !files.includes('-'))
    return openApp(files.map((f) => resolve(f)))
  if (!files.length && process.stdin.isTTY && mode === 'terminal')
    return run('glow', ['-t', '-w', '10000'])
  if (!files.length) files.push('-')
  for (const f of files) {
    const file = f === '-' ? '' : resolve(f)
    if (file && !existsSync(file)) throw Error('文件不存在 ' + f)
    if (file && statSync(file).isDirectory()) {
      run('glow', ['-t', '-w', '10000', file])
      continue
    }
    const raw = decode(readFileSync(file || 0))
    if (mode === 'web' || mode === 'app') {
      const dir = join(homedir(), 'Library/Caches/PenRead')
      mkdirSync(dir, { recursive: true, mode: 0o700 })
      const key = createHash('sha256')
        .update(file || 'stdin')
        .digest('hex')
      if (mode === 'app') {
        const stdin = join(dir, 'stdin.md')
        writeFileSync(stdin, raw, { mode: 0o600 })
        openApp([stdin])
        continue
      }
      const page = join(dir, key + '.html')
      const dist = fileURLToPath(new URL('../dist/', import.meta.url))
      const payload = {
        file: file || 'stdin.md',
        raw,
        theme,
      }
      const html = readFileSync(join(dist, 'index.html'), 'utf8')
        .replaceAll('./assets/', pathToFileURL(dist + 'assets/').href)
        .replace(
          '>null</script>',
          () =>
            '>' +
            JSON.stringify(payload).replaceAll('<', '\\u003c') +
            '</script>',
        )
      writeFileSync(page, html, { mode: 0o600 })
      run('open', [page])
      continue
    }
    const { view } = await import('./view.mjs')
    const print = mode === 'print' || !process.stdout.isTTY
    if (
      !print &&
      file &&
      process.stdin.isTTY &&
      (/\.(?:mmd|mermaid)$/i.test(file) || /mermaid/i.test(raw))
    ) {
      const { pager } = await import('./pager.mjs')
      await pager(
        file,
        (width) =>
          view(file, {
            theme,
            raw,
            columns: fixed ? columns : width,
            print: true,
          }),
        openApp,
      )
      continue
    }
    const output = view(file, {
      theme: print && theme === 'auto' ? 'notty' : theme,
      raw,
      columns,
      print,
      fixed,
    })
    if (print) process.stdout.write(output)
  }
}
main().catch((e) => {
  console.error('pr: ' + e.message)
  process.exitCode = 1
})
