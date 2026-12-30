import { decode } from '../shared/decode.mjs'
import puppeteer from 'puppeteer-core'
import { readFileSync, writeFileSync, appendFileSync, mkdirSync } from 'node:fs'
import { resolve } from 'node:path'
import { pathToFileURL } from 'node:url'
import assert from 'node:assert/strict'
mkdirSync('.evidence', { recursive: true, mode: 0o700 })
const [mode = 'smoke', path = 'README.md'] = process.argv.slice(2)
const app = await puppeteer.launch({
  executablePath:
    process.env.CHROME ||
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  headless: true,
  timeout: 40000,
})
try {
  const page = await app.newPage()
  await page.setOfflineMode(true)
  await page.setViewport({ width: 1400, height: 920 })
  page.on('pageerror', (e) => console.error(e.message.slice(0, 200)))
  page.on('console', (e) => {
    if (e.type() === 'error' && mode === 'smoke')
      console.error(e.text().slice(0, 200))
  })
  const start = Date.now()
  await page.goto(pathToFileURL(resolve('dist/index.html')).href)
  console.log('ready', Date.now() - start)
  async function check(file, raw = decode(readFileSync(file))) {
    const t = Date.now()
    const res = await page.evaluate((d) => window.reader.check(d), {
      file,
      raw,
    })
    return { ...res, ms: Date.now() - t }
  }
  if (mode === 'smoke') {
    const res = await check(resolve(path))
    console.log(res, Date.now() - start)
    await page.screenshot({ path: '.evidence/first.png' })
    if (res.graphs.length) {
      await page.evaluate(() =>
        document.querySelector('figure').scrollIntoView(),
      )
      await page.screenshot({ path: '.evidence/graph.png' })
    }
  } else {
    const files = JSON.parse(readFileSync(path)),
      log = '.evidence/' + mode + '.jsonl'
    writeFileSync(log, '')
    for (const [n, file] of files.entries()) {
      try {
        const item = await check(file)
        appendFileSync(log, JSON.stringify({ file, ...item }) + '\n')
      } catch (e) {
        appendFileSync(
          log,
          JSON.stringify({ file, error: e.message.slice(0, 180) }) + '\n',
        )
      }
      if (!(n % 500)) console.log(n, Date.now() - start)
    }
  }
} finally {
  await app.close()
}
