import { enqueue } from './engine.js'
const $ = (s) => document.querySelector(s)
const side = $('aside'),
  divider = $('#divider'),
  main = $('main')
const state = new WeakMap()
const graphCSS = `
:host{display:block;font:16px/1.6 -apple-system,sans-serif;overflow-wrap:normal;letter-spacing:normal;color-scheme:light}
svg{display:block;margin:auto;height:auto;max-width:none!important}
p{margin:0}.edgeLabel p{text-wrap:balance}
.matched,.matched *{background:#ffd878!important;color:#201c13!important;fill:#bb6715!important;font-weight:600}
g.node{cursor:pointer}g.node rect.basic{rx:6px}
g.node:hover .label-container,g.node.chosen .label-container{stroke-width:3px!important;stroke:#ce8424!important}
.fade{opacity:.2}path.on{stroke-width:3px!important;stroke:#c67822!important}
`
function trace(root, key) {
  const edges = [...root.querySelectorAll('path[data-from]')]
  const nodes = new Set([key]),
    active = new Set()
  for (const [from, to] of [
    ['from', 'to'],
    ['to', 'from'],
  ]) {
    const seen = new Set([key])
    for (const n of seen)
      for (const link of edges)
        if (link.dataset[from] === n) {
          active.add(link.dataset.id)
          seen.add(link.dataset[to])
          nodes.add(link.dataset[to])
        }
  }
  for (const n of root.querySelectorAll('[data-node]')) {
    n.classList.toggle('fade', !!key && !nodes.has(n.dataset.node))
    n.classList.toggle('chosen', n.dataset.node === key)
  }
  for (const e of root.querySelectorAll('[data-id]')) {
    e.classList.toggle('fade', !!key && !active.has(e.dataset.id))
    e.classList.toggle('on', !!key && active.has(e.dataset.id))
  }
}
function size(fig) {
  const s = state.get(fig),
    canvas = fig.querySelector('.canvas'),
    svg = canvas.shadowRoot?.querySelector('svg')
  if (!svg || !s.result) return
  let { w, h } = s.result
  const fit = Math.min((canvas.clientWidth - 34) / w, 1)
  let scale = s.zoom === 'fit' ? fit : (s.zoom ?? Math.max(0.875, fit))
  scale = Math.max(0.03, scale)
  svg.style.width = w * scale + 'px'
  svg.style.height = h * scale + 'px'
  fig.querySelector('[data-do=fit]').textContent = Math.round(scale * 100) + '%'
  s.scale = scale
}
function install(fig, item) {
  const s = state.get(fig)
  const canvas = fig.querySelector('.canvas')
  canvas.dataset.palette = s.palette
  const shadow = canvas.shadowRoot || canvas.attachShadow({ mode: 'open' })
  const style = document.createElement('style')
  style.textContent = graphCSS
  // 在无脚本的模板中清理 SVG，再用 Shadow DOM 隔开 Mermaid 生成的样式。
  const template = document.createElement('template')
  template.innerHTML = item.svg
  const svg = template.content.querySelector('svg')
  if (!svg) throw Error('未能生成 SVG')
  for (const el of svg.querySelectorAll(
    'script,iframe,embed,object,link,form,audio,video,image,base,meta,animate,set',
  ))
    el.remove()
  for (const el of [svg, ...svg.querySelectorAll('*')]) {
    for (const a of [...el.attributes]) {
      if (
        /^on/i.test(a.name) ||
        (/href|^src$/i.test(a.name) && !a.value.startsWith('#'))
      )
        el.removeAttribute(a.name)
    }
  }
  shadow.replaceChildren(style, svg)
  s.result = item
  fig.querySelector('.kind').textContent = item.kind.replace(/-v2$/, '')
  fig.querySelector('.tag').textContent = item.tag
  fig.dataset.status = 'ok'
  fig.dataset.offset = String(Math.round(item.offset))
  const tracks = svg.querySelector('path[data-from]')
  if (tracks) {
    svg.onclick = (e) => {
      const key = e.target.closest('[data-node]')?.dataset.node
      s.selected = key === s.selected ? null : key
      trace(svg, s.selected)
    }
    if (s.selected) trace(svg, s.selected)
  } else style.textContent += 'g.node{cursor:auto}'
  size(fig)
}
function show(fig) {
  const s = state.get(fig),
    canvas = fig.querySelector('.canvas')
  canvas.hidden = s.source || s.failed
  fig.querySelector('.source').hidden = !canvas.hidden
  fig
    .querySelector('[data-do=source]')
    .setAttribute('aria-pressed', String(canvas.hidden))
  if (!canvas.hidden) size(fig)
}
function palette(pref) {
  return pref.palette === 'auto'
    ? document.documentElement.dataset.skin === 'dark'
      ? 'ink'
      : 'jade'
    : pref.palette
}
export function draw(fig, force = false) {
  const s = state.get(fig)
  if (!s || !fig.isConnected) return
  s.visible = true
  const width = Math.max(180, Math.floor((fig.clientWidth - 34) / 32) * 32)
  const theme = palette(s.pref),
    layout = s.layout || s.pref.layout
  const key = theme + layout + width
  if (!force && s.key === key) return s.task
  s.key = key
  s.palette = theme
  const ticket = ++s.ticket
  fig.dataset.status = 'pending'
  const warning = fig.querySelector('.warning')
  const valid = () => s.ticket === ticket && fig.isConnected
  s.task = enqueue({ src: s.code, theme, layout, width }, valid)
    .then((item) => {
      if (!valid() || !item) return
      const top = fig.getBoundingClientRect(),
        height = fig.offsetHeight
      warning.hidden = true
      warning.textContent = ''
      s.failed = false
      install(fig, item)
      show(fig)
      if (main.contains(fig) && top.bottom <= 48)
        main.scrollTop += fig.offsetHeight - height
    })
    .catch((error) => {
      if (!valid()) return
      s.failed = true
      fig.dataset.status = 'error'
      warning.textContent = error.message
      warning.hidden = false
      fig.querySelector('.tag').textContent =
        '第 ' + fig.dataset.line + ' 行 · 已保留原文'
      show(fig)
    })
  return s.task
}
const near = new IntersectionObserver(
  (entries) => {
    for (const e of entries) if (e.isIntersecting) draw(e.target)
  },
  { rootMargin: '850px 0px' },
)
const resize = new ResizeObserver((entries) => {
  for (const { target } of entries) {
    const s = state.get(target)
    if (!s?.visible) continue
    size(target)
    clearTimeout(s.timer)
    s.timer = setTimeout(() => {
      if (!s.zoom && target.isConnected) draw(target)
    }, 200)
  }
})
let full = null,
  pinned = null
