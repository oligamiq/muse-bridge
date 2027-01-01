# Sourced only in the dedicated Muse DynamicUser build. The app never
# receives the device key, the state directory or access to the LocalAPI.
muse_workspace_guard() {
  local path rest meta mode
  muse_workspace_error=invalid_home
  [[ $EUID == 0 && $HOME =~ ^(/[a-zA-Z0-9_.-]+)+$ && $(realpath -e "$HOME/workspace") == "$HOME/workspace" ]] || return 1
  # Only the two Muse volume directories may have the observed shared mode.
  path=/
  rest=${HOME#/}/workspace
  while :; do
    meta=$(stat -c %u:%g:%a -- "$path") || meta=missing
    muse_workspace_error="path=$path uid_gid_mode=$meta"
    [[ -d $path && ! -L $path && $meta =~ ^0:[0-9]+:([0-7]{3,4})$ ]] || return 1
    mode=$((8#${BASH_REMATCH[1]}))
    if (( (mode & 0022) && !(mode & 01000) )); then
      case "$path:$meta" in
        /home/hatch:0:65534:2770|/home/hatch/workspace:0:0:2770) ;;
        *) return 1 ;;
      esac
    fi
    [[ -n $rest ]] || break
    path=${path%/}/${rest%%/*}
    if [[ $rest == */* ]]; then rest=${rest#*/}; else rest=; fi
  done
}

# Root-only parent. The offline installer sees only public files via a
# read-only bind; credentials, permission state and work files stay separate.
muse_cache_prepare() (
  umask 077
  local ws=$HOME/workspace
  cd -P -- "$ws" && [[ $PWD == "$ws" && $(stat -c %u .) == 0 ]] || return 1
  [[ -d .muse-bridge ]] || mkdir -m 700 .muse-bridge || return 1
  [[ ! -L .muse-bridge ]] && cd -P .muse-bridge &&
    [[ $PWD == "$ws/.muse-bridge" && $(stat -c %u:%a .) =~ ^0:(700|2700)$ ]] || return 1
  [[ -d downloads ]] || mkdir -m 755 downloads || return 1
  [[ -d ../muse-hook-status ]] || mkdir -m 700 ../muse-hook-status || return 1
  [[ ! -L downloads && $(stat -c %u:%a downloads) =~ ^0:(755|2755)$ ]]
)

muse_install_note() (
  umask 077
  local file=install.log tmp
  [[ $1 =~ ^[a-z0-9_]+$ ]] || return 1
  cd -P "$HOME/workspace/muse-hook-status" &&
    [[ $PWD == "$HOME/workspace/muse-hook-status" && $(stat -c %u:%a .) =~ ^0:(700|2700)$ ]] || return 0
  [[ ! -L $file && ( ! -e $file || ( -f $file && $(stat -c %u:%a:%h "$file") == 0:600:1 ) ) ]] || return 1
  tmp=$(mktemp .install.XXXXXXXX) || return 1
  trap 'rm -f "$tmp"' EXIT
  if [[ -f $file ]]; then tail -n 119 "$file" >"$tmp" || return 1; fi
  printf '%s event=%s\n' "$(date -u +%FT%TZ)" "$1" >>"$tmp" && mv -T "$tmp" "$file"
)

# Stable across directory order, uid, timestamps, umask and npm's local
# hidden lock metadata. The two package manifests are included explicitly.
muse_bundle_tar() {
  LC_ALL=C /usr/bin/tar --format=gnu --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
    --mode='u=rwX,go=rX' --exclude=node_modules/.package-lock.json -cf - \
    package.json package-lock.json vendor/desktop node_modules
}

muse_bundle_stage() (
  set -euo pipefail
  umask 077
  export PATH=/usr/bin:/bin LC_ALL=C
  local role=$1 run=$2 worker=$3 state=$STATE_DIRECTORY
  [[ $EUID != 0 && $run =~ ^[a-f0-9]{32}$ && $state == "/var/lib/muse-m-pc-data-$run" ]]
  local workspace=$state/workspace project=$state/workspace/m-pc archive=/run/muse-public-download-$run/runtime-v1.tar
  local expected=7c5e820587eb6fbc5fcd281bff2c01e59f115d5b5981a76e21d100dbeef898a6
  if [[ $role == snapshot ]]; then
    cd "$project"
    muse_bundle_tar
    exit
  fi
  [[ $role == prepare || $role == npm ]]
  [[ ! -L $workspace && ! -L $project ]]
  mkdir -p -m700 "$workspace"
  valid_tree() {
    [[ -d $project && ! -L $project && -d $project/vendor && ! -L $project/vendor &&
       -d $project/node_modules && ! -L $project/node_modules ]] &&
      (cd "$project" && muse_bundle_tar 2>/dev/null | sha256sum | grep -qx "$expected  -")
  }
  if valid_tree; then echo runtime_reused; exit 0; fi
  if [[ $role == npm ]]; then
    echo npm_install_started
    /usr/bin/bash --noprofile --norc "$worker" npm "$run"
    echo npm_install_complete
    exit 0
  fi
  local tmp
  tmp=$(mktemp -d "$workspace/.restore.XXXXXXXX")
  trap 'rc=$?; if ((rc)) && [[ -d $tmp/old && ! -e $project ]]; then mv -T "$tmp/old" "$project"; fi; rm -rf --one-file-system -- "$tmp"' EXIT
  if [[ -e $project ]]; then
    echo runtime_hash_mismatch
    mv -T "$project" "$tmp/old"
  else echo runtime_missing; fi
  if [[ -f $archive && ! -L $archive ]] &&
     printf '%s  %s\n' "$expected" "$archive" | sha256sum -c --status; then
    mkdir "$tmp/new"
    tar --no-same-owner -xf "$archive" -C "$tmp/new"
    mv -T "$tmp/new" "$project"
    valid_tree || exit 72
    echo runtime_restored
    exit 0
  fi
  echo prepare_started
  /usr/bin/bash --noprofile --norc "$worker" prepare "$run"
  echo prepare_complete
)

muse_bundle_events() (
  local role file event seen count
  for role in prepare npm; do
    file=$pub/$role.events
    [[ -f $file && ! -L $file ]] || continue
    seen=0 count=0
    if [[ -f $file.seen ]]; then read -r seen < "$file.seen" || return 1; fi
    while read -r event; do
      ((++count > seen)) || continue
      case $event in
        runtime_reused|runtime_missing|runtime_hash_mismatch|runtime_restored|prepare_started|prepare_complete|npm_install_started|npm_install_complete)
          muse_install_note "${role}_$event" || return 1 ;;
      esac
    done <"$file"
    echo "$count" > "$file.seen"
  done
)

muse_bundle_valid() {
  [[ -f $1 && ! -L $1 && $(stat -c %u:%h "$1") == 0:1 ]] &&
    printf '%s  %s\n' 7c5e820587eb6fbc5fcd281bff2c01e59f115d5b5981a76e21d100dbeef898a6 "$1" |
      timeout -k 0.1 2 sha256sum --check --status
}

# Seed the persistent copy from a running installation, including v5
# installations predating this cache. Never archive app HOME or work data.
muse_bundle_snapshot() (
  local path=$cache/downloads/runtime-v1.tar unit=muse-snapshot-$run.service view
  [[ ! -e $path && ! -L $path && ! -e $pub/snapshot-failed ]] || return 0
  if [[ -e $pub/snapshot-started ]]; then
    view=$(muse_standard_native_show "$unit") || return 1
    [[ $view != *ActiveState=activating* && $view != *ActiveState=active* ]] || return 0
    if muse_bundle_valid "$cache/runtime.part"; then
      chmod 644 "$cache/runtime.part" && mv -T "$cache/runtime.part" "$path" || return 1
      muse_install_note snapshot_verified
    else
      [[ $? != 124 ]] || return 1
      rm -f "$cache/runtime.part"
      touch "$pub/snapshot-failed"
      muse_install_note snapshot_unverified
    fi
    return
  fi
  [[ ! -L $cache/runtime.part ]] || return 1
  rm -f "$cache/runtime.part" || return 1
  timeout -k 0.1 0.7 systemd-run --quiet --no-block --collect --unit="$unit" \
    -p DynamicUser=yes -p "User=$token" -p "StateDirectory=muse-m-pc-data-$run" -p StateDirectoryMode=0700 \
    -p PrivateNetwork=yes -p PrivateTmp=yes -p ProtectSystem=strict -p NoNewPrivileges=yes \
    -p "ReadOnlyPaths=/var/lib/muse-m-pc-data-$run" -p RuntimeMaxSec=180 -p LimitFSIZE=256M \
    -p "StandardOutput=truncate:$cache/runtime.part" -p StandardError=null \
    /usr/bin/bash --noprofile --norc "$pub/bundle-v1.sh" snapshot "$run" "$worker" >/dev/null 2>&1 ||
    { touch "$pub/snapshot-failed"; muse_install_note snapshot_submission_failed; return 1; }
  touch "$pub/snapshot-started"
  muse_install_note snapshot_started
)

