import { execFileSync } from 'node:child_process'
import {
  existsSync,
  mkdirSync,
  lstatSync,
  renameSync,
  symlinkSync,
  readlinkSync,
  mkdtempSync,
  rmSync,
} from 'node:fs'
import { homedir } from 'node:os'
import { join, resolve } from 'node:path'

const app = '/Applications/PenRead.app',
  name = 'local.penwyp.PenRead'
const run = (cmd, ...args) =>
  execFileSync(cmd, args, { encoding: 'utf8' }).trim()
const id = (path) =>
  run(
    '/usr/libexec/PlistBuddy',
    '-c',
    'Print :CFBundleIdentifier',
    path + '/Contents/Info.plist',
  )
const source = resolve('build/PenRead.app')
if (id(source) !== name) throw Error('请先运行 npm run build')
if (existsSync(app) && (lstatSync(app).isSymbolicLink() || id(app) !== name))
  throw Error('同名应用已占用安装位置')
const bin = join(homedir(), '.local', 'bin')
mkdirSync(bin, { recursive: true })
const command = join(bin, 'penread'),
  target = resolve('cli/main.mjs')
const old = lstatSync(command, { throwIfNoEntry: false })
if (old && (!old.isSymbolicLink() || readlinkSync(command) !== target))
  throw Error('同名命令已存在 ' + command)
const stage = mkdtempSync('/Applications/.penread-')
try {
  const next = join(stage, 'PenRead.app'),
    prev = join(stage, 'previous.app')
  run('ditto', source, next)
  run('codesign', '--verify', '--strict', next)
  if (existsSync(app)) renameSync(app, prev)
  try {
    renameSync(next, app)
  } catch (e) {
    if (existsSync(prev)) renameSync(prev, app)
    throw e
  }
  if (!old) symlinkSync(target, command)
  run(
    '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister',
    '-f',
    app,
  )
  console.log(command, app)
} finally {
  if (existsSync(app)) rmSync(stage, { recursive: true, force: true })
}
