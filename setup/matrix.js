// Linux only. No production credentials, network or host system manager.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import {fileURLToPath} from 'node:url'
import {execFile,spawn} from 'node:child_process'
import {once} from 'node:events'
import {promisify} from 'node:util'
import {gunzipSync} from 'node:zlib'
import {build, fallback, recommend} from './build.js'
import assert from 'node:assert/strict'

const exec=promisify(execFile)
const root=fileURLToPath(new URL('../',import.meta.url))
const suite=process.argv[2]||'transport'
const limit=Number(process.argv[3]||Infinity)
const tmp=fs.mkdtempSync(path.join(os.tmpdir(),'muse-matrix-'))
const profiles=[]
for(const [mode,ssh,mcp,funnel] of [
  ['ssh',true,false,false],['serve',false,true,false],['serveSSH',true,true,false],
  ['funnel',false,true,true],['funnelSSH',true,true,true]
]){
  for(const extra of ['none','exit','rust']){
    profiles.push({id:`${mode}-${extra}`,host:'muse-demo',ssh,mcp,funnel,rust:extra==='rust',
      exitIP:extra==='none'?'':'100.101.102.103',exitName:extra==='none'?'':'pc.demo.ts.net'})
  }
}
const regions={auto:recommend(fallback,{Self:{Relay:'nyc'}},'muse-demo'),region:'ord',
  node:`tok:${fallback.find(r=>r.code==='tok').nodes[0].name}`,all:'all'}
