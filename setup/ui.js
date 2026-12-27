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
function update(){
  el('manual').hidden=el('exit').value!=='manual'
  el('regions').hidden=el('mode').value!=='manual'
  el('funnel').disabled=!el('mcp').checked
  if (el('funnel').disabled) el('funnel').checked=false
  el('oauth').hidden=!el('funnel').checked
  el('rust').disabled=!el('exit').value
  if(el('rust').disabled) el('rust').checked=false
}
for(const id of ['exit','mode','mcp','funnel']) el(id).onchange=update
const fields=['host','github','client','tailnet','exitIP','exitName']
const flags=['ssh','mcp','rust','funnel']
try {
  const {settings:s,map,exits,auto,live,tailnet,prompt,resource}=await call('/init')
  el('prompt').value=prompt
  el('tailnet').value=tailnet||''
  el('publish').checked=!resource
  for(const p of exits) el('exit').add(new Option(`${p.name} (${p.online?'online':'offline'})`,`${p.ip} ${p.name}`))
  if (s) {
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
button('login',async()=>{
  message('Wranglerを準備しています。開いたブラウザで認証してください。')
  const {home}=await call('/login')
  el('urls').textContent=`Homepage URL: ${home}\nAuthorization callback URL: ${home}/callback`
  message('GitHub OAuth Appに上記のURLを設定してください。')
})
button('generate',async()=>{
  el('done').hidden=true
  const data={}
  for(const id of [...fields,'device','secret']) data[id]=el(id).value.trim()
  for(const id of [...flags,'reauth','publish','retry']) data[id]=el(id).checked
  if(el('exit').value!=='manual') [data.exitIP,data.exitName]=el('exit').value.split(' ').concat('','')
  data.selection=el('mode').value==='manual'?[...el('regions').querySelectorAll(':checked')].map(x=>x.value).join(','):el('mode').value
  message(data.funnel&&data.publish?'Workerを配備しています…':'生成中…')
  const r=await call('/generate',data)
  el('result').textContent=[r.output,`DERP: ${r.regions}`,r.ssh,r.resource&&`ChatGPT (OAuth): ${r.resource}`,
    r.privateURL&&`非公開MCP: ${r.privateURL}\nX-API-Key は settings.local.json の upstream`].filter(Boolean).join('\n')
  el('list').textContent=r.endpoints.map(([role,h,p,ip])=>`${role} ${h}:${p} ${ip||'DNS'}`).join('\n')
  for(const id of ['device','secret']) el(id).value=''
  for(const id of ['reauth','publish','retry']) el(id).checked=false
  el('done').hidden=false
  message('生成完了。SHには認証情報が入っています。')
})
button('copy',async()=>{await navigator.clipboard.writeText(el('prompt').value);message('コピーしました。')})