# The privileged pre-start process cannot assume the image has nss-systemd.
# Query PID 1 directly. Only use manager-owned metadata for the fallback;
# files inside the app's writable directories are not identity proofs.
muse_ws_dynamic_uid() {
  local name=$1 run=$2 row link reverse meta
  [[ $run =~ ^[a-f0-9]{32}$ && $name == "musepc-${run:0:20}" ]] || return 87
  # The preceding unprivileged /usr/bin/true has already run. Some manager
  # versions expose its numeric identity on the unit even between commands.
  if row=$(timeout -k 0.1 1 systemctl --system --no-pager --property=UID --value \
      show -- "muse-m-pc-app-$run.service" 2>/dev/null) &&
      [[ $row =~ ^[1-9][0-9]{4}$ ]] && (( row >= 61184 && row <= 65519 )); then
    printf '%s\n' "$row"
    return 0
  fi
  local -a method=(call org.freedesktop.systemd1 /org/freedesktop/systemd1
    org.freedesktop.systemd1.Manager LookupDynamicUserByName s "$name")
  if row=$(busctl --system --timeout=2s "${method[@]}" 2>/dev/null) ||
     row=$(busctl --address=unix:path=/run/systemd/private --timeout=2s "${method[@]}" 2>/dev/null); then
    [[ $row =~ ^u\ ([0-9]{5})$ ]] || return 87
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi
  link=$(readlink "/run/systemd/dynamic-uid/direct:$name" 2>/dev/null) || link=
  if [[ $link =~ ^[0-9]{5}$ ]]; then
    reverse=$(readlink "/run/systemd/dynamic-uid/direct:$link" 2>/dev/null) || return 86
    [[ $reverse == "$name" ]] || return 87
    printf '%s\n' "$link"
    return 0
  fi
  # Non-idmapped RuntimeDirectory is allocated by systemd under root's /run.
  # Never accept root, nobody, or a symlink as the service identity.
  meta=$(stat -c %u:%g:%a:%F -- "/run/muse-m-pc-app-home-$run" 2>/dev/null) || return 86
  [[ $meta =~ ^([0-9]{5}):([0-9]{5}):700:directory$ &&
     ${BASH_REMATCH[1]} == "${BASH_REMATCH[2]}" && ${BASH_REMATCH[1]} != 65534 ]] || return 86
  printf '%s\n' "${BASH_REMATCH[1]}"
}

muse_ws_ownership() {
  set -eu
  export PATH=/usr/bin:/bin LC_ALL=C
  local uid old d
  uid=$(muse_ws_dynamic_uid "$1" "$2") || return $?
  [[ $uid =~ ^[0-9]{5}$ ]] && (( uid >= 61184 && uid <= 65519 )) || return 87
  cd -P /home/hatch/workspace/mcp || return 88
  [[ $PWD == /home/hatch/workspace/mcp && $(stat -c %u:%a .) =~ ^0:(755|2755)$ ]] || return 88
  for d in work rust; do
    [[ -d $d && ! -L $d ]] || return 88
    old=$(stat -c %u "$d") || return 88
    if (( old == 0 )); then
      chown -h "$uid:$uid" "$d" || return 89
    elif (( old != uid )); then
      (( old >= 61184 && old <= 65519 )) || return 87
      find "$d" -xdev -depth -uid "$old" -exec chown -h --from="$old" "$uid:$uid" {} + || return 89
    fi
    chmod 0700 "$d" || return 90
  done
}

# Root-owned parents keep application output out of privileged PATHs.
muse_ws_prepare() (
  umask 077
  local ws=$HOME/workspace name from to
  local mcp=$ws/mcp
  muse_workspace_guard || return 1
  for name in "$mcp" "$mcp/bin" "$mcp/path.d" "$mcp/tools"; do
    [[ -d $name ]] || mkdir -m 0755 -- "$name" || return 1
    [[ ! -L $name && $(stat -c %u:%a "$name") =~ ^0:(755|2755)$ ]] || return 1
  done
  for name in work rust; do
    [[ -d $mcp/$name ]] || mkdir -m 0700 -- "$mcp/$name" || return 1
    [[ ! -L $mcp/$name ]] || return 1
  done
  set +f
  shopt -s dotglob nullglob
  for name in bin path.d; do
    from=$ws/$name
    [[ -d $from && ! -L $from ]] || continue
    [[ $(stat -c %u:%a "$from") =~ ^0:2?7[05][05]$ ]] || return 1
    for entry in "$from"/*; do
      to=$mcp/$name/${entry##*/}
      [[ -e $to || -L $to ]] || mv -Tn -- "$entry" "$to" || return 1
    done
    rmdir -- "$from" 2>/dev/null || :
  done
  muse_dynamic_publish "$mcp/README.md" '# Muse MCP
MCP: /mnt/mcp/work is persistent. Save projects here. HOME and /tmp are temporary.
MCP では /mnt/mcp/work が永続作業領域です。HOME と /tmp はリセット対象です。
SSH からは /home/hatch/workspace/mcp/work です。bin と path.d は root 管理です。
Cargo のキャッシュは rust/ に保存します。HTTPS_PROXY は Tailscale 経由です。
'
)

# Muse commands skip shell startup files. Mirror eligible commands into
# the existing PATH entry; never source workspace content in this hook.
muse_workspace_path() (
  umask 077
  timeout -k 0.1 0.8 /usr/bin/node --input-type=module - <<'MUSE_PATH'
import fs from 'node:fs'
const home = process.env.HOME
const flags = fs.constants.O_DIRECTORY | fs.constants.O_NOFOLLOW | fs.constants.O_RDONLY
function opened(path, shared = false) {
  const fd = fs.openSync(path, flags)
  const s = fs.fstatSync(fd)
  if (s.uid !== 0 || (!shared && (s.mode & 0o022))) process.exit(1)
  return `/proc/self/fd/${fd}`
}
const ws = opened(`${home}/workspace`, true)
const safe = (file, directory) => {
  const s = fs.lstatSync(file, {throwIfNoEntry:false})
  return s?.uid === 0 && !(s.mode & 0o022) &&
    (directory ? s.isDirectory() : s.isFile())
}
for (const d of [`${home}/bin`, `${ws}/mcp/bin`, `${ws}/mcp/path.d`]) {
  try { fs.mkdirSync(d, {mode:0o700}) } catch (e) { if (e.code !== 'EEXIST') throw e }
  if (!safe(d, true)) process.exit(1)
}
const dest = opened(`${home}/bin`)
const configs = opened(`${ws}/mcp/path.d`)
const dirs = new Set([`${ws}/mcp/bin`])
for (const name of fs.readdirSync(configs).sort()) {
  const f = `${configs}/${name}`
  if (!name.endsWith('.path') || !safe(f, false) || fs.statSync(f).size > 4096) continue
  for (const line of fs.readFileSync(f, 'utf8').split(/\r?\n/)) {
    const path = line.trim().replace(/^~\/workspace\//, '').replace(/^\/home\/hatch\/workspace\//, '')
    const parts = path.split('/')
    if (!parts.every(p => /^[A-Za-z0-9_.+-]+$/.test(p) && p !== '.' && p !== '..')) continue
    let dir = ws
    if (parts.every(p => safe(dir += `/${p}`, true))) dirs.add(dir)
  }
}
for (const dir of dirs) {
  const src = opened(dir)
  const absolute = `${home}/workspace${dir.slice(ws.length)}`
  for (const name of fs.readdirSync(src)) {
    if (!/^[a-zA-Z0-9_][a-zA-Z0-9_.+-]*$/.test(name)) continue
    const file = `${src}/${name}`
    let target
    try { target = fs.realpathSync.native(file) } catch { continue }
    if (!target.startsWith(`${absolute}/`) || target.slice(absolute.length+1).includes('/') ||
        !safe(target, false) || !(fs.statSync(target).mode & 0o100)) continue
    if (fs.lstatSync(file).uid !== 0) continue
    const link = `${dest}/${name}`
    if (fs.lstatSync(link, {throwIfNoEntry:false})?.isSymbolicLink() &&
        fs.readlinkSync(link) === `${home}/workspace/bin/${name}`) fs.unlinkSync(link)
    try { fs.symlinkSync(`${absolute}/${name}`, `${dest}/${name}`) } catch (e) { if (e.code !== 'EEXIST') throw e }
  }
}
MUSE_PATH
  [[ $? == 0 ]] || return 1
  # Root login shells (including SSH) may have HOME=/root.
  local text
  muse_auto_os_root_path /etc/profile.d || return 1
  printf -v text 'if [ "$(/usr/bin/id -u)" = 0 ]; then\n  case ":$PATH:" in *:%s/bin:*) ;; *) export PATH="$PATH:%s/bin" ;; esac\nfi\n' "$HOME" "$HOME"
  muse_dynamic_publish /etc/profile.d/muse-workspace-path.sh "$text"
)

muse_ts_bins_ok() (
  [[ ! -L $1 ]] && cd -P -- "$1" && [[ $(stat -c %u:%a .) =~ ^$EUID:(700|2700)$ ]] || return 1
  local f
  for f in tailscale tailscaled; do
    [[ -f $f && ! -L $f && $(stat -c %u:%a:%h "$f") == "$EUID:700:1" ]] || return 1
  done
  timeout -k 0.1 1.6 sha256sum --check --status <<'HASHES'
19f54d3adb21bb4c9a51a3fbddcf79585ca3f7e8efdb26faf73c814633839824  tailscale
0ef01adf62c305d9fbb0e6742432a0745b791279e5f1d268fd543cd0e7100c14  tailscaled
HASHES
)

muse_ts_install() (
  local archive=$1 destination=$2 scratch
  [[ ! -e $destination && ! -L $destination && -f $archive && ! -L $archive ]] || return 1
  printf '%s  %s\n' 1ac02a88dbc86e3aa1fa0aea0242e6323d9a1f234e761dcd32642e5e429db38d "$archive" |
    sha256sum --check --status || return 1
  scratch=$(mktemp -d "${destination%/*}/.install.XXXXXXXX") || return 1
  trap 'rm -rf -- "$scratch"' EXIT
  timeout -k 0.1 2 tar --no-same-owner --strip-components=1 -xzf "$archive" -C "$scratch" \
    tailscale_1.104.5_amd64/{tailscale,tailscaled} &&
    chmod 700 "$scratch"/{tailscale,tailscaled} &&
    muse_ts_bins_ok "$scratch" && mv -T "$scratch" "$destination"
)

# The daemon and its CLI use the verified working directory throughout.
# Keep the state path absolute without resolving the shared parent again.
# The daemon also serves the local exit-node proxy: only processes that
# explicitly use 127.0.0.1:17868 ride the exit node, nothing else changes.
muse_ts_launch() {
  local role=$1 socket=$2 expected=$3
  [[ $(stat -c %d:%i .) == "$expected" && $(stat -c %u:%a .) =~ ^0:(700|2700)$ &&
     -d state && ! -L state && $(stat -c %u:%a state) =~ ^0:(700|2700)$ ]] || return 1
  muse_ts_bins_ok ./bin-muse-5 || return 1
  case $role in
    daemon)
      local -a proxy=()
      if [[ ! -f ../mcp/tools/no-exit ]]; then proxy=(--outbound-http-proxy-listen=127.0.0.1:17868); fi
      export TS_MUSE_CONTROL_FILE="${0%/*}/control-v5"
      exec ./bin-muse-5/tailscaled --tun=userspace-networking --statedir=/proc/self/cwd/state --socket="$socket" --no-logs-no-support "${proxy[@]}" ;;
    funnel) exec ./bin-muse-5/tailscale --socket="$socket" funnel --https=443 http://127.0.0.1:17866 ;;
    serve) exec ./bin-muse-5/tailscale --socket="$socket" serve --https=443 http://127.0.0.1:17866 ;;
    *) return 1 ;;
  esac
}

