import { execFileSync } from 'node:child_process'
import { join, resolve } from 'node:path'
import { mkdirSync, cpSync, rmSync, writeFileSync, mkdtempSync } from 'node:fs'
mkdirSync('.evidence', { recursive: true, mode: 0o700 })
const dir = mkdtempSync(resolve('.evidence/smoke-'))
const target = join(dir, 'Smoke.app/Contents')
const root = 'build/PenRead.app/Contents'
const run = (app, args) =>
  execFileSync(app, args, {
    stdio: 'inherit',
    timeout: 60000,
    env: {
      ...process.env,
      PENREAD_CHECK_FILES: 'test',
      PENREAD_CHECK_CACHE: dir,
    },
  })
try {
  mkdirSync(target + '/MacOS', { recursive: true })
  cpSync(root + '/Helpers', target + '/Helpers', { recursive: true })
  cpSync(root + '/Resources', target + '/Resources', { recursive: true })
  const bin = target + '/MacOS/Smoke'
  run('swiftc', [
    '-parse-as-library',
    '-import-objc-header',
    'mac/cmark.h',
    '-lcmark-gfm',
    ...[
      'DiagramCache',
      'Document',
      'Typeset',
      'DiagramView',
      'Reader',
      'Shell',
    ].map((n) => 'mac/' + n + '.swift'),
    'test/Native.swift',
    '-o',
    bin,
  ])
  const sample = join(dir, '设计 示例.md')
  writeFileSync(
    sample,
    [
      '# 资源查询',
      '',
      '通过 account_id 查询账户。',
      '',
      '| 标识 | 名称 | 来源 |',
      '|---|---|---|',
      '| 001 | 示例 | 同步 |',
      '',
      '## 数据关系',
      '',
      '```mermaid',
      'flowchart LR',
      'A["主账户"] --> B["查询范围"]',
      'B --> C["资源明细"]',
      'D["授权范围"] --> C',
      '```',
      '',
      '### 第三节',
      '',
      '正文段落。',
    ].join('\n'),
  )
  run(bin, [resolve(process.argv[2] || sample)])
} finally {
  rmSync(dir, { recursive: true, force: true })
}
