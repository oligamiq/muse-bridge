// Direct and exit probes run as DynamicUser. Download HEAD requests run only
// inside the hook with the same session proxy and CA as the actual transfer.
import tls from 'node:tls'
import net from 'node:net'
import dgram from 'node:dgram'
import { randomBytes } from 'node:crypto'
import { execFile } from 'node:child_process'
import { pathToFileURL } from 'node:url'

export function destinations(regions, selection, {mcp=false, funnelHost='', exit=false, rust=false}={}) {
  const selected = new Set(selection.split(','))
  const endpoints = [
    ['control', 'controlplane.tailscale.com', 443],
    ['login', 'login.tailscale.com', 443],
    ['portal', 'controlplane.tailscale.com', 80],
    ['portal', 'login.tailscale.com', 80]
  ]
  for (const { code, nodes } of regions) {
    for (const { host, name, ip, http, stun } of nodes) {
      if (!selected.has('all') && !selected.has(code) && !selected.has(`${code}:${name}`)) continue
      if (!/^derp[0-9]+[a-z]*\.tailscale\.com$/.test(host) || host !== `derp${name}.tailscale.com` ||
          !/^[a-z0-9]+$/.test(code) || !net.isIPv4(ip)) throw Error('invalid DERP map')
      endpoints.push([code, host, 443, ip])
      if (http) endpoints.push([code, host, 80, ip])
      if (stun !== false) endpoints.push(['stun', host, 3478, ip])
    }
  }
  if (endpoints.length === 4) throw Error('no selected DERP')
  if (funnelHost) {
    if (!/^[a-z0-9-]+[.][a-z0-9-]+[.]ts[.]net$/.test(funnelHost)) throw Error('invalid Funnel host')
    endpoints.push(['funnel', funnelHost, 443])
  }
  endpoints.push(['download','github.com',443], ['download','release-assets.githubusercontent.com',443])
  if (mcp) endpoints.push(['download','registry.npmjs.org',443])
  if (exit) endpoints.push(['exit','index.crates.io',443])
  if (exit && rust) endpoints.push(['exit','static.rust-lang.org',443], ['exit','ziglang.org',443])
  return [...new Map(endpoints.map(e=>[`${e[1]}:${e[2]}`,e])).values()]
}

function stun(ip) {
  return new Promise(resolve => {
    const socket = dgram.createSocket('udp4')
    const request = Buffer.concat([Buffer.from('000100002112a442','hex'), randomBytes(12)])
    const timer = setTimeout(()=>finish('pending'), 5000)
    let done = false
    function finish(result) {
      if (done) return
      done = true
      clearTimeout(timer)
      socket.close()
      resolve(result)
    }
    socket.once('error', e=>finish(['EACCES','EPERM'].includes(e.code)?'denied':'pending'))
    socket.on('message', (data, peer)=>{
      if (peer.address===ip && peer.port===3478 && data.length>=20 && data.readUInt16BE()===0x101 &&
          data.subarray(4,20).equals(request.subarray(4))) finish('ok')
    })
    socket.send(request, 3478, ip)
  })
}

async function connect([role, servername, port, ip]) {
  if (role === 'stun') return stun(ip)
  if (role === 'download') {
    if (!process.env.HTTPS_PROXY || !process.allowedNodeEnvironmentFlags.has('--use-env-proxy')) return 'pending'
    try {
      await fetch(`https://${servername}/`, {method:'HEAD', redirect:'manual', signal:AbortSignal.timeout(900)})
      return 'ok'
    } catch { return 'pending' }
  }
  if (role === 'exit') {
    return new Promise(resolve=>execFile('/usr/bin/curl', ['--disable','--silent','--head','--output','/dev/null',
      '--proto','=https','--tlsv1.2','--proxy','http://127.0.0.1:17868','--noproxy','','--max-time','12',
      `https://${servername}/`], error=>resolve(error?'pending':'ok')))
  }
  return new Promise(resolve => {
    const options = { host: port===443 ? servername : ip || servername, port, family: 4 }
    const socket = port === 443
      ? tls.connect({ ...options, servername, minVersion: 'TLSv1.2', rejectUnauthorized: true })
      : net.connect(options)
    const finish = result => {
      clearTimeout(timer)
      socket.destroy()
      resolve(result)
    }
    const timer = setTimeout(() => finish('pending'), 12000)
    socket.once(port === 443 ? 'secureConnect' : 'connect', () => finish('ok'))
    socket.once('error', err => finish(['EACCES', 'EPERM'].includes(err.code) ? 'denied' : 'pending'))
  })
}

export async function check(endpoints, previous, probe = connect) {
  return Promise.all(endpoints.map(async (entry, i) =>
    ['ok', 'denied'].includes(previous[i]) ? previous[i] : probe(entry)))
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [, , encoded, selection, features, mode, cache = ''] = process.argv
  const [mcp, funnelHost, exit, rust] = features.split(':')
  const entries = destinations(JSON.parse(Buffer.from(encoded, 'base64')), selection,
    {mcp:mcp==='yes', funnelHost, exit:exit==='yes', rust:rust==='yes'})
    .filter(([role])=>mode==='plan' || mode===(['download','exit'].includes(role)?role:'direct'))
  const state = mode === 'plan' ? [] : await check(entries, cache.split(','))
  for (const [i, [purpose, host, port, ip]] of entries.entries()) {
    console.log(`${state[i] || 'pending'} ${purpose} ${host}:${port} ${ip || 'DNS'}`)
  }
  console.log('END')
}
