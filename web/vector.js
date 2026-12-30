// 独立辅助进程仅排版一张图，将矢量图与节点坐标交给原生视图。
import { generate } from './frame.js'
window.vector = async (options) => {
  const result = await generate(options)
  const box = document.getElementById('measure')
  box.innerHTML = result.svg
  const svg = box.firstElementChild
  const scale = Math.min(1, 14000 / result.w, 14000 / result.h)
  svg.style.cssText +=
    ';display:block;max-width:none;width:' +
    result.w * scale +
    'px;height:' +
    result.h * scale +
    'px;overflow:visible'
  const origin = svg.getBoundingClientRect()
  let overflow = 0
  for (const obj of svg.querySelectorAll('foreignObject')) {
    if (!obj.textContent.trim()) continue
    const b = obj.getBoundingClientRect(),
      range = new Range()
    range.selectNodeContents(obj)
    const r = range.getBoundingClientRect()
    if (
      b.width &&
      b.height &&
      (b.left - r.left > 2 ||
        r.right - b.right > 2 ||
        b.top - r.top > 2 ||
        r.bottom - b.bottom > 2)
    )
      overflow++
  }
  const nodes = Array.from(svg.querySelectorAll('[data-node]'), (n) => {
    const r = n.getBoundingClientRect()
    return {
      id: n.dataset.node,
      label: n.textContent,
      x: (r.left - origin.left) / scale,
      y: (r.top - origin.top) / scale,
      w: r.width / scale,
      h: r.height / scale,
    }
  })
  const edges = Array.from(svg.querySelectorAll('path[data-from]'), (e) => [
    e.dataset.from,
    e.dataset.to,
  ])
  return JSON.stringify({
    w: result.w,
    h: result.h,
    scale,
    kind: result.kind,
    tag: result.tag,
    offset: result.offset,
    overflow,
    nodes,
    edges,
  })
}
