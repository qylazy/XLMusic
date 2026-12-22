// Exercise the same isolated worker as the desktop host. Never evaluate a
// plugin in Node, install it, or follow the URLs it returns.
import { spawnSync } from 'node:child_process'
import { readFileSync, statSync } from 'node:fs'
import { resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const help = `Usage: node check-plugin.mjs [--worker PATH] FILE.xlplugin [REQUEST_JSON|-]
Omit REQUEST_JSON for inspect only. Use "-" to read one JSON request on stdin.
Catalog: '{"action":"catalog","operation":"playlists","offset":0,"limit":20}'
Classifier modes: '{"action":"describe"}'
Offline classification: '{"action":"classify","mode":"genre","tracks":[{"title":"夜曲","artist":"A","album":"Jazz Session"}]}'`

const windows = process.platform === 'win32'
const target = process.env.CARGO_TARGET_DIR || fileURLToPath(new URL('../../target', import.meta.url))
const defaultWorker = resolve(target, 'debug', windows ? 'xl-source-worker.exe' : 'xl-source-worker')

function run(worker, pkg, request) {
  const result = spawnSync(worker, [], {
    input: JSON.stringify({ ...request, package: pkg }),
    encoding: 'utf8',
    env: windows ? { SystemRoot: process.env.SystemRoot } : {},
    timeout: 4000,
    killSignal: 'SIGKILL',
    maxBuffer: 256 * 1024,
    windowsHide: true,
  })
  if (result.error?.code === 'ENOENT') {
    throw new Error('找不到 xl-source-worker，请运行 cargo build --locked -p xl-source-worker 或指定 --worker')
  }
  if (result.error || result.status !== 0) throw new Error('插件进程已超时或异常结束')
  const reply = JSON.parse(result.stdout)
  if (typeof reply.error === 'string') throw new Error(reply.error)
  if (reply.result == null) throw new Error('插件进程未返回结果')
  return reply.result
}

export function checkPlugin(file, request, worker = defaultWorker) {
  if (request !== undefined && (
    !['resolve', 'catalog', 'describe', 'classify', 'rank'].includes(request?.action) || Object.hasOwn(request, 'package')
  )) throw new Error('模拟请求仅支持 catalog、resolve、describe、classify 和 rank，请省略 package')

  const stat = statSync(file)
  if (!stat.isFile() || stat.size > 256 * 1024) throw new Error('请选择不超过 256 KiB 的常规文件')
  const pkg = new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(file))
  const binary = resolve(worker)
  const info = run(binary, pkg, { action: 'inspect' })
  return request === undefined ? info : run(binary, pkg, request)
}

function main(args) {
  if (args[0] === '--help') return console.log(help)
  const worker = args[0] === '--worker' ? args.splice(0, 2)[1] : defaultWorker
  if (args.length < 1 || args.length > 2 || !worker) throw new Error(help)
  const [file, input] = args
  const text = input === '-' ? readFileSync(0, 'utf8') : input
  const request = text === undefined ? undefined : JSON.parse(text)
  console.log(JSON.stringify(checkPlugin(file, request, worker), null, 2))
}

if (import.meta.main) {
  try {
    main(process.argv.slice(2))
  } catch (error) {
    console.error(error.message)
    process.exitCode = 1
  }
}
