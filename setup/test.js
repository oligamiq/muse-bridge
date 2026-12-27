import assert from 'node:assert/strict'
import { gunzipSync } from 'node:zlib'
import { execFileSync } from 'node:child_process'
import { build, fallback, recommend } from './build.js'
import { check, destinations } from '../review/reproducible-sh/muse-permissions.js'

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
assert.equal(endpoints.filter(x=>x[2]===443).length,3)
let calls=0
const statuses=await check(endpoints,['ok','denied','pending'],async()=>{calls++;return 'ok'})
assert.equal(calls,endpoints.length-2)
assert.deepEqual(statuses.slice(0,3),['ok','denied','ok'])
console.log('features=pass template=pass invalid_settings=pass regions=pass retry_only_pending=pass')