const formats={
  lf:s=>s,crlf:s=>s.replaceAll('\n','\r\n'),
  mixed:s=>s.split('\n').map((line,i)=>i%2?line+'\r':line).join('\n').replace(/\r$/,''),
  missing:s=>s.slice(0,-1)
}
const key='a'.repeat(64)
// Exercise the actual loopback generator with a pre-existing Worker and dummy
// configuration. /init and /login are deliberately never requested.
async function transitions(){
  let accepted=0,blocked=0
  const dir=path.join(tmp,'.muse-installer')
  fs.mkdirSync(dir,{mode:0o700})
  const common={tailnet:'demo.ts.net',client:'demo-client',github:'demo',selection:'auto',reauth:false,device:'',publish:false}
  for(const from of profiles){
    const config={...from,...common}
    fs.writeFileSync(path.join(dir,'settings.local.json'),JSON.stringify({config,upstream:key,
      resource:'https://fixture.demo.workers.dev/mcp/sh'}),{mode:0o600})
    const child=spawn(process.execPath,[path.join(root,'setup/start.js')],{
      env:{HOME:tmp,PATH:'/usr/bin:/bin'},stdio:['ignore','pipe','inherit']})
    try{
      const url=new URL((await once(child.stdout,'data'))[0].toString().trim().split('\n').at(-1))
      const generate=async p=>{
        const r=await fetch(new URL('/generate',url),{method:'POST',headers:{
          Origin:url.origin,'X-Setup':url.hash.slice(1),'Content-Type':'application/json'
        },body:JSON.stringify({...p,...common}),signal:AbortSignal.timeout(5000)})
        assert.equal(r.status,200)
        return r.json()
      }
      for(const to of profiles){
        const result=await generate(to)
        if(from.mcp!==to.mcp){
          assert.match(result.error,/SSH専用とMCPあり/)
          assert(!result.output)
          blocked++
        }else{
          assert.equal(result.error,undefined)
          const expected=build({...to,...common,regions:recommend(fallback,{},to.host)},fallback,'',key)
          assert(fs.readFileSync(result.output,'utf8')===expected.sh,`${from.id}->${to.id}`)
          accepted++
          assert((await generate(from)).output)
        }
      }
    }finally{
      child.kill()
      if(child.exitCode===null&&child.signalCode===null) await once(child,'exit')
    }
  }
  assert.equal(accepted,153)
  assert.equal(blocked,72)
  console.log({accepted,blocked})
}
const cache=new Map()
function artifact(p,region,auth) {
  const id=`${p.id}-${region}-${auth}`
  if(cache.has(id)) return cache.get(id)
  const {sh,endpoints}=build({...p,tailnet:'demo.ts.net',regions:regions[region],reauth:auth==='renew'},fallback,
    auth==='saved'?'':`tskey-auth-${auth}`,key)
  const packed=sh.split('\n').filter(l=>l.startsWith('#|')).map(l=>l.slice(2)).join('')
  const body=gunzipSync(Buffer.from(packed,'base64')).toString()
  assert.equal(body.match(/^muse_main "\$@"$/gm)?.length,1)
  const plan=endpoints.map(([role,h,port,ip])=>`pending ${role} ${h}:${port} ${ip||'DNS'}\n`).join('')
  const spec=[p.ssh?'enabled':'disabled',p.mcp?(p.funnel?'funnel':'serve'):'ssh',
    p.exitIP?'ok':'disabled',p.rust?'installed':'disabled',regions[region],auth].join(' ')
  const a={sh,body,plan,spec}
  cache.set(id,a)
  return a
}
const cases=[]
for(const p of profiles){
  for(const region of Object.keys(regions)) for(const auth of ['first','saved','renew']){
    if(suite==='transport') for(const format of Object.keys(formats))
      cases.push({id:`${p.id}/${region}/${auth}/${format}`,p,region,auth,format})
    if(suite==='runtime') cases.push({id:`${p.id}/${region}/${auth}`,p,region,auth})
  }
  if(suite==='change') for(const q of profiles) if(p.mcp===q.mcp)
    cases.push({id:`${p.id}->${q.id}`,p,region:'auto',auth:'saved',q})
  if(suite==='restart'||suite==='watch') cases.push({id:p.id,p,region:'auto',auth:'first'})
}
if(suite==='api'){
  try{await transitions()}finally{fs.rmSync(tmp,{recursive:true,force:true})}
  process.exit(0)
}
assert(cases.length>0)
const jobs=cases.filter(c=>!process.argv[4]||new RegExp(process.argv[4]).test(c.id)).slice(0,limit)
assert(jobs.length)
let next=0,passed=0,maxMs=0
const failures=[]
const write=(file,s,mode=0o600)=>fs.writeFileSync(path.join(tmp,file),s,{mode})
write('passwd','root:x:0:0:root:/root:/bin/bash\n',0o644)
write('systemctl',fs.readFileSync(path.join(root,'setup/matrix-manager.sh')),0o755)
async function run({id,p,region,auth,format,q},index){
  const name=String(index)
  const folder=path.join(tmp,name)
  fs.mkdirSync(folder)
  try{
    const a=artifact(p,region,auth)
    write(`${name}/spec`,a.spec+'\n')
    write(`${name}/plan`,a.plan)
    if(format){
      const text=formats[format](a.sh)
      assert(Buffer.byteLength(text)<=262144)
      write(`${name}/sh`,text)
      write(`${name}/expected`,a.body)
    }else{
      write(`${name}/body`,a.body.replace(/^muse_main "\$@"$/m,''))
      if(q){
        const b=artifact(q,region,auth)
        write(`${name}/next`,b.body.replace(/^muse_main "\$@"$/m,''))
        write(`${name}/target`,b.spec+'\n')
      }
    }
    const {stdout}=await exec('bwrap',['--unshare-all','--uid','0','--gid','0','--die-with-parent',
      '--clearenv','--setenv','HOME','/home/hatch','--setenv','PATH','/usr/bin:/bin',
      '--ro-bind','/usr','/usr','--symlink','usr/bin','/bin','--symlink','usr/lib','/lib',
      '--symlink','usr/lib64','/lib64','--ro-bind',path.join(tmp,'passwd'),'/etc/passwd',
      '--ro-bind',path.join(tmp,'systemctl'),'/usr/bin/systemctl',
      '--ro-bind',path.join(tmp,'systemctl'),'/usr/bin/systemd-run',
      '--dev','/dev','--proc','/proc','--dir','/etc/profile.d','--dir','/run/systemd/system','--dir','/var/lib',
      '--dir','/home/hatch/workspace','--dir','/tmp','--ro-bind',folder,'/case',
      '--ro-bind',path.join(root,'files/hooks/muse-hook-helper.sh'),'/hook',
      '--ro-bind',path.join(root,'setup/matrix-case.sh'),'/test',
      '--chdir','/tmp','bash','/test',suite],{timeout:35000})
    assert.match(stdout,/^pass \d+\n$/)
    maxMs=Math.max(maxMs,Number(stdout.split(' ')[1]))
    passed++
  }catch(e){
    const failure={id,code:e.code,signal:e.signal,killed:e.killed,
      reason:(e.stderr||e.message).slice(0,400)}
    if(failures.length<6) console.error(failure)
    failures.push(failure)
  }finally{fs.rmSync(folder,{recursive:true,force:true})}
}
try{
  await Promise.all(Array.from({length:Math.min(4,os.availableParallelism(),Number(process.env.MATRIX_JOBS||4))},async()=>{
    while(next<jobs.length){const i=next++;await run(jobs[i],i)}
  }))
  console.log(JSON.stringify({suite,total:jobs.length,passed,failed:failures.length,maxMs}))
  if(failures.length) {
    const log=path.join(os.tmpdir(),`muse-${suite}-${process.pid}.json`)
    fs.writeFileSync(log,JSON.stringify(failures,null,2),{flag:'wx',mode:0o600})
    console.error(log)
    process.exitCode=1
  }
}finally{fs.rmSync(tmp,{recursive:true,force:true})}
