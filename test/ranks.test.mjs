import test from 'node:test'
import assert from 'node:assert/strict'
import { ranks, align } from '../shared/ranks.mjs'
test('不同长度的来源在同一层，保留边条件和虚实', () => {
  const edges = [
    { start: 'A', end: 'B' },
    { start: 'B', end: 'C' },
    { start: 'C', end: 'F' },
    { start: 'D', end: 'F' },
    { start: 'E', end: 'F' },
  ]
  const graph = ranks([...'ABCDEF'], edges)
  assert.deepEqual(graph.groups, [['A', 'D', 'E']])
  const code = 'flowchart TD\n D["人工入口"] -->|条件| F\n E -.-> F'
  assert.equal(
    align(code, edges, graph),
    code.replace('-->', '---->').replace('-.->', '-...->'),
  )
  assert.equal(
    ranks([...'ABCDEF'], [...edges, { start: 'F', end: 'A' }]),
    undefined,
  )
})

import { retrySource } from '../shared/repair.mjs'
test('兼容模式只转义标签，不尝试猜测有歧义的关系', () => {
  assert.equal(
    retrySource('graph LR\n A[f(k)] -->|取 (k)| B'),
    'graph LR\n A["f(k)"] -->|"取 (k)"| B',
  )
  assert.equal(
    retrySource('graph LR\n 第 2 章 --> B'),
    'graph LR\n 第 2 章 --> B',
  )
})
