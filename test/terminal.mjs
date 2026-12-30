import { decode } from '../shared/decode.mjs'
import { view } from '../cli/view.mjs'
import { readFileSync, writeFileSync, appendFileSync } from 'node:fs'
const [id = '0', count = '1', list = 'files'] = process.argv.slice(2)
const files = JSON.parse(readFileSync('.evidence/' + list + '.json'))
const output = '.evidence/' + list + '-terminal-' + id + '.jsonl'
writeFileSync(output, '')
let failed = 0
for (const [n, file] of files.entries()) {
  if (n % Number(count) !== Number(id)) continue
  const diagrams = []
  try {
    const start = performance.now()
    const raw = decode(readFileSync(file))
    const result = view(file, {
      print: true,
      columns: 150,
      theme: 'notty',
      raw,
      report: (r) => diagrams.push(r),
    })
    const blank = !result.trim() && !!raw.trim()
    appendFileSync(
      output,
      JSON.stringify({
        file,
        blank,
        diagrams,
        bytes: result.length,
        ms: Math.round(performance.now() - start),
      }) + '\n',
    )
  } catch (e) {
    failed++
    appendFileSync(
      output,
      JSON.stringify({ file, error: e.message.slice(0, 150) }) + '\n',
    )
  }
}
console.log({ id, failed })
