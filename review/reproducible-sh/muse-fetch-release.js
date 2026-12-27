// Embedded in the preparation job. Node handles HTTPS and the proxy environment.
import fs from 'node:fs'
import * as dc from 'node:diagnostics_channel'
import { pipeline } from 'node:stream/promises'
import { setTimeout as delay } from 'node:timers/promises'

const [workspace] = process.argv.slice(2)
const assets = [
  ['desktop.mcpb', 75000000, 'https://github.com/wonderwhy-er/DesktopCommanderMCP/releases/download/v0.3.6/desktop-commander-0.3.6.mcpb'],
  ['cloudflared', 50000000, 'https://github.com/cloudflare/cloudflared/releases/download/2026.12.2/cloudflared-linux-amd64']
]

class Failure extends Error {
  constructor(reason, retry = false, exit = 64) {
    super()
    Object.assign(this, { reason, retry, exit })
  }
}

// Undici can wrap a CONNECT rejection in a cancellation with numeric code 0.
// Extract only status numbers and error identifiers, never the raw URL/message.
function classify(error) {
  if (error instanceof Failure) return error
  const pending = [error]
  const codes = new Set()
  const names = new Set()
  for (let i = 0; i < 12 && i < pending.length; i++) {
    const item = pending[i]
    const match = /^Proxy response \(([1-5]\d\d)\) !== 200 when HTTP Tunneling/i.exec(item.message)
    if (match) {
      const status = Number(match[1])
      const configured = process.env.HTTPS_PROXY?.includes('@') ? 'userinfo' : 'absent'
      return new Failure(`proxy_connect http_connect=${status} configured=${configured}`,
        [408, 429, 500, 502, 503, 504].includes(status), 65)
    }
    if (item.name === 'TimeoutError') codes.add('ETIMEDOUT')
    if (/^[A-Z][A-Z0-9_]{1,63}$/.test(item.code)) codes.add(item.code)
    if (/^[A-Za-z]{0,32}Error$/.test(item.name)) names.add(item.name)
    if (item.cause) pending.push(item.cause)
    if (Array.isArray(item.errors)) pending.push(...item.errors.slice(0, 8))
  }
  const retry = ['ABORT_ERR', 'ECONNRESET', 'ETIMEDOUT', 'EAI_AGAIN', 'ERR_STREAM_PREMATURE_CLOSE',
    'UND_ERR_CONNECT_TIMEOUT', 'UND_ERR_HEADERS_TIMEOUT', 'UND_ERR_BODY_TIMEOUT', 'UND_ERR_SOCKET']
  const reason = [...codes].slice(0, 4).join(',') || `fetch_failed types=${[...names].join(',') || 'unknown'}`
  return new Failure(reason, retry.some(code => codes.has(code)))
}

// Observe only the current fetch. Never retain request URLs, headers or sockets.
async function download(url, file, limit, step, progress) {
  const start = performance.now()
  const mark = phase => {
    progress.phase = phase
    progress.at = Math.round(performance.now() - start)
  }
  const sent = ({ request }) => {
    if (request.method === 'CONNECT') mark('connect_sent')
    if (request.method === 'GET') mark('get_sent')
  }
  const received = ({ request, response }) => {
    if (request.method === 'CONNECT') mark('connect_reply')
    if (request.method === 'GET') {
      progress.status = response.statusCode
      mark('headers')
    }
  }
  mark('starting')
  dc.subscribe('undici:request:bodySent', sent)
  dc.subscribe('undici:request:headers', received)
  const signal = AbortSignal.timeout(step === 'initial' ? 90000 : 240000)
  let response
  try {
    response = await fetch(url, { signal, redirect: 'manual' })
    const status = response.status
    progress.status = status
    mark('headers')
    if (step === 'initial' && [302, 303, 307, 308].includes(status)) {
      const next = response.headers.get('location') || ''
      if (!next.startsWith('https://release-assets.githubusercontent.com/') ||
          /[\x00-\x20"\\\x7f]/.test(next) || new URL(next).origin !== 'https://release-assets.githubusercontent.com') {
        throw new Failure('redirect_refused', false, 65)
      }
      return next
    }
    if (status !== 200) {
      throw new Failure(`http_code=${status}`, [408, 429, 500, 502, 503, 504].includes(status), 65)
    }
    if (Number(response.headers.get('content-length')) > limit) throw new Failure('size_limit')
    let bytes = 0
    await pipeline(response.body, async function * (body) {
      for await (const chunk of body) {
        bytes += chunk.length
        progress.bytes = bytes
        mark('body')
        if (bytes > limit) throw new Failure('size_limit')
        yield chunk
      }
    }, fs.createWriteStream(file, { flags: 'wx', mode: 0o600 }), { signal })
    if (!bytes) throw new Failure('incomplete', true)
  } finally {
    dc.unsubscribe('undici:request:bodySent', sent)
    dc.unsubscribe('undici:request:headers', received)
    progress.elapsed = Math.round(performance.now() - start)
    progress.deadline = signal.aborted
    if (response?.body && !response.bodyUsed) await response.body.cancel()
  }
}

async function main() {
  if (process.env.HTTPS_PROXY && !process.allowedNodeEnvironmentFlags.has('--use-env-proxy')) {
    console.error('node_proxy_unsupported')
    return 64
  }
  for (const [name, limit, url] of assets) {
    const file = `${workspace}/${name}`
    const history = []
    for (let attempt = 1; attempt <= 3; attempt++) {
      let step = 'initial'
      let progress = {}
      try {
        const next = await download(url, file, limit, step, progress)
        if (next) {
          step = 'redirect'
          progress = {}
          await download(next, file, limit, step, progress)
        }
        break
      } catch (error) {
        const { reason, retry, exit } = classify(error)
        const { phase, at, elapsed, deadline, status = 0, bytes = 0 } = progress
        history.push(`${step}:${phase}:${elapsed}ms`)
        if (retry && attempt < 3) {
          fs.rmSync(file, { force: true })
          await delay(2000 * attempt)
          continue
        }
        console.error(`node_release_failed asset=${name} step=${step} attempt=${attempt}/3 reason=${reason} node=${process.version}` +
          ` phase=${phase} at_ms=${at} elapsed_ms=${elapsed} deadline=${deadline} http_code=${status} bytes=${bytes} history=${history.join(',')}`)
        return exit
      }
    }
  }
  return 0
}

try {
  process.exitCode = await main()
} catch {
  console.error('node_release_setup_failed')
  process.exitCode = 64
}