function pin(fig) {
  if (full) expand(full)
  if (pinned) {
    const prev = pinned.fig
    pinned.slot.replaceWith(prev)
    prev.querySelector('[data-do=pin]').setAttribute('aria-pressed', 'false')
    side.hidden = divider.hidden = true
    pinned = null
    if (prev === fig) return
  }
  const slot = document.createElement('button')
  slot.className = 'placeholder'
  slot.textContent = '图已固定 · 点击放回正文'
  slot.onclick = () => pin(fig)
  fig.replaceWith(slot)
  side.hidden = divider.hidden = false
  side.append(fig)
  pinned = { fig, slot }
  fig.querySelector('[data-do=pin]').setAttribute('aria-pressed', 'true')
}
function expand(fig) {
  if (full) {
    const old = full
    old.classList.remove('full')
    full = null
    old.querySelector('[data-do=expand]').setAttribute('aria-pressed', 'false')
    if (old === fig) return
  }
  fig.classList.add('full')
  full = fig
  fig.querySelector('[data-do=expand]').setAttribute('aria-pressed', 'true')
}
export function exitFull() {
  if (full) {
    expand(full)
    return true
  }
}
export function release() {
  const wasPinned = pinned?.fig,
    wasFull = full
  exitFull()
  if (pinned) pin(pinned.fig)
  near.disconnect()
  resize.disconnect()
  return () => {
    if (wasPinned?.isConnected) pin(wasPinned)
    if (wasFull?.isConnected) expand(wasFull)
  }
}
export function refreshGraphs() {
  for (const fig of document.querySelectorAll('figure'))
    if (state.get(fig)?.visible) draw(fig, true)
}
export function bind(fig, code, pref, copy) {
  if (state.has(fig)) {
    const existing = state.get(fig)
    if (fig.dataset.status === 'pending') existing.key = null
    near.observe(fig)
    resize.observe(fig)
    return
  }
  const s = { code, pref, ticket: 0, zoom: null, scale: 1 }
  state.set(fig, s)
  fig.querySelector('.source').textContent = code
  const canvas = fig.querySelector('.canvas')
  const zoom = (factor) => {
    s.zoom = Math.min(4, Math.max(0.15, s.scale * factor))
    size(fig)
  }
  fig.onclick = (e) => {
    const button = e.target.closest('button')
    switch (button?.dataset.do) {
      case 'expand':
        expand(fig)
        break
      case 'pin':
        pin(fig)
        break
      case 'copy':
        copy(code)
        break
      case 'fit':
        s.zoom = s.zoom === 'fit' ? null : 'fit'
        size(fig)
        break
      case 'minus':
        zoom(1 / 1.2)
        break
      case 'plus':
        zoom(1.2)
        break
      case 'source':
        if (s.failed) {
          s.source = false
          draw(fig, true)
        } else {
          s.source = !s.source
          show(fig)
        }
        break
      case 'layout':
        s.layout = (s.layout || pref.layout) === 'read' ? 'original' : 'read'
        s.zoom = null
        draw(fig, true)
        button.setAttribute('aria-pressed', String(s.layout === 'original'))
        break
    }
  }
  canvas.addEventListener(
    'wheel',
    (e) => {
      if (e.ctrlKey || e.metaKey) {
        e.preventDefault()
        zoom(Math.exp(-e.deltaY * 0.01))
      }
    },
    { passive: false },
  )
  let drag
  canvas.onpointerdown = (e) => {
    if (e.button === 0 && !e.composedPath().some((x) => x.dataset?.node))
      drag = [e.clientX + canvas.scrollLeft, e.clientY + canvas.scrollTop]
  }
  canvas.onpointermove = (e) => {
    if (!e.buttons) {
      drag = null
      return
    }
    if (drag) {
      canvas.setPointerCapture(e.pointerId)
      canvas.scrollTo(drag[0] - e.clientX, drag[1] - e.clientY)
    }
  }
  canvas.onpointerup = () => (drag = null)
  near.observe(fig)
  resize.observe(fig)
}
divider.onpointerdown = (e) => divider.setPointerCapture(e.pointerId)
divider.onpointermove = (e) => {
  if (divider.hasPointerCapture(e.pointerId))
    document.documentElement.style.setProperty(
      '--aside',
      Math.max(25, Math.min(65, 100 - (100 * e.clientX) / innerWidth)) + '%',
    )
}
