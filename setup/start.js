import http from 'node:http'
import { execFile } from 'node:child_process'
import { promisify } from 'node:util'
import { randomBytes } from 'node:crypto'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { build, fallback, officialRegions, recommend } from './build.js'
import { deploy, login } from './deploy.js'
import { githubLink } from './github.js'

const random = (n=32) => randomBytes(n).toString('hex')
const dir = path.join(os.homedir(),'.muse-installer')
fs.mkdirSync(dir,{recursive:true, mode:0o700})
const stat = fs.lstatSync(dir)
if (!stat.isDirectory() || (process.getuid && (stat.uid !== process.getuid() || stat.mode & 0o077))) {
  throw Error('~/.muse-installer は本人専用のディレクトリにしてください (0700)')
}
const file = path.join(dir,'settings.local.json')
const state = fs.existsSync(file) ? JSON.parse(fs.readFileSync(file)) :
  {name:`muse-${random(6)}`,cookie:random(),upstream:random()}
function save() {
  const tmp = `${file}.${random(6)}`
  fs.writeFileSync(tmp, JSON.stringify(state),{mode:0o600,flag:'wx'})
  fs.renameSync(tmp,file)
}
const read = name => fs.readFileSync(new URL(name,import.meta.url),'utf8')
const prompt = read('../docs/muse-hook-registration-prompt.md').split('```text')[1].split('```')[0].trim()
const token = random()
let map = fallback, live = false, status = {}, cf, gh, busy = false, origin
async function detect() {
  const [a,b] = await Promise.allSettled([
    officialRegions(),
    promisify(execFile)('tailscale',['status','--json'],{timeout:5000,maxBuffer:8*1024*1024})
  ])
  if (a.status === 'fulfilled') { map=a.value; live=true }
  if (b.status === 'fulfilled') status = JSON.parse(b.value.stdout)
  const exits=[status.Self,...Object.values(status.Peer??{})].filter(p=>p?.ExitNodeOption)
    .map(p=>({name:p.DNSName?.replace(/\.$/,''),ip:p.TailscaleIPs?.find(ip=>ip.startsWith('100.')),online:p.Online}))
    .filter(p=>p.name&&p.ip)
  return {map,live,exits,settings:state.config,resource:state.resource, prompt,
    tailnet:status.MagicDNSSuffix, auto:recommend(map,status,state.config?.host??'muse-mcp')}
}
async function action(route, input) {
  if (route === '/init') return detect()
  if (route === '/login') {
    cf=gh=undefined
    if (input.manual && (!input.apiToken || !input.account)) return {error:'Account IDとAPIトークンが必要です。'}
    const connection = await login({account:input.account,apiToken:input.manual?input.apiToken:undefined})
    if (connection.accounts) return {accounts:connection.accounts}
    const home=`https://${state.name}.${connection.subdomain}.workers.dev`
    if (state.resource && state.resource!==`${home}/mcp/sh`) return {error:'前回と同じCloudflareアカウントを選択してください。'}
    cf=connection
    gh=githubLink(origin,home,state.name)
    return {home,form:gh.form}
  }
  if (route === '/github/status') return gh?.identity()??{}
  if (route !== '/generate') throw Error('route')
  const {host,ssh,mcp,funnel,rust,exitIP,exitName,tailnet,selection,reauth,loginMode} = input
  if (!['browser','key'].includes(loginMode)) return {error:'Tailscaleの登録方法を選んでください。'}
  if (funnel && input.publish && input.githubMode==='link') {
    const creds=gh?.credentials()
    if (!creds || input.github!==creds.github || input.client!==creds.client) return {error:'GitHubでアプリ作成を承認してから、連携を確認してください。'}
    Object.assign(input,creds)
  }
  const {github,client}=input
  const regions=selection==='auto' ? recommend(map,status,host) : selection
  const retry=input.retry ? random(8) : state.config?.retry || '0'
  const cfg={host,ssh,mcp,funnel,rust,exitIP,exitName,tailnet,github,client,selection,regions,reauth,retry,loginMode}
  if (loginMode==='key' && !input.device && !state.config) return {error:'一回用キーを入力するか、ブラウザ連携を選択してください。'}
  if (input.customKeys) {
    if (state.config || state.resource) return {error:'更新時は保存済みの上流キーを使用してください。'}
    if (!/^[a-f0-9]{64}$/.test(input.upstream??'') ||
       (funnel && (!/^[a-f0-9]{64}$/.test(input.cookie??'') || input.cookie===input.upstream))) {
      return {error:'それぞれ異なる64桁の小文字16進数を指定してください。'}
    }
  }
  const upstream=input.customKeys ? input.upstream : state.upstream
  if (state.config && host !== state.config.host) return {error:'登録済みの端末名は維持してください。'}
  if (state.config && mcp !== state.config.mcp) return {error:'既存VMのSSH専用とMCPありの切替は未対応です。'}
  if (input.device && state.config && !reauth) return {error:'新しいキーで再認証する場合は「再認証」にチェックしてください。'}
  let result
  try { result = build(cfg,map,input.device,upstream) }
  catch (e) { return {error:e.message} }
  if (funnel) {
    if (input.publish) {
      if (!cf) return {error:'Cloudflareにログインしてください。'}
      if (!/^[a-z0-9-]+\.ts\.net$/.test(tailnet)) return {error:'PCのTailscaleに接続してDNSサフィックスを確認してください。'}
      const pending={...state,upstream,cookie:input.customKeys?input.cookie:state.cookie}
      await deploy(cf,pending,input,()=>{
        state.kv=pending.kv
        if(pending.resource) Object.assign(state,pending)
        save()
      })
      gh=cf=undefined
    } else if (!state.resource || ['github','tailnet','client'].some(k=>state.config?.[k]!==input[k])) {
      return {error:'初回またはOAuth設定変更時はWorkerの配備を選んでください。'}
    }
  }
  const folder=fs.mkdtempSync(path.join(dir,'build-'))
  const output=path.join(folder,'muse-hook-helper-v1.sh')
  fs.writeFileSync(output,result.sh,{mode:0o600,flag:'wx'})
  state.upstream=upstream
  state.config={...cfg,reauth:false}
  save()
  return {output,regions,loginMode,resource:funnel?state.resource:null,
    privateURL:mcp&&!funnel?`https://${host}.${tailnet||'<tailnet>.ts.net'}/mcp`:null,
    endpoints:result.endpoints, ssh:ssh?`tailscale ssh root@${host}`:null}
}
const server=http.createServer(async(req,res)=>{
  res.setHeader('Cache-Control','no-store')
  res.setHeader('Referrer-Policy','no-referrer')
  res.setHeader('Content-Security-Policy',"default-src 'self'; frame-ancestors 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'self' https://github.com")
  if (req.headers.host !== new URL(origin).host) return res.writeHead(403).end()
  if (req.method==='GET' && req.url.startsWith('/github/callback?')) {
    let ok=false
    try { ok=await gh?.finish(new URL(req.url,origin).searchParams) } catch {}
    return res.writeHead(ok?200:400,{'Content-Type':'text/plain;charset=utf-8'}).end(ok?
      'GitHub連携が完了しました。このタブを閉じ、設定画面で「連携を確認」を押してください。':
      'GitHub連携を確認できませんでした。設定画面でCloudflare連携からやり直してください。')
  }
  if (req.method==='GET' && ['/','/ui.js'].includes(req.url)) {
    const js=req.url==='/ui.js'
    return res.writeHead(200,{'Content-Type':js?'text/javascript':'text/html;charset=utf-8'}).end(read(js?'ui.js':'index.html'))
  }
  if (req.method!=='POST'||req.headers.origin!==origin||req.headers['x-setup']!==token||busy) return res.writeHead(403).end()
  busy=true
  res.setHeader('Content-Type','application/json')
  try {
    let text=''
    req.setEncoding('utf8')
    for await (const chunk of req) { text+=chunk; if(text.length>16384) throw Error('length') }
    res.end(JSON.stringify(await action(req.url,JSON.parse(text))))
  } catch {
    res.end(JSON.stringify({error:'設定処理に失敗しました。Cloudflareの配備先、workers.devの有効化、WorkerとKVの編集権限、GitHubの設定を確認してください。'}))
  } finally {busy=false}
})
server.listen(0,'127.0.0.1',()=>{
  origin=`http://127.0.0.1:${server.address().port}`
  console.log(`ブラウザで開いてください。URLは共有しないでください。終了は Ctrl+C\n${origin}/#${token}`)
})
