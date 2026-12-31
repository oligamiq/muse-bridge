// Direct and exit probes run as DynamicUser. Download HEAD requests run only
// inside the hook with the same session proxy and CA as the actual transfer.
import tls from 'node:tls'
import net from 'node:net'
import { Resolver } from 'node:dns/promises'
import dgram from 'node:dgram'
import { randomBytes } from 'node:crypto'
import { execFile } from 'node:child_process'
import { pathToFileURL } from 'node:url'

export function destinations(regions, selection, {mcp=false, funnelHost='', exit=false, rust=false}={}) {
  const selected = new Set(selection.split(','))
  const endpoints = [
    ['control', 'controlplane.tailscale.com', 443],
    ['login', 'login.tailscale.com', 443]
  ]
  for (const { code, nodes } of regions) {
    for (const { host, name, ip, stun } of nodes) {
      if (!selected.has('all') && !selected.has(code) && !selected.has(`${code}:${name}`)) continue
      if (!/^derp[0-9]+[a-z]*\.tailscale\.com$/.test(host) || host !== `derp${name}.tailscale.com` ||
          !/^[a-z0-9]+$/.test(code) || !net.isIPv4(ip)) throw Error('invalid DERP map')
      endpoints.push([code, host, 443, ip])
      if (stun !== false) endpoints.push(['stun', host, 3478, ip])
    }
  }
  if (endpoints.length === 2) throw Error('no selected DERP')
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
    if (port !== 443) throw Error('unexpected direct TCP port')
    // Use the same IPv4 as the DERP dialer while retaining DNS-name TLS checks.
    const socket = tls.connect({host:ip || servername, port, family:4, servername,
      minVersion:'TLSv1.2', rejectUnauthorized:true})
    const finish = result => {
      clearTimeout(timer)
      socket.destroy()
      resolve(result)
    }
    const timer = setTimeout(() => finish('pending'), 12000)
    socket.once('secureConnect', () => finish('ok'))
    socket.once('error', err => finish(['EACCES', 'EPERM'].includes(err.code) ? 'denied' : 'pending'))
  })
}

export async function check(endpoints, previous, probe = connect) {
  return Promise.all(endpoints.map(async (entry, i) =>
    ['ok', 'denied'].includes(previous[i]) ? previous[i] : probe(entry)))
}

// Resolve inside the VM's direct probe service, once per successful DNS
// response. Keep the exact addresses on retry even if DNS has rotated.
export async function controlBatch(entries, previous, saved, resolver = new Resolver({timeout:2000,tries:2})) {
  const targets = entries.slice(0,2)
  const rows = saved.trim().split('\n').filter(Boolean).map(line=>line.split(' '))
  const states = new Map()
  const groups = await Promise.all(targets.map(async ([role,host])=>{
    const ips=[]
    for (const [state,label,name,ip] of rows) {
      if (label!==role || name!==`${host}:443` || !net.isIPv4(ip)) continue
      states.set(`${role}:${ip}`,state)
      ips.push(ip)
    }
    if (ips.length) return ips
    if (rows.length && !rows.some(r=>r[1]===role)) return null
    try {
      const addresses=await resolver.resolve4(host)
      return [...new Set(addresses.filter(ip=>{
        if(!net.isIPv4(ip)) return false
        const [a,b]=ip.split('.').map(Number)
        return a>0 && a<224 && a!==127 && a!==10 && !(a===169 && b===254) &&
          !(a===172 && b>=16 && b<=31) && !(a===192 && b===168) && !(a===100 && b>=64 && b<=127)
      }))].slice(0,16)
    } catch { return [] }
  }))
  const seen=new Set(rows.map(r=>r[3]).filter(net.isIPv4))
  // Reserve a shared address for login when there is no login-only answer.
  if(!seen.size && groups[0]?.length>1 && groups[1]?.length && groups[1].every(ip=>groups[0].includes(ip))) {
    groups[0]=groups[0].filter(ip=>ip!==groups[1][0])
  }
  const expanded=[], prior=[]
  for (const [i,group] of groups.entries()) {
    if(!group) continue
    const [role,host,port]=targets[i]
    for(const ip of group) {
      const state=states.get(`${role}:${ip}`)
      if(seen.has(ip) && !state) continue
      seen.add(ip)
      expanded.push([role,host,port,ip])
      prior.push(state)
    }
    if(!group.length) {
      expanded.push(targets[i])
      prior.push(undefined)
    }
  }
  return [expanded.concat(entries.slice(2)),prior.concat(previous.slice(rows.length || 2))]
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [, , encoded, selection, features, mode, cache = '', saved = ''] = process.argv
  const [mcp, funnelHost, exit, rust] = features.split(':')
  let entries = destinations(JSON.parse(Buffer.from(encoded, 'base64')), selection,
    {mcp:mcp==='yes', funnelHost, exit:exit==='yes', rust:rust==='yes'})
    .filter(([role])=>mode==='plan' || mode===(['download','exit'].includes(role)?role:'direct'))
  let previous=cache.split(',')
  if(mode==='direct') [entries,previous]=await controlBatch(entries,previous,saved)
  const state = mode === 'plan' ? [] : await check(entries, previous,
    entry=>['control','login'].includes(entry[0]) && !entry[3] ? 'pending' : connect(entry))
  for (const [i, [purpose, host, port, ip]] of entries.entries()) {
    console.log(`${state[i] || 'pending'} ${purpose} ${host}:${port} ${ip || 'DNS'}`)
  }
  console.log('END')
}
