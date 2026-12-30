// 仅当 Mermaid 拒绝原文时尝试。只处理标签转义、保留字和独立多余的闭括号。
// 不推断缺失的节点、连线或章节引用，阅读器明确标示重试结果。
export function retrySource(source) {
  if (/^sequenceDiagram\b/.test(source))
    return source.replace(
      /^(\s*[^:;\n]+-+>>?[^:;\n]+:.*?);(?=\s+[^;\n]*[^\x00-\x7f\n])(?![^;\n]*->)/gm,
      '$1#59;',
    )
  if (!/^(?:graph|flowchart)\s+(?:TB|TD|BT|LR|RL)\b/.test(source)) return source
  let text = source
  if (!text.includes('{') && /\n\s*class [^\n]+\n\s*}$/.test(text))
    text = text.replace(/\n\s*}$/, '')
  if (/^\s*classDef graph\s/m.test(text) && !text.includes('prGraphStyle'))
    text = text
      .replace(/^(\s*classDef )graph\b/gm, '$1prGraphStyle')
      .replace(/:::graph\b/g, ':::prGraphStyle')
      .replace(/^(\s*class [\w,]+ )graph\b/gm, '$1prGraphStyle')
  const quote = (value) => {
    if (value.startsWith('"') && value.endsWith('"'))
      return '"' + value.slice(1, -1).replaceAll('"', '#quot;') + '"'
    if (!/[()\[\]|]/.test(value) || /-->|==>|-\.->|"/.test(value)) return value
    return '"' + value + '"'
  }
  return text
    .split('\n')
    .map((line) => {
      if (/^\s*(%%|class|style|click|linkStyle)/.test(line)) return line
      if (/\[.*\([^()]+,[^()]+\]\]/.test(line))
        return line.replace(
          /(\w+\[)([^\[\]"]*\([^()\[\]"]+,[^()\[\]"]+\])\]/g,
          '$1"$2"]',
        )
      return line
        .replace(
          /(\b[\w-]+[ \t]*\[)((?![\[(\\/])(?:[^\[\]]|\[[^\[\]]*\])+)\]/g,
          (_, start, s) => start + quote(s) + ']',
        )
        .replace(
          /(\b[\w-]+\{)([^{}]+)\}/g,
          (_, start, s) => start + quote(s) + '}',
        )
        .replace(
          /(-->|==>|-\.->)\s*\|([^|\n]+)\|/g,
          (_, edge, s) => edge + '|' + quote(s) + '|',
        )
    })
    .join('\n')
}
