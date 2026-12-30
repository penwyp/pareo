import assert from 'node:assert/strict'
import { readFileSync, writeFileSync } from 'node:fs'
const read = (name) => readFileSync('.evidence/' + name, 'utf8')
const list = (name) => JSON.parse(read(name + '.json'))
const lines = (name) =>
  read(name + '.jsonl')
    .trim()
    .split('\n')
    .filter(Boolean)
    .map(JSON.parse)
const files = list('files')
function stats(rows, metric = 'ms') {
  const values = rows
    .map((r) => r[metric])
    .filter(Number.isFinite)
    .sort((a, b) => a - b)
  const quantile = (p) =>
    Math.round(values[Math.ceil(values.length * p) - 1] * 10) / 10
  return {
    documents: rows.length,
    errors: rows.filter((r) => r.error || !Number.isFinite(r[metric])).length,
    blank: rows.filter((r) => r.blank).length,
    p50: quantile(0.5),
    p95: quantile(0.95),
    p99: quantile(0.99),
    max: quantile(1),
    overTarget: values.filter((x) => x >= 1000).length,
  }
}
function count(items, key) {
  const counts = {}
  for (const row of items) {
    const name = key(row)
    if (name) counts[name] = (counts[name] || 0) + 1
  }
  return counts
}
function native(name) {
  const [start, ...records] = lines('native-' + name)
  assert.ok(start.startupMs >= 0)
  assert.equal(records.length, list(name).length, name)
  assert.ok(records.every((r, i) => r.index === i))
  return records
}
function diagrams(rows) {
  const all = rows.flatMap((r) => r.graphs || [])
  return {
    blocks: all.length,
    success: all.filter((g) => g.status === 'ok').length,
    source: all.filter((g) => g.status === 'error').length,
    pending: all.filter((g) => !['ok', 'error'].includes(g.status)).length,
    aligned: all.filter((g) => g.tag?.includes('入口对齐')).length,
    adjusted: all.filter((g) => g.tag?.includes('兼容显示')).length,
    misaligned: all.filter((g) => Number(g.offset) > 2).length,
    overflow: all.filter((g) => g.overflow > 0).length,
  }
}
const charts = native('graphs'),
  plain = native('plain')
const terminal = [0, 1, 2, 3].flatMap((i) => lines('files-terminal-' + i))
const tty = terminal.flatMap((r) => r.diagrams || [])
assert.equal(terminal.length, files.length)
assert.deepEqual(new Set(terminal.map((r) => r.file)), new Set(files))
assert.equal(charts.length + plain.length, files.length)
const report = {
  files: files.length,
  excluded: list('issues').length,
  app: stats([...charts, ...plain]),
  withGraphs: stats(charts),
  first: stats(charts, 'firstMs'),
  plain: stats(plain),
  figures: diagrams([...charts, ...plain]),
  cli: stats(terminal),
  terminal: {
    blocks: tty.filter((g) => g.line).length,
    source: tty.filter((g) => g.reason).length,
    wide: tty.filter((g) => g.width > 144).length,
    labelWarning: tty.filter((g) => g.missing).length,
    grouped: tty.filter((g) => g.grouped).length,
    fallback: count(tty, (g) => g.fallback),
  },
}
if (process.argv.includes('--browser')) {
  const browser = lines('browser')
  assert.equal(browser.length, charts.length)
  report.browser = { ...stats(browser), figures: diagrams(browser) }
}
console.log(report)
writeFileSync('.evidence/report.json', JSON.stringify(report, null, 2) + '\n')
const fail =
  report.app.errors ||
  report.cli.errors ||
  report.cli.blank ||
  report.figures.pending ||
  report.figures.misaligned ||
  report.figures.overflow ||
  report.browser?.errors ||
  report.browser?.figures.pending ||
  report.browser?.figures.overflow ||
  report.browser?.figures.misaligned
if (fail) process.exitCode = 1
