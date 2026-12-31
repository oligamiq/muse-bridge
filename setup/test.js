import assert from 'node:assert/strict'
import { gunzipSync } from 'node:zlib'
import { execFileSync } from 'node:child_process'
import { build, fallback, recommend } from './build.js'
import { githubLink } from './github.js'
import { deploy } from './deploy.js'
import fs from 'node:fs'
import tls from 'node:tls'
import { EventEmitter } from 'node:events'
import { check, destinations, controlBatch } from '../review/reproducible-sh/muse-permissions.js'

const cfg = {host:'muse-demo',regions:'tok,ord',mcp:true,ssh:true,rust:false,funnel:true,reauth:false}
const key = 'a'.repeat(64)
const generate = (overrides={}, device='tskey-auth-example') => {
  const {sh}=build({...cfg,...overrides},fallback,device,key)
  const packed=sh.split('\n').filter(x=>x.startsWith('#|')).map(x=>x.slice(2)).join('')
  const body=gunzipSync(Buffer.from(packed,'base64')).toString()
  assert(!body.includes('tskey-auth-template'))
  assert(body.includes('readonly muse_host=muse-demo\n'))
  assert(body.includes('readonly muse_prepared_upstream='+Buffer.from(key+'\n').toString('base64')))
  assert(sh.replaceAll('\n','\r\n').length<262144)
  if(process.platform!=='win32'){
    for(const input of [sh,body]) execFileSync('bash',['-n'],{input})
  }
  return body
}
assert.match(generate({mcp:false,funnel:false}),/readonly muse_mcp=no/)
assert.match(generate({funnel:false,ssh:false}),/readonly muse_funnel=no/)
assert.match(generate({rust:true,exitIP:'100.99.0.1',exitName:'pc.demo.ts.net'}),/readonly muse_rust=yes/)
assert.match(generate({},''),/readonly muse_device_key=''/)
assert.throws(()=>generate({reauth:true},''))
assert.throws(()=>generate({},'tskey-api-example'))
assert(generate().includes('readonly muse_device_key='+Buffer.from('tskey-auth-example\n').toString('base64')))
assert.doesNotMatch(generate(),/muse_login_mode|muse_ts_browser_login|muse-tailscale-login\.txt/)
assert.match(generate({reauth:true}),/readonly muse_reauth=yes/)
assert.match(generate({regions:'all'}),/readonly muse_regions=all/)
for(const overrides of [{host:'a\nid'},{regions:'bad;id'},{regions:'missing'},{rust:true},{mcp:false}]){
  assert.throws(()=>generate(overrides))
}
const tok=fallback.find(r=>r.code==='tok')
const one=`tok:${tok.nodes[0].name}`
assert.match(generate({regions:one}),new RegExp(`readonly muse_regions=${one}`))
assert.equal(recommend(fallback,{Self:{Relay:'nyc'},Peer:{p:{HostName:'muse-demo',Relay:'sea'}}},cfg.host),'nyc,sea')
const endpoints=destinations(fallback,one)
assert.equal(endpoints.filter(x=>x[2]===443).length,5)
const planned=destinations(fallback,one,{mcp:true,funnelHost:'muse-demo.demo.ts.net',exit:true,rust:true})
const pairs=planned.map(([,host,port])=>`${host}:${port}`)
assert.equal(new Set(pairs).size,pairs.length)
for(const host of ['controlplane.tailscale.com','login.tailscale.com',tok.nodes[0].host]){
  assert(pairs.includes(`${host}:443`))
}
assert(!destinations(fallback,'all').some(([, ,port])=>port===80))
assert.throws(()=>destinations(fallback,'missing'))
assert(pairs.includes(`${tok.nodes[0].host}:3478`))
for(const host of ['github.com','release-assets.githubusercontent.com','registry.npmjs.org',
  'muse-demo.demo.ts.net','index.crates.io','static.rust-lang.org','ziglang.org']) assert(pairs.includes(`${host}:443`))