muse_ts_launcher() {
  printf 'set -eu\nexport PATH=/usr/bin:/bin\n'
  declare -f muse_ts_bins_ok muse_ts_launch
  printf 'muse_ts_launch "$@"\n'
}

muse_ts_unit() {
  local role=$1 form=${2-} script=ts-launch-muse-5.sh
  case $form in
    muse4) script=ts-launch-muse-4.sh; form= ;;
    muse3) script=ts-launch-muse-3.sh; form= ;;
    muse2) script=ts-launch-muse-2.sh; form= ;;
    muse1) script=ts-launch-muse-1.sh ;;
    '') ;;
    *) script=ts-launch.sh ;;
  esac
  printf '[Unit]\n'
  if [[ -n $form || ${muse_mcp-yes} == yes ]]; then printf 'BindsTo=%s\nAfter=%s\n' "$app" "$app"; fi
  if [[ $role == funnel || $role == serve ]]; then
    printf 'BindsTo=%s\nAfter=%s\n' "$daemon" "$daemon"
  fi
  printf '%s\n' '[Service]' Type=exec UMask=0077 StandardOutput=null StandardError=null LimitCORE=0 \
    'UnsetEnvironment=HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy'
  if [[ $role == daemon ]]; then
    printf 'RuntimeDirectory=muse-ts-%s\nRuntimeDirectoryMode=0700\n' "$run"
    if [[ -z $form ]]; then
      printf 'Environment=TS_MUSE_DERP_REGIONS=%s\n' "${3-${muse_regions-tok,ord}}"
      if [[ $script != ts-launch-muse-2.sh ]]; then printf 'Environment=TS_FORCE_NOISE_443=true\n'; fi
      if [[ $script == ts-launch-muse-[45].sh ]]; then
        local snapshot=${5-$muse_region_map}
        [[ ${#snapshot} -le 65536 && $snapshot =~ ^[A-Za-z0-9+/]+=*$ ]] || return 1
        printf 'Environment=TS_MUSE_DERP_MAP=%s\nRestrictAddressFamilies=~AF_INET6\n' "$snapshot"
      fi
      # The launcher reads no-exit only at startup. Include its mode in the
      # unit so a change survives interrupted ticks, even without an MCP app.
      local proxy=off
      [[ -z ${muse_egress_exit_ip-} ]] || proxy=on
      if [[ ${4-} != unmarked ]]; then printf '# Muse proxy: %s\n' "${4-$proxy}"; fi
    fi
  fi
  if [[ $form == legacy ]]; then
    if [[ $role == funnel ]]; then
      printf 'ExecStart=%s/bin/tailscale --socket=%s funnel --https=443 http://127.0.0.1:17866\n' "$store" "$socket"
    else
      printf 'ExecStart=%s/bin/tailscaled --tun=userspace-networking --statedir=%s/state --socket=%s --no-logs-no-support\n' "$store" "$store" "$socket"
    fi
  else
    if [[ $role == daemon && $form != previous ]]; then
      if [[ -z $form ]]; then printf 'BindReadOnlyPaths=%s/ssh-bashrc-v2:/etc/bash.bashrc\n' "$pub"
      else printf 'BindReadOnlyPaths=%s/ssh-bashrc:/etc/bash.bashrc\n' "$pub"; fi
    fi
    printf 'WorkingDirectory=%s\nExecStart=/usr/bin/bash --noprofile --norc %s/%s %s %s %s\n' \
      "$store" "$pub" "$script" "$role" "$socket" "$store_id"
  fi
}

# Keep the original binary directory and launcher untouched. A changed unit
# forces the verified daemon to restart once with the same state directory.
muse_ts_upgrade_unit() (
  local unit=$1 role=$2 body=$3 old view tmp form
  local prev version snapshot
  [[ -f $dir/$unit && ! -L $dir/$unit ]] || return 1
  prev=$(sed -n 's/^Environment=TS_MUSE_DERP_REGIONS=//p' "$dir/$unit") || return 1
  if [[ $prev =~ ^[a-z0-9:,]{1,1024}$ ]]; then
    snapshot=$(sed -n 's/^Environment=TS_MUSE_DERP_MAP=//p' "$dir/$unit") || return 1
    for version in '' muse4 muse3 muse2; do
      if [[ ( -z $version || $version == muse4 ) && -z $snapshot ]]; then continue; fi
      for form in on off unmarked; do
        old=$(muse_ts_unit "$role" "$version" "$prev" "$form" "$snapshot")$'\n' || return 1
        if muse_dynamic_checked_file "$dir/$unit" 644 "$old"; then break 2; fi
      done
    done
  else
    for form in muse4 muse3 muse2 muse1 official previous legacy; do
      old=$(muse_ts_unit "$role" "$form")$'\n' || return 1
      if muse_dynamic_checked_file "$dir/$unit" 644 "$old"; then break; fi
    done
  fi
  muse_dynamic_checked_file "$dir/$unit" 644 "$old" &&
    muse_standard_exact_loaded "$unit" "$dir/$unit" &&
    [[ $(muse_provider_current_intent "$run") == running ]] || return 1
  view=$(muse_standard_native_show "$unit") || return 1
  if [[ $view != *ActiveState=inactive* && $view != *ActiveState=failed* ]]; then
    timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password stop "$unit" || return 1
    return 2
  fi
  tmp=$(mktemp "$dir/.ts-unit.XXXXXXXX") || return 1
  trap 'rm -f -- "$tmp"' EXIT
  printf %s "$body" >"$tmp" && chmod 644 "$tmp" &&
    muse_dynamic_checked_file "$dir/$unit" 644 "$old" &&
    [[ $(muse_standard_native_show "$unit") == "$view" ]] &&
    mv -T "$tmp" "$dir/$unit" && muse_standard_native_reload
)

# The tick holds the worker lock. Only fixed labels and numeric diagnostics
# enter the log. Keep the restart budget separate from the readable history.
muse_watch_record() (
  set +x
  umask 077
  local ws=$HOME/workspace leaf=muse-hook-status
  [[ ! -L $ws ]] && cd -P -- "$ws" && [[ $PWD == "$ws" && $(stat -c %u .) == 0 ]] || return 1
  [[ -d $leaf ]] || mkdir -m 700 "$leaf" || return 1
  [[ ! -L $leaf ]] && cd -P "$leaf" &&
    [[ $PWD == "$ws/$leaf" && $(stat -c %u:%a .) =~ ^0:(700|2700)$ ]] || return 1
  timeout -k 0.1 0.8 /usr/bin/node --input-type=module - "$1" "${2-}" \
    "${muse_watch_stamp-}" "${muse_watch_health-}" "${muse_watch_probe-}" \
    "${muse_host-}:${muse_ssh-}:${muse_mcp-}:${muse_funnel-}:${muse_funnel_host-}:${muse_regions-}:${muse_egress_exit_ip-}" \
    "${app_id-}" <<'WATCH'
import fs from 'node:fs'
import {createHash,randomUUID} from 'node:crypto'
const [event,eligible,stamp,health,probe,config,app]=process.argv.slice(2)
const hash=value=>createHash('sha256').update(value).digest('hex').slice(0,24)
const state='.connection-state.json',log='connection.log'
function read(path,limit){
  const s=fs.lstatSync(path,{throwIfNoEntry:false})
  if(!s) return ''
  if(!s.isFile() || s.uid!==0 || s.nlink!==1 || (s.mode&0o777)!==0o600 || s.size>limit) throw Error()
  return fs.readFileSync(path,'utf8')
}
function write(path,text){
  const tmp='.watch-'+randomUUID()
  fs.writeFileSync(tmp,text,{mode:0o600,flag:'wx'})
  try {fs.renameSync(tmp,path)} finally {fs.rmSync(tmp,{force:true})}
}
const now=Math.floor(Date.now()/1000)
const prev=JSON.parse(read(state,4096)||'{}')
const boot=hash(fs.readFileSync('/proc/sys/kernel/random/boot_id','utf8'))
const session=stamp?hash(stamp):''
const scope=hash(config)
const gap=prev.time===undefined?0:now-prev.time
const same=prev.scope===scope && prev.boot===boot
const changed=!!session && !!prev.session && session!==prev.session
const appChanged=!!app && !!prev.app && hash(app)!==prev.app
const attempts=(prev.attempts??[]).filter(t=>Number.isSafeInteger(t) && now-t<3600)
const ready=event==='ready'
const inhibit=/^(identity_mismatch|reauthentication_required|NeedsMachineAuth|enrollment_|mcp_auth_check_failed|ssh_setup_failed|exit_clear_failed|funnel_permission_or_route_pending|serve_permission_or_route_pending)/.test(event)
const armed=ready || (same && prev.armed===true && !inhibit)
const fault=eligible==='yes' && armed && session
let count=fault?Math.min(3,1+(gap>=0 && gap<=150 && !changed && same ? prev.count||0:0)):0
let action='none'
let pending=prev.pending===true
let cooldown=prev.cooldown||0
if(event==='manual_sent' || event==='auto_sent'){
  pending=true
  cooldown=now+600
}else if(ready && (pending || prev.count>0)){
  action=pending?'recovered':'self_recovered'
  pending=false
}else if(count===3){
  if(now<cooldown) action='cooldown'
  else if(attempts.length>=3) action='hourly_limit'
  else {
    // Reserve before submitting: a killed hook must not loop on restart.
    attempts.push(now)
    cooldown=now+600
    count=0
    action='request'
  }
}
const keep=!ready || prev.event!==event || action!=='none' || !same || changed || appChanged ||
  gap>150 || gap<0 || now-(prev.logged||0)>=900 || health!==prev.health
const next={time:now,boot,scope,session:session||prev.session||'',app:app?hash(app):prev.app,armed,count,pending,
  attempts,cooldown,event,health,logged:keep?now:prev.logged}
write(state,JSON.stringify(next))
if(keep){
  const fields=[new Date(now*1000).toISOString(),`event=${event}`,`gap_s=${gap}`,
    `boot=${!prev.boot?'first':prev.boot===boot?'same':'changed'}`,
    `app=${!app?'unknown':!prev.app?'first':appChanged?'changed':'same'}`,
    `daemon=${!session?'unknown':!prev.session?'first':changed?'changed':'same'}`,`health=${health||'unknown'}`,
    `failures=${action==='request'?3:count}`,`action=${action}`,`attempts_1h=${attempts.length}`]
  if(/^http=\d{3} curl=\d{1,3}( (dns|tcp|tls|first|total)=[\d.]{1,16}){5}$/.test(probe)) fields.push(probe)
  try{
    const lines=read(log,131072).trimEnd().split('\n').filter(Boolean).slice(-239)
    write(log,[...lines,fields.join(' ')].join('\n')+'\n')
  }catch{} // A damaged log must not prevent recovery.
}
console.log(action)
WATCH
)

muse_watch() {
  local event=${1%% *} eligible=no action body result=auto_blocked
  case $event in
    offline|local_api_unavailable) eligible=yes ;;
    https_probe_failed)
      # Never infer a transport outage from a certificate/auth failure.
      if [[ ${muse_watch_probe-} =~ ^http=000\ curl=(6|7|28|35|52|55|56)\  ||
            ${muse_watch_probe-} =~ ^http=(502|503|504)\ curl=0\  ]]; then eligible=yes; fi ;;
    ready|identity_mismatch|reauthentication_required|enrollment_pending_or_failed|enrollment_requested|reconnecting|mcp_auth_check_failed|https_probe_pending|probe_unavailable|probe_submission_failed|funnel_permission_or_route_pending|serve_permission_or_route_pending|serve_start_pending|ssh_setup_failed|exit_clear_failed|manual_sent|manual_failed) ;;
    backend=NeedsMachineAuth|backend=Starting|backend=unknown) event=${event#backend=} ;;
    daemon_start=*|funnel_start=*) event=${event%%=*} ;;
    *) event=setup_pending ;;
  esac
  if [[ ${muse_watch_health-} == *auth* ]]; then eligible=no; fi
  action=$(muse_watch_record "$event" "$eligible" 2>/dev/null) || { muse_watch_result=' recovery=watch_unavailable'; return 0; }
  [[ $action == request ]] || return 0
  # Never restart a replacement process, an edited unit, or a stopped service.
  if body=$(muse_ts_unit daemon) &&
     muse_dynamic_checked_file "$dir/$daemon" 644 "$body"$'\n' &&
     muse_standard_exact_loaded "$daemon" "$dir/$daemon" &&
     [[ $(muse_standard_process_stamp "$daemon") == "$muse_watch_stamp" &&
        $(muse_provider_current_intent "$run") == running ]]; then
    result=auto_failed
    if timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password try-restart "$daemon" >/dev/null 2>&1; then
      result=auto_sent
    fi
  fi
  muse_watch_record "$result" >/dev/null 2>&1 || :
  muse_watch_result=" recovery=$result"
}

