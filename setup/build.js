import fs from 'node:fs'
import { gzipSync, gunzipSync } from 'node:zlib'
import { isIPv4 } from 'node:net'
import { destinations } from '../review/reproducible-sh/muse-permissions.js'

export const fallback = JSON.parse(fs.readFileSync(new URL('../review/reproducible-sh/derp.json', import.meta.url)))
export async function officialRegions() {
  const res = await fetch('https://controlplane.tailscale.com/derpmap/default', {
    redirect: 'error', signal: AbortSignal.timeout(5000)
  })
  if (!res.ok) throw Error('DERP map')
  const map = Object.values((await res.json()).Regions).map(r => ({
    code: r.RegionCode, name: r.RegionName,
    nodes: r.Nodes.filter(n => !n.STUNOnly && isIPv4(n.IPv4)).map(n => ({
      name: n.Name, host: n.HostName, ip: n.IPv4,
      stun: !n.STUNPort || n.STUNPort===3478
    }))
  })).filter(r => r.nodes.length)
  destinations(map, 'all')
  return map
}

export function recommend(map, status, hostname) {
  const vm = Object.values(status.Peer ?? {}).find(p => p.HostName === hostname)
  const codes = new Set([status.Self?.Relay, vm?.Relay, 'tok', 'ord'])
  return [...codes].filter(code => map.some(r => r.code === code)).slice(0, 2).join(',')
}

const b64 = text => Buffer.from(text).toString('base64')
export function build(cfg, map, device, key) {
  const { host, regions, ssh, mcp, funnel, rust, reauth, exitIP = '', exitName = '' } = cfg
  if (![ssh, mcp, funnel, rust, reauth].every(x => typeof x === 'boolean') ||
      (!ssh && !mcp) || (funnel && !mcp) || (rust && !exitIP)) {
    throw Error('SSHまたはMCPを選択してください。FunnelにはMCP、Rustの取得にはexit nodeが必要です。')
  }
  if (typeof host !== 'string' || !/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(host)) throw Error('端末名を確認してください')
  if (typeof exitIP !== 'string' || typeof exitName !== 'string' || (exitIP || exitName) &&
    (!isIPv4(exitIP) || !/^100\.(6[4-9]|[7-9]\d|1[01]\d|12[0-7])\./.test(exitIP) ||
     !/^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$/.test(exitName))) throw Error('exit nodeのIPとDNS名を確認してください')
  if (typeof device !== 'string' || (device && !/^tskey-auth-[A-Za-z0-9_-]+$/.test(device)) ||
      (!device && reauth) || !/^[a-f0-9]{64}$/.test(key)) throw Error('認証キーを確認してください')
  const valid = new Set(map.flatMap(r => [r.code, ...r.nodes.map(n => `${r.code}:${n.name}`)]))
  if (typeof regions !== 'string' || !/^[a-z0-9,:]{1,1024}$/.test(regions) ||
    regions !== 'all' && !regions.split(',').every(v => valid.has(v))) throw Error('地域またはノードが一覧にありません')
  const funnelHost = funnel && cfg.tailnet ? `${host}.${cfg.tailnet}` : ''
  const endpoints = destinations(map, regions, {mcp, funnelHost, exit:!!exitIP, rust})
  const snapshot = b64(JSON.stringify(map))
  if (snapshot.length > 65536) throw Error('DERPマップが大きすぎます')
  const template = fs.readFileSync(new URL('template.txt', import.meta.url),'utf8').replaceAll('\r\n','\n')
  let body = gunzipSync(Buffer.from(template.split('\n').filter(x => x.startsWith('#|')).map(x => x.slice(2)).join(''),'base64')).toString()
  const vars = { host, regions, ssh, mcp, funnel, funnel_host:funnelHost, rust, reauth, retry:cfg.retry || '0', region_map: snapshot,
    device_key: device ? b64(device + '\n') : '', prepared_upstream: b64(key + '\n'),
    egress_exit_ip: exitIP, egress_exit_name: exitName }
  for (const [name, value] of Object.entries(vars)) {
    const text = typeof value === 'boolean' ? (value ? 'yes' : 'no') : value
    const line = new RegExp(`^readonly muse_${name}=.*$`, 'gm')
    if (body.match(line)?.length !== 1 || !/^[a-zA-Z0-9+:,./=_-]*$/.test(text)) throw Error('テンプレートの検証に失敗しました')
    body = body.replace(line, `readonly muse_${name}=${text || "''"}`)
  }
  const packed = gzipSync(body,{level:9}).toString('base64').match(/.{1,76}/g).map(x => '#|' + x).join('\n')
  const sh = template.slice(0, template.indexOf('#|',template.indexOf('# Embedded Bash:'))) + packed + '\n# End of embedded Bash\n'
  if (Buffer.byteLength(sh.replaceAll('\n','\r\n')) >= 262144) throw Error('SHが256KiBを超えます')
  return { sh, endpoints }
}
