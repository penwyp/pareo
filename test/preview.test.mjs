import { test } from 'node:test'
import assert from 'node:assert/strict'
import { prepareSource } from '../shared/source.mjs'
import { chooseLayout } from '../cli/layout.mjs'

test('分离导出图片，保留后续正文和外层示例', () => {
  const block = '```mermaid\ngraph LR\nA --> B\n```'
  const example = '````md\n' + block + '![图](a.png)\n````'
  assert.equal(
    prepareSource('a.md', example + '\n' + block + '![图](a.png)\n正文'),
    example + '\n' + block + '\n![图](a.png)\n正文',
  )
  assert.equal(prepareSource('a.mmd', block), block)
  assert.equal(prepareSource('a.mermaid', 'graph LR\nA --> B'), block)
  assert.match(prepareSource('a.md', '```mermaid\ngraph LR\n正文'), /^```text/)
})

test('先引用后命名时保留后续节点和边标签', () => {
  const code =
    'flowchart LR\nA["开始执行"] -->|按顺序| B\nB["处理请求"] --> C\nC["结束操作"]'
  const { art, missing } = chooseLayout(code, 28)
  assert.equal(missing, 0)
  for (const text of ['开始执行', '按顺序', '处理请求', '结束操作'])
    assert.ok(art.join('\n').includes(text))
})

test('同轴多系列各自保留名称与数值', () => {
  const { art } = chooseLayout(
    'xychart-beta horizontal\nx-axis ["A","B"]\ny-axis 0 --> 80\nbar "一组" [64,26]\nbar "二组" [74,44]',
    100,
  )
  assert.match(art.join('\n'), /一组\n\[64,26\][\s\S]+二组\n\[74,44\]/)
})

test('密集图聚合保留孤点、边注释和指向，复杂语法不套用简化排版', () => {
  const rows = ['flowchart LR', 'A["入口"]', 'Z["孤点"]']
  for (let n = 0; n <= 100; n++)
    rows.push('B' + n + '["目标' + n + '"]', 'A --> B' + n)
  rows.push('B0 -. event gate .-> B1')
  const result = chooseLayout(rows.join('\n'), 100)
  assert.ok(result.grouped)
  assert.match(
    result.art.join('\n'),
    /102 条边[\s\S]+目标100[\s\S]+event gate ┄▶ 目标1  \[B1\][\s\S]+孤点/,
  )
})
