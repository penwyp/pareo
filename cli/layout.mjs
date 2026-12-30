import stringWidth from 'string-width'
import { renderMermaidASCII } from '@zombie-mermaid/ascii-renderer'

function render(code) {
  return renderMermaidASCII(code, {
    colorMode: 'none',
    paddingX: 3,
    paddingY: 3,
    boxBorderPadding: 0,
  })
    .split('\n')
    .map((row) => row.trimEnd())
}

// 字符引擎会覆盖同一坐标上的多个系列，逐系列绘制并保留精确数值。
function draw(code) {
  if (!/^\s*xychart(?:-beta)?\b/m.test(code)) return render(code)
  const rows = code.split('\n')
  const series = rows.filter((row) => /^\s*(bar|line)\s+/.test(row))
  if (!series.some((row) => /^\s*(bar|line)\s+"/.test(row))) return render(code)
  const axes = rows.filter((row) => !series.includes(row))
  return series.flatMap((row, index) => {
    const [, kind, name, values] = row.match(
      /^\s*(bar|line)\s+(?:"([^"]*)"\s*)?(\[.*\])\s*$/,
    )
    return [
      name || `系列 ${index + 1}`,
      values,
      ...render([...axes, kind + ' ' + values].join('\n')),
      '',
    ]
  })
}

// 只处理无子图、单一定义的矩形节点，避免改变子图归属或覆盖重复定义。
function declareEarly(code) {
  if (/^\s*subgraph\b/m.test(code)) return code
  const nodes = [...code.matchAll(/\b([A-Za-z_]\w*)\["[^"\n]*"\]/g)]
  const declarations = nodes.filter(
    ({ 1: id, index }) =>
      nodes.filter((node) => node[1] === id).length === 1 &&
      new RegExp(
        '(?:-->|-\\.->|==>|---)\\s*(?:\\|[^|\\n]*\\|\\s*)?' +
          id +
          '(?=\\s|;|$)',
      ).test(code.slice(0, index).trimEnd()),
  )
  if (!declarations.length) return code
  return code.replace(/^(\s*(?:flowchart|graph)\s+\w+)[ \t]*$/m, (header) =>
    [header, ...declarations.map((node) => node[0])].join('\n'),
  )
}

const clean = (s) => s.replace(/[\s│─┆┄┼├┤┬┴]/gu, '')

// 数百条边的自动生成图在终端无法同时纵览和读字。只在每行均无歧义时按起点分组。
function adjacency(code) {
  const names = new Map(),
    links = new Map(),
    connected = new Set()
  let count = 0
  for (const line of code
    .split('\n')
    .map((l) => l.trim())
    .filter(Boolean)) {
    if (/^(?:graph|flowchart) (LR|TD|TB|BT|RL)$/.test(line)) continue
    const node = /^(\w+)\["([^"]+)"\]$/.exec(line)
    if (node) {
      if (names.has(node[1])) return
      names.set(node[1], node[2].replace(/<br\s*\/?>/gi, ' · '))
      continue
    }
    const edge = /^(\w+)\s+(-->|-\.[^.]*\.->)\s+(\w+)$/.exec(line)
    if (!edge) return
    const [, start, arrow, end] = edge
    if (!links.has(start)) links.set(start, [])
    links.get(start).push([arrow, end])
    connected.add(start)
    connected.add(end)
    count++
  }
  if (count <= 100 || [...connected].some((id) => !names.has(id))) return
  const art = [
    '按起点分组 · ' +
      names.size +
      ' 个节点 · ' +
      count +
      ' 条边 · pr --app 可查看整图',
  ]
  const label = (id) => names.get(id) + '  [' + id + ']'
  for (const [from, edges] of links) {
    art.push('', label(from))
    for (const [i, [op, to]] of edges.entries()) {
      const line = op === '-->' ? '──▶' : '┄ ' + op.slice(2, -3).trim() + ' ┄▶'
      art.push(
        '  ' + (i === edges.length - 1 ? '└' : '├') + line + ' ' + label(to),
      )
    }
  }
  for (const id of names.keys()) if (!connected.has(id)) art.push('', label(id))
  return {
    art,
    width: Math.max(...art.map((t) => stringWidth(t))),
    missing: 0,
    unmatched: [],
    grouped: true,
  }
}

export function chooseLayout(code, available) {
  const flow = /^\s*(?:flowchart|graph)\s+/m.test(code)
  const labels = flow
    ? [
        ...code.matchAll(
          /\["([^"\n]+)"\]|(?:-->|---|-\.->|==>)\s*\|([^|\n]+)\|/g,
        ),
      ]
        .flatMap((m) =>
          (m[1] || m[2]).replace(/^"|"$/g, '').split(/<br\s*\/?>/i),
        )
        .map(clean)
        .filter((s) => s.length >= 3 && !/[<>&{}`]/.test(s))
    : []
  function layout(input) {
    const art = draw(input)
    if (!art.join('').trim()) throw new Error('空图')
    const text = art.map(clean).join('\n')
    const unmatched = labels.filter((label) => !text.includes(label))
    return {
      art,
      width: Math.max(...art.map((row) => stringWidth(row))),
      missing: unmatched.length,
      unmatched,
    }
  }
  // 多层子图的横向寻路代价很高，先试纵排。超大拓扑保留作者方向。
  const edges = flow ? (code.match(/-->|-\.->|==>/g) || []).length : 0
  const huge = edges > 100
  if (huge) {
    const grouped = adjacency(code)
    if (grouped) return grouped
  }
  const first =
    !huge && edges >= 6 && /^\s*subgraph\b/m.test(code)
      ? code.replace(/^(\s*(?:flowchart|graph)\s+)LR\b/im, '$1TD')
      : code
  let best
  try {
    best = layout(first)
  } catch (e) {
    if (first === code) throw e
    best = layout(code)
  }
  if (!flow) return best
  const early = best.missing ? declareEarly(code) : code
  for (const input of new Set([code, early])) {
    const vertical = input.replace(
      /^(\s*(?:flowchart|graph)\s+)(?:LR|RL)\b/im,
      '$1TD',
    )
    for (const candidate of new Set([input, vertical])) {
      if (
        candidate === first ||
        (huge && candidate !== input) ||
        (first !== code && !best.missing) ||
        (!best.missing && best.width <= available)
      )
        continue
      try {
        const alt = layout(candidate)
        if (
          alt.missing < best.missing ||
          (alt.missing === best.missing && alt.width < best.width)
        )
          best = alt
      } catch {
        // 备选布局失败时保留已经生成的图。
      }
    }
  }
  // 展示原声明或原连线，避免从残缺的字符图猜测分支含义。
  if (best.missing) {
    const lines = code
      .split('\n')
      .filter((row) =>
        best.unmatched.some((label) => clean(row).includes(label)),
      )
    best.art.push(
      '',
      '以下文字可能显示不全，请用 pr --web 核对',
      ...lines.map((row) => row.trim()),
    )
    best.width = Math.max(...best.art.map((row) => stringWidth(row)))
  }
  return best
}
