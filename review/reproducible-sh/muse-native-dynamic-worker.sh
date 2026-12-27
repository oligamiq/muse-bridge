# Loaded only by a systemd DynamicUser service, not by the Muse hook.
set +x
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin LC_ALL=C
if [[ ${1-} == app && ${MUSE_WORKSPACE-} == /mnt/mcp ]]; then
  [[ ${LISTEN_PID-} == "$$" && ${LISTEN_FDS-} == 1 && ${LISTEN_FDNAMES-} == muse-key ]] || exit 81
  exec 0<&3 3<&-
  unset LISTEN_PID LISTEN_FDS LISTEN_FDNAMES
fi
[[ $# == 2 && $2 =~ ^[a-f0-9]{32}$ && $EUID != 0 && $(/usr/bin/id -g) != 0 ]] || exit 60
role=$1
run=$2
state=${STATE_DIRECTORY-}
[[ $state == "/var/lib/muse-m-pc-data-$run" && -d $state ]] || { printf 'state_directory_invalid STATE_DIRECTORY=%s\n' "${state:-unset}" >&2; exit 61; }
workspace=$state/workspace
project=$workspace/m-pc
muse_public_input_err=

write_state_error() {
  local leaf=$1 msg=$2 tmp=
  [[ -d $state && ! -L $state && -w $state ]] || return 0
  tmp=$(/usr/bin/mktemp -- "$state/.err.XXXXXXXX" 2>/dev/null) || return 0
  printf '%s\n' "${msg:0:4096}" > "$tmp" 2>/dev/null &&
    /usr/bin/mv -T -- "$tmp" "$state/$leaf" 2>/dev/null ||
    /usr/bin/rm -f -- "$tmp" 2>/dev/null || :
}
fail_state_error() {
  local leaf=$1 code=$2 msg=$3
  printf '%s\n' "$msg" >&2
  write_state_error "$leaf" "$msg"
  exit "$code"
}
digest_matches() {
  local hash
  [[ -f $1 && ! -L $1 ]] || return 1
  hash=$(/usr/bin/sha256sum -- "$1") || return 1
  [[ ${hash%% *} == "$2" ]]
}
public_inputs_present() {
  muse_public_input_err=
  if [[ -L $project ]]; then muse_public_input_err="project path is a symlink: $project"; return 1; fi
  if [[ ! -d $project/.npm-offline-cache/_cacache ]]; then muse_public_input_err="missing $project/.npm-offline-cache/_cacache"; return 1; fi
  if [[ ! -r $project/vendor/desktop/dist/index.js ]]; then muse_public_input_err="missing or unreadable $project/vendor/desktop/dist/index.js"; return 1; fi
  if ! digest_matches "$project/package.json" 9c7875919f273aa2fe0df4ef55dc61a297deac1b3f67e0f059228b7221f9dcf3; then
    muse_public_input_err="sha256 mismatch or unreadable: $project/package.json"; return 1
  fi
  if ! digest_matches "$project/package-lock.json" 0182e7411fbd410027fa6f7e8fbb26202d1967ed4391188016882c5ea35dcc6b; then
    muse_public_input_err="sha256 mismatch or unreadable: $project/package-lock.json"; return 1
  fi
  if [[ $muse_dynamic_public_prep != MUSE_SKIP_CONNECTOR=yes* ]] && ! digest_matches "$project/vendor/bin/cloudflared" 758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2; then
    muse_public_input_err="sha256 mismatch or unreadable: $project/vendor/bin/cloudflared"; return 1
  fi
}
# systemd may expose the public StateDirectory path via a link into
# /var/lib/private. The caller above verifies the exact systemd state path.
muse_dynamic_physical_workspace() {
  local root=$1 child=$1/workspace physical
  [[ ! -L $child ]] || return 1
  physical=$(/usr/bin/realpath -e -- "$child") || return 1
  case "$physical" in
    "$child"|"${root%/*}/private/${root##*/}/workspace") ;;
    *) return 1 ;;
  esac
  [[ $child -ef $physical && -O $physical ]] || return 1
  printf '%s\n' "$physical"
}
case $role in
  prepare)
    /usr/bin/rm -f -- "$state/.last-prep-error" 2>/dev/null || :
    [[ ! -L $workspace ]] || fail_state_error .last-prep-error 62 "workspace is a symlink: $workspace"
    /usr/bin/mkdir -p -m 0700 -- "$workspace" || fail_state_error .last-prep-error 62 "mkdir failed: $workspace"
    physical=$(muse_dynamic_physical_workspace "$state") || fail_state_error .last-prep-error 62 "physical workspace verification failed for $state"
    if [[ -e $project || -L $project ]]; then
      public_inputs_present || fail_state_error .last-prep-error 72 "${muse_public_input_err:-existing bundle invalid}"
      already_prepared=yes
    else already_prepared=no; fi
    tc_err=$(/usr/bin/mktemp -- /tmp/muse-tc.XXXXXXXX) || fail_state_error .last-prep-error 73 "mktemp failed in /tmp"
    rc=0
    toolchain=$(muse_dynamic_npm_toolchain 2>"$tc_err") || rc=$?
    if (( rc != 0 )); then
      err=$(/usr/bin/cat -- "$tc_err" 2>/dev/null || :)
      /usr/bin/rm -f -- "$tc_err"
      fail_state_error .last-prep-error "$rc" "${err:-toolchain resolution failed (rc=$rc)}"
    fi
    /usr/bin/rm -f -- "$tc_err"
    IFS=$'\t' read -r npm_kind node npm <<< "$toolchain"
    [[ $already_prepared != yes ]] || exit 0
    prep_log=$(/usr/bin/mktemp -- /tmp/muse-prep-run.XXXXXXXX) || fail_state_error .last-prep-error 73 "mktemp failed in /tmp"
    rc=0
    /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C /usr/bin/bash --noprofile --norc -c "$muse_dynamic_public_prep" prepare "$physical" "$npm" "$npm_kind" "${CREDENTIALS_DIRECTORY-}" >"$prep_log" 2>&1 || rc=$?
    if (( rc == 0 )); then
      /usr/bin/rm -f -- "$prep_log" "$state/.last-prep-error"
      exit 0
    else
      /usr/bin/cat -- "$prep_log" >&2 || :
      err=$(/usr/bin/tail -n 20 -- "$prep_log" 2>/dev/null || :)
      /usr/bin/rm -f -- "$prep_log"
      [[ -n $err ]] || err="public_prep failed with exit=$rc"
      write_state_error .last-prep-error "$err"
      case $rc in
        61) exit 71 ;;
        62) exit 72 ;;
        63) exit 73 ;;
        64) exit 74 ;;
        65) exit 75 ;;
        66) exit 76 ;;
        *) exit 77 ;;
      esac
    fi
    ;;
  npm)
    /usr/bin/rm -f -- "$state/.last-npm-error" 2>/dev/null || :
    public_inputs_present || fail_state_error .last-npm-error 63 "${muse_public_input_err:-public inputs missing or invalid}"
    tc_err=$(/usr/bin/mktemp -- /tmp/muse-tc.XXXXXXXX) || fail_state_error .last-npm-error 73 "mktemp failed in /tmp"
    rc=0
    toolchain=$(muse_dynamic_npm_toolchain 2>"$tc_err") || rc=$?
    if (( rc != 0 )); then
      err=$(/usr/bin/cat -- "$tc_err" 2>/dev/null || :)
      /usr/bin/rm -f -- "$tc_err"
      fail_state_error .last-npm-error "$rc" "${err:-toolchain resolution failed (rc=$rc)}"
    fi
    /usr/bin/rm -f -- "$tc_err"
    IFS=$'\t' read -r npm_kind node npm <<< "$toolchain"
    version=$("$node" --version) || fail_state_error .last-npm-error 64 "failed to query node version ($node)"
    [[ $version =~ ^v([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || fail_state_error .last-npm-error 64 "unexpected node version string: $version"
    major=${BASH_REMATCH[1]}; minor=${BASH_REMATCH[2]}; patch=${BASH_REMATCH[3]}
    (( 10#$major==24 || (10#$major==22 && (10#$minor>22 || (10#$minor==22 && 10#$patch>=3))) )) ||
      fail_state_error .last-npm-error 64 "unsupported node version: $version (need >=22.22.3 or 24.x)"
    cd -P -- "$project"
    npm_temp=$(/usr/bin/mktemp -d -- /tmp/muse-npm-offline.XXXXXXXX) || fail_state_error .last-npm-error 73 "mktemp failed in /tmp"
    trap '/usr/bin/rm -rf -- "$npm_temp"' EXIT
    empty=$npm_temp/empty
    : > "$empty"
    if [[ $npm_kind == cli ]]; then
      npm_cmd=("$node" "$npm")
    else
      npm_cmd=("$npm")
      [[ $npm != /opt/hatch-image/bin/npm ]] || export PATH=/usr/bin:/bin:/opt/hatch-image/bin
    fi
    export HOME="$project" npm_config_update_notifier=false NODE_OPTIONS=--v8-pool-size=1
    rc=0
    "${npm_cmd[@]}" ci --offline --ignore-scripts --no-audit --no-fund --cache=./.npm-offline-cache --userconfig=/dev/null --globalconfig="$empty" >"$npm_temp/npm.log" 2>&1 || rc=$?
    if (( rc != 0 )); then
      /usr/bin/cat -- "$npm_temp/npm.log" >&2 || :
      err=$(/usr/bin/grep -E 'npm error|npm ERR!|ERR!|code |errno ' -- "$npm_temp/npm.log" 2>/dev/null | /usr/bin/tail -n 10 || :)
      [[ -n $err ]] || err=$(/usr/bin/tail -n 10 -- "$npm_temp/npm.log" 2>/dev/null || :)
      [[ -n $err ]] || err="npm ci --offline failed with exit=$rc"
      write_state_error .last-npm-error "$err"
      exit "$rc"
    fi
    /usr/bin/rm -f -- "$state/.last-npm-error" 2>/dev/null || :
    ;;
  app)
    node=$(muse_auto_real_program /usr/bin/node) || { printf 'app node missing or untrusted: /usr/bin/node\n' >&2; exit 67; }
    keyfile=${CREDENTIALS_DIRECTORY-}/m-pc-worker-upstream-key
    home=${RUNTIME_DIRECTORY-}
    if [[ ${MUSE_WORKSPACE-} == /mnt/mcp ]]; then
      [[ $home == "/run/muse-m-pc-app-home-$run" && -d $home && -w $home ]] || exit 82
      [[ -w /mnt/mcp/work && -x /mnt/mcp/work ]] || exit 83
      [[ -w /mnt/mcp/rust && -x /mnt/mcp/rust ]] || exit 84
      # Consume the systemd-opened key before starting Desktop Commander.
      # The key never appears in execve's environment or a credential mount.
      preload=$(base64 -w0 <<'JS'
import fs from 'node:fs'
const key = fs.readFileSync(0, 'utf8').trimEnd()
fs.closeSync(0)
if (fs.openSync('/dev/null', 'r') !== 0 || !/^[a-f0-9]{64}$/.test(key)) process.exit(85)
process.env.MCP_PROXY_API_KEY = key
JS
      )
      export HOME="$home"
      cd /mnt/mcp/work
      proxy_env=()
      if [[ ! -f /mnt/mcp/tools/no-exit ]]; then
        proxy_env=(HTTP_PROXY=http://127.0.0.1:17868 HTTPS_PROXY=http://127.0.0.1:17868
          http_proxy=http://127.0.0.1:17868 https_proxy=http://127.0.0.1:17868)
      fi
      # Annotate only the stdio initialize reply. The proxy reads the
      # instructions through the MCP SDK and relays them to the client.
      instructions=$(base64 -w0 <<'MUSE_INSTRUCTIONS'
import fs from 'node:fs'
const write = process.stdout.write.bind(process.stdout)
process.stdout.write = (chunk, ...args) => {
  try {
    const msg = JSON.parse(String(chunk))
    if (msg.jsonrpc === '2.0' && msg.result?.serverInfo && msg.result.protocolVersion) {
      const rust = fs.existsSync('/mnt/mcp/tools/1.88.0/bin/cargo')
      msg.result.instructions = [
        msg.result.instructions,
        'Muse: run as a non-root user. Save projects in /mnt/mcp/work (persistent; SSH root path /home/hatch/workspace/mcp/work). HOME and /tmp are temporary.',
        rust ? 'Rust and Cargo 1.88.0 are installed.' : 'Managed Rust is not installed yet. Check cargo --version before use.',
        process.env.HTTPS_PROXY ? 'HTTP(S) proxy configured. Connectivity depends on the selected exit node. Other protocols may not work.' : 'No managed HTTP proxy configured.'
      ].filter(Boolean).join('\n')
      chunk = JSON.stringify(msg) + '\n'
    }
  } catch {}
  return write(chunk, ...args)
}
MUSE_INSTRUCTIONS
      )
      exec "$node" --import "data:text/javascript;base64,$preload" "$project/node_modules/mcp-proxy/dist/bin/mcp-proxy.mjs" \
        --host 127.0.0.1 --port 17866 --server stream --endpoint /mcp --stateless --no-modern --no-eventStore -- \
        /usr/bin/env -i PATH=/mnt/mcp/tools/1.88.0/bin:/usr/bin:/bin:/mnt/mcp/bin:/mnt/mcp/rust/cargo/bin \
        LC_ALL=C "HOME=$home" "${proxy_env[@]}" \
        NO_PROXY=127.0.0.1,localhost,::1 no_proxy=127.0.0.1,localhost,::1 \
        CARGO_NET_RETRY=5 RUSTUP_HOME=/mnt/mcp/rust/rustup CARGO_HOME=/mnt/mcp/rust/cargo \
        "$node" --import "data:text/javascript;base64,$instructions" "$project/vendor/desktop/dist/index.js"
    fi
    [[ $home == "/run/muse-m-pc-app-home-$run" && -d $home && -f $keyfile ]] || {
      printf 'app runtime or credential missing: home=%s keyfile=%s\n' "${home:-unset}" "${keyfile:-unset}" >&2
      exit 65
    }
    MCP_PROXY_API_KEY=
    if ! IFS= read -r MCP_PROXY_API_KEY < "$keyfile" && [[ -z $MCP_PROXY_API_KEY ]]; then
      printf 'app upstream key unreadable or empty: %s\n' "$keyfile" >&2
      exit 65
    fi
    [[ $MCP_PROXY_API_KEY =~ ^[a-f0-9]{64}$ ]] || {
      printf 'app upstream key invalid format (expected 64 hex chars)\n' >&2
      exit 65
    }
    proxy=$project/node_modules/mcp-proxy/dist/bin/mcp-proxy.mjs
    desktop=$project/vendor/desktop/dist/index.js
    [[ -f $proxy && ! -L $proxy && -f $desktop && ! -L $desktop ]] || {
      printf 'app entrypoint missing or symlinked: proxy=%s desktop=%s\n' "$proxy" "$desktop" >&2
      exit 66
    }
    export HOME="$home" MCP_PROXY_API_KEY
    cd -P -- "$project"
    exec "$node" "$proxy" --host 127.0.0.1 --port 17866 --server stream --endpoint /mcp --no-modern --no-eventStore -- \
       /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C "HOME=$home" "$node" "$desktop"
    ;;
  *) exit 60 ;;
esac