# Called under the tick lock after the unit and intent checks. Only a fixed
# command is accepted. Consume it before submission so failures cannot loop.
muse_requested_restart() {
  local unit=$1 file=$HOME/workspace/muse-restart.txt
  [[ -f $file && ! -L $file ]] || return 1
  [[ $(muse_provider_current_intent "$run") == running ]] || return 1
  timeout -k 0.1 0.8 /usr/bin/node --input-type=module - "$file" <<'REQUEST' || return 1
import fs from 'node:fs'
const path = process.argv[2]
const {O_RDONLY, O_NOFOLLOW, O_NONBLOCK} = fs.constants
const fd = fs.openSync(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
const s = fs.fstatSync(fd)
if (!s.isFile() || s.uid !== 0 || s.nlink !== 1 || (s.mode & 0o002) ||
    ((s.mode & 0o020) && s.gid !== 0) || s.size > 12) process.exit(1)
const buf = Buffer.alloc(13)
const text = buf.subarray(0,fs.readSync(fd,buf)).toString()
if (!/^\uFEFF?restart(?:\r?\n)?$/.test(text)) process.exit(1)
const current = fs.lstatSync(path)
if (current.dev !== s.dev || current.ino !== s.ino || current.ctimeMs !== s.ctimeMs) process.exit(1)
fs.unlinkSync(path)
REQUEST
  if timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password restart "$unit"; then
    muse_watch manual_sent || :
    muse_auto_note waiting_for_readiness 'focus=restart restart_requested'
  else
    muse_watch manual_failed || :
    muse_auto_note waiting_for_readiness 'focus=restart restart_submission_failed'
  fi
  return 0
}

muse_ts_service() {
  local unit=$1 role=$2 body view stamp
  body=$(muse_ts_unit "$role") || return 1
  body+=$'\n'
  if [[ ! -e $dir/$unit ]]; then
    muse_dynamic_stage_unit "$dir" "$unit" "$body" "$run" && muse_standard_native_reload || return 1
  elif ! muse_dynamic_checked_file "$dir/$unit" 644 "$body"; then
    muse_ts_upgrade_unit "$unit" "$role" "$body" || return $?
  fi
  muse_dynamic_checked_file "$dir/$unit" 644 "$body" && muse_standard_exact_loaded "$unit" "$dir/$unit" || return 1
  if [[ $role == daemon && ${muse_mcp-yes} == no ]] && muse_requested_restart "$unit"; then exit 2; fi
  if stamp=$(muse_standard_process_stamp "$unit"); then
    if [[ $role == daemon ]]; then muse_watch_stamp=$stamp; fi
    return 0
  fi
  view=$(muse_standard_native_show "$unit") || return 1
  if [[ $view == *ActiveState=inactive* || $view == *ActiveState=failed* ]]; then
    [[ $(muse_provider_current_intent "$run") == running ]] && muse_standard_native_start "$unit" || return 1
  fi
  return 2
}

muse_ts_close_funnel() {
  local body
  body=$(muse_ts_unit funnel) || return 1
  muse_dynamic_checked_file "$dir/$funnel" 644 "$body"$'\n' &&
    muse_standard_exact_loaded "$funnel" "$dir/$funnel" &&
    timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password stop "$funnel"
}

muse_ts_route() {
  muse_ts_cli 0.8 funnel status --json | timeout -k 0.1 0.6 /usr/bin/node --input-type=module -e '
    import fs from "node:fs"
    const s = JSON.parse(fs.readFileSync(0,"utf8"))
    const host = process.argv[1] + ":443"
    const routes = Object.values(s.Foreground ?? {})
    if (!routes.some(r => r.AllowFunnel?.[host] === true &&
        r.Web?.[host]?.Handlers?.["/"]?.Proxy === "http://127.0.0.1:17866")) process.exit(1)
  ' "$1" 2>/dev/null
}

muse_ts_cli() {
  timeout -k 0.1 "$1" "$bin/tailscale" --socket="$socket" "${@:2}" 2>/dev/null
}

muse_ts_status() {
  muse_ts_cli 0.8 status --json | timeout -k 0.1 0.6 /usr/bin/node --input-type=module -e '
    import fs from "node:fs"
    const s = JSON.parse(fs.readFileSync(0,"utf8"))
    const name = s.Self?.DNSName?.replace(/\.$/,"")
    if (s.BackendState === "Running") {
      if (!/^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$/.test(name) || name.split(".")[0] !== process.argv[1]) {
        console.log("Mismatch")
      } else {
        const warnings=Array.isArray(s.Health)?s.Health.join(" "):""
        const tags=Object.entries({auth:/auth|login|expir/i,control:/control|coordination/i,
          dns:/dns|resolv/i,relay:/derp|relay/i,network:/network|internet/i})
          .filter(([,pattern])=>pattern.test(warnings)).map(([tag])=>tag)
        const expiry=Date.parse(s.Self.KeyExpiry)
        if(s.Self.Expired || (expiry>0 && expiry<=Date.now())) console.log("Expired")
        else console.log(name,s.Self.Online===true?"online":s.Self.Online===false?"offline":"unknown",
            tags.join(",") || (warnings?"other":"clear"))
      }
    } else if (["NeedsLogin","NeedsMachineAuth","Stopped","Starting"].includes(s.BackendState))
      console.log(s.BackendState)
  ' "${muse_host-muse-mcp}" 2>/dev/null
}

muse_ts_register() {
  [[ -n $muse_device_key ]] || return 1
  # Reserve the single attempt before contacting control. Never issue a
  # second up with credentials after a timeout, expiry or removal.
  local mark=enrollment ssh=--ssh
  if [[ ${muse_reauth-no} == yes ]]; then
    mark=$(printf %s "$muse_device_key" | sha256sum) || return 1
    mark=enrollment-${mark:0:24}
  fi
  [[ ${muse_ssh-yes} == yes ]] || ssh=--ssh=false
  mkdir -m 700 "$base/$mark" 2>/dev/null || return 1
  printf %s "$muse_device_key" | base64 -d |
    muse_ts_cli 3 up --auth-key=file:/dev/stdin "$ssh" --hostname="${muse_host-muse-mcp}" \
      --accept-dns=false --accept-routes=false --timeout=2s >/dev/null
}

muse_ts_denied() {
  local code
  code=$(curl --disable --silent --noproxy '*' --proto '=http,https' --connect-timeout 1 --max-time 1.6 \
    --header 'Content-Type: application/json' --header 'Accept: application/json, text/event-stream' \
    --data-binary '{"jsonrpc":"2.0","id":7,"method":"initialize","params":{}}' \
    --output /dev/null --write-out '%{http_code}' "$1/mcp") && [[ $code == 401 ]]
}

# Public DNS, the first certificate and a DERP round trip can take longer
# than a hook. Run an unauthenticated check outside the hook's time budget.
muse_ts_probe_start() {
  local format="$1 $2 http=%{http_code} curl=%{exitcode} dns=%{time_namelookup} tcp=%{time_connect} tls=%{time_appconnect} first=%{time_starttransfer} total=%{time_total}\\n"
  /usr/bin/timeout -k 0.1 0.8 /usr/bin/systemd-run --quiet --collect --no-block \
    --unit="muse-ts-probe-$run.service" --property=DynamicUser=yes --property=RuntimeMaxSec=30s \
    --property=StandardError=null --property="StandardOutput=truncate:$3" --property=UMask=0077 \
    /usr/bin/curl --disable --silent --noproxy '*' --proto '=https' --connect-timeout 18 --max-time 25 \
      --header 'Content-Type: application/json' --header 'Accept: application/json, text/event-stream' \
      --data-binary '{"jsonrpc":"2.0","id":7,"method":"initialize","params":{}}' \
      --output /dev/null --write-out "$format" "https://$2/mcp" >/dev/null 2>&1
}

# Session credentials are only available inside the hook. Do not pass them
# to systemd, curl arguments or the MCP endpoint. Never follow redirects.
muse_ts_proxy_probe() (
  set +x
  local -A cfg=()
  local result ca
  [[ $1 == "$muse_host".* && $1 =~ ^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$ && ${#muse_egress_input[@]} -gt 0 &&
     ${muse_egress_input[-1]} == end ]] || return 1
  muse_egress_read || return 1
  HTTPS_PROXY=${cfg[HTTPS_PROXY]:-${cfg[ALL_PROXY]:-${cfg[HTTP_PROXY]-}}}
  [[ $HTTPS_PROXY =~ ^https?://[^[:space:]]+$ && $HTTPS_PROXY != *[[:cntrl:]]* ]] || return 1
  export HTTPS_PROXY NO_PROXY="${cfg[NO_PROXY]-}"
  ca=${cfg[CURL_CA_BUNDLE]:-${cfg[SSL_CERT_FILE]-}}
  [[ -z $ca ]] || export CURL_CA_BUNDLE="$ca"
  result=$(/usr/bin/curl --disable --silent --proto '=https' --tlsv1.2 \
    --connect-timeout 3.5 --max-time 4.5 --output /dev/null \
    --header 'Content-Type: application/json' --header 'Accept: application/json, text/event-stream' \
    --data-binary '{"jsonrpc":"2.0","id":7,"method":"initialize","params":{}}' \
    --write-out '%{http_connect} %{http_code} %{exitcode}' "https://$1/mcp") || :
  [[ $result =~ ^([0-9]{3})\ ([0-9]{3})\ ([0-9]{1,3})$ ]] || return 1
  printf 'connect=%s http=%s curl=%s' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}"
)

muse_ts_https_probe() {
  local file=${socket%/*}/https-probe stamp iid mtime now row= detail age=9999
  local proxy
  muse_probe_detail=probe_unavailable
  stamp=$(muse_standard_process_stamp "$funnel") || return 1
  iid=${stamp#*$'\t'}
  [[ $iid =~ ^[a-f0-9]{32}$ && $dns == "$muse_host".* && $dns =~ ^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$ ]] || return 1
  if [[ -e $file || -L $file ]]; then
    [[ -f $file && ! -L $file && $(stat -c %u:%h "$file") == 0:1 ]] || return 1
    mtime=$(stat -c %Y "$file") || return 1
    now=$(date +%s) || return 1
    if (( now >= mtime && now - mtime < 410 )); then
      age=$((now-mtime))
      IFS= read -r -n 256 row < "$file" || row=
    fi
  fi
  # Refresh only after five minutes of success, immediately after failure
  # or a foreground session change. Do not count stale failures twice.
  if [[ $row == "$iid $dns http=000 curl=35 "* ]] && muse_probe_cached "$file.proxy" "$iid $dns" 300; then
    age=0
  elif [[ $row != "$iid $dns http=401 curl=0 "* ]]; then
    if (( age >= 110 )); then row=; fi
    age=9999
  fi
  if (( age >= 300 )); then
    muse_ts_probe_start "$iid" "$dns" "$file" || { muse_probe_detail=probe_submission_failed; return 1; }
  fi
  muse_probe_detail=https_probe_pending
  [[ $row == "$iid $dns "* ]] || return 1
  detail=${row#"$iid $dns "}
  [[ $detail =~ ^http=[0-9]{3}\ curl=[0-9]{1,3}\ dns=[0-9.]+\ tcp=[0-9.]+\ tls=[0-9.]+\ first=[0-9.]+\ total=[0-9.]+$ ]] || return 1
  muse_watch_probe=$detail
  muse_probe_detail="https_probe_failed $detail"
  if [[ $detail == 'http=000 curl=35 '* ]]; then
    if (( age >= 300 )); then
      proxy=$(muse_ts_proxy_probe "$dns" 2>/dev/null) || proxy=unavailable
      muse_probe_detail+=" proxy=$proxy"
      [[ $proxy == 'connect=200 http=401 curl=0' ]] || return 1
      muse_probe_save "$file.proxy" "$iid $dns" || :
    fi
    muse_probe_via=' via=proxy'
  elif [[ $detail != 'http=401 curl=0 '* ]]; then
    return 1
  fi
  [[ $(muse_standard_process_stamp "$funnel") == "$stamp" ]]
}

muse_probe_cached() {
  local file=$1 key=$2 ttl=$3 stamp now
  [[ -f $file && ! -L $file && $(stat -c %u:%a:%h "$file") == 0:600:1 ]] || return 1
  stamp=$(stat -c %Y "$file") && now=$(date +%s) &&
    (( now>=stamp && now-stamp<ttl )) && [[ $(<"$file") == "$key" ]]
}

muse_probe_save() (
  umask 077
  local tmp
  tmp=$(mktemp "$1.XXXXXXXX") || return 1
  trap 'rm -f "$tmp"' EXIT
  printf '%s\n' "$2" >"$tmp" && mv -T "$tmp" "$1"
)

muse_mcp_check() {
  local file=$pub/mcp-checked
  muse_standard_owns_listener "${ps%%$'\t'*}" 17866 && muse_ts_denied http://127.0.0.1:17866 ||
    { rm -f "$file"; return 1; }
  if ! muse_probe_cached "$file" "$ps" 300; then
    muse_standard_mcp_probe && [[ $(muse_standard_process_stamp "$app") == "$ps" ]] || return 1
    muse_probe_save "$file" "$ps" || :
  fi
  [[ $(muse_standard_process_stamp "$app") == "$ps" ]]
}

# Run only the distro tools here. Extract authenticated components without
# running their installers or any workspace programs as root.
muse_rust_install() (
  set -euo pipefail
  umask 022
  export PATH=/usr/bin:/bin
  cd -P /home/hatch/workspace/mcp/tools
  [[ $PWD == /home/hatch/workspace/mcp/tools && $(stat -c %u:%a .) =~ ^0:(755|2755)$ ]]
  [[ ! -L 1.88.0 && ! -L .rust-archives ]]
  mkdir -p -m700 .rust-archives
  [[ $(stat -c %u:%a .rust-archives) =~ ^0:(700|2700)$ ]]
  tmp=$(mktemp -d .rust.XXXXXXXX)
  trap 'rc=$?; if [[ -d $tmp/old && ! -e 1.88.0 ]]; then mv -T "$tmp/old" 1.88.0; fi; rm -rf -- "$tmp"; if (( rc )); then touch .failed; fi' EXIT
  tree_hash() {
    (cd "$1" && LC_ALL=C tar --format=gnu --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - . | sha256sum)
  }
  if [[ -x 1.88.0/bin/cargo && -x 1.88.0/bin/rustc ]]; then
    tree_hash 1.88.0 >"$tmp/hash"
    if [[ ! -e .rust-archives/installed.sha256 ]]; then
      # Preserve pre-upgrade installations; distinguish the initial baseline
      # from verification of freshly downloaded, pinned archives.
      mv -T "$tmp/hash" .rust-archives/installed.sha256
      echo rust_legacy_baseline
      exit 0
    fi
    if cmp -s "$tmp/hash" .rust-archives/installed.sha256; then echo rust_reused; exit 0; fi
    echo rust_hash_mismatch
  fi
  echo rust_install_started
  mkdir "$tmp/out"
  fetch() {
    local archive=.rust-archives/$3.tar.xz
    if [[ -f $archive && ! -L $archive ]] && printf '%s  %s\n' "$3" "$archive" | sha256sum -c --status; then
      ln "$archive" "$tmp/$1.tar.xz"
      return
    fi
    curl --disable --silent --fail --proto '=https' --proxy http://127.0.0.1:17868 --noproxy '' \
      --connect-timeout 15 --max-time 360 --retry 2 --max-filesize 180000000 -o "$tmp/$1.tar.xz" "$2"
    printf '%s  %s\n' "$3" "$tmp/$1.tar.xz" | sha256sum -c --status
    ln -fT "$tmp/$1.tar.xz" "$archive"
  }
  local dist=https://static.rust-lang.org/dist/2025-06-26 suffix=1.88.0-x86_64-unknown-linux-gnu
  fetch cargo "$dist/cargo-$suffix.tar.xz" 856962610ee821648cee32e3d6abac667af7bb7ea6ec6f3d184cc31e66044f6b
  fetch rustc "$dist/rustc-$suffix.tar.xz" b049fd57fce274d10013e2cf0e05f215f68f6580865abc52178f66ae9bf43fd8
  fetch rust-std "$dist/rust-std-$suffix.tar.xz" 36d7eacf46bd5199cb433e49a9ed9c9b380d82f8a0ebc05e89b43b51c070c955
  for part in cargo rustc rust-std; do
    tar --no-same-owner --strip-components=2 -xJf "$tmp/$part.tar.xz" -C "$tmp/out"
  done
  if [[ ! -x /usr/bin/cc || ! -e /usr/lib/x86_64-linux-gnu/Scrt1.o ]]; then
    fetch zig https://ziglang.org/download/0.14.1/zig-x86_64-linux-0.14.1.tar.xz 24aeeec8af16c381934a6cd7d95c807a8cb2cf7df9fa40d359aa884195c4716c
    mkdir "$tmp/out/zig"
    tar --no-same-owner --strip-components=1 -xJf "$tmp/zig.tar.xz" -C "$tmp/out/zig"
    printf '%s\n' '#!/bin/sh' 'exec "$(dirname "$0")/../zig/zig" cc -target x86_64-linux-gnu.2.28 "$@"' > "$tmp/out/bin/cc"
    chmod 755 "$tmp/out/bin/cc"
  fi
  [[ -x $tmp/out/bin/cargo && -x $tmp/out/bin/rustc ]]
  tree_hash "$tmp/out" >"$tmp/hash"
  if [[ -d 1.88.0 ]]; then mv -T 1.88.0 "$tmp/old"; fi
  mv -T "$tmp/out" 1.88.0
  mv -T "$tmp/hash" .rust-archives/installed.sha256
  rm -f .failed
  echo rust_install_complete
)

muse_rust_tick() {
  local unit=muse-rust-$run.service tools=$HOME/workspace/mcp/tools event
  muse_rust_status=pending
  if [[ -f $pub/rust.events && ! -e $pub/rust.logged ]]; then
    while read -r event; do
      case $event in
        rust_reused|rust_legacy_baseline|rust_install_complete)
          muse_install_note "$event" || :
          touch "$pub/rust.logged" ;;
        rust_hash_mismatch|rust_install_started) ;;
      esac
    done <"$pub/rust.events"
  fi
  if [[ -x $tools/1.88.0/bin/cargo && -x $tools/1.88.0/bin/rustc ]]; then
    muse_rust_status=installed
    [[ ! -e $pub/rust.logged ]] || return 0
  fi
  [[ $muse_probe_egress == ' egress=ok' ]] || return 0
  if [[ -e $tools/.failed ]]; then
    muse_rust_status=failed
    (( $(date +%s) - $(stat -c %Y "$tools/.failed") >= 900 )) || return 0
  fi
  muse_dynamic_publish "$pub/rust-v2.sh" "$(declare -f muse_rust_install)"$'\nmuse_rust_install\n' || return 1
  rm -f "$pub/rust.logged"
  timeout -k 0.1 0.8 systemd-run --quiet --collect --no-block --unit="$unit" \
    --property=RuntimeMaxSec=1800 --property="StandardOutput=truncate:$pub/rust.events" --property=StandardError=null \
    --property=ProtectSystem=strict --property="ReadWritePaths=$tools" --property=PrivateTmp=yes \
    --property=NoNewPrivileges=yes --property=CapabilityBoundingSet= \
    /usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/bash --noprofile --norc "$pub/rust-v2.sh" >/dev/null 2>&1 ||
      timeout -k 0.1 0.4 systemctl --system is-active --quiet "$unit" >/dev/null 2>&1
}

# Only Bash sessions inside the daemon mount namespace see this startup file.
muse_ts_ssh_env() {
  local text
  text=$(cat <<'SSH_ENV'
if [ -n "${SSH_CONNECTION:-}" ]; then
  if [ ! -f /home/hatch/workspace/mcp/tools/no-exit ]; then
  export HTTP_PROXY=http://127.0.0.1:17868 HTTPS_PROXY=http://127.0.0.1:17868 NO_PROXY=localhost,127.0.0.1,::1
  export http_proxy="$HTTP_PROXY" https_proxy="$HTTPS_PROXY" no_proxy="$NO_PROXY"
  fi
  export PATH="/home/hatch/workspace/mcp/tools/1.88.0/bin:$PATH"
  if [ "$(/usr/bin/id -u)" = 0 ]; then
    export CARGO_HOME=/home/hatch/workspace/mcp/tools/ssh-cargo
  fi
fi
SSH_ENV
  ) || return 1
  if [[ -f /etc/bash.bashrc ]]; then
    muse_auto_os_root_path /etc/bash.bashrc || return 1
    text+=$'\n'$(cat /etc/bash.bashrc) || return 1
  fi
  muse_dynamic_publish "$pub/ssh-bashrc-v2" "$text"$'\n'
}

muse_exit_status() {
  muse_ts_cli 0.8 status --json | timeout -k 0.1 0.6 /usr/bin/node --input-type=module -e '
    import fs from "node:fs"
    const s = JSON.parse(fs.readFileSync(0,"utf8"))
    const [ip,name] = process.argv.slice(1)
    const p = Object.values(s.Peer ?? {}).find(p => p.DNSName === name+"." && p.TailscaleIPs?.includes(ip))
    console.log(!p?.ExitNodeOption ? "unavailable" : !p.Online ? "offline" :
      p.ExitNode && s.ExitNodeStatus?.ID === p.ID && s.ExitNodeStatus.Online ? "selected" : "select")
  ' "$muse_egress_exit_ip" "$muse_egress_exit_name" 2>/dev/null
}

muse_egress_probe_start() {
  local file=$1 iid=$2
  local format="$iid egress http=%{http_code} curl=%{exitcode} tls=%{time_appconnect} total=%{time_total}\\n"
  /usr/bin/timeout -k 0.1 0.8 /usr/bin/systemd-run --quiet --collect --no-block \
    --unit="muse-egress-probe-$run.service" --property=DynamicUser=yes --property=RuntimeMaxSec=30s \
    --property=StandardError=null --property="StandardOutput=truncate:$file" --property=UMask=0077 \
    /usr/bin/curl --disable --silent --proxy http://127.0.0.1:17868 --noproxy '' --proto '=https' \
      --connect-timeout 8 --max-time 15 --output /dev/null --write-out "$format" \
      https://index.crates.io/config.json >/dev/null 2>&1
}

muse_egress_probe() {
  local file=${socket%/*}/egress-probe stamp iid mtime now row= detail age=9999
  muse_probe_egress=' egress=probe_unavailable'
  stamp=$(muse_standard_process_stamp "$daemon") || return 1
  iid=${stamp#*$'\t'}
  [[ $iid =~ ^[a-f0-9]{32}$ ]] || return 1
  if [[ -e $file || -L $file ]]; then
    [[ -f $file && ! -L $file && $(stat -c %u:%h "$file") == 0:1 ]] || return 1
    mtime=$(stat -c %Y "$file") || return 1
    now=$(date +%s) || return 1
    if (( now >= mtime && now - mtime < 1010 )); then
      age=$((now-mtime))
      IFS= read -r -n 256 row < "$file" || row=
    fi
  fi
  if ! muse_probe_cached "$file.exit" "$muse_egress_exit_ip" 1010; then row=; fi
  if [[ $row != "$iid egress http=200 curl=0 "* ]]; then
    if (( age >= 110 )); then row=; fi
    age=9999
  fi
  if (( age >= 900 )); then
    muse_egress_probe_start "$file" "$iid" || { muse_probe_egress=' egress=probe_submission_failed'; return 1; }
    muse_probe_save "$file.exit" "$muse_egress_exit_ip" || :
  fi
  muse_probe_egress=' egress=probe_pending'
  [[ $row == "$iid egress "* ]] || return 1
  detail=${row#"$iid egress "}
  [[ $detail =~ ^http=[0-9]{3}\ curl=[0-9]{1,3}\ tls=[0-9.]+\ total=[0-9.]+$ ]] || return 1
  if [[ $detail == 'http=200 curl=0 '* ]]; then
    muse_probe_egress=' egress=ok'
  elif [[ $detail == http=000* && $detail =~ curl=([0-9]{1,3}) ]]; then
    muse_probe_egress=" egress=failed_curl=${BASH_REMATCH[1]}"
  else
    muse_probe_egress=' egress=failed'
  fi
  [[ $(muse_standard_process_stamp "$daemon") == "$stamp" ]] || { muse_probe_egress=' egress=probe_pending'; return 1; }
}

muse_permission_batch() {
  local mode=$1 cache=$base.$1 out=$base.$1.next attempt=0 states
  grep -q '^pending ' "$cache" || return 0
  if [[ -f $cache.count ]]; then read -r attempt < "$cache.count"; fi
  [[ $attempt =~ ^[0-9]$ && $attempt -lt 3 ]] || return 0
  states=$(sed '/^END$/d;s/ .*//' "$cache" | tr '\n' ',') || return 1
  local -a args=("$js" "$muse_region_map" "$muse_regions" "$features" "$mode" "$states")
  if [[ $mode == direct ]]; then
    args+=("$(sed -nE '/^(pending|denied|ok) (control|login) /p' "$cache")")
  fi
  if [[ $mode == download ]]; then
    echo "$((attempt+1))" > "$cache.count" || return 1
    muse_fetch_poll permissions "${args[@]}" > "$out"
    return
  fi
  local unit=muse-permissions-$mode-$key.service
  timeout -k 0.1 0.7 systemd-run --quiet --collect --no-block --unit="$unit" \
    -p DynamicUser=yes -p RuntimeMaxSec=25s -p StandardError=null -p "StandardOutput=truncate:$out" \
    /usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/node "${args[@]}" \
    >/dev/null 2>&1 && echo "$((attempt+1))" > "$cache.count"
}

# Publish all hosts before the first connection. Never send exit-only traffic
# over the VM's default route, or pass the session proxy to a service.
muse_permissions() (
  umask 077
  local key js base mode tmp report=$HOME/workspace/muse-network.txt exit_mode=no
  [[ -z $muse_egress_exit_ip ]] || exit_mode=yes
  local features="$muse_mcp:${muse_funnel_host-}:$exit_mode:$muse_rust"
  key=$(printf '%s' "$muse_regions:$muse_region_map:${muse_retry-}:$features:$muse_egress_exit_ip:$muse_permission_js" | sha256sum) || return 1
  key=${key:0:24}
  js=$pub/permissions-$key.js
  base=${cache:-$pub}/network-$key
  # Carry over an existing in-memory plan on the first upgrade. Never import
  # the editable report from workspace.
  if [[ $base != "$pub/network-$key" && ! -e $base.plan && -f $pub/network-$key.plan ]]; then
    local suffix src
    for suffix in direct download exit direct.count download.count exit.count plan; do
      src=$pub/network-$key.$suffix
      [[ -f $src && ! -L $src ]] || continue
      install -m600 "$src" "$base.$suffix" || return 1
    done
  fi
  if [[ ${1-} == exit ]]; then
    [[ -f $base.plan ]] && muse_permission_batch exit
    return
  fi
  muse_dynamic_publish "$js" "$muse_permission_js"$'\n' || return 1
  if [[ ! -e $base.plan ]]; then
    node "$js" "$muse_region_map" "$muse_regions" "$features" plan >"$base.tmp" || return 1
    sed -E '/^END$|^pending (download|exit) /d' "$base.tmp" >"$base.direct" &&
      sed -n '/^pending download /p' "$base.tmp" >"$base.download" &&
      sed -n '/^pending exit /p' "$base.tmp" >"$base.exit" &&
      mv -T "$base.tmp" "$base.plan" || return 1
  fi
  for mode in direct download exit; do
    if [[ -f $base.$mode.next ]] && grep -qx END "$base.$mode.next"; then
      mv -T "$base.$mode.next" "$base.$mode" || return 1
    fi
  done
  # Use only the protected service output, never the workspace report.
  tmp=$(mktemp "$pub/.control.XXXXXXXX") || return 1
  sed -nE '/^ok (control|login) (controlplane|login)\.tailscale\.com:443 [0-9.]+$/p' "$base.direct" >"$tmp" &&
    mv -T "$tmp" "$pub/control-v5" || { rm -f "$tmp"; return 1; }
  tmp=$(mktemp "$report.XXXXXXXX") || return 1
  trap 'rm -f "$tmp"' EXIT
  sed '/^END$/d' "$base.direct" "$base.download" "$base.exit" > "$tmp" || return 1
  if [[ ! -f $report || -L $report ]] || ! cmp -s "$report" "$tmp"; then
    mv -T "$tmp" "$report" || return 1
  fi
  muse_permission_batch direct || :
  muse_permission_batch download
)

# Called under the dynamic tick lock, with app and connector snapshots.
muse_ts_tick() (
  set +x
  umask 077
  local store=$HOME/workspace/.muse-tailscale store_id launcher base=. daemon=muse-ts-$run.service funnel=muse-funnel-$run.service
  local socket=/run/muse-ts-$run/local.sock bin=$base/bin-muse-5 dns path rc tmp muse_probe_via= muse_probe_egress=
  local archive=/run/muse-public-download-$run/tailscale-muse-5.tgz
  if [[ -n ${cache-} ]]; then archive=$cache/downloads/tailscale-muse-5.tgz; fi
  local muse_watch_result= muse_watch_stamp= muse_watch_probe= muse_watch_health= online= row=
  wait_ts() {
    muse_watch "$1" || :
    muse_auto_note waiting_for_readiness "focus=tailscale $1$muse_watch_result"
    exit 2
  }
  muse_workspace_guard || wait_ts "workspace_untrusted $muse_workspace_error"
  cd -P -- "$HOME/workspace" && [[ $PWD == "$HOME/workspace" && $(stat -c %u .) == 0 ]] || wait_ts workspace_changed
  [[ -d .muse-tailscale ]] || mkdir -m 700 .muse-tailscale || wait_ts state_create_failed
  [[ ! -L .muse-tailscale ]] && cd -P -- .muse-tailscale &&
    [[ $PWD == "$store" && $(stat -c %u:%a .) =~ ^0:(700|2700)$ ]] || wait_ts state_untrusted
  store_id=$(stat -c %d:%i .) || wait_ts state_untrusted
  [[ -d state ]] || mkdir -m 700 state || wait_ts state_create_failed
  [[ ! -L state && $(stat -c %u:%a state) =~ ^0:(700|2700)$ ]] || wait_ts state_untrusted
  if [[ -e $bin || -L $bin ]]; then
    if ! muse_ts_bins_ok "$bin" 2>/dev/null; then
      # A timeout is not proof of corruption. Only quarantine a known
      # root-owned installation after a second conclusive checksum failure.
      if [[ -n ${cache-} && -d $bin && ! -L $bin && $(stat -c %u:%a "$bin") =~ ^0:(700|2700)$ &&
            ! -e $base/.invalid-v5 && ! -L $base/.invalid-v5 ]]; then
        rc=0
        muse_ts_bins_ok "$bin" 2>/dev/null || rc=$?
        if [[ $rc == 1 ]]; then
          mv -T "$bin" "$base/.invalid-v5" || wait_ts binary_integrity_failed
          muse_install_note tailscale_invalid || :
        fi
      fi
      wait_ts binary_integrity_failed
    fi
  else
    if [[ ! -f $archive ]]; then
      muse_download_ready tailscale || exit 2
      wait_ts archive_verified
    fi
    if ! muse_ts_install "$archive" "$bin"; then
      if [[ -n ${cache-} && ! -L $archive ]] &&
         ! printf '%s  %s\n' 1ac02a88dbc86e3aa1fa0aea0242e6323d9a1f234e761dcd32642e5e429db38d "$archive" | sha256sum -c --status; then
        rm -f -- "$archive"
        muse_install_note tailscale_archive_invalid || :
      fi
      wait_ts install_failed
    fi
    muse_install_note tailscale_installed || :
    wait_ts binaries_verified
  fi
  launcher=$(muse_ts_launcher) && muse_dynamic_publish "$pub/ts-launch-muse-5.sh" "$launcher"$'\n' || wait_ts launcher_unavailable
  if [[ $marker != registration_absent ]]; then
    muse_dynamic_checked_file "$dir/$con" 644 "$muse_prepared_connector_unit" &&
      muse_standard_exact_loaded "$con" "$dir/$con" || wait_ts unknown_connector
    if [[ $cv != *ActiveState=inactive* && $cv != *ActiveState=failed* ]]; then
      timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password stop "$con" || wait_ts connector_stop_failed
      wait_ts stopping_cloudflared
    fi
  fi
  muse_ts_ssh_env || wait_ts ssh_environment_failed
  muse_ts_service "$daemon" daemon || { rc=$?; wait_ts "daemon_start=$rc"; }
  row=$(muse_ts_status) || wait_ts local_api_unavailable
  read -r dns online muse_watch_health <<< "$row"
  case $dns in
    NeedsLogin)
      [[ -n $muse_device_key ]] || wait_ts reauthentication_required
      [[ $muse_reauth == yes || ( ! -e $base/enrollment && ! -e $base/identity ) ]] || wait_ts reauthentication_required
      muse_ts_register || wait_ts enrollment_pending_or_failed
      wait_ts enrollment_requested ;;
    Stopped) muse_ts_cli 1 up --timeout=500ms >/dev/null || :; wait_ts reconnecting ;;
    Mismatch) wait_ts identity_mismatch ;;
    Expired) wait_ts reauthentication_required ;;
    "$muse_host".*.ts.net) ;;
    *) wait_ts "backend=${dns:-unknown}" ;;
  esac
  if [[ $online == offline || $online == unknown ]]; then
    muse_dynamic_checked_file "$base/identity" 600 "$dns" || wait_ts identity_mismatch
    [[ $online == offline ]] && wait_ts offline
    wait_ts backend=unknown
  fi
  if [[ ! -e $base/identity && ! -L $base/identity ]]; then
    (set -C; printf %s "$dns" > "$base/identity") || wait_ts identity_write_failed
  fi
  muse_dynamic_checked_file "$base/identity" 600 "$dns" || wait_ts identity_mismatch
  local exit_state=disabled ssh_label=enabled
  if [[ $muse_ssh == yes ]]; then
    muse_ts_cli 1 set --ssh >/dev/null || wait_ts ssh_setup_failed
  else
    ssh_label=disabled
    muse_ts_cli 1 set --ssh=false >/dev/null || wait_ts ssh_setup_failed
  fi
  if [[ -n $muse_egress_exit_ip ]]; then
    exit_state=$(muse_exit_status) || exit_state=unknown
  fi
  case $exit_state in
    disabled)
      muse_ts_cli 1 set --exit-node= >/dev/null || wait_ts exit_clear_failed
      muse_probe_egress=' egress=disabled' ;;
    selected) muse_permissions exit >/dev/null 2>&1 || :; muse_egress_probe || : ;;
    select)
      muse_probe_egress=' egress=selecting'
      muse_ts_cli 1 set --exit-node="$muse_egress_exit_ip" >/dev/null || muse_probe_egress=' egress=selection_failed' ;;
    *) muse_probe_egress=" egress=exit_$exit_state" ;;
  esac
  local muse_rust_status=disabled
  if [[ $muse_rust == yes ]]; then muse_rust_tick || muse_rust_status=failed; fi
  local other=serve other_unit old_body
  [[ $muse_funnel == yes ]] || other=funnel
  other_unit=muse-$other-$run.service
  if [[ -e $dir/$other_unit ]]; then
    local version
    for version in '' muse4 muse3 muse2 muse1; do
      old_body=$(muse_ts_unit "$other" "$version")$'\n'
      if muse_dynamic_checked_file "$dir/$other_unit" 644 "$old_body"; then break; fi
    done
    muse_dynamic_checked_file "$dir/$other_unit" 644 "$old_body" || wait_ts unknown_route
    muse_standard_exact_loaded "$other_unit" "$dir/$other_unit" || wait_ts unknown_route
    local current
    current=$(muse_standard_native_show "$other_unit") || wait_ts unknown_route
    if [[ $current != *ActiveState=inactive* && $current != *ActiveState=failed* ]]; then
      timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password stop "$other_unit" || wait_ts route_stop_failed
      wait_ts stopping_previous_route
    fi
  fi
  if [[ $muse_mcp == no ]]; then
    muse_watch ready || :
    muse_auto_note ready "ssh=$ssh_label host=$dns$muse_probe_egress rust=$muse_rust_status"
    printf '%s\n' muse_helper_v1_ok
    exit 0
  fi
  # New files copied by root from SSH or Muse inherit access for the MCP
  # account. Preserve the private parent and do not traverse user files.
  if [[ -x /usr/bin/setfacl ]]; then
    local work=$HOME/workspace/mcp/work owner
    owner=$(stat -c %u "$work") || return 2
    if [[ ! -L $work && $owner =~ ^[0-9]{5}$ ]] && (( owner>=61184 && owner<=65519 )); then
      /usr/bin/setfacl -m "d:u:$owner:rwx,d:g::---,d:o::---" "$work" 2>/dev/null || :
    fi
  fi
  muse_mcp_check || {
      muse_ts_close_funnel 2>/dev/null || :
      wait_ts mcp_auth_check_failed
    }
  if [[ $muse_funnel == no ]]; then
    muse_ts_service "muse-serve-$run.service" serve || wait_ts serve_start_pending
    muse_ts_cli 1 serve status --json | node --input-type=module -e '
      import fs from "node:fs"
      const s=JSON.parse(fs.readFileSync(0,"utf8")), h=process.argv[1]+":443"
      if (!Object.values(s.Foreground??{}).some(r=>!r.AllowFunnel?.[h] &&
        r.Web?.[h]?.Handlers?.["/"]?.Proxy==="http://127.0.0.1:17866")) process.exit(1)
    ' "$dns" 2>/dev/null || wait_ts serve_permission_or_route_pending
    muse_watch ready || :
    muse_auto_note ready "ssh=$ssh_label private=https://$dns/mcp$muse_probe_egress rust=$muse_rust_status"
    printf '%s\n' muse_helper_v1_ok
    exit 0
  fi
  muse_ts_service "$funnel" funnel || { rc=$?; wait_ts "funnel_start=$rc host=$dns"; }
  muse_ts_route "$dns" || wait_ts "funnel_permission_or_route_pending host=$dns"
  muse_ts_https_probe || wait_ts "$muse_probe_detail host=$dns"
  muse_watch ready || :
  muse_auto_note ready "ssh=$ssh_label upstream=https://$dns/mcp unauthenticated_http=401$muse_probe_via$muse_probe_egress rust=$muse_rust_status"
  printf '%s\n' muse_helper_v1_ok
)
