import { workerData } from 'node:worker_threads'
import { chooseLayout } from './layout.mjs'
const { port, signal } = workerData
port.on('message', ({ code, width }) => {
  try {
    port.postMessage(chooseLayout(code, width))
  } catch {
    port.postMessage(null)
  } finally {
    Atomics.store(signal, 0, 1)
    Atomics.notify(signal, 0)
  }
})
