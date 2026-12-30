import {
  mkdtempSync,
  writeFileSync,
  rmSync,
  appendFileSync,
  mkdirSync,
} from 'node:fs'
import { spawnSync } from 'node:child_process'
import { resolve, join } from 'node:path'
import { tmpdir } from 'node:os'
import { createInterface } from 'node:readline'
import { spawn } from 'node:child_process'
import { once } from 'node:events'

const files = process.argv.slice(2)
if (!files.length) throw Error('需要提供文档路径')
const temp = mkdtempSync(join(tmpdir(), 'penread-'))
const manifest = join(temp, 'one.json')
mkdirSync('.evidence', { recursive: true, mode: 0o700 })
const log = '.evidence/cold.jsonl'
writeFileSync(log, '')
try {
  for (const name of files) {
    const file = resolve(name)
    writeFileSync(manifest, JSON.stringify([file]))
    const start = performance.now()
    const cli = spawnSync(
      process.execPath,
      ['cli/main.mjs', '--print', '--width', '150', file],
      { stdio: 'ignore', timeout: 10000 },
    )
    if (cli.status !== 0) throw Error('CLI 失败')
    const cliMs = Math.round(performance.now() - start)
    const before = performance.now()
    const app = spawn(
      process.env.PENREAD_APP ||
        '/Applications/PenRead.app/Contents/MacOS/PenRead',
      [],
      {
        env: { ...process.env, PENREAD_CHECK_FILES: manifest },
        timeout: 30000,
      },
    )
    const exit = once(app, 'exit')
    const lines = createInterface({ input: app.stdout })
    const info = { cliMs }
    for await (const line of lines) {
      const data = JSON.parse(line)
      if (data.error) throw Error(data.error)
      const elapsed = Math.round(performance.now() - before)
      if (data.startupMs) info.readyMs = elapsed
      else {
        info.fullMs = elapsed
        info.firstMs = Math.round(elapsed - data.fullMs + data.firstMs)
        info.diagrams = data.graphs.length
      }
    }
    if ((await exit)[0] !== 0 || !info.fullMs) throw Error('App 未返回结果')
    appendFileSync(log, JSON.stringify({ file, ...info }) + '\n')
    console.log(info)
  }
} finally {
  rmSync(temp, { recursive: true, force: true })
}
