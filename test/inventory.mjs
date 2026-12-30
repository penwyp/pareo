// 只枚举本机文档。排除外接卷、工具副本、个人缓存和依赖，不跟随符号链接。
import { decode } from '../shared/decode.mjs'
import { spawnSync } from 'node:child_process'
import { homedir } from 'node:os'
import { resolve, join } from 'node:path'
import { readFileSync, writeFileSync, mkdirSync, existsSync } from 'node:fs'
const root = process.argv[2] ? resolve(process.argv[2]) : homedir()
const { status, stdout } = spawnSync(
  'rg',
  [
    '--files',
    '-0',
    '--no-ignore',
    '--hidden',
    '-g',
    '!.Trash',
    '-g',
    '!*.photoslibrary',
    '-g',
    '*.{md,MD,Md,markdown,mdown,mdx,mmd,mermaid,qmd,rmd,Rmd,mkdn,MARKDOWN,MMD}',
    '-g',
    '!**/{.git,node_modules,.venv,venv,vendor,__pycache__,.cache,.Trash,.npm,.pnpm-store,.rustup,.cargo,.gradle,.m2,.yarn,.nvm,.bun,Library,Applications,Volumes,*.app,*.framework,*.photoslibrary}/**',
    '.',
  ],
  {
    cwd: root,
    encoding: 'utf8',
    maxBuffer: 128 * 1024 * 1024,
    stdio: ['ignore', 'pipe', 'inherit'],
  },
)
if (status !== 0) throw new Error('枚举文档失败')
const paths = new Set(
  stdout
    .split('\0')
    .map((p) => p.replace(/^\.\//, ''))
    .filter(
      (p) =>
        p &&
        !p.startsWith('go/pkg/') &&
        (!p.startsWith('.') ||
          /^\.(workbuddy\/workspace|tsops_report|claude\/plans|codex\/plans|cursor\/plans|config\/magpie\/Library)\//.test(
            p,
          )),
    )
    .map((p) => join(root, p)),
)
if (process.argv[3]) {
  const baseline = readFileSync(process.argv[3], 'utf8')
    .trim()
    .split(/\r?\n/)
    .slice(1)
  const before = paths.size
  for (const line of baseline) {
    const name = join(homedir(), line.split('\t')[0])
    if (existsSync(name)) paths.add(name)
  }
  console.log('补录上轮文件', paths.size - before)
}
const files = [],
  graphs = [],
  issues = []
for (const f of paths)
  try {
    const raw = decode(readFileSync(f))
    if (raw.includes('\0')) {
      issues.push([f, '非文本'])
      continue
    }
    files.push(f)
    if (
      /\.(mmd|mermaid)$/i.test(f) ||
      /^(?:[ \t>]*)(?:`{3,}|~{3,})\s*mermaid\b/im.test(raw)
    )
      graphs.push(f)
  } catch (e) {
    issues.push([f, e.code])
  }
mkdirSync('.evidence', { recursive: true, mode: 0o700 })
const inGraphList = new Set(graphs)
const plain = files.filter((file) => !inGraphList.has(file))
for (const [name, data] of Object.entries({ files, graphs, plain, issues }))
  writeFileSync('.evidence/' + name + '.json', JSON.stringify(data), {
    mode: 0o600,
  })
console.log({
  files: files.length,
  graphs: graphs.length,
  issues: issues.length,
})