assert(!endpoints.some(([role,h])=>role==='exit'||role==='funnel'||h==='registry.npmjs.org'))
// Inspect the literal destination and the independently verified TLS identity.
const tlsConnect=tls.connect
try {
  const options=[]
  tls.connect=opts=>{
    options.push(opts)
    const socket=new EventEmitter()
    socket.destroy=()=>{}
    queueMicrotask(()=>socket.emit('secureConnect'))
    return socket
  }
  const probes=planned.filter(([role])=>['control','tok','funnel'].includes(role))
  assert.deepEqual(await check(probes,[]),['ok','ok','ok'])
  for(const [i,[,name,port,ip]] of probes.entries()){
    assert.deepEqual(options[i],{host:ip||name,port,family:4,servername:name,
      minVersion:'TLSv1.2',rejectUnauthorized:true})
  }
} finally {tls.connect=tlsConnect}
console.log('derp_ipv4_and_tls_identity=pass')
{
  const resolver={resolve4:async host=>host.startsWith('control')?
    ['192.0.2.1','192.0.2.1','192.0.2.2','127.0.0.1','::1','10.0.0.1']:['192.0.2.2','192.0.2.3']}
  const [first]=await controlBatch(endpoints,[],'',resolver)
  assert.deepEqual(first.slice(0,3).map(e=>e[3]),['192.0.2.1','192.0.2.2','192.0.2.3'])
  const saved=first.slice(0,3).map(([r,h,p,ip],i)=>`${['ok','pending','denied'][i]} ${r} ${h}:${p} ${ip}`).join('\n')
  const [again,prior]=await controlBatch(endpoints,['ok','pending','denied',...first.slice(3).map(()=>'ok')],saved,{resolve4:async()=>['192.0.2.9']})
  assert.deepEqual(again,first)
  const tried=[]
  await check(again,prior,async e=>{tried.push(e[3]);return 'ok'})
  assert.deepEqual(tried,['192.0.2.2'])
  const [empty]=await controlBatch(endpoints,[],'',{resolve4:async()=>{throw Error()}})
  assert.deepEqual(empty,endpoints)
  console.log('control_dns_dedup_and_retry=pass')
}
assert.throws(()=>generate({tailnet:'example.com'}))
let calls=0
const statuses=await check(endpoints,['ok','denied','pending'],async()=>{calls++;return 'ok'})
assert.equal(calls,endpoints.length-2)
assert.deepEqual(statuses.slice(0,3),['ok','denied','ok'])
console.log('features=pass template=pass invalid_settings=pass regions=pass retry_only_pending=pass')
const home='https://muse-0123456789ab.demo.workers.dev'
const link=githubLink('http://127.0.0.1:1234',home,'muse-0123456789ab')
const params=new URL(link.form.action).searchParams
params.set('code','fixture123')
const manifest=JSON.parse(link.form.manifest)
assert.deepEqual(manifest.callback_urls,[`${home}/callback`])
assert.equal(manifest.public,false)
assert.equal(await link.finish(new URLSearchParams('state=wrong&code=fixture123')),false)
const original=globalThis.fetch
try {
  globalThis.fetch=async(url,opts)=>{
    assert.equal(url,'https://api.github.com/app-manifests/fixture123/conversions')
    assert.equal(opts.method,'POST')
    return Response.json({owner:{type:'User',login:'demo'},client_id:'fixture',client_secret:'example-only',html_url:'https://github.com/apps/demo'})
  }
  assert(await link.finish(params))
  assert.equal(await link.finish(params),false)
  assert.deepEqual(link.identity(),{github:'demo',client:'fixture'})
} finally {globalThis.fetch=original}
const state={name:manifest.name,upstream:key,cookie:'b'.repeat(64)}
let paths,fail=true,created=0
const cf={subdomain:'demo',api:async route=>{
  if(route==='workers/scripts') return []
  created++
  return {id:'mock'}
},publish:async args=>{
  paths=[args[1],args[3]]
  assert.equal(JSON.parse(fs.readFileSync(paths[1])).GITHUB_CLIENT_SECRET,'example-only')
  if(fail) throw Error('mock failure')
}}
const publish=()=>deploy(cf,state,{...link.credentials(),host:cfg.host,tailnet:'demo.ts.net'},()=>{})
await assert.rejects(publish,/mock failure/)
assert(paths.every(p=>!fs.existsSync(p)))
fail=false
assert.equal(await publish(),`${home}/mcp/sh`)
assert.equal(created,1)
assert(paths.every(p=>!fs.existsSync(p)))
console.log('manual_key=pass github_manifest_mock=pass deployment_retry_mock=pass')
