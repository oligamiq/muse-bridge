import fs from 'node:fs'
import { fileURLToPath } from 'node:url'
import { promisify } from 'node:util'
import { execFile } from 'node:child_process'
import { randomBytes } from 'node:crypto'
import path from 'node:path'

const cwd = fileURLToPath(new URL('gateway/', import.meta.url))
const wr = path.join(cwd,'node_modules/wrangler/bin/wrangler.js')
const run = async (cmd, args) => (await promisify(execFile)(cmd, args, {
  cwd, timeout: 240000, env: { ...process.env, WRANGLER_SEND_METRICS: 'false' }
})).stdout
const wrangler = (...args) => run(process.execPath,[wr,...args])
export async function login() {
  if (!fs.existsSync(wr)) {
    if (process.platform === 'win32') await run('cmd.exe',['/d','/c','npm ci --ignore-scripts --no-audit --no-fund'])
    else await run('npm',['ci','--ignore-scripts','--no-audit','--no-fund'])
  }
  if (!JSON.parse(await wrangler('whoami','--json')).loggedIn) await wrangler('login')
  const { accounts } = JSON.parse(await wrangler('whoami','--json'))
  if (accounts?.length !== 1) throw Error('account')
  const token = JSON.parse(await wrangler('auth','token','--json')).token
  const api = async (route, options = {}) => {
    const r = await fetch(`https://api.cloudflare.com/client/v4/accounts/${accounts[0].id}/${route}`, {
      ...options, headers: { Authorization: `Bearer ${token}`, 'Content-Type':'application/json' },
      redirect:'error', signal:AbortSignal.timeout(20000)
    })
    if (!r.ok) throw Error('cloudflare')
    return (await r.json()).result
  }
  const { subdomain } = await api('workers/subdomain')
  if (!/^[a-z0-9-]+$/.test(subdomain)) throw Error('subdomain')
  return { api, subdomain }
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
  const configPath = path.join(cwd,`${name}.local.json`)
  const keys = path.join(cwd,`${randomBytes(12).toString('hex')}.local.json`)
  try {
    fs.writeFileSync(configPath,JSON.stringify(config),{flag:'wx',mode:0o600})
    fs.writeFileSync(keys,JSON.stringify({
      SH_MCP_UPSTREAM_API_KEY:upstream, SH_MCP_RESOURCE:resource,
      SH_MCP_UPSTREAM_URL:`https://${host}.${tailnet}/mcp`, COOKIE_ENCRYPTION_KEY:cookie,
      ALLOWED_GITHUB_LOGIN:github, GITHUB_CLIENT_ID:client, GITHUB_CLIENT_SECRET:secret
    }),{flag:'wx',mode:0o600})
    await wrangler('deploy','--config',configPath,'--secrets-file',keys)
    state.resource = resource
    save()
  } finally {
    fs.rmSync(keys,{force:true})
    fs.rmSync(configPath,{force:true})
  }
  return resource
}
