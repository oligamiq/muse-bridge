#!/usr/bin/env bash
# Stage the fixed public npm cache. Installation remains in the existing systemd npm ci job.
set -euo pipefail
umask 077
export LC_ALL=C
fail() { printf 'npm_cache_refused=%s\n' "$1" >&2; exit 2; }
[[ ( $# == 3 && $1 == --plan ) || ( ( $# == 4 || $# == 5 || $# == 6 || $# == 7 || $# == 8 ) && $1 == --prepare ) ]] || fail arguments
manifest=$2; lock=$3
[[ -f $manifest && ! -L $manifest && -f $lock && ! -L $lock ]] || fail inputs
manifest_sha=9c7875919f273aa2fe0df4ef55dc61a297deac1b3f67e0f059228b7221f9dcf3
lock_sha=0182e7411fbd410027fa6f7e8fbb26202d1967ed4391188016882c5ea35dcc6b
actual=$(/usr/bin/sha256sum -- "$manifest") || fail manifest_read
[[ ${actual%% *} == "$manifest_sha" ]] || fail manifest_sha
actual=$(/usr/bin/sha256sum -- "$lock") || fail lock_read
[[ ${actual%% *} == "$lock_sha" ]] || fail lock_sha
urls=$(/usr/bin/jq -er '
  select(.lockfileVersion == 3 and .packages[""].dependencies["mcp-proxy"] == "6.7.18")
  | [.packages | to_entries[] | select(.key != "") | .value]
  | select(length == 104 and all(.[]; (.resolved | type) == "string" and
      (.resolved | startswith("https://registry.npmjs.org/") and endswith(".tgz")) and
      (.integrity | type) == "string" and (.integrity | startswith("sha512-"))))
  | map(.resolved) | unique[]' -- "$lock") || fail lock_scope
mapfile -t specs <<<"$urls"
if [[ $1 == --plan ]]; then
  printf 'npm_cache_plan=public_registry; tarballs=%s\n' "${#specs[@]}"
  exit 0
fi

destination=$4
workspace=${destination%/m-pc}
[[ $destination == /*/workspace/m-pc && -d $workspace && ! -L $workspace &&
   $(/usr/bin/realpath -e -- "$workspace") == "$workspace" &&
   ! -e $destination && ! -L $destination ]] || fail destination
if [[ ${6-} == cli ]]; then
  npm_exec=${5-}
else
case ${5-} in
  /opt/hatch-image/bin/npm|/usr/bin/npm|/usr/local/bin/npm) npm_exec=$5 ;;
  "") npm_exec=/usr/bin/npm; [[ -x $npm_exec ]] || npm_exec=/opt/hatch-image/bin/npm ;;
  *) fail npm_path ;;
esac
[[ -x $npm_exec ]] || fail npm_missing
fi
npm_kind=${6-}
npm_userconfig=${7-}
npm_ca=${8-}
npm_path=/usr/bin:/bin
if [[ $npm_kind == cli ]]; then
  # A DynamicUser service may only invoke npm through the pinned node CLI shim.
  [[ $npm_exec =~ ^(/[a-zA-Z0-9_.+@:-]+)+/npm-cli\.js$ && -f $npm_exec && ! -L $npm_exec &&
     -r $npm_exec && -x /usr/bin/node ]] || fail npm_path
  npm_cmd=(/usr/bin/node "$npm_exec")
else
  [[ -z $npm_kind || $npm_kind == launcher ]] || fail npm_path
  npm_cmd=("$npm_exec")
  [[ $npm_exec != /opt/hatch-image/bin/npm ]] || npm_path=/usr/bin:/bin:/opt/hatch-image/bin
fi
# Protected per-run npm userconfig (proxy/CA) or the isolated empty default.
[[ -z $npm_userconfig || ( $npm_userconfig == /run/credentials/muse-*.service/m-pc-egress_npmrc && -f $npm_userconfig && ! -L $npm_userconfig && -r $npm_userconfig ) ]] || fail npm_userconfig
# Additive CA override must be an absolute regular file, never a directory path.
[[ -z $npm_ca || ( $npm_ca == /* && -f $npm_ca && ! -L $npm_ca && -r $npm_ca ) ]] || fail npm_ca
temp=$(/usr/bin/mktemp -d -- "$workspace/.muse-npm-cache.XXXXXXXX") || fail temporary
trap '/usr/bin/rm -rf -- "$temp"' EXIT
/usr/bin/install -d -m 0700 -- "$temp/home" "$temp/project" "$temp/project/.npm-offline-cache"
: > "$temp/empty-global"
/usr/bin/install -m 0600 -- "$manifest" "$temp/project/package.json"
/usr/bin/install -m 0600 -- "$lock" "$temp/project/package-lock.json"
actual=$(/usr/bin/sha256sum -- "$temp/project/package.json") || fail manifest_read
[[ ${actual%% *} == "$manifest_sha" ]] || fail manifest_sha
actual=$(/usr/bin/sha256sum -- "$temp/project/package-lock.json") || fail lock_read
[[ ${actual%% *} == "$lock_sha" ]] || fail lock_sha
# No caller npm config, credentials, private registry or lifecycle scripts.
# A protected userconfig may add only proxy/CA settings for the egress path.
n=(/usr/bin/env -i PATH="$npm_path" LC_ALL=C "HOME=$temp/home")
[[ -z $npm_ca ]] || n+=(NODE_EXTRA_CA_CERTS="$npm_ca")
[[ -z $npm_userconfig || ! -f ${npm_userconfig%/*}/m-pc-egress_system ]] || n+=(NODE_USE_SYSTEM_CA=1)
n+=("${npm_cmd[@]}"
   "--cache=$temp/project/.npm-offline-cache" --registry=https://registry.npmjs.org/
   --strict-ssl=true --fetch-retries=0 --fetch-timeout=15000 --maxsockets=8
   --userconfig="${npm_userconfig:-/dev/null}" "--globalconfig=$temp/empty-global"
   --logs-max=0 --ignore-scripts --no-audit --no-fund)
fail_npm() {
  local reason=$1 log=$2 err=
  err=$(/usr/bin/grep -E 'npm error|npm ERR!|ERR!|code |errno |reason:' -- "$log" 2>/dev/null | /usr/bin/head -n 5 || :)
  [[ -n $err ]] || err=$(/usr/bin/tail -n 5 -- "$log" 2>/dev/null || :)
  if [[ -n $err ]]; then
    err=$(printf '%s' "$err" | /usr/bin/tr '\r\n' '  ')
    printf 'npm_cache_refused=%s: %s\n' "$reason" "${err:0:350}" >&2
    exit 2
  fi
  fail "$reason"
}
cd -- "$temp/project"
log=$temp/npm.log
[[ -z $npm_userconfig ]] || log=/dev/null
if [[ -n ${MUSE_PUBLIC_FILES-} ]]; then
  [[ $MUSE_PUBLIC_FILES =~ ^/run/muse-public-download-[a-f0-9]{32}$ ]] || fail public_path
  n+=(--offline)
  for i in "${!specs[@]}"; do
    key=$(printf '%s' "${specs[i]}" | /usr/bin/sha256sum) || fail tarball_name
    specs[i]=$MUSE_PUBLIC_FILES/${key%% *}.tgz
    [[ -f ${specs[i]} && ! -L ${specs[i]} ]] || fail tarball_missing
  done
fi
for ((i=0; i<${#specs[@]}; i+=16)); do
  "${n[@]}" cache add "${specs[@]:i:16}" >"$log" 2>&1 || fail_npm cache_add "$log"
done
"${n[@]}" cache verify >"$log" 2>&1 || fail_npm cache_verify "$log"
[[ -d $temp/project/.npm-offline-cache/_cacache && ! -L $temp/project/.npm-offline-cache/_cacache ]] || fail cache_output
/usr/bin/mv -T --no-clobber -- "$temp/project" "$destination" || fail publish
[[ ! -e $temp/project ]] || fail no_overwrite
printf 'npm_cache_prepared_for_systemd\n'
