import MarkdownIt from 'markdown-it'
import hljs from 'highlight.js/lib/common'
import {
  createIcons,
  PanelLeft,
  ArrowLeft,
  FolderOpen,
  Search,
  SlidersHorizontal,
  ChevronUp,
  ChevronDown,
  X,
  Minus,
  Plus,
  Copy,
  Pin,
  Expand,
  CodeXml,
  Waypoints,
} from 'lucide'
import { documentSource, isDiagram } from '../shared/source.mjs'
import { bind, draw, release, refreshGraphs, exitFull } from './graphs.js'
const icons = {
  PanelLeft,
  ArrowLeft,
  FolderOpen,
  Search,
  SlidersHorizontal,
  ChevronUp,
  ChevronDown,
  X,
  Minus,
  Plus,
  Copy,
  Pin,
  Expand,
  CodeXml,
  Waypoints,
}
const $ = (s) => document.querySelector(s),
  $$ = (s) => Array.from(document.querySelectorAll(s))
const article = $('article'),
  main = $('main'),
  outline = $('#outline'),
  nav = $('nav'),
  finder = $('#finder'),
  prefs = $('#prefs'),
  search = $('input')
for (const b of document.querySelectorAll('button[data-i]')) {
  const i = document.createElement('i')
  i.dataset.i = b.dataset.i
  delete b.dataset.i
  b.append(i)
}
const bridge = window.webkit?.messageHandlers?.penread
const post = (op, value = '') => bridge?.postMessage({ op, value })
let file = '',
  headings = [],
  timer,
  revision = 0
const pref = {
  skin: 'auto',
  palette: 'auto',
  layout: 'read',
  measure: '760px',
  font: 16,
}
try {
  Object.assign(pref, JSON.parse(localStorage.penread || '{}'))
} catch {}
const mq = matchMedia('(prefers-color-scheme: dark)')
function appearance() {
  const root = document.documentElement
  root.dataset.skin =
    pref.skin === 'auto' ? (mq.matches ? 'dark' : 'light') : pref.skin
  root.style.setProperty('--font', pref.font + 'px')
  root.style.setProperty('--measure', pref.measure)
  $('output').textContent = pref.font + ' px'
  for (const input of $$('select')) input.value = pref[input.id]
  refreshGraphs()
}
function save() {
  try {
    localStorage.penread = JSON.stringify(pref)
  } catch {}
  appearance()
}
mq.onchange = appearance
prefs.onchange = (e) => {
  pref[e.target.id] = e.target.value
  save()
}
function notify(msg) {
  clearTimeout(timer)
  $('#notice').textContent = msg
  $('#notice').hidden = false
  timer = setTimeout(() => ($('#notice').hidden = true), 2300)
}
async function copy(s) {
  if (bridge) post('copy', s)
  else
    try {
      await navigator.clipboard.writeText(s)
    } catch {
      return notify('请选中文字复制')
    }
  notify('已复制')
}
const md = new MarkdownIt({
  html: false,
  linkify: false,
  highlight: (s, lang) =>
    lang && s.length < 90000 && hljs.getLanguage(lang)
      ? hljs.highlight(s, { language: lang, ignoreIllegals: true }).value
      : '',
})
const escape = md.utils.escapeHtml
const original = md.renderer.rules.fence
const btn = (id, icon, title) =>
  '<button data-do="' +
  id +
  '" title="' +
  title +
  '" aria-label="' +
  title +
  '">' +
  (icon ? '<i data-i="' + icon + '"></i>' : title) +
  '</button>'
