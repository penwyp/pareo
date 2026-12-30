import { emitKeypressEvents } from 'node:readline'
import { stripVTControlCharacters as plain } from 'node:util'
import { basename } from 'node:path'
import sliceAnsi from 'slice-ansi'
import stringWidth from 'string-width'

// 只重画可见行。窗口拖动停止后重排，优先回到原先可见的正文。
export function pager(file, render, openApp) {
  const { stdin: input, stdout: out } = process
  let lines = [],
    top = 0,
    left = 0,
    width = 0,
    height = 0,
    delay,
    query = '',
    typing = false,
    info = '',
    max = 0
  const cut = (s, x, n) => sliceAnsi(s, x, x + n)
  const clean = (s) => plain(s).replace(/[\x00-\x1f\x7f-\x9f]/g, '')
  function layout() {
    const ratio = top / Math.max(1, lines.length - height)
    const visible = lines.slice(top, top + height).map((l) => clean(l).trim())
    const idx = visible.findIndex(
      (l) => l.length > 4 && !/^[\s┌─│└┐┘┬┴├┤┼─►]+$/.test(l),
    )
    width = Math.max(1, out.columns - 1)
    height = Math.max(1, out.rows - 1)
    lines = render(Math.max(width, 20)).split(/\r?\n/)
    max = 0
    top = Math.round(ratio * (lines.length - height))
    left = 0
    let distance = Infinity
    for (const [i, line] of lines.entries()) {
      const text = clean(line)
      max = Math.max(max, stringWidth(text) - width)
      if (
        idx >= 0 &&
        text.trim() === visible[idx] &&
        Math.abs(i - idx - top) < distance
      ) {
        distance = Math.abs(i - idx - top)
      }
    }
    if (Number.isFinite(distance)) {
      const nearest = [top - distance, top + distance].find(
        (i) => clean(lines[i + idx] || '').trim() === visible[idx],
      )
      top = nearest ?? top
    }
    paint()
  }
  function paint() {
    top = Math.max(0, Math.min(top, lines.length - height))
    left = Math.max(0, Math.min(left, max))
    const pct = Math.round(100 * Math.min(1, (top + height) / lines.length))
    const title = typing
      ? '/' + query
      : info ||
        ' ' +
          clean(basename(file)) +
          '  ' +
          pct +
          '%  ' +
          (width + 1) +
          ' 列' +
          (max ? '  ← → ' + left + '/' + max : '') +
          '   / 查找   o 打开 App   q 退出'
    let frame = '\x1b[H'
    for (let i = 0; i < height; i++) {
      const line = lines[top + i] || ''
      const row = cut(line, left, width)
      frame += row + '\x1b[0m\x1b[K\r\n'
    }
    out.write(frame + '\x1b[0;7m' + cut(title, 0, width) + '\x1b[K\x1b[0m')
  }
  function find(dir) {
    if (!query) return
    for (let i = 1; i <= lines.length; i++) {
      const n = (top + i * dir + lines.length) % lines.length
      const line = clean(lines[n]).toLowerCase()
      const at = line.indexOf(query.toLowerCase())
      if (at < 0) continue
      top = n
      left = Math.max(0, stringWidth(line.slice(0, at)) - 8)
      info = ' /' + query + '   n 下一个   N 上一个'
      return
    }
    info = ' 未找到 ' + query
  }
  return new Promise((resolve, reject) => {
    const wasRaw = input.isRaw
    const exit = () => {
      clearTimeout(delay)
      input.off('keypress', onKey)
      out.off('resize', resize)
      for (const signal of ['SIGINT', 'SIGHUP', 'SIGTERM'])
        process.off(signal, exit)
      input.setRawMode(wasRaw)
      input.pause()
      out.write('\x1b[0m\x1b[?25h\x1b[?1049l')
      resolve()
    }
    const fail = (e) => {
      reject(e)
      exit()
    }
    function resize() {
      clearTimeout(delay)
      delay = setTimeout(() => {
        try {
          layout()
        } catch (e) {
          fail(e)
        }
      }, 100)
    }
    function onKey(c, k = {}) {
      try {
        info = ''
        if (k.ctrl && k.name === 'c') return exit()
        if (typing) {
          if (k.name === 'escape') {
            typing = false
            query = ''
          } else if (k.name === 'return') {
            typing = false
            find(1)
          } else if (k.name === 'backspace')
            query = Array.from(query).slice(0, -1).join('')
          else if (c && !k.ctrl && !k.meta) query += clean(c)
        } else if (c === 'q' || k.name === 'escape') return exit()
        else if (c === '/') {
          typing = true
          query = ''
        } else if (c === 'n' || c === 'N') find(c === 'n' ? 1 : -1)
        else if (c === 'o') openApp([file])
        else if (c === 'g' || k.name === 'home') top = 0
        else if (c === 'G' || k.name === 'end') top = lines.length
        else if (k.name === 'left' || c === 'h') left -= Math.ceil(width / 3)
        else if (k.name === 'right' || c === 'l') left += Math.ceil(width / 3)
        else if (k.name === 'up' || c === 'k') top--
        else if (k.name === 'down' || c === 'j' || k.name === 'return') top++
        else if (k.name === 'pageup' || c === 'b') top -= height
        else if (k.name === 'pagedown' || c === ' ') top += height
        else if (c === '?')
          info = ' j/k 上下   h/l 左右   g/G 首尾   空格/b 翻页   n/N 继续查找'
        else return
        paint()
      } catch (e) {
        fail(e)
      }
    }
    emitKeypressEvents(input)
    input.setRawMode(true)
    input.resume()
    input.on('keypress', onKey)
    out.on('resize', resize)
    for (const signal of ['SIGINT', 'SIGHUP', 'SIGTERM'])
      process.on(signal, exit)
    out.write('\x1b[?1049h\x1b[?25l')
    try {
      layout()
    } catch (e) {
      fail(e)
    }
  })
}
