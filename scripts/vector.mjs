import { build } from 'esbuild'
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
export async function vector(root, target) {
  mkdirSync(root + 'Helpers', { recursive: true })
  mkdirSync(root + 'Resources', { recursive: true })
  const bundle = await build({
    entryPoints: ['web/vector.js'],
    bundle: true,
    format: 'iife',
    target: 'safari17',
    minify: true,
    write: false,
  })
  const code =
    readFileSync('node_modules/mermaid/dist/mermaid.min.js', 'utf8') +
    '\n;' +
    bundle.outputFiles[0].text
  const html =
    readFileSync('web/frame.html', 'utf8')
      .split('<script')[0]
      .replace('script-src file:', "script-src 'unsafe-inline'") +
    '<script>' +
    code.replace(/<\/script/gi, '<\\/script') +
    '</script>'
  writeFileSync(root + 'Resources/vector.html', html)
  writeFileSync(
    root + 'Resources/engine.txt',
    createHash('sha256')
      .update(html)
      .update(readFileSync('mac/Render.swift'))
      .digest('hex'),
  )
  const tool = root + 'Helpers/PenReadRender'
  execFileSync(
    'swiftc',
    [
      '-O',
      '-parse-as-library',
      '-target',
      target + '-apple-macos14.0',
      'mac/Render.swift',
      '-o',
      tool,
    ],
    { stdio: 'inherit' },
  )
  execFileSync('codesign', ['--sign', '-', '--force', tool])
}