const copyButton = btn('copy', 'Copy', '复制源码')
md.renderer.rules.fence = (tokens, i, opt, env, self) => {
  const t = tokens[i]
  if (!isDiagram(t) && env.large)
    return (
      '<div class="code"><pre><code>' +
      escape(t.content) +
      '</code></pre></div>'
    )
  if (!isDiagram(t))
    return (
      '<div class="code"><div class="bar">' +
      escape(t.info.split(/\s/)[0]) +
      '<span class="spacer"></span>' +
      copyButton +
      '</div>' +
      original(tokens, i, opt, env, self) +
      '</div>'
    )
  const index = env.graphs.push(t.content.trim()) - 1
  return (
    '<figure data-index="' +
    index +
    '" data-line="' +
    (t.map[0] + 1) +
    '"><div class="bar"><span class="kind">Mermaid</span><span class="tag">排版中</span><span class="spacer"></span>' +
    btn('layout', 'Waypoints', '原向 / 自动布局') +
    btn('minus', 'Minus', '缩小') +
    btn('fit', '', '适宽') +
    btn('plus', 'Plus', '放大') +
    btn('source', 'CodeXml', '查看源码 / 重试') +
    copyButton +
    btn('pin', 'Pin', '固定图形') +
    btn('expand', 'Expand', '全屏 / 返回') +
    '</div><div class="warning" hidden></div><div class="canvas"></div><pre class="source" hidden></pre></figure>'
  )
}
md.renderer.rules.table_open = () => '<div class="table"><table>'
md.renderer.rules.table_close = () => '</table></div>'
function relative(url) {
  if (/^[a-z][\w+.-]*:|^\/\//i.test(url)) return ''
  const base = new URL('file:///')
  base.pathname = file
  return new URL(url, base)
}
md.renderer.rules.image = (tokens, i) => {
  const src = tokens[i].attrGet('src'),
    alt = escape(tokens[i].content)
  const local = relative(src)
  if (!local || !file.startsWith('/')) return alt
  const url = bridge ? 'penread-image://local' + local.pathname : local.href
  return '<img loading="lazy" src="' + escape(url) + '" alt="' + alt + '">'
}
function slug(s) {
  return s
    .trim()
    .toLowerCase()
    .replace(/[^\p{Letter}\p{Number}_\-\s]/gu, '')
    .replace(/\s+/g, '-')
}
function navigate(hash) {
  let target
  try {
    const id = decodeURIComponent(hash.replace(/^#/, ''))
    target = headings.find((h) => h.id === id || slug(h.textContent) === id)
  } catch {}
  if (target && article.contains(target)) target.scrollIntoView()
  else if (hash) notify('未找到目标章节')
}
function progress() {
  let lo = 0,
    hi = headings.length
  while (lo < hi) {
    const mid = (lo + hi) >> 1
    if (headings[mid].offsetTop <= main.scrollTop + 115) lo = mid + 1
    else hi = mid
  }
  const h = headings[lo - 1]
  $('#current').textContent = h?.textContent || ''
  $('#progress').style.width =
    Math.min(
      100,
      (main.scrollTop / Math.max(1, main.scrollHeight - main.clientHeight)) *
        100,
    ) + '%'
  for (const a of outline.children)
    a.classList.toggle('active', a.dataset.id === h?.id)
}
let scheduled = false
main.onscroll = () => {
  if (!scheduled) {
    scheduled = true
    requestAnimationFrame(() => {
      progress()
      scheduled = false
    })
  }
}
function anchor() {
  const a = Array.from(article.children).find(
    (el) => el.getBoundingClientRect().bottom > 48,
  )
  return (
    a && { text: a.textContent.slice(0, 100), y: a.getBoundingClientRect().top }
  )
}
function load(data) {
  const rev = ++revision
  const start = performance.now()
  const same = file === data.file && !!file
  const keep = same ? anchor() : null
  file = data.file
  const restore = release()
  const prev = new Map()
  if (same)
    for (const fig of $$('figure')) {
      const key = fig.querySelector('.source').textContent
      if (!prev.has(key)) prev.set(key, [])
      prev.get(key).push(fig)
    }
  document.title = $('#path').textContent = file.split('/').pop() || 'PenRead'
  $('#path').title = file
  $('[data-action=back]').hidden = !data.canBack
  const env = { graphs: [] }
  if (data.theme && data.theme !== 'auto') {
    pref.skin = data.theme === 'ink' ? 'dark' : data.theme
    appearance()
  }
  const source = documentSource(file, data.raw)
  const large = source.length > 250000
  article.classList.toggle('long', large)
  env.large = large
  const html = md.render(source, env)
  article.innerHTML = html
  const ids = new Set(
    Array.from(document.querySelectorAll('[id]'), (el) => el.id),
  )
  headings = Array.from(article.querySelectorAll('h1,h2,h3,h4,h5,h6'))
  outline.replaceChildren()
  for (const h of headings) {
    let name = slug(h.textContent) || 'heading',
      i = 0
    while (ids.has(name)) name = slug(h.textContent) + '-' + ++i
    ids.add(name)
    h.id = name
    const b = document.createElement('button')
    b.textContent = h.textContent
    b.dataset.id = h.id
    b.style.paddingLeft = 8 + 12 * Math.max(0, Number(h.tagName[1]) - 2) + 'px'
    b.onclick = () => {
      h.scrollIntoView()
      if (innerWidth <= 760) nav.hidden = true
    }
    outline.append(b)
  }
  if (!headings.length) outline.textContent = '当前文件没有标题'
  for (const el of $$('article figure')) {
    const code = env.graphs[el.dataset.index]
    const old = prev.get(code)?.shift()
    if (old) {
      old.dataset.line = el.dataset.line
      el.replaceWith(old)
    }
    bind(old || el, code, pref, copy)
  }
  if (same) restore()
  for (const b of $$('article .code button'))
    b.onclick = () => copy(b.closest('.code').querySelector('pre').textContent)
  if (!article.children.length)
    article.textContent = data.raw.trim() || '空文档'
  createIcons({ icons, nameAttr: 'data-i' })
  if (!same) {
    main.scrollTop = data.scroll || 0
    clearSearch()
  }
  if (keep) {
    const match = Array.from(article.children).find(
      (e) => e.textContent.slice(0, 100) === keep.text,
    )
    if (match) main.scrollTop += match.getBoundingClientRect().top - keep.y
  }
  if (data.hash) navigate(data.hash)
  if (!finder.hidden) find()
  progress()
  const figs = $$('figure')
  const first = figs.filter((f) => {
    const r = f.getBoundingClientRect()
    return r.top < innerHeight && r.bottom > 48
  })
  const ready = Promise.all(first.map((f) => draw(f)))
  const textMs = performance.now() - start
  ready.then(() => {
    if (rev === revision)
      post(
        'visible',
        JSON.stringify({ textMs, firstMs: performance.now() - start }),
      )
  })
  return { figs, ready, start, textMs }
}
let matches = [],
  pos = 0
function clearSearch() {
  matches = []
  pos = 0
  CSS.highlights?.delete('matches')
  for (const m of $$('.hit')) m.classList.remove('hit')
  for (const c of $$('.canvas'))
    for (const el of c.shadowRoot?.querySelectorAll('.matched') || [])
      el.classList.remove('matched')
}
function find() {
  clearSearch()
  const needle = search.value.trim().toLowerCase(),
    ranges = []
  if (needle) {
    const walker = document.createTreeWalker(article, NodeFilter.SHOW_TEXT)
    while (walker.nextNode()) {
      const node = walker.currentNode
      if (node.parentElement.closest('.bar,figure')) continue
      const txt = node.data.toLowerCase()
      let off = -1
      while (
        (off = txt.indexOf(needle, off + 1)) >= 0 &&
        ranges.length < 2000
      ) {
        if (off + needle.length > node.length) break
        const range = new Range()
        range.setStart(node, off)
        range.setEnd(node, off + needle.length)
        ranges.push(range)
        matches.push(node.parentElement)
      }
    }
    if (window.Highlight)
      CSS.highlights.set('matches', new Highlight(...ranges))
    for (const f of $$('figure'))
      if (f.querySelector('.source').textContent.toLowerCase().includes(needle))
        matches.push(f)
    matches.sort((a, b) =>
      a === b
        ? 0
        : a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING
          ? -1
          : 1,
    )
  }
  step(0)
}
function step(n) {
  matches[pos]?.classList.remove('hit')
  pos = matches.length ? (pos + n + matches.length) % matches.length : 0
  finder.querySelector('small').textContent = matches.length
    ? pos + 1 + ' / ' + matches.length
    : '0'
  const match = matches[pos]
  match?.classList.add('hit')
  match?.scrollIntoView({ block: 'center' })
  if (match?.matches('figure'))
    Promise.resolve(draw(match)).then(() => {
      if (match !== matches[pos]) return
      const root = match.querySelector('.canvas').shadowRoot
      if (!root) return
      const labels = [
        ...root.querySelectorAll('.nodeLabel,.edgeLabel span,text'),
      ].filter((n) =>
        n.textContent.toLowerCase().includes(search.value.trim().toLowerCase()),
      )
      for (const el of labels) el.classList.add('matched')
      labels[0]?.scrollIntoView({ block: 'center', inline: 'center' })
    })
}
search.oninput = find
search.onkeydown = (e) => {
  if (e.key === 'Enter') step(e.shiftKey ? -1 : 1)
}
function close() {
  finder.hidden = prefs.hidden = true
  clearSearch()
}
function action(a) {
  switch (a) {
    case 'search':
      close()
      finder.hidden = false
      search.focus()
      search.select()
      find()
      break
    case 'style': {
      const show = prefs.hidden
      close()
      prefs.hidden = !show
      break
    }
    case 'close':
      close()
      break
    case 'toc':
      nav.hidden = !nav.hidden
      break
    case 'next':
      step(1)
      break
    case 'prev':
      step(-1)
      break
    case 'open':
      post('open')
      break
    case 'back':
      post('back')
      break
    case 'larger':
    case 'smaller':
      pref.font = Math.min(
        26,
        Math.max(12, pref.font + (a === 'larger' ? 1 : -1)),
      )
      save()
      break
  }
}
document.addEventListener('click', (e) => {
  const a = e.target.closest('[data-action]')?.dataset.action
  if (a) return action(a)
  if (!prefs.contains(e.target)) prefs.hidden = true
  const link = e.target.closest('a')
  if (!link) return
  e.preventDefault()
  const url = link.getAttribute('href') || ''
  if (url.startsWith('#')) return navigate(url)
  if (/^https?:\/\//i.test(url)) {
    if (bridge) post('url', url)
    else window.open(url, '_blank', 'noopener')
    return
  }
  const dest = relative(url)
  if (!dest) return notify('仅支持网页和本地文档')
  if (bridge)
    post('link', JSON.stringify({ url: dest.href, scroll: main.scrollTop }))
  else location.href = dest.href
})
document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') {
    if (!exitFull()) close()
    return
  }
  if (e.metaKey || e.ctrlKey) {
    const a = {
      f: 'search',
      '=': 'larger',
      '+': 'larger',
      '-': 'smaller',
      '[': 'back',
    }[e.key]
    if (a) {
      e.preventDefault()
      action(a)
    }
  }
})
function overflow(fig) {
  const root = fig.querySelector('.canvas').shadowRoot
  if (!root) return 0
  let count = 0
  for (const label of root.querySelectorAll('foreignObject')) {
    const rect = label.getBoundingClientRect()
    if (!rect.width || !rect.height || !label.textContent.trim()) continue
    const range = new Range()
    range.selectNodeContents(label)
    const ink = range.getBoundingClientRect()
    if (
      ink.left < rect.left - 2 ||
      ink.right > rect.right + 2 ||
      ink.top < rect.top - 2 ||
      ink.bottom > rect.bottom + 2
    )
      count++
  }
  return count
}
window.reader = {
  load,
  action,
  notice: notify,
  async check(data) {
    const { figs, ready, start, textMs } = load(data)
    await ready
    const firstMs = performance.now() - start
    await Promise.all(figs.map((f) => draw(f)))
    return {
      textMs,
      firstMs,
      fullMs: performance.now() - start,
      graphs: figs.map((f) => ({
        line: f.dataset.line,
        overflow: overflow(f),
        status: f.dataset.status,
        offset: f.dataset.offset,
        reason: f.querySelector('.warning').textContent.slice(0, 85),
        tag: f.querySelector('.tag').textContent,
      })),
    }
  },
}
const payload = JSON.parse($('#payload').textContent)
appearance()
$('[data-action=open]').hidden = !bridge
createIcons({ icons, nameAttr: 'data-i' })
if (payload) load(payload)
else if (bridge) post('ready')
