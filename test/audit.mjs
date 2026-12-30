import { spawn } from 'node:child_process'
import { openSync, closeSync } from 'node:fs'
import { resolve } from 'node:path'
import { once } from 'node:events'
const native =
  process.env.PENREAD_APP || '/Applications/PenRead.app/Contents/MacOS/PenRead'
async function run(program, args, extra = {}, log) {
  const fd = log ? openSync('.evidence/' + log + '.jsonl', 'w', 0o600) : null
  try {
    const proc = spawn(program, args, {
      env: { ...process.env, ...extra },
      stdio: ['ignore', fd ?? 'inherit', 'inherit'],
    })
    const [code] = await once(proc, 'exit')
    if (code !== 0) throw Error(program + ' 执行失败')
  } finally {
    if (fd !== null) closeSync(fd)
  }
}
const args = process.argv.slice(2)
const browser = args.includes('--browser')
const scope = args.filter((a) => a !== '--browser')
if (!scope[0]) throw Error('请显式传入语料根目录')
await run(process.execPath, ['test/inventory.mjs', ...scope])
for (const group of ['graphs', 'plain'])
  await run(
    native,
    [],
    { PENREAD_CHECK_FILES: resolve('.evidence/' + group + '.json') },
    'native-' + group,
  )
await Promise.all(
  [0, 1, 2, 3].map((i) =>
    run(process.execPath, ['test/terminal.mjs', String(i), '4']),
  ),
)
if (browser)
  await run(process.execPath, [
    'test/e2e.mjs',
    'browser',
    '.evidence/graphs.json',
  ])
await run(process.execPath, [
  'test/report.mjs',
  ...(browser ? ['--browser'] : []),
])
