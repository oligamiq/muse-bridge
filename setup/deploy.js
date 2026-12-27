import fs from 'node:fs'
import { fileURLToPath } from 'node:url'
import { promisify } from 'node:util'
import { execFile } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import path from 'node:path'

const cwd = fileURLToPath(new URL('gateway/', import.meta.url))
const wr = path.join(cwd,'node_modules/wrangler/bin/wrangler.js')
const run = async (cmd, args, extra = {}) => (await promisify(execFile)(cmd, args, {
  cwd, timeout: 240000, env: { ...process.env, WRANGLER_SEND_METRICS: 'false', ...extra }
})).stdout
const wrangler = (...args) => run(process.execPath,[wr,...args])
export async function login({apiToken,account}={}) {
  if (!fs.existsSync(wr)) {
    if (process.platform === 'win32') await run('cmd.exe',['/d','/c','npm ci --ignore-scripts --no-audit --no-fund'])
    else await run('npm',['ci','--ignore-scripts','--no-audit','--no-fund'])
  }
  let token=apiToken
  if (!token) {
    const who = async()=> JSON.parse(await wrangler('whoami','--json'))
    if (!(await who().catch(()=>null))?.loggedIn) await wrangler('login')
    const {accounts}=await who()
    if (!accounts?.length) throw Error('account')
    if (accounts.length>1 && !account) return {accounts:accounts.map(({id,name})=>({id,name}))}
    account ||= accounts[0].id
    if (!accounts.some(a=>a.id===account)) throw Error('account')
    token = JSON.parse(await wrangler('auth','token','--json')).token
  }
  if (!/^[a-f0-9]{32}$/.test(account) || typeof token!=='string' || !token) throw Error('account')
  const api = async (route, options = {}) => {
    const r = await fetch(`https://api.cloudflare.com/client/v4/accounts/${account}/${route}`, {
      ...options, headers: { Authorization: `Bearer ${token}`, 'Content-Type':'application/json' },
      redirect:'error', signal:AbortSignal.timeout(20000)
    })
    if (!r.ok) throw Error('cloudflare')
    return (await r.json()).result
  }
  const { subdomain } = await api('workers/subdomain')
  if (!/^[a-z0-9-]+$/.test(subdomain)) throw Error('subdomain')
  return { api, subdomain, publish:args=>run(process.execPath,[wr,'deploy',...args],{
    CLOUDFLARE_ACCOUNT_ID:account,...(apiToken ? {CLOUDFLARE_API_TOKEN:apiToken} : {})
  }) }
}

export async function deploy(cf, state, input, save) {
  const { name, upstream, cookie } = state
  const { github, client, secret, tailnet, host } = input
  if (!/^muse-[a-f0-9]{12}$/.test(name) || !/^[a-z0-9-]+\.ts\.net$/.test(tailnet) ||
    !/^[a-zA-Z0-9-]{1,39}$/.test(github) || !/^[a-zA-Z0-9_-]{5,120}$/.test(client) ||
    !/^[a-zA-Z0-9_-]{10,200}$/.test(secret)) throw Error('oauth')
  const resource = `https://${name}.${cf.subdomain}.workers.dev/mcp/sh`
  if (state.resource && state.resource !== resource) throw Error('account changed')
  if (!state.resource && (await cf.api('workers/scripts')).some(r => r.id === name)) throw Error('conflict')
  if (!state.kv) {
    const kv = await cf.api('storage/kv/namespaces',{method:'POST', body: JSON.stringify({title:`${name}-oauth`})})
    state.kv = kv.id
    save()
  }
  const config = JSON.parse(fs.readFileSync(path.join(cwd,'wrangler.json')))
  config.name = name
  config.kv_namespaces[0].id = state.kv
  const configPath = path.join(cwd,`${name}-${randomBytes(8).toString('hex')}.local.json`)
  const keys = path.join(cwd,`${randomBytes(12).toString('hex')}.local.json`)
  try {
    fs.writeFileSync(configPath,JSON.stringify(config),{flag:'wx',mode:0o600})
    fs.writeFileSync(keys,JSON.stringify({
      SH_MCP_UPSTREAM_API_KEY:upstream, SH_MCP_RESOURCE:resource,
      SH_MCP_UPSTREAM_URL:`https://${host}.${tailnet}/mcp`, COOKIE_ENCRYPTION_KEY:cookie,
      ALLOWED_GITHUB_LOGIN:github, GITHUB_CLIENT_ID:client, GITHUB_CLIENT_SECRET:secret
    }),{flag:'wx',mode:0o600})
    await cf.publish(['--config',configPath,'--secrets-file',keys])
    state.resource = resource
    save()
  } finally {
    fs.rmSync(keys,{force:true})
    fs.rmSync(configPath,{force:true})
  }
  return resource
}
