import { randomBytes } from 'node:crypto'

// GitHub's manifest flow issues the app credentials directly to the local
// setup process. Never return the response (which includes a PEM) to the UI.
export function githubLink(origin, home, name) {
  const state = randomBytes(32).toString('hex')
  let waiting = true
  let linked
  let expires = Date.now() + 15*60*1000
  function credentials() {
    if (Date.now() >= expires) linked = undefined
    return linked
  }
  return {
    home,
    form: {
      action: `https://github.com/settings/apps/new?state=${state}`,
      manifest: JSON.stringify({
        name, url: home, public:false, redirect_url: `${origin}/github/callback`,
        callback_urls:[`${home}/callback`], hook_attributes:{active:false,url:`${home}/webhook`},
        default_events:[], default_permissions:{}, request_oauth_on_install:false
      })
    },
    async finish(params) {
      const code=params.get('code')
      if (!waiting || Date.now() >= expires || params.get('state') !== state ||
          !code || !/^[a-zA-Z0-9_-]{8,256}$/.test(code)) return false
      waiting=false
      const response=await fetch(`https://api.github.com/app-manifests/${code}/conversions`,{
        method:'POST',redirect:'error',signal:AbortSignal.timeout(15000),
        headers:{Accept:'application/vnd.github+json','User-Agent':'Muse-Installer'}
      })
      if (!response.ok) return false
      const {owner,client_id,client_secret,html_url}=await response.json()
      if (owner?.type!=='User' || !/^[a-z0-9-]{1,39}$/i.test(owner.login??'') ||
          !client_id || !client_secret || !/^https:\/\/github\.com\/apps\/[\w-]+$/.test(html_url)) return false
      linked={github:owner.login,client:client_id,secret:client_secret}
      expires=Date.now()+30*60*1000
      return true
    },
    identity() {
      const c=credentials()
      return c ? {github:c.github,client:c.client} : {}
    },
    credentials
  }
}
