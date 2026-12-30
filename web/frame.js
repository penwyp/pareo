import { retrySource } from '../shared/repair.mjs'
import { ranks, align } from '../shared/ranks.mjs'
const box = document.getElementById('measure')
let seq = 0
function config(theme) {
  const dark = theme === 'ink'
  const original = theme === 'original'
  const palette = dark
    ? ['#203e42', '#e2f4ee', '#669c9a', '#a1bcbc', '#172328']
    : theme === 'blue'
      ? ['#eaf1ff', '#102952', '#557cc5', '#5070a4', '#fff']
      : ['#e6f3ef', '#173937', '#4c8e80', '#526d72', '#fff']
  const [
    primaryColor,
    primaryTextColor,
    primaryBorderColor,
    lineColor,
    edgeLabelBackground,
  ] = palette
  return {
    startOnLoad: false,
    securityLevel: 'strict',
    suppressErrorRendering: true,
    theme: original ? 'default' : dark ? 'dark' : 'base',
    fontFamily: '-apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif',
    themeVariables: original
      ? {}
      : {
          fontSize: '16px',
          primaryColor,
          primaryTextColor,
          primaryBorderColor,
          lineColor,
          edgeLabelBackground,
          background: edgeLabelBackground,
          secondaryColor: primaryColor,
          tertiaryColor: primaryColor,
        },
    flowchart: {
      useMaxWidth: false,
      rankSpacing: 42,
      nodeSpacing: 44,
      padding: 14,
      wrappingWidth: 240,
    },
  }
}
async function model(src) {
  const { db } = await mermaid.mermaidAPI.getDiagramFromText(src)
  const nodes = Array.from(db.getVertices().values(), (n) => [
    n.id,
    n.text,
    n.type,
    n.classes,
  ])
  const edges = db.getEdges().map((e) => ({
    start: e.start,
    end: e.end,
    text: e.text,
    type: e.type,
    stroke: e.stroke,
    length: e.length,
  }))
  const sig = JSON.stringify([nodes, edges.map(({ length, ...e }) => e)])
  return {
    sig,
    edges,
    graph: db.getSubGraphs().length
      ? null
      : ranks(
          nodes.map((n) => n[0]),
          edges,
        ),
  }
}
async function svgFor(id, src) {
  if (!/^\s*sequenceDiagram\b/m.test(src)) return mermaid.render(id, src)
  // WebKit 的零宽空行没有字框，用同字体空格的行高，测量后立刻还原。
  const proto = SVGTextElement.prototype,
    measure = proto.getBBox
  proto.getBBox = function (...args) {
    const b = measure.apply(this, args)
    if (
      b.width ||
      b.height ||
      this.textContent !== '\u200b' ||
      !this.isConnected
    )
      return b
    const text = this.querySelector('tspan')?.firstChild || this.firstChild
    if (text?.nodeType !== Node.TEXT_NODE) return b
    const old = text.data
    try {
      text.data = '\u00a0'
      const rect = measure.apply(this, args)
      return new DOMRect(rect.x, rect.y, 0, rect.height)
    } finally {
      text.data = old
    }
  }
  try {
    return await mermaid.render(id, src)
  } finally {
    delete proto.getBBox
  }
}
async function render(src, info, tag) {
  const id = 'prg' + ++seq
  const { svg, diagramType } = await svgFor(id, src)
  box.innerHTML = svg
  const el = box.firstElementChild
  const vb = el.viewBox.baseVal
  const w = vb.width || el.getBoundingClientRect().width,
    h = vb.height || el.getBoundingClientRect().height
  if (!w || !h || diagramType === 'error') throw Error('图形没有可用的尺寸')
  el.setAttribute('width', w)
  el.setAttribute('height', h)
  el.style.maxWidth = 'none'
  if (!vb.width) el.setAttribute('viewBox', '0 0 ' + w + ' ' + h)
  // 类图端点的多重性标注有时只预留了字号高度，实际行高更高。
  for (const label of el.querySelectorAll('.edgeTerminals foreignObject')) {
    const height = label.firstElementChild?.scrollHeight || 0
    if (height > label.getBoundingClientRect().height)
      label.style.height = height + 'px'
  }
  const coords = new Map()
  const tracked = new Set(info?.graph?.groups.flat() || [])
  const vertical = /^\s*(?:flowchart|graph)\s+(?:TD|TB|BT)\b/m.test(src)
  for (const g of el.querySelectorAll('g.node')) {
    const key = g.id.replace(/^.*?flowchart-/, '').replace(/-\d+$/, '')
    g.dataset.node = key
    if (!tracked.has(key)) continue
    const rect = g.getBoundingClientRect()
    coords.set(
      key,
      vertical ? rect.top + rect.height / 2 : rect.left + rect.width / 2,
    )
  }
  let offset = 0
  for (const group of info?.graph?.groups || []) {
    const values = group.map((id) => coords.get(id))
    if (values.every(Number.isFinite))
      offset = Math.max(offset, Math.max(...values) - Math.min(...values))
  }
  const paths = new Map(
    info?.edges.map((e) => ['L_' + e.start + '_' + e.end, e]),
  )
  for (const p of el.querySelectorAll('path.flowchart-link')) {
    const edge = paths.get(p.dataset.id?.replace(/_\d+$/, ''))
    if (edge) {
      p.dataset.from = edge.start
      p.dataset.to = edge.end
    }
  }
  return { svg: el.outerHTML, w, h, tag, offset, kind: diagramType }
}
async function draw({ src, theme, layout, width }) {
  mermaid.initialize(config(theme))
  let info = null
  const flow = /^\s*(graph|flowchart)\s+(LR|TB|TD|BT|RL)\b/m.test(src)
  if (flow)
    try {
      info = await model(src)
    } catch {}
  let best = await render(src, info, '原向')
  if (layout === 'original' || !info?.graph) return best
  const score = (r) =>
    Math.max(0, (r.w * 0.875) / width - 1) * 100 +
    (r.offset > 2 ? 10000 : 0) +
    Math.min(6, r.h / 1300)
  const aligned =
    best.offset > 2 || best.w > width / 0.875
      ? align(src, info.edges, info.graph)
      : src
  const vertical = aligned.replace(/^(\s*(?:flowchart|graph)\s+)LR\b/m, '$1TD')
  const choices = new Set([aligned])
  if (best.w > width / 0.875) {
    choices.add(vertical)
    choices.add(
      aligned.replace(/^(\s*(?:flowchart|graph)\s+)(?:TD|TB)\b/m, '$1LR'),
    )
  }
  for (const code of choices) {
    if (code === src) continue
    try {
      if ((await model(code)).sig !== info.sig) continue
      const alt = await render(code, info, code !== aligned ? '纵向' : '原向')
      if (score(alt) < score(best)) {
        if (code !== aligned)
          alt.tag = /^\s*(?:flowchart|graph)\s+LR\b/m.test(code)
            ? '横向'
            : '纵向'
        best = alt
      }
    } catch {}
  }
  if (info.graph.groups.length && best.offset <= 2) best.tag += ' · 入口对齐'
  return best
}
export async function generate(options) {
  try {
    return await draw(options)
  } catch (original) {
    const src = retrySource(options.src)
    if (src === options.src || options.layout === 'original') throw original
    try {
      const result = await draw({ ...options, src })
      result.tag += ' · 兼容显示'
      return result
    } catch {
      throw original
    }
  }
}
if (parent !== window) {
  window.addEventListener('message', async (e) => {
    if (e.source !== parent || e.data?.cmd !== 'draw') return
    const { id } = e.data
    try {
      parent.postMessage({ id, result: await generate(e.data) }, '*')
    } catch (err) {
      parent.postMessage(
        { id, error: String(err.message || err).slice(0, 280) },
        '*',
      )
    } finally {
      box.replaceChildren()
    }
  })
  parent.postMessage({ ready: true }, '*')
}
