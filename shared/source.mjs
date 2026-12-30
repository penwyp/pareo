// 仅分开 Mermaid 结束围栏与紧随的图片，保留普通代码块中的示例。
export function prepareSource(file, raw) {
  const lines = raw.replace(/^\uFEFF/, '').split(/\r?\n/)
  if (
    /\.(mmd|mermaid)$/i.test(file) &&
    !lines.some((line) => /^ {0,3}(`{3,}|~{3,})\s*mermaid\b/i.test(line))
  ) {
    return ['```mermaid', ...lines, '```'].join('\n')
  }
  let fence
  for (const [index, line] of lines.entries()) {
    const match = /^ {0,3}(`{3,}|~{3,})(.*)$/.exec(line)
    if (!match) continue
    const [, marker, tail] = match
    if (!fence) {
      fence = { index, marker, diagram: /^mermaid(?:\s|$)/i.test(tail.trim()) }
    } else if (marker.startsWith(fence.marker)) {
      if (fence.diagram && /^\s*!\[/.test(tail))
        lines[index] = marker + '\n' + tail
      else if (tail.trim()) continue
      fence = undefined
    }
  }
  if (fence?.diagram) {
    console.error(`pr: 第 ${fence.index + 1} 行的 Mermaid 块未闭合，保留源码`)
    lines[fence.index] = fence.marker + 'text'
  }
  return lines.join('\n')
}

export const isDiagram = (token) =>
  token.type === 'fence' && /^mermaid(?:\s|$)/i.test(token.info.trim())
export function documentSource(file, raw) {
  if (
    !file ||
    /\.(?:md|mdown|mkdn|mdx|markdown|rmd|qmd|mmd|mermaid)$/i.test(file) ||
    /^(?:\s*)(?:`{3,}|~{3,})\s*mermaid\b/im.test(raw)
  )
    return prepareSource(file, raw)
  const ext = file.split('/').pop().split('.').pop()
  const fence = '`'.repeat(
    Math.max(3, ...Array.from(raw.matchAll(/^`+/gm), (m) => m[0].length + 1)),
  )
  return [fence + (/^[\w-]+$/.test(ext) ? ext : 'text'), raw, fence].join('\n')
}
