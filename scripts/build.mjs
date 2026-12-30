import { vector } from './vector.mjs'
import { build } from 'esbuild'
import {
  readFileSync,
  writeFileSync,
  copyFileSync,
  mkdirSync,
  rmSync,
} from 'node:fs'
import { execFileSync } from 'node:child_process'
const assets = 'dist/assets/'
mkdirSync(assets, { recursive: true })
await build({
  entryPoints: ['web/ui.js', 'web/frame.js'],
  bundle: true,
  outdir: assets,
  format: 'iife',
  target: 'safari17',
  minify: true,
})
copyFileSync('web/reader.css', assets + 'reader.css')
copyFileSync('web/index.html', 'dist/index.html')
const inline = (name) =>
  readFileSync(name, 'utf8').replace(/<\/script/gi, '<\\/script')
const frame = readFileSync('web/frame.html', 'utf8')
  .replace('script-src file:', "script-src 'unsafe-inline'")
  .replace(
    /<script src="(.*?)"><\/script>/g,
    (_, name) =>
      '<script>' +
      inline(
        name === 'frame.js'
          ? assets + name
          : 'node_modules/mermaid/dist/mermaid.min.js',
      ) +
      '</script>',
  )
writeFileSync(assets + 'frame.html', frame)
if (!process.argv.includes('--web')) {
  const app = 'build/PenRead.app',
    root = app + '/Contents/'
  rmSync(app, { force: true, recursive: true })
  mkdirSync(root + 'MacOS', { recursive: true })
  copyFileSync('mac/Info.plist', root + 'Info.plist')
  const run = (cmd, args) => execFileSync(cmd, args, { stdio: 'inherit' })
  const target = process.arch === 'arm64' ? 'arm64' : 'x86_64'
  await vector(root, target)
  run('swiftc', [
    '-O',
    '-whole-module-optimization',
    '-target',
    target + '-apple-macos14.0',
    '-import-objc-header',
    'mac/cmark.h',
    '-lcmark-gfm',
    'mac/main.swift',
    'mac/Shell.swift',
    'mac/Reader.swift',
    'mac/Typeset.swift',
    'mac/Document.swift',
    'mac/DiagramView.swift',
    'mac/DiagramCache.swift',
    '-o',
    root + 'MacOS/PenRead',
  ])
  run('swift', ['mac/icon.swift'])
  run('iconutil', [
    '-c',
    'icns',
    '-o',
    root + 'Resources/PenRead.icns',
    'build/PenRead.iconset',
  ])
  run('codesign', ['--sign', '-', '--force', app])
  run('codesign', ['--verify', '--strict', app])
}
