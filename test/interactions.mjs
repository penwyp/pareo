import puppeteer from 'puppeteer-core'
import { resolve } from 'node:path'
import { mkdirSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import assert from 'node:assert/strict'

mkdirSync('.evidence', { recursive: true, mode: 0o700 })
const app = await puppeteer.launch({
  executablePath:
    process.env.CHROME ||
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  headless: true,
})
const errors = []
try {
  const page = await app.newPage()
  await page.setOfflineMode(true)
  await page.setViewport({ width: 1250, height: 860 })
  page.setDefaultTimeout(5000)
  page.on('pageerror', (e) => errors.push(e.message))
  await page.goto(
    pathToFileURL(resolve(process.argv[2] || 'dist/index.html')).href,
  )
  const ok = () => page.waitForSelector('figure[data-status=ok]')
  const click = (id) => page.click('[data-do=' + id + ']')
  const action = (id) => page.click('[data-action=' + id + ']')
  const verify = async (fn) => assert.ok(await page.evaluate(fn), String(fn))
  if (process.argv[2]) {
    await page.$eval('figure', (el) => el.scrollIntoView())
    await ok()
    await verify(
      () =>
        document.querySelector('.canvas').shadowRoot.querySelector('svg') !==
        null,
    )
    console.log('离线网页已打开', await page.title())
  } else {
    const raw = [
      '# 任务编排',
      '',
      '```mermaid',
      'flowchart LR',
      'A["自动调度"] --> B["装载元数据"]',
      'B --> C["核对"]',
      'C --> F["合并结果"]',
      'D["人工入口"] --> F',
      'E["任务重试"] -.-> F',
      '```',
      '',
      '## 明细',
      '',
      '|区域|耗时|',
      '|---|---|',
      '|华南|15 ms|',
      '',
      '```mermaid',
      'flowchart TD',
      'A --> [',
      '```',
      '',
      '```mermaid',
      'sequenceDiagram',
      'A->>B: 开始<br/>',
      '```',
      '后文仍可读',
      '<script>throw 1</script>',
    ].join('\n')
    const load = (raw) =>
      page.evaluate(
        (raw) => reader.check({ file: '/tmp/设计 样本.md', raw }),
        raw,
      )
    const result = await load(raw)
    assert.deepEqual(
      result.graphs.map((g) => g.status),
      ['ok', 'error', 'ok'],
    )
    assert.equal(result.graphs[0].offset, '0')
    await verify(
      () =>
        document.querySelector('article').innerText.includes('后文仍可读') &&
        document
          .querySelector('.warning:not([hidden]) + .canvas + .source')
          .innerText.includes('A --> ['),
    )
    await verify(
      () => document.querySelectorAll('#outline button').length === 2,
    )
    await verify(() => {
      const s = document.querySelector('.canvas').shadowRoot
      const nodes = ['A', 'D', 'E'].map(
        (id) =>
          s.querySelector('[data-node=' + id + ']').getBoundingClientRect().x,
      )
      return Math.max(...nodes) - Math.min(...nodes) < 2
    })
    await page.evaluate(() =>
      document
        .querySelector('.canvas')
        .shadowRoot.querySelector('[data-node=A]')
        .dispatchEvent(new MouseEvent('click', { bubbles: true })),
    )
    await verify(
      () =>
        document.querySelector('.canvas').shadowRoot.querySelectorAll('path.on')
          .length === 3,
    )
    await click('plus')
    await verify(
      () => parseInt(document.querySelector('[data-do=fit]').textContent) > 100,
    )
    await click('source')
    await verify(() => !document.querySelector('.source').hidden)
    await click('source')
    await click('expand')
    await verify(
      () =>
        document.querySelector('.full').getBoundingClientRect().width ===
        innerWidth,
    )
    await page.keyboard.press('Escape')
    await click('pin')
    await verify(() => !!document.querySelector('aside figure'))
    await load(raw + '\n附录')
    await verify(
      () =>
        !!document.querySelector('aside figure') &&
        document.querySelector('article').innerText.includes('附录'),
    )
    await page.click('aside [data-do=pin]')
    await action('style')
    await page.select('#skin', 'dark')
    await page.select('#palette', 'blue')
    await page.waitForSelector('figure[data-status=ok] [data-palette=blue]')
    await verify(() => document.documentElement.dataset.skin === 'dark')
    await action('search')
    await page.type('#finder input', '人工入口')
    await verify(
      () =>
        !!document.querySelector('figure.hit') &&
        !!document
          .querySelector('.canvas')
          .shadowRoot.querySelector('.matched'),
    )
    await page.keyboard.press('Escape')
    await page.setViewport({ width: 540, height: 820 })
    await new Promise((r) => setTimeout(r, 450))
    await verify(
      () =>
        document.querySelector('main').scrollWidth <= innerWidth &&
        parseInt(document.querySelector('[data-do=fit]').textContent) >= 87,
    )
    await page.screenshot({ path: '.evidence/narrow.png' })
    await action('toc')
    await page.click('#outline button:nth-child(2)')
    await verify(
      () =>
        document.querySelector('nav').hidden &&
        document.querySelector('main').scrollTop > 0,
    )
    await page.reload()
    await verify(
      () =>
        document.documentElement.dataset.skin === 'dark' &&
        document.querySelector('#palette').value === 'blue',
    )
    console.log(
      '通过入口坐标、边追踪、图内查找、错误隔离、缩放、全屏、固定与重载、主题、窄窗及目录检查',
    )
  }
  assert.deepEqual(errors, [])
} finally {
  await app.close()
}
