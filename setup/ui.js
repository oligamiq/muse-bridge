const el=id=>document.getElementById(id)
const token=location.hash.slice(1)
async function call(route,body={}) {
  const r=await fetch(route,{method:'POST',headers:{'x-setup':token,'Content-Type':'application/json'},body:JSON.stringify(body)})
  if (!r.ok) throw Error('起動時に表示されたURLを開いてください。')
  const data=await r.json()
  if (data.error) throw Error(data.error)
  return data
}
const message=text=>{el('message').textContent=text}
function button(id,fn) {
  el(id).onclick=async()=>{
    el(id).disabled=true
    try { await fn() } catch(e){ message(e.message) } finally { el(id).disabled=false }
  }
}
let saved=false
function update(){
  const key=el('loginMode').value==='key'
  el('keyFields').hidden=!key
  el('browserHelp').hidden=key
  el('keyChoice').hidden=saved||!el('mcp').checked
  el('keys').hidden=!el('customKeys').checked
  el('cookieLabel').hidden=!el('funnel').checked
  el('deployment').hidden=!el('publish').checked
  el('cfFields').hidden=el('cfMode').value!=='manual'
  el('ghFields').hidden=el('githubMode').value!=='manual'
  el('ghLink').hidden=!el('ghFields').hidden
  el('manual').hidden=el('exit').value!=='manual'
  el('regions').hidden=el('mode').value!=='manual'
  el('funnel').disabled=!el('mcp').checked
  if (el('funnel').disabled) el('funnel').checked=false
  el('oauth').hidden=!el('funnel').checked
  el('rust').disabled=!el('exit').value
  if(el('rust').disabled) el('rust').checked=false
}
for(const id of ['exit','mode','mcp','funnel','publish','loginMode','customKeys','githubMode']) el(id).onchange=update
function detectPC({tailnet,exits}){
  el('tailscale').hidden=!!tailnet
  el('tailnet').value=tailnet||''
  while(el('exit').length>2) el('exit').remove(2)
  for(const p of exits) el('exit').add(new Option(`${p.name} (${p.online?'online':'offline'})`,`${p.ip} ${p.name}`))
  update()
}
button('tailscale',async()=>{
  message('PCの接続情報を取得中です。')
  detectPC(await call('/init'))
  message(el('tailnet').value?'PCの接続情報を取得しました。':'Tailscaleアプリの接続状態を確認してください。')
})
const fields=['host','github','client','tailnet','exitIP','exitName']
const flags=['ssh','mcp','rust','funnel']
try {
  const {settings:s,map,exits,auto,live,tailnet,prompt,resource}=await call('/init')
  el('prompt').value=prompt
  detectPC({tailnet,exits})
  el('publish').checked=!resource
  saved=!!(s||resource)
  if (s) {
    el('loginMode').value=s.loginMode??'key'
    for(const id of fields) el(id).value=s[id]??''
    for(const id of flags) el(id).checked=s[id]
    el('exit').value=s.exitIP?`${s.exitIP} ${s.exitName}`:''
    if(s.exitIP&&!el('exit').value) el('exit').value='manual'
    el('mode').value=['all','auto'].includes(s.selection)?s.selection:'manual'
  }
  el('source').textContent=`${live?'公式一覧':'同梱の一覧（取得失敗）'}・自動候補 ${auto}（既知の中継地点を優先）`
  for(const r of map){
    const box=document.createElement('details')
    const title=document.createElement('summary')
    title.textContent=`${r.name} (${r.code}) · ${r.nodes.length}台`
    box.append(title)
    for(const n of [null,...r.nodes]){
      const label=document.createElement('label'), check=document.createElement('input')
      check.type='checkbox'
      check.value=n?`${r.code}:${n.name}`:r.code
      check.checked=!!s?.selection.split(',').includes(check.value)
      label.append(check,n?` ${n.host} (${n.ip})`:' 地域全体')
      box.append(label)
    }
    el('regions').append(box)
  }
  update()
  el('generate').disabled=false
  message(s?'前回の設定を読み込みました。':'必要な機能を選択してください。')
} catch(e){ message(e.message) }
function disconnect(){
  el('createApp').disabled=el('confirm').disabled=true
  el('urls').textContent=el('identity').textContent=''
  el('manifest').value=''
}
el('cfMode').onchange=()=>{
  disconnect()
  el('accounts').hidden=true
  el('accounts').replaceChildren()
  el('apiToken').value=''
  update()
}
for(const id of ['account','apiToken','accounts']) el(id).oninput=disconnect
button('login',async()=>{
  disconnect()
  message('Wranglerを準備しています。開いたブラウザで認証してください。')
  const manual=el('cfMode').value==='manual'
  const {home,form,accounts}=await call('/login',{manual,account:el(manual?'account':'accounts').value.trim(),
    apiToken:manual?el('apiToken').value.trim():''})
  if(accounts){
    el('accounts').replaceChildren(...accounts.map(a=>new Option(a.name,a.id)))
    el('accounts').hidden=false
    return message('配備先を選択し、もう一度「Cloudflareに接続」を押してください。')
  }
  el('apiToken').value=''
  el('manifestForm').action=form.action
  el('manifest').value=form.manifest
  el('createApp').disabled=el('confirm').disabled=false
  el('urls').textContent=`Homepage URL: ${home}\nAuthorization callback URL: ${home}/callback`
  message('Cloudflare接続完了。GitHubの連携方法を選んでください。')
})
button('confirm',async()=>{
  const {github,client}=await call('/github/status')
  if(!github) return message('GitHubで作成を承認後、もう一度確認してください。')
  el('github').value=github
  el('client').value=client
  el('identity').textContent=`許可するユーザー：@${github}`
  el('github').readOnly=el('client').readOnly=true
  el('createApp').disabled=true
  message('ユーザー名を確認して30分以内に生成してください。')
})
el('githubMode').onchange=()=>{
  el('github').readOnly=el('client').readOnly=false
  el('identity').textContent=''
  update()
}
button('generate',async()=>{
  el('done').hidden=true
  const data={}
  for(const id of [...fields,'loginMode','githubMode']) data[id]=el(id).value.trim()
  for(const id of [...flags,'reauth','publish','retry']) data[id]=el(id).checked
  data.device=data.loginMode==='key'?el('device').value.trim():''
  data.reauth=data.loginMode==='key'&&data.reauth
  data.customKeys=!saved&&data.mcp&&el('customKeys').checked
  if(data.customKeys){
    data.upstream=el('upstream').value.trim()
    if(data.funnel) data.cookie=el('cookie').value.trim()
  }
  if(data.funnel&&data.publish){
    if(!el('urls').textContent) throw Error('先にCloudflareに接続してください。')
    if(data.githubMode==='manual') data.secret=el('secret').value.trim()
    else if(!el('identity').textContent) throw Error('GitHubの「連携を確認」を押してください。')
  }
  if(el('exit').value!=='manual') [data.exitIP,data.exitName]=el('exit').value.split(' ').concat('','')
  data.selection=el('mode').value==='manual'?[...el('regions').querySelectorAll(':checked')].map(x=>x.value).join(','):el('mode').value
  message(data.funnel&&data.publish?'Workerを配備しています…':'生成中…')
  const r=await call('/generate',data)
  el('result').textContent=[r.output,`DERP: ${r.regions}`,r.loginMode==='browser'&&el('browserHelp').textContent,r.ssh,r.resource&&`ChatGPT (OAuth): ${r.resource}`,
    r.privateURL&&`非公開MCP: ${r.privateURL}\nX-API-Key は settings.local.json の upstream`].filter(Boolean).join('\n')
  el('list').textContent=r.endpoints.map(([role,h,p,ip])=>`${role} ${h}:${p} ${ip||'DNS'}`).join('\n')
  saved=true
  for(const id of ['device','secret','upstream','cookie','apiToken']) el(id).value=''
  for(const id of ['reauth','retry','customKeys']) el(id).checked=false
  if(r.resource) el('publish').checked=false
  disconnect()
  update()
  el('done').hidden=false
  message('生成完了。SHには認証情報が入っています。')
})
button('copy',async()=>{await navigator.clipboard.writeText(el('prompt').value);message('コピーしました。')})
