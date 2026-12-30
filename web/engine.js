// 同一时刻只让一张图占用 Mermaid 的全局配置。旧任务退场后才接收下一张。
let frame,
  pending,
  serial = 0
let queue = Promise.resolve()
const url = new URL('frame.html', document.currentScript.src)
const cache = new Map()
const disk = window.webkit?.messageHandlers?.diagramCache
async function cached(key) {
  if (!disk) return
  try {
    const raw = await disk.postMessage({ key })
    if (!raw) return
    const item = JSON.parse(raw)
    if (item?.svg?.startsWith('<svg') && item.w > 0 && item.h > 0) return item
  } catch {}
}
let weight = 0
function reset() {
  frame?.remove()
  frame = null
}
window.addEventListener('message', (event) => {
  if (!frame || event.source !== frame.contentWindow || !pending) return
  const { id, result, error, ready } = event.data || {}
  if (ready) frame.contentWindow.postMessage(pending.payload, '*')
  else if (id === pending.payload.id) pending.finish(result, error)
})
function send(params) {
  return new Promise((resolve, reject) => {
    const payload = { ...params, id: ++serial, cmd: 'draw' }
    function finish(value, error) {
      clearTimeout(timer)
      pending = null
      if (error) reject(Error(error))
      else resolve(value)
    }
    pending = { payload, finish }
    const timer = setTimeout(() => {
      reset()
      finish(null, '渲染超时，可查看原文或重试')
    }, 8000)
    if (!frame) {
      frame = document.createElement('iframe')
      frame.src = url
      frame.setAttribute('sandbox', 'allow-scripts')
      frame.style.cssText =
        'position:fixed;top:0;left:-12000px;width:10000px;height:1000px;border:0;opacity:0;pointer-events:none'
      document.body.append(frame)
    } else frame.contentWindow.postMessage(payload, '*')
  })
}
export function enqueue(params, valid) {
  const run = async () => {
    if (!valid()) return
    const key = JSON.stringify(params)
    if (cache.has(key)) return cache.get(key)
    let item = await cached(key)
    if (!valid()) return
    if (!item) {
      item = await send(params)
      if (disk)
        await disk
          .postMessage({ key, value: JSON.stringify(item) })
          .catch(() => {})
    }
    cache.set(key, item)
    weight += item.svg.length
    while (weight > 24e6 || cache.size > 260) {
      const oldest = cache.keys().next().value
      weight -= cache.get(oldest).svg.length
      cache.delete(oldest)
    }
    return item
  }
  const next = queue.then(run)
  queue = next.catch(() => {})
  return next
}
