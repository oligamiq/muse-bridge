// Embedded after the pinned release list and lock data. Only public bytes
// survive a poll; never persist signed redirects or request parameters.
import { createHash } from 'node:crypto'

const digest = (data, algorithm = 'sha256', format = 'hex') =>
  createHash(algorithm).update(data).digest(format)

export async function transfer(dir, item, signal) {
  const { name, limit, url, hash } = item
  const final = `${dir}/${name}`
  const part = `${final}.part`
  for (const file of [final,part]) {
    const s=fs.lstatSync(file,{throwIfNoEntry:false})
    if(s && (!s.isFile() || s.nlink!==1 || s.uid!==process.getuid() || (s.mode&0o022)))
      throw new Failure('unsafe_cache')
  }
  const valid = file => {
    const data = fs.readFileSync(file)
    return hash.startsWith('sha512-')
      ? `sha512-${digest(data, 'sha512', 'base64')}` === hash
      : digest(data) === hash
  }
  if (fs.existsSync(final)) {
    if (valid(final)) return 'reused'
    fs.unlinkSync(final)
  }
  const offset = fs.existsSync(part) ? fs.statSync(part).size : 0
  const publish = () => {
    fs.chmodSync(part, 0o644)
    fs.renameSync(part, final)
  }
  if (offset && valid(part)) return publish()
  if (process.argv[4]==='offline') throw new Failure('missing_proxy')
  const headers = { 'accept-encoding': 'identity' }
  if (offset) headers.range = `bytes=${offset}-`
  const get = target => fetch(target, { headers, signal, redirect: 'manual' })
  let response = await get(url)
  if ([302, 303, 307, 308].includes(response.status)) {
    await response.body?.cancel()
    const next = response.headers.get('location') || ''
    if (!url.startsWith('https://github.com/') ||
        !next.startsWith('https://release-assets.githubusercontent.com/') ||
        /[\x00-\x20"\\\x7f]/.test(next)) throw new Failure('redirect_refused')
    response = await get(next)
  }
  try {
    let bytes = 0
    let total = Number(response.headers.get('content-length'))
    if (response.status === 206) {
      const range = /^bytes (\d+)-(\d+)\/(\d+)$/.exec(response.headers.get('content-range') || '')
      if (!offset || !range || +range[1] !== offset || +range[2] < offset ||
          +range[2] >= +range[3]) throw new Failure('invalid_range')
      bytes = offset
      total = +range[3]
    } else if (response.status !== 200) {
      if (response.status === 416 && offset) fs.unlinkSync(part)
      throw new Failure(`http_code=${response.status}`)
    }
    if (total > limit || !['identity', null].includes(response.headers.get('content-encoding')))
      throw new Failure('invalid_size_or_encoding')
    // A server ignoring Range sends a fresh 200. Never append that response.
    await pipeline(response.body, async function * (body) {
      for await (const chunk of body) {
        bytes += chunk.length
        if (bytes > limit || (total && bytes > total)) throw new Failure('size_limit')
        yield chunk
      }
    }, fs.createWriteStream(part, { flags: bytes ? 'a' : 'w', mode: 0o600 }), { signal })
    if (total && bytes < total) throw new Failure('partial')
    if (!valid(part)) {
      fs.unlinkSync(part)
      throw new Failure('integrity')
    }
    publish()
  } finally {
    if (response.body && !response.bodyUsed) await response.body.cancel()
  }
}

async function poll() {
  if (process.argv[4]!=='offline' && !process.allowedNodeEnvironmentFlags.has('--use-env-proxy'))
    return console.log('node_proxy_unsupported')
  const signal = AbortSignal.timeout(4500)
  const lock = Buffer.from(lockData, 'base64')
  if (digest(lock) !== '0182e7411fbd410027fa6f7e8fbb26202d1967ed4391188016882c5ea35dcc6b')
    throw new Failure('lock')
  const packages = new Map()
  for (const [path, pkg] of Object.entries(JSON.parse(lock).packages)) {
    if (!path) continue
    if (!/^https:\/\/registry\.npmjs\.org\/[^?#\\]+\.tgz$/.test(pkg.resolved) ||
        !/^sha512-[A-Za-z0-9+/]{86}==$/.test(pkg.integrity)) throw new Failure('scope')
    packages.set(pkg.resolved, pkg.integrity)
  }
  const hashes = ['a0bf4019363392f2fa6c0edc4d176334d7f3bc6c6e91e5519cfeb5c693588027',
    '758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2']
  const items = assets.map(([name, limit, url], i) => ({ name, limit, url, hash: hashes[i] }))
  for (const [url, hash] of packages)
    items.push({ name: `${digest(url)}.tgz`, url, hash, limit: 50000000 })
  const tailscale = process.argv[3] === 'tailscale'
  if (tailscale) items.splice(0, items.length, {
    name: 'tailscale-muse-5.tgz', limit: 50000000,
    url: 'https://github.com/oligamiq/tailscale-muse/releases/download/muse-v1.104.5-5/tailscale-muse-linux-amd64.tgz',
    hash: '1ac02a88dbc86e3aa1fa0aea0242e6323d9a1f234e761dcd32642e5e429db38d'
  })
  const stalled = `${workspace}/${tailscale ? 'tailscale-muse-5-' : ''}stalled.json`
  let previous
  if (fs.existsSync(stalled)) {
    try { previous = JSON.parse(fs.readFileSync(stalled, 'utf8')) } catch {}
    if (previous?.count >= 3 && Date.now() < previous.until)
      return console.log(`completed=${previous.index}/${items.length} reason=backoff retry_at_ms=${previous.until}`)
  }
  let reused=true
  for (const [i, item] of items.entries()) {
    try {
      signal.throwIfAborted()
      if(await transfer(workspace, item, signal)!=='reused') reused=false
    } catch (error) {
      if(process.argv[4]==='offline') return console.log('missing_proxy')
      const part = `${workspace}/${item.name}.part`
      const bytes = fs.existsSync(part) ? fs.statSync(part).size : 0
      const reason = signal.aborted ? 'budget' : classify(error).reason
      const count = previous?.index === i && previous.bytes === bytes ? previous.count + 1 : 1
      fs.rmSync(`${stalled}.tmp`,{force:true})
      fs.writeFileSync(`${stalled}.tmp`, JSON.stringify({
        index: i, bytes, count, until: Date.now() + 300000
      }), { mode: 0o600, flag:'wx' })
      fs.renameSync(`${stalled}.tmp`, stalled)
      console.log(`asset=${i < 2 ? item.name : 'npm'} completed=${i}/${items.length} bytes=${bytes} reason=${reason}`)
      return
    }
  }
  fs.rmSync(stalled, { force: true })
  console.log(reused?'verified_reused':'verified_downloaded')
}

try { await poll() } catch { console.log('setup_failed') }
