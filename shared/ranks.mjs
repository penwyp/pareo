// 仅对无环图返回最长路径层级。独立来源共用第零层，回边没有无歧义的层级。
export function ranks(ids, edges) {
  const next = new Map(ids.map((id) => [id, []])),
    degree = new Map(ids.map((id) => [id, 0]))
  for (const { start, end } of edges) {
    if (!next.has(start) || !next.has(end)) return
    next.get(start).push(end)
    degree.set(end, degree.get(end) + 1)
  }
  const roots = ids.filter((id) => degree.get(id) === 0 && next.get(id).length)
  const queue = ids.filter((id) => !degree.get(id)),
    depth = new Map(queue.map((id) => [id, 0]))
  const sources = new Map(
    ids.map((id) => [id, new Set(roots.includes(id) ? [id] : [])]),
  )
  for (const id of queue)
    for (const target of next.get(id)) {
      for (const root of sources.get(id)) sources.get(target).add(root)
      depth.set(target, Math.max(depth.get(target) || 0, depth.get(id) + 1))
      degree.set(target, degree.get(target) - 1)
      if (!degree.get(target)) queue.push(target)
    }
  if (queue.length !== ids.length) return
  const groups = [
    ...new Set(
      [...sources.values()]
        .filter((s) => s.size > 1)
        .map((s) => JSON.stringify([...s].sort())),
    ),
  ].map((s) => JSON.parse(s))
  return { depth, groups }
}

// 只修改在源码中能唯一定位的普通实线和虚线，复杂语法交给原生布局。
export function align(code, edges, graph) {
  if (!graph?.groups.length) return code
  const rows = code.split('\n')
  for (const { start, end, length } of edges) {
    const span = graph.depth.get(end) - graph.depth.get(start)
    if (
      span < 2 ||
      span > 10 ||
      length > 1 ||
      !/^\w+$/.test(start) ||
      !/^\w+$/.test(end)
    )
      continue
    const expr = new RegExp(
      '^(\\s*' +
        start +
        '(?:\\[.*?\\]|\\(.*?\\)|\\{.*?\\})?\\s*)(-->|-\\.->)(\\s*(?:\\|[^|]*\\|\\s*)?' +
        end +
        '(?:\\[.*\\]|\\(.*\\)|\\{.*\\})?\\s*;?\\s*)$',
    )
    const found = rows.filter((l) => expr.test(l))
    if (!found.length) {
      // 虚线边的标签也可以位于两段线型之间。
      const dotted = new RegExp(
        '^(\\s*' +
          start +
          '(?:\\[.*?\\])?\\s*-\\.[^|<>]+?)\\.->(\\s*' +
          end +
          '(?:\\[.*\\])?\\s*;?\\s*)$',
      )
      const candidates = rows.filter((l) => dotted.test(l))
      if (candidates.length === 1) {
        const idx = rows.indexOf(candidates[0])
        rows[idx] = rows[idx].replace(
          dotted,
          (_, a, b) => a + '.'.repeat(span) + '->' + b,
        )
      }
      continue
    }
    if (found.length !== 1) continue
    const n = rows.indexOf(found[0])
    rows[n] = rows[n].replace(
      expr,
      (_, a, op, b) =>
        a +
        (op === '-->'
          ? '-'.repeat(span + 1) + '>'
          : '-' + '.'.repeat(span) + '->') +
        b,
    )
  }
  return rows.join('\n')
}
