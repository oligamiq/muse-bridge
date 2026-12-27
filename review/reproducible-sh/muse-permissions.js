// Runs as an isolated systemd user. No credentials, proxy settings or HTTP bodies.
import tls from 'node:tls'
import net from 'node:net'
import { pathToFileURL } from 'node:url'

export function destinations(regions, selection) {
  const selected = new Set(selection.split(','))
  const endpoints = [
    ['control', 'controlplane.tailscale.com', 443],
    ['login', 'login.tailscale.com', 443],
    ['portal', 'controlplane.tailscale.com', 80],
    ['portal', 'login.tailscale.com', 80]
  ]
  for (const { code, nodes } of regions) {
    for (const { host, name, ip, http } of nodes) {
      if (!selected.has('all') && !selected.has(code) && !selected.has(`${code}:${name}`)) continue
      if (!/^derp[0-9]+[a-z]*\.tailscale\.com$/.test(host) || host !== `derp${name}.tailscale.com` ||
          !/^[a-z0-9]+$/.test(code) || !net.isIPv4(ip)) throw Error('invalid DERP map')
      endpoints.push([code, host, 443, ip])
      if (http) endpoints.push([code, host, 80, ip])
    }
  }
  if (endpoints.length === 4) throw Error('no selected DERP')
  return endpoints
}

function connect([, servername, port, ip]) {
  return new Promise(resolve => {
    const options = { host: ip || servername, port, family: 4 }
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
  const [, , encoded, selection, cache = '', mode] = process.argv
  const entries = destinations(JSON.parse(Buffer.from(encoded, 'base64')), selection)
  const state = mode === 'plan' ? [] : await check(entries, cache.split(','))
  for (const [i, [purpose, host, port, ip]] of entries.entries()) {
    console.log(`${state[i] || 'pending'} ${purpose} ${host}:${port} ${ip || 'DNS'}`)
  }
  console.log('END')
}
