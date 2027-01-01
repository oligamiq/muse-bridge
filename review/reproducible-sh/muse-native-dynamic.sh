# Only used when the ordinary native mode has proven there is no non-root owner.
muse_dynamic_user() { printf 'musepc-%s\n' "${1:0:20}"; }
muse_dynamic_role_unit() {
  local r=$1 role=$2 worker=$3
  local user state prep npm
  [[ $r =~ ^[a-f0-9]{32}$ && $worker == /run/muse-m-pc-worker-$r/worker.sh ]] || return 1
  user=$(muse_dynamic_user "$r")
  state=muse-m-pc-data-$r
  prep=muse-m-pc-prep-$r.service
  npm=muse-npm-$r.service
  printf '[Unit]\nDescription=Muse m-pc systemd-managed %s\n' "$role"
  case $role in
    prepare) ;;
    npm) printf 'Requires=%s\nAfter=%s\n' "$prep" "$prep" ;;
    app) printf 'Requires=%s\nAfter=%s\n' "$npm" "$npm" ;;
    *) return 1 ;;
  esac
  printf '\n[Service]\nDynamicUser=yes\nUser=%s\nStateDirectory=%s\nStateDirectoryMode=0700\n' "$user" "$state"
  printf '%s\n' 'NoNewPrivileges=yes' 'ProtectSystem=strict' 'PrivateTmp=yes' 'CapabilityBoundingSet=' 'UMask=0077' 'KillMode=control-group'
  case $role in
    prepare|npm)
      if [[ $role == prepare && ${4-} == egress ]]; then
        printf 'LoadCredential=m-pc-egress:/run/muse-m-pc-%s/m-pc-egress\n' "$r"
      fi
      printf '%s\n' 'Type=oneshot' 'RemainAfterExit=yes' 'TimeoutStartSec=1800' 'Restart=no'
      if [[ $role == npm || ${4-} == offline || ${4-} == cached ]]; then printf '%s\n' 'PrivateNetwork=yes'; fi ;;
    app)
      printf '%s\n' 'Type=exec' 'Restart=on-failure' 'RestartSec=5s'
      printf 'RuntimeDirectory=muse-m-pc-app-home-%s\nRuntimeDirectoryMode=0700\n' "$r"
      printf 'ReadOnlyPaths=/var/lib/%s\n' "$state"
      if [[ ${muse_tailscale_mode-no} == yes && ${4-} == previous ]]; then
        printf 'BindPaths=/home/hatch/workspace/mcp:/mnt/mcp\nReadWritePaths=/mnt/mcp/work /mnt/mcp/rust\n'
        printf 'ExecStartPre=+/usr/bin/bash --noprofile --norc %s/ownership.sh %s\n' "${worker%/*}" "$user"
        printf 'StandardInput=file:/run/muse-m-pc-%s/m-pc-worker-upstream-key\nEnvironment=MUSE_WORKSPACE=/mnt/mcp\n' "$r"
      elif [[ ${muse_tailscale_mode-no} == yes && ${4-} != legacy ]]; then
        printf 'BindPaths=/home/hatch/workspace/mcp:/mnt/mcp\nReadWritePaths=/mnt/mcp\n'
        # Realize the DynamicUser before the privileged ownership step.
        printf 'ExecStartPre=/usr/bin/true\n'
        if [[ ${4-} == nss ]]; then
          printf 'ExecStartPre=+/usr/bin/bash --noprofile --norc %s/ownership-v2.sh %s\n' "${worker%/*}" "$user"
        else
          printf 'ExecStartPre=+/usr/bin/bash --noprofile --norc %s/ownership-v3.sh %s %s\n' "${worker%/*}" "$user" "$r"
        fi
        printf 'OpenFile=/run/muse-m-pc-%s/m-pc-worker-upstream-key:muse-key:read-only\nEnvironment=MUSE_WORKSPACE=/mnt/mcp\n' "$r"
      else
        printf 'LoadCredential=m-pc-worker-upstream-key:/run/muse-m-pc-%s/m-pc-worker-upstream-key\n' "$r"
      fi ;;
  esac
  if [[ ${4-} == cached && $role != app ]]; then
    printf 'BindReadOnlyPaths=/home/hatch/workspace/.muse-bridge/downloads:/run/muse-public-download-%s\n' "$r"
    printf 'StandardOutput=truncate:%s/%s.events\n' "${worker%/*}" "$role"
    printf 'ExecStart=/usr/bin/bash --noprofile --norc %s/bundle-v1.sh %s %s %s\n' "${worker%/*}" "$role" "$r" "$worker"
  else
    printf 'ExecStart=/usr/bin/bash --noprofile --norc %s %s %s\n' "$worker" "$role" "$r"
  fi
}

muse_dynamic_checked_file() {
  local file=$1 mode=$2 body=$3
  [[ -f $file && ! -L $file && $(/usr/bin/stat -c '%u:%a:%h' -- "$file") == "$EUID:$mode:1" ]] &&
    printf '%s' "$body" 2>/dev/null | /usr/bin/cmp -s -- "$file" -
}

# One-step migration to the shared-directory app unit. Legacy bytes stay
# reproducible from the same template, so a live unit is replaced only
# after an exact match, and the worker text upgrades in the same window.
muse_dynamic_app_unit_upgrade() (
  local run=$1 dir=$2 app=$3 worker=$4 prefix_a=$5 prefix_b=$6 body=$7
  local legacy new view post tmp i bytes=12226 expected=d047596f522af95545862e320423653bb02205c67b6c637672d8e1c01ab4ab7a
  [[ ${muse_tailscale_mode-no} == yes ]] || return 1
  new=$(muse_dynamic_role_unit "$run" app "$worker") || return 1
  legacy=$(muse_dynamic_role_unit "$run" app "$worker" nss)$'\n' || return 1
  if muse_dynamic_checked_file "$dir/$app" 644 "$legacy"; then
    muse_dynamic_checked_file "$worker" 644 "$body" || return 1
  else
    legacy=$(muse_dynamic_role_unit "$run" app "$worker" previous)$'\n' || return 1
  fi
  if ! muse_dynamic_checked_file "$dir/$app" 644 "$legacy"; then
    legacy=$(muse_dynamic_role_unit "$run" app "$worker" legacy)$'\n' || return 1
    bytes=10841
    expected=91575b136a3bea15395afe65a76dcacd2baa21ae40267b78f24c12933707acf4
  fi
  muse_dynamic_checked_file "$dir/$app" 644 "$legacy" || return 1
  if ! muse_dynamic_checked_file "$worker" 644 "$body"; then
    local digest
    [[ -f $worker && ! -L $worker && $(stat -c %u:%a:%h "$worker") == 0:644:1 ]] || return 1
    digest=$(tail -c "$bytes" "$worker" | sha256sum) || return 1
    [[ ${digest%% *} == "$expected" ]] || return 1
    printf '%s' "$prefix_a" | cmp -s -n "${#prefix_a}" "$worker" - || return 1
    [[ $(stat -c %s "$worker") == $((${#prefix_a}+bytes)) ]] || return 1
  fi
  muse_standard_exact_loaded "$app" "$dir/$app" || return 1
  [[ $(muse_provider_current_intent "$run") == running ]] || return 1
  view=$(muse_standard_native_show "$app") || return 1
  post=$view
  if [[ $view == *ActiveState=active* || $view == *ActiveState=activating* ]]; then
    timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password stop "$app" || return 1
    for i in 1 2 3 4; do
      post=$(muse_standard_native_show "$app") || return 1
      [[ $post == *ActiveState=inactive* || $post == *ActiveState=failed* ]] && break
      sleep 0.4
    done
  elif [[ $view != *ActiveState=inactive* && $view != *ActiveState=failed* ]]; then
    return 1
  fi
  [[ $post == *ActiveState=inactive* || $post == *ActiveState=failed* ]] || return 1
  if ! muse_dynamic_checked_file "$worker" 644 "$body"; then
    muse_dynamic_upgrade_worker "$worker" "$prefix_a" "$body" ||
      muse_dynamic_upgrade_worker "$worker" "$prefix_b" "$body" || return 1
  fi
  tmp=$(mktemp "$dir/.app-unit.XXXXXXXX") || return 1
  trap 'rm -f -- "$tmp"' EXIT
  printf '%s\n' "$new" >"$tmp" && chmod 644 "$tmp" &&
    muse_dynamic_checked_file "$dir/$app" 644 "$legacy" &&
    [[ $(muse_standard_native_show "$app") == "$post" ]] &&
    mv -T -- "$tmp" "$dir/$app" && muse_standard_native_reload || return 1
  [[ $(muse_provider_current_intent "$run") == running ]] && muse_standard_native_start "$app"
)
# Legacy-artifact cleanup paths from the retired relay era. Production uses
# /run; tests may override to a writable temp directory without root.
muse_relay_cred_dir() { printf '%s\n' "${MUSE_RELAY_CRED_DIR:-/run/muse-m-pc-$1/workspace/muse-hook-status}"; }
muse_relay_worker_dir() { printf '%s\n' "${MUSE_RELAY_WORKER_DIR:-/run/muse-m-pc-worker-$1}"; }

# Best-effort retirement of relay-era leftovers once the connector runs in the
# direct-edge form: stop and forget the relay unit, remove the published relay
# JS, and remove the staged egress config files (they carry proxy credentials,
# so nothing may keep them on disk). Failures never block readiness.
muse_dynamic_retire_relay() (
  local run=$1 dir=$2 relay="muse-m-pc-edge-relay-$run.service" removed=no
  local cfgdir js
  cfgdir=$(muse_relay_cred_dir "$run")
  js=$(muse_relay_worker_dir "$run")/edge-relay.js
  if [[ -e $dir/$relay || -L $dir/$relay ]]; then
    /usr/bin/timeout -k 0.1 0.8 /usr/bin/systemctl --system --no-pager \
      --no-ask-password --no-block stop "$relay" >/dev/null 2>&1 || :
    /usr/bin/rm -f -- "$dir/$relay" 2>/dev/null || :
    removed=yes
  fi
  /usr/bin/rm -f -- "$js" "$cfgdir/m-pc-egress" "${cfgdir%/workspace/muse-hook-status}/m-pc-egress" 2>/dev/null || :
  if [[ $removed == yes ]]; then muse_standard_native_reload || :; fi
  return 0
)

muse_dynamic_publish() (
  local file=$1 body=$2 stage
  if [[ -e $file || -L $file ]]; then muse_dynamic_checked_file "$file" 644 "$body"; return; fi
  umask 077
  stage=$(/usr/bin/mktemp -- "${file%/*}/.owned.XXXXXXXX") || return 1
  trap '/usr/bin/rm -f -- "$stage"' EXIT
  printf '%s' "$body" > "$stage" && /usr/bin/chmod 0644 -- "$stage" &&
    /usr/bin/ln -T -- "$stage" "$file" 2>/dev/null
)
muse_dynamic_stage_unit() {
  local dir=$1 name=$2 body=$3 r=$4 before
  if [[ ! -e $dir/$name && ! -L $dir/$name ]]; then
    before=$(muse_standard_native_show "$name") || return 1
    [[ $(muse_recovery_state_from_snapshot running "$name" "$r" <<< "$before") == registration_absent ]] || return 1
  fi
  muse_dynamic_publish "$dir/$name" "$body"
}

# Unlike the standard app, this app starts before the connector and has
# no Requires=connector. Tie connector lifetime to the running app instead.
muse_dynamic_connector_template() {
  local app=muse-m-pc-app-$1.service
  local deps="BindsTo=$app"$'\n'"After=$app"
  # The renderer pins the HTTP/2 dial addresses independently of TLS SNI.
  # Older SH revisions may have staged relay-form
  # units (loopback --edge entries plus Requires/After edge-relay) or direct
  # units without the explicit regions; recognize them so the tick migrates
  # the live unit to the current form.
  [[ $muse_auto_connector_template == *$'\nStopWhenUnneeded=yes\n'* ]] || return 1
  local current_unit=${muse_auto_connector_template/StopWhenUnneeded=yes/$deps}
  # The flag block shared by every style below; --metrics stays as the tail.
  local new_flags='tunnel --protocol http2 --edge-ip-version 4 --edge region1.v2.argotunnel.com:7844 --edge region2.v2.argotunnel.com:7844 --no-prechecks'
  case ${3-current} in
    current)
      muse_prepared_connector_unit=$current_unit ;;
    relay)
      # Relay-era unit (fb2a5e1..c6d043a): the loopback --edge list plus
      # Requires/After edge-relay before the app binding. Reconstruct those
      # bytes so an on-target relay-form unit is recognized and migrated.
      [[ ${2-http2} == http2 ]] || return 1
      muse_prepared_connector_unit=$current_unit
      muse_prepared_connector_unit=${muse_prepared_connector_unit/PartOf=muse-m-pc-app-$1.service/PartOf=muse-m-pc-app-$1.service$'\n'Requires=muse-m-pc-edge-relay-$1.service$'\n'After=muse-m-pc-edge-relay-$1.service}
      muse_prepared_connector_unit=${muse_prepared_connector_unit//$new_flags/tunnel --protocol http2 --edge-ip-version 4 --edge 127.0.0.1:20242 --edge 127.0.0.1:20243 --edge 127.0.0.1:20244 --edge 127.0.0.1:20245 --no-prechecks}
      ;;
    direct)
      # Intermediate 6dced5c unit: direct HTTP/2 with edge-ip-version 4 but
      # default edge regions (no explicit --edge, no --no-prechecks).
      [[ ${2-http2} == http2 ]] || return 1
      muse_prepared_connector_unit=$current_unit
      muse_prepared_connector_unit=${muse_prepared_connector_unit//$new_flags/tunnel --protocol http2 --edge-ip-version 4}
      ;;
    legacy)
      # Old template: no explicit regions, caller-selected protocol.
      muse_prepared_connector_unit=$current_unit
      muse_prepared_connector_unit=${muse_prepared_connector_unit//$new_flags/tunnel --protocol ${2-default}}
      ;;
    flagged)
      # Old flagged template: invalid edge-ip-version spelling and dial timers.
      muse_prepared_connector_unit=$current_unit
      muse_prepared_connector_unit=${muse_prepared_connector_unit//$new_flags/tunnel --protocol ${2-default} --edge-ip-version ipv4 --connect-timeout 10 --tls-timeout 10}
      ;;
    *) return 1 ;;
  esac
}

muse_connector_restart() {
  /usr/bin/timeout -k 0.1 0.8 /usr/bin/systemctl --system --no-pager --no-ask-password \
    --no-block restart "$1" >/dev/null 2>&1
}

# The exact unit bytes record the trial, so later polls cannot cycle back.
muse_connector_switch() (
  local run=$1 dir=$2 con=$3 next=$4 expected=$5 old=$muse_prepared_connector_unit tmp rc
  switch_fail() { printf '%s' "$1"; return 1; }
  switch_rollback() {
    muse_dynamic_checked_file "$dir/$con" 644 "$muse_prepared_connector_unit" &&
      printf '%s' "$old" > "$tmp" && /usr/bin/chmod 644 "$tmp" &&
      /usr/bin/mv -T -- "$tmp" "$dir/$con" &&
      muse_standard_native_reload
  }
  muse_dynamic_connector_template "$run" "$next" || { switch_fail template; return; }
  tmp=$(/usr/bin/mktemp "$dir/.connector-trial.XXXXXXXX") || { switch_fail mktemp; return; }
  trap '/usr/bin/rm -f -- "$tmp"' EXIT
  printf '%s' "$muse_prepared_connector_unit" > "$tmp" && /usr/bin/chmod 644 "$tmp" ||
    { switch_fail write; return; }
  muse_dynamic_checked_file "$dir/$con" 644 "$old" ||
    { switch_fail old_unit_mismatch; return; }
  muse_standard_exact_loaded "$con" "$dir/$con" ||
    { switch_fail unit_not_loaded; return; }
  [[ $(muse_provider_current_intent "$run") == running ]] ||
    { switch_fail intent_not_running; return; }
  [[ $(muse_standard_native_show "$con") == "$expected" ]] ||
    { switch_fail unit_state_changed; return; }
  /usr/bin/mv -T -- "$tmp" "$dir/$con" || { switch_fail replace; return; }
  if ! muse_standard_native_reload; then
    if switch_rollback; then switch_fail daemon_reload_failed; else switch_fail daemon_reload_failed_rollback_failed; fi
    return
  fi
  if ! muse_standard_exact_loaded "$con" "$dir/$con"; then
    if switch_rollback; then switch_fail unit_after_reload_mismatch; else switch_fail unit_after_reload_mismatch_rollback_failed; fi
    return
  fi
  muse_connector_restart "$con" || {
    rc=$?
    if switch_rollback; then switch_fail "restart_failed_rc=$rc"; else switch_fail "restart_failed_rc=${rc}_rollback_failed"; fi
    return
  }
)

muse_connector_protocol() {
  local iid=$1 line protocol=unknown
  [[ $iid =~ ^[a-f0-9]{32}$ ]] || { printf unknown; return; }
  while IFS= read -r line; do
    if [[ ${line,,} =~ (initial\ protocol\ |switching\ to\ fallback\ protocol\ |switching\ to\ |protocol=)(quic|http2)([^a-z0-9]|$) ]]; then
      protocol=${BASH_REMATCH[2]}
    fi
  done < <(/usr/bin/timeout -k 0.1 0.5 /usr/bin/journalctl --system --no-pager -q -o cat -n 10 \
    --grep='[Ii]nitial protocol|[Ss]witching to|protocol=(quic|http2)' "_SYSTEMD_INVOCATION_ID=$iid" 2>/dev/null)
  printf '%s' "$protocol"
}

muse_dynamic_binary() (
  local r=$1 dir base project candidate scratch actual
  dir=$(muse_standard_connector_directory "$r") || return 1
  [[ -d $dir && ! -L $dir && $(/usr/bin/stat -c '%u:%a' -- "$dir") == "$EUID:700" ]] || return 1
  base=/var/lib/private/muse-m-pc-data-$r
  project=$base/workspace/m-pc
  candidate=$project/vendor/bin/cloudflared
  cd -P -- "$project/vendor/bin" && [[ $(pwd -P) == "$project/vendor/bin" && -f $candidate && ! -L $candidate ]] || return 1
  cd -P -- "$dir" && [[ $(pwd -P) == "$dir" ]] || return 1
  if [[ -e cloudflared || -L cloudflared ]]; then
    [[ -f cloudflared && ! -L cloudflared && $(/usr/bin/stat -c '%u:%a:%h' cloudflared) == "$EUID:755:1" ]] || return 1
    scratch=
  else
    umask 077
    scratch=$(/usr/bin/mktemp -- .binary.XXXXXXXX) || return 1
    trap '/usr/bin/rm -f -- "$scratch"' EXIT
    /usr/bin/timeout --kill-after=0.1s 1.2s /usr/bin/install -m 0755 -- "$candidate" "$scratch" || return 1
  fi
  actual=$(/usr/bin/timeout --kill-after=0.1s 0.9s /usr/bin/sha256sum -- "${scratch:-cloudflared}") || return 1
  [[ ${actual%% *} == 758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2 ]] || return 1
  [[ -z $scratch ]] || /usr/bin/ln -T -- "$scratch" cloudflared 2>/dev/null
)


# The public prep helper still accepts canonical paths only. The DynamicUser
# worker passes the real path of its own systemd-managed workspace.
muse_dynamic_worker_prefix() {
  printf 'muse_dynamic_public_prep=%q\n' "${1-$muse_prepared_public_prep}"
  declare -f muse_auto_os_root_path muse_auto_real_program muse_auto_npm_entry
}
muse_dynamic_legacy_worker() (
  local f=$1 prefix=$2 digest size stamp bytes
  [[ -f $f && ! -L $f ]] || return 1
  stamp=$(/usr/bin/stat -c '%u:%a:%h:%s' -- "$f") || return 1
  [[ $stamp =~ ^$EUID:644:1:([0-9]{1,8})$ ]] || return 1
  if [[ $prefix == muse_dynamic_public_prep=* ]]; then
    printf '%s' 'muse_dynamic_public_prep=' | /usr/bin/cmp -s -n 25 -- "$f" - && return 0
  fi
  size=${BASH_REMATCH[1]}; bytes=$((size-${#prefix}))
  [[ $bytes == 3013 || $bytes == 3859 || $bytes == 5679 || $bytes == 9160 || $bytes == 9199 ]] || return 1
  printf '%s' "$prefix" 2>/dev/null | /usr/bin/cmp -s -n "${#prefix}" -- "$f" - || return 1

  digest=$(/usr/bin/tail -c "$bytes" -- "$f" | /usr/bin/sha256sum) || return 1
  case "$bytes:${digest%% *}" in
    3013:0e1eac5a00f000244f32c208e4fd64fda6e50b8ed6b24befcd7133add2f1ea7b|3859:16801a5dac4da38d7e876812e54d0576a3dd10c2edef9a50f415f88fb0a1acc8|5679:3d2cb759b2461044c2d0e391c0d7bc8f68a4f34adc88a6fe2f7c9c75cc2e9174|9160:d5ad625e02fdf0c32223afd213f773bcb2417f1c1497c8ba26d63fa43a496c5a|9199:b62ad06d1c529d0d4137a0a3bd0acab174a666d641641ba33aaa7b773b0e60f3) return 0 ;;
    *) return 1 ;;
  esac
)
muse_dynamic_upgrade_worker() (
  local f=$1 prefix=$2 body=$3 swap
  muse_dynamic_legacy_worker "$f" "$prefix" || return 1
  umask 077
  swap=$(/usr/bin/mktemp -- "${f%/*}/.owned-upgrade.XXXXXXXX") || return 1
  trap '/usr/bin/rm -f -- "$swap"' EXIT
  printf '%s' "$body" > "$swap" && /usr/bin/chmod 0644 -- "$swap" &&
    muse_dynamic_legacy_worker "$f" "$prefix" &&
    /usr/bin/mv -T -- "$swap" "$f"
)
muse_dynamic_prep_status() (
  local unit=$1 row k v result= code= status=
  [[ $unit =~ ^muse-m-pc-prep-[a-f0-9]{32}\.service$ ]] || return 1
  row=$(/usr/bin/timeout --kill-after=0.1s 0.55s /usr/bin/systemctl --system --no-pager --no-ask-password \
    --property=Result --property=ExecMainCode --property=ExecMainStatus show -- "$unit" 2>/dev/null) || return 1
  [[ ${#row} -le 120 ]] || return 1
  while IFS='=' read -r k v; do
    case $k in
      Result) [[ -z $result && $v =~ ^[a-z0-9-]{1,25}$ ]] || return 1; result=$v ;;
      ExecMainCode) [[ -z $code && $v =~ ^[0-9]{1,3}$ ]] || return 1; code=$v ;;
      ExecMainStatus) [[ -z $status && $v =~ ^[0-9]{1,3}$ ]] || return 1; status=$v ;;
      *) return 1 ;;
    esac
  done <<< "$row"
  case $result in
    timeout) printf '%s\n' dynamic_prep_timeout; return ;;
    signal|core-dump|oom-kill) printf '%s\n' dynamic_prep_process_terminated; return ;;
    exit-code) [[ $code == 1 && -n $status ]] || return 1 ;;
    *) return 1 ;;
  esac
  case $status in
    60|216|217) printf '%s\n' dynamic_prep_identity_failed ;;
    61|62|238) printf '%s\n' dynamic_prep_state_directory_failed ;;
    67) printf '%s\n' dynamic_prep_node_entry_unavailable ;;
    68) printf '%s\n' dynamic_prep_npm_entry_unavailable ;;
    69) printf '%s\n' dynamic_prep_npm_entry_untrusted ;;
    71) printf '%s\n' dynamic_prep_public_input_scope_failed ;;
    72) printf '%s\n' dynamic_prep_existing_bundle_invalid ;;
    73) printf '%s\n' dynamic_prep_scratch_unavailable ;;
    74) printf '%s\n' dynamic_prep_release_transfer_failed ;;
    75) printf '%s\n' dynamic_prep_release_http_failed ;;
    76) printf '%s\n' dynamic_prep_publish_failed ;;
    77) printf '%s\n' dynamic_prep_cache_or_asset_failed ;;
    203|126|127) printf '%s\n' dynamic_prep_exec_failed ;;
    219|225|226|228) printf '%s\n' dynamic_prep_isolation_failed ;;
    *) return 1 ;;
  esac
)

muse_dynamic_read_state_error() (
  local run=$1 leaf=$2 base=/var/lib/muse-m-pc-data-$1 file= raw=
  [[ $run =~ ^[a-f0-9]{32}$ && -n $leaf && $leaf != */* ]] || return 1
  if [[ -L $base ]]; then
    base=/var/lib/private/muse-m-pc-data-$run
    [[ -d /var/lib/private && ! -L /var/lib/private ]] || return 1
  fi
  [[ -d $base && ! -L $base ]] || return 1
  file=$base/$leaf
  [[ -f $file && ! -L $file ]] || return 1
  IFS= read -r -d '' -n 4096 raw < "$file" || :
  [[ -n $raw ]] || return 1
  printf '%s' "$raw"
)

muse_dynamic_unit_detail() {
  local unit=$1 run=${2-} state_leaf=${3-} meta= state_err= jlog= out=
  local k v result= code= status= stext= iid=
  meta=$(/usr/bin/timeout --kill-after=0.1s 0.55s /usr/bin/systemctl --system --no-pager --no-ask-password \
    --property=Result --property=ExecMainCode --property=ExecMainStatus --property=StatusText --property=InvocationID show -- "$unit" 2>/dev/null) || :
  while IFS='=' read -r k v; do
    case $k in
      Result) result=$v ;;
      ExecMainCode) code=$v ;;
      ExecMainStatus) status=$v ;;
      StatusText) stext=$v ;;
      InvocationID) iid=$v ;;
    esac
  done <<< "$meta"
  if [[ -n $result ]]; then
    out="unit=$unit Result=$result"
    [[ -z $code ]] || out+=" ExecMainCode=$code"
    [[ -z $status ]] || out+=" ExecMainStatus=$status"
    [[ -z $stext ]] || out+=" StatusText=$stext"
  else
    out="unit=$unit"
  fi
  if [[ -n $run && -n $state_leaf ]]; then
    state_err=$(muse_dynamic_read_state_error "$run" "$state_leaf" 2>/dev/null) || :
  fi
  if [[ -n $state_err ]]; then
    out+=$'\n'"$state_err"
  else
    if [[ $iid =~ ^[a-f0-9]{32}$ && $iid != 00000000000000000000000000000000 ]]; then
      jlog=$(/usr/bin/timeout --kill-after=0.1s 0.4s /usr/bin/journalctl --system --no-pager -n 10 -o cat "_SYSTEMD_INVOCATION_ID=$iid" 2>/dev/null) || :
      if [[ -z $jlog ]]; then
        jlog=$(/usr/bin/timeout --kill-after=0.1s 0.4s /usr/bin/journalctl --system --no-pager -n 10 -o cat "INVOCATION_ID=$iid" 2>/dev/null) || :
      fi
    fi
    if [[ -z $jlog ]]; then
      jlog=$(/usr/bin/timeout --kill-after=0.1s 0.4s /usr/bin/journalctl --system --no-pager -n 8 -o cat -u "$unit" 2>/dev/null) || :
    fi
    if [[ -n $jlog ]]; then
      out+=$'\n'"$jlog"
    fi
  fi
  printf '%s' "$out"
}

muse_dynamic_start_for_no_owner() {
  local reason=$1 identity=$2
  [[ $reason == service_identity_no_nonroot_owner && $identity == 0 ]]
}

# Report only systemd state labels and numeric job metadata. Do not infer
# that an inactive dependency has a queued start just because the app is idle.
muse_dynamic_state_label() {
  local key value active=unknown sub=unknown
  while IFS='=' read -r key value; do
    [[ $value =~ ^[a-z-]{1,32}$ ]] || continue
    case $key in
      ActiveState) active=$value ;;
      SubState) sub=$value ;;
    esac
  done <<< "$1"
  printf '%s/%s' "$active" "$sub"
}

# Auto-restart is reported as activating. Never forward journal lines, command
# arguments, or free-form status text from the MCP service.
muse_app_failure_fields() {
  local k v result=unknown main=unknown pre=unknown restarts=unknown stage=unknown status
  while IFS='=' read -r k v; do
    case $k in
      Result) [[ $v =~ ^[a-z-]{1,32}$ ]] && result=$v ;;
      ExecMainStatus) [[ $v =~ ^[0-9]{1,3}$ ]] && main=$v ;;
      NRestarts) [[ $v =~ ^[0-9]{1,10}$ ]] && restarts=$v ;;
      ExecStartPre)
        while [[ $v =~ status=([0-9]{1,3}) ]]; do
          status=${BASH_REMATCH[1]}
          v=${v#*status="$status"}
          [[ $status == 0 ]] || pre=$status
        done ;;
    esac
  done
  status=$main
  [[ $pre == unknown ]] || status=$pre
  case $status in
    81) stage=key_fd ;; 82) stage=runtime_home ;; 83) stage=work_access ;;
    84) stage=rust_access ;; 85) stage=key_format ;; 86) stage=uid_lookup ;;
    87) stage=uid_range ;; 88) stage=workspace_path ;; 89) stage=chown ;;
    90) stage=chmod ;; 208) stage=stdin ;; 217) stage=user ;;
    226) stage=namespace ;; 203) stage=exec ;; 67) stage=node ;;
  esac
  printf 'result=%s main_exit=%s pre_exit=%s restarts=%s stage=%s' "$result" "$main" "$pre" "$restarts" "$stage"
}

muse_app_failure() {
  /usr/bin/timeout -k 0.1 0.5 /usr/bin/systemctl --system --no-pager --all \
    --property=Result,ExecMainStatus,ExecStartPre,NRestarts show -- "$1" 2>/dev/null | muse_app_failure_fields
}

muse_dynamic_job_progress() {
  local row key value job=unknown pid=unknown started= uptime elapsed
  row=$(/usr/bin/timeout -k 0.1 0.5 /usr/bin/systemctl --system --no-pager --all \
    --property=Job,MainPID,ExecMainStartTimestampMonotonic show -- "$1" 2>/dev/null) ||
    { printf 'job=unknown'; return; }
  while IFS='=' read -r key value; do
    case $key in
      Job) if [[ -z $value || $value == 0 ]]; then job=none; else job=pending; fi ;;
      MainPID) [[ $value =~ ^[0-9]{1,10}$ ]] && pid=$value ;;
      ExecMainStartTimestampMonotonic) [[ $value =~ ^[1-9][0-9]{0,17}$ ]] && started=$value ;;
    esac
  done <<< "$row"
  printf 'job=%s pid=%s' "$job" "$pid"
  if [[ -n $started && $pid =~ ^[1-9] ]] && read -r uptime _ < /proc/uptime; then
    elapsed=$(( ${uptime%%.*} - started / 1000000 ))
    if (( elapsed >= 0 )); then printf ' elapsed_s=%s' "$elapsed"; fi
  fi
}

# Only extract numeric endpoints on the failure line itself. Do not associate
# another connection's address with a TLS error, or expose raw journal text.
muse_edge_endpoint() {
  /usr/bin/timeout -k 0.1 0.6 /usr/bin/node --input-type=module - 3<<< "$1" 2>/dev/null <<'MUSE_EDGE_ENDPOINT'
import { readFileSync } from 'node:fs'
import { isIP } from 'node:net'
const line = readFileSync(3, 'utf8').trim()
const index = /\bconnIndex=(\d{1,5})\b/i.exec(line)?.[1] ?? 'unknown'
const field = /(?:^|\s)ip="?(\[[a-f0-9:]+\](?::\d+)?|[a-f0-9:.]+)"?(?=\s|$)/i.exec(line)?.[1]
const dial = /\bdial (?:tcp|udp)[46]? (\[[a-f0-9:]+\]|[\d.]+):(\d{1,5})\b/i.exec(line)
function parse(raw = '') {
  if (isIP(raw)) return { ip: raw }
  const match = /^(?:\[([a-f0-9:]+)\]|([\d.]+))(?::(\d{1,5}))?$/i.exec(raw)
  const ip = match?.[1] ?? match?.[2]
  if (!ip || !isIP(ip)) return {}
  const port = Number(match[3])
  return { ip, port: port > 0 && port <= 65535 ? port : undefined }
}
const direct = parse(field)
const remote = parse(dial?.[0].split(' ').at(-1))
const ip = direct.ip ?? remote.ip
const port = direct.port ?? (ip === remote.ip ? remote.port : undefined)
const stage = /x509:/i.test(line) ? 'certificate' :
  /tls handshake/i.test(line) ? 'tls_handshake' : dial ? 'dial' : /quic/i.test(line) ? 'quic' : 'unknown'
process.stdout.write(`edge_ip=${ip ?? 'unknown'} edge_port=${port ?? 'unknown'} conn_index=${index} failure_stage=${stage}`)
MUSE_EDGE_ENDPOINT
}

muse_connector_events() {
  local line event=none metrics=unknown edge=unknown
  local failure_line= endpoint= failure_event=
  local target= cause= dns_target= dns_cause=
  local tls_cause= tls_protocol= tls_context=
  while IFS= read -r line || [[ -n $line ]]; do
    case ${line,,} in
      *'address already in use'*) event=bind_conflict ;;
      *'starting metrics server'*) metrics=started ;;
      *'registered tunnel connection'*) edge=registered; event=registered ;;
      *'no such host'*|*'server misbehaving'*|*'failed to resolve'*|*'lookup '*|*'resolve edge'*|*'dns resolution'*|*'srv record'*|*'dns query'*)
        event=dns
        case ${line,,} in
          *'_v2-origintunneld._tcp'*|*'srv record'*'argotunnel.com'*|*'edge discovery'*'srv'*) target=edge_srv ;;
          *'region1.'*'argotunnel.com'*|*'region2.'*'argotunnel.com'*) target=edge_address ;;
          *'cfd-features.'*|*'feature flags'*) target=features ;;
          *'argotunnel.com'*|*'resolve edge'*) target=edge_other ;;
          *) target=unknown ;;
        esac
        case ${line,,} in
          *'no such host'*|*'nxdomain'*) cause=not_found ;;
          *'server misbehaving'*|*'servfail'*) cause=server_failure ;;
          *'connection refused'*) cause=connection_refused ;;
          *'refused'*) cause=refused ;;
          *'permission denied'*|*'operation not permitted'*) cause=permission_denied ;;
          *'network is unreachable'*|*'no route to host'*) cause=network_unreachable ;;
          *'timeout'*|*'timed out'*|*'deadline exceeded'*) cause=timeout ;;
          *'cannot unmarshal'*|*'invalid dns response'*) cause=invalid_response ;;
          *) cause=unknown ;;
        esac
        # A generic summary often follows the specific resolver failure.
        if [[ -z $dns_target || $cause != unknown || $dns_cause == unknown ]]; then
          dns_target=$target dns_cause=$cause
        fi ;;
      *'unauthorized'*|*'invalid tunnel token'*|*'token is not valid'*|*'authentication failed'*) event=auth ;;
      *'x509:'*|*'tls handshake'*|*'tls:'*|*'tls connection'*)
        event=tls
        case ${line,,} in
          *'unknown authority'*|*'unknown ca'*) cause=unknown_ca ;;
          *'certificate has expired'*|*'not yet valid'*) cause=certificate_time ;;
          *'certificate is valid for'*|*'cannot validate certificate for'*|*'contain any ip sans'*) cause=name_mismatch ;;
          *'failed to verify certificate'*|*'x509:'*) cause=certificate_verification ;;
          *'timeout'*|*'timed out'*|*'deadline exceeded'*) cause=timeout ;;
          *'connection reset'*) cause=reset ;;
          *'first record does not look like a tls handshake'*) cause=non_tls_response ;;
          *'eof'*) cause=eof ;;
          *'application protocol'*) cause=alpn ;;
          *'protocol version'*) cause=protocol_version ;;
          *'remote error:'*) cause=remote_alert ;;
          *) cause=unknown ;;
        esac
        if [[ -z $tls_cause || $cause != unknown ]]; then
          tls_cause=$cause
          case ${line,,} in
            *quic*) tls_protocol=quic ;;
            *http2*|*http/2*) tls_protocol=http2 ;;
            *) tls_protocol=unknown ;;
          esac
          case ${line,,} in
            *originservice*|*'origin service'*) tls_context=origin ;;
            *connindex=*|*'dial edge'*|*'argotunnel.com'*|*':7844'*) tls_context=edge ;;
            *) tls_context=unknown ;;
          esac
          failure_line=
          if [[ $tls_context == edge ]]; then failure_line=$line; failure_event=tls; fi
        fi ;;
      *'network is unreachable'*|*'no route to host'*) event=network_unreachable ;;
      *'connection refused'*) event=connection_refused ;;
      *'permission denied'*|*'operation not permitted'*) event=permission_denied ;;
      *'quic'*'timeout'*|*'quic'*'timed out'*) event=quic_timeout ;;
      *'timeout'*|*'timed out'*|*'deadline exceeded'*) event=timeout ;;
      *'failed to dial'*|*'unable to establish connection'*) event=dial_failed ;;
      *'starting tunnel'*) event=starting ;;
      ?*) [[ $event != none ]] || event=unclassified ;;
    esac
    if [[ ${line,,} == *connindex=* && ${line,,} != *originservice* &&
          ${line,,} =~ (dial\ (tcp|udp)|failed\ to\ dial|connection\ refused|network\ is\ unreachable) &&
          ${line,,} != *'lookup '* && $event != tls && $event != dns ]]; then
      failure_line=$line
      failure_event=$event
    fi
  done
  printf 'metrics_log=%s edge_log=%s event=%s' "$metrics" "$edge" "$event"
  if [[ -n $dns_target ]]; then printf ' dns_target=%s dns_cause=%s' "$dns_target" "$dns_cause"; fi
  if [[ -n $tls_cause ]]; then printf ' tls_cause=%s tls_protocol=%s tls_context=%s' "$tls_cause" "$tls_protocol" "$tls_context"; fi
  if [[ -n $failure_line ]]; then
    endpoint=$(muse_edge_endpoint "$failure_line") || endpoint=edge_ip=unknown
    printf ' failure_event=%s %s' "$failure_event" "$endpoint"
  fi
}

muse_connector_progress() {
  local unit=$1 row key value iid= restarts=unknown events= scope=current
  local result=unknown code=unknown status=unknown
  row=$(/usr/bin/timeout -k 0.1 0.5 /usr/bin/systemctl --system --no-pager --all \
    --property=InvocationID,NRestarts,Result,ExecMainCode,ExecMainStatus show -- "$unit" 2>/dev/null) || row=
  while IFS='=' read -r key value; do
    case $key in
      InvocationID) [[ $value =~ ^[0-9a-f]{32}$ && $value != 00000000000000000000000000000000 ]] && iid=$value ;;
      NRestarts) [[ $value =~ ^[0-9]{1,10}$ ]] && restarts=$value ;;
      Result) [[ $value =~ ^[a-z-]{1,32}$ ]] && result=$value ;;
      ExecMainCode) [[ $value =~ ^[0-9]{1,3}$ ]] && code=$value ;;
      ExecMainStatus) [[ $value =~ ^[0-9]{1,3}$ ]] && status=$value ;;
    esac
  done <<< "$row"
  printf '%s restarts=%s result=%s exec_code=%s exec_status=%s' \
    "$(muse_dynamic_job_progress "$unit")" "$restarts" "$result" "$code" "$status"
  if [[ -n $iid ]]; then
    events=$(/usr/bin/timeout -k 0.1 0.6 /usr/bin/journalctl --system --no-pager -q -n 40 -o cat \
      "_SYSTEMD_UNIT=$unit" "_SYSTEMD_INVOCATION_ID=$iid" 2>/dev/null | muse_connector_events) || events=event=journal_unavailable
  fi
  if [[ -z $events || $events == *event=none || $events == event=journal_unavailable ]]; then
    scope=recent
    events=$(/usr/bin/timeout -k 0.1 0.6 /usr/bin/journalctl --system --no-pager -q -b -n 40 -o cat \
      "_SYSTEMD_UNIT=$unit" 2>/dev/null | muse_connector_events) || events=event=journal_unavailable
  fi
  printf ' log_scope=%s %s' "$scope" "$events"
}

muse_dynamic_native_tick() (
  local protected_body legacy_body swap
  local run=$muse_auto_generation dir app prep npm con data worker pub prep_body npm_body app_body work_text
  local claim ck root how st proof view marker ps app_id cv token prefix upgraded_prefix phase prep_view view_npm step detail
  local watch_active=no
  local cache= cached=no
  hold() {
    if [[ $watch_active == yes ]]; then
      case $1 in
        dynamic_app_failed|dynamic_setup_unavailable|dynamic_waiting_for_units|dynamic_npm_failed|dynamic_preparation_failed)
          muse_watch_record "$1" >/dev/null 2>&1 || : ;;
      esac
    fi
    muse_auto_note "$1" "${2-}"
    return 2
  }
  muse_dynamic_start_for_no_owner "$muse_auto_failure" "$EUID" || {
    hold dynamic_setup_unavailable "unexpected fallback trigger: failure=$muse_auto_failure euid=$EUID (${muse_auto_failure_detail-})"
    return
  }
  token=$(muse_dynamic_user "$run") || return 2
  # Exclude a pre-existing static account bearing our reserved service name.
  if ! muse_auto_os_root_path /etc/passwd || /usr/bin/grep -q "^$token:" /etc/passwd; then
    hold dynamic_setup_unavailable "/etc/passwd untrusted or reserved dynamic user $token already exists"
    return
  fi
  dir=$(muse_standard_unit_destination) || { hold dynamic_setup_unavailable "/run/systemd/system missing or untrusted"; return; }
  pub=/run/muse-m-pc-worker-$run
  [[ -d $pub ]] || /usr/bin/mkdir -m 0755 -- "$pub" 2>/dev/null || { hold dynamic_setup_unavailable "cannot create worker directory $pub"; return; }
  [[ ! -L $pub && $(/usr/bin/stat -c '%u:%a' -- "$pub") == "$EUID:755" ]] || { hold dynamic_setup_unavailable "untrusted worker directory $pub"; return; }
  exec {claim}<"$pub" || return 2
  /usr/bin/flock -nx "$claim" || return 2
  worker=$pub/worker.sh
  app=muse-m-pc-app-$run.service; prep=muse-m-pc-prep-$run.service
  npm=muse-npm-$run.service; con=muse-m-pc-connector-$run.service
  prep_body=$(muse_dynamic_role_unit "$run" prepare "$worker" offline) || return 2
  legacy_body=$(muse_dynamic_role_unit "$run" prepare "$worker") || return 2
  legacy_body+=$'\n'
  protected_body=$(muse_dynamic_role_unit "$run" prepare "$worker" egress) || return 2
  protected_body+=$'\n'
  npm_body=$(muse_dynamic_role_unit "$run" npm "$worker") || return 2
  app_body=$(muse_dynamic_role_unit "$run" app "$worker") || return 2
  prep_body+=$'\n'; npm_body+=$'\n'; app_body+=$'\n'
  muse_dynamic_connector_template "$run" http2 || return 2
  ck=$(muse_auto_private_state) || { hold control_state_unavailable "control state directory unavailable (/var/lib/muse-sh-m-pc or $HOME/.muse-sh-m-pc-control)"; return; }
  IFS=$'\t' read -r root how <<< "$ck"
  [[ $root == /var/lib/muse-sh-m-pc || $root == "$HOME/.muse-sh-m-pc-control" ]] || return 2
  muse_auto_scope_root=$root
  st=$(/usr/bin/stat -c '%d:%i' -- "$root") || return 2
  proof=$(printf '%s' "$app_body" | /usr/bin/sha256sum) || return 2
  proof=${proof%% *}
  if [[ ${muse_tailscale_mode-no} == yes && $how != new ]]; then
    # Accept an existing intent bound to the exact previous template. Never
    # rewrite desired state, including a concurrent request to stop.
    local prior form
    for form in nss previous legacy; do
      prior=$(muse_dynamic_role_unit "$run" app "$worker" "$form" | sha256sum) || return 2
      prior=${prior%% *}
      if muse_dynamic_checked_file "$root/durable-desired-state" 600 \
        "$(printf 'muse-durable-intent-v1\t%s\t%s\t%s\trunning' "$app" "$run" "$prior")"$'\n'; then
        proof=$prior
        break
      fi
    done
  fi
  muse_prepared_intent=$(printf 'muse-standard-intent-v1\t%s\t%s\t%s\t%s\t%s' "$run" "$root" "$st" "$app" "$proof")
  muse_auto_seed_intent "$root" "$how" "$run" "$app" "$proof" || { hold durable_intent_unavailable "failed to seed durable-desired-state in $root"; return; }
  [[ $(muse_provider_current_intent "$run") == running ]] || { hold dynamic_stopped_or_unknown "durable intent is not running"; return; }
  if [[ ${muse_tailscale_mode-no} == yes ]]; then
    muse_workspace_guard 2>/dev/null || { hold waiting_for_readiness "focus=tailscale workspace_untrusted $muse_workspace_error"; return; }
    watch_active=yes
    cache=$HOME/workspace/.muse-bridge
    muse_cache_prepare || { hold dynamic_setup_unavailable 'cache directory untrusted'; return; }
    muse_permissions >/dev/null 2>&1 || :
    muse_ws_prepare 2>/dev/null || { hold waiting_for_readiness "focus=tailscale shared_dir_unavailable ${muse_ws_error:-unknown}"; return; }
    local disabled=$HOME/workspace/mcp/tools/no-exit proxy_changed=no
    if [[ -z $muse_egress_exit_ip ]]; then
      [[ -f $disabled ]] || proxy_changed=yes
      muse_dynamic_publish "$disabled" $'disabled\n' || return 2
    elif [[ -e $disabled ]]; then
      muse_dynamic_checked_file "$disabled" 644 $'disabled\n' && rm -- "$disabled" || return 2
      proxy_changed=yes
    fi
    muse_dynamic_publish "$pub/ownership-v3.sh" "$(declare -f muse_ws_dynamic_uid muse_ws_ownership)"$'\nmuse_ws_ownership "$1" "$2"\n' ||
      { hold dynamic_setup_unavailable "ownership script unavailable"; return; }
    muse_path_status=ok
    muse_workspace_path >/dev/null 2>&1 || muse_path_status=unavailable
    if [[ ${muse_mcp-yes} == no ]]; then
      marker=registration_absent
      muse_ts_tick
      return $?
    fi
    muse_dynamic_publish "$pub/bundle-v1.sh" "$(declare -f muse_bundle_tar muse_bundle_stage)"$'\nmuse_bundle_stage "$@"\n' || return 2
    # Existing running units retain their exact bytes until registration is
    # lost. Seed the archive without stopping the live MCP service.
    if [[ ! -e $dir/$prep ]] || grep -Fq '/bundle-v1.sh prepare ' "$dir/$prep"; then
      cached=yes
      prep_body=$(muse_dynamic_role_unit "$run" prepare "$worker" cached)$'\n' || return 2
      npm_body=$(muse_dynamic_role_unit "$run" npm "$worker" cached)$'\n' || return 2
      muse_bundle_events || :
    fi
  fi

  prefix=$(muse_dynamic_worker_prefix) || return 2
  prefix+=$'\n'
  upgraded_prefix=$(muse_dynamic_worker_prefix "${muse_prepared_dynamic_public_prep:-$muse_prepared_public_prep}") || return 2
  upgraded_prefix+=$'\n'
  work_text=$upgraded_prefix$muse_dynamic_worker_body$'\n'
  view=$(muse_standard_native_show "$app") || {
    hold dynamic_setup_unavailable "systemctl show $app failed: $(muse_standard_native_show_err "$app")"
    return
  }
  if [[ $(muse_recovery_state_from_snapshot running "$app" "$run" <<< "$view") == registration_absent ]]; then
    # /run may have been cleared while StateDirectory is still intact.
    # Try packing that installation before fetching any release bytes.
    if [[ $cached == yes && ! -e $cache/downloads/runtime-v1.tar && ! -e $pub/snapshot-failed &&
          -d /var/lib/muse-m-pc-data-$run/workspace/m-pc/node_modules ]]; then
      muse_bundle_snapshot >/dev/null 2>&1 || :
      if [[ ! -e $pub/snapshot-failed ]]; then
        hold dynamic_waiting_for_units 'focus=runtime_cache verifying_existing_install'
        return
      fi
    fi
    if [[ $cached == yes ]] && muse_bundle_valid "$cache/downloads/runtime-v1.tar"; then
      muse_install_note runtime_cache_verified || :
    else
      if [[ $? == 124 ]]; then hold dynamic_waiting_for_units 'focus=runtime_cache verification_timeout'; return; fi
      if [[ $cached == yes && -e $cache/downloads/runtime-v1.tar ]]; then
        muse_install_note snapshot_invalid || :
        rm -f -- "$cache/downloads/runtime-v1.tar" || return 2
      fi
      muse_download_ready || return 2
      if [[ $cached == yes ]]; then rm -f "$pub/snapshot-failed" "$pub/snapshot-started"; fi
    fi
    step=
    if ! muse_dynamic_publish "$worker" "$work_text"; then step="failed to publish $worker"
    elif ! muse_standard_stage_credential "$run" m-pc-worker-upstream-key "$muse_prepared_upstream"; then step="failed to stage m-pc-worker-upstream-key credential"
    elif ! muse_dynamic_stage_unit "$dir" "$prep" "$prep_body" "$run"; then step="failed to stage $dir/$prep"
    elif ! muse_dynamic_stage_unit "$dir" "$npm" "$npm_body" "$run"; then step="failed to stage $dir/$npm"
    elif ! muse_dynamic_stage_unit "$dir" "$app" "$app_body" "$run"; then step="failed to stage $dir/$app"
    elif ! muse_standard_native_reload; then step="systemctl daemon-reload failed: ${muse_last_manager_err:-unknown error}"
    elif ! muse_standard_exact_loaded "$app" "$dir/$app"; then step="unit not cleanly loaded: $app"
    elif ! muse_standard_exact_loaded "$prep" "$dir/$prep"; then step="unit not cleanly loaded: $prep"
    elif ! muse_standard_exact_loaded "$npm" "$dir/$npm"; then step="unit not cleanly loaded: $npm"
    elif ! muse_standard_native_start "$app"; then step="systemctl start $app failed: ${muse_last_manager_err:-unknown error}"
    fi
    if [[ -n $step ]]; then hold dynamic_setup_unavailable "$step"; return; fi
    hold dynamic_waiting_for_units "action=start_requested"; return
  fi
  step=
  if [[ ${proxy_changed-no} == yes && $view == *ActiveState=active* ]] &&
     muse_dynamic_checked_file "$dir/$app" 644 "$app_body" &&
     muse_standard_exact_loaded "$app" "$dir/$app"; then
    timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password restart "$app" || return 2
    hold waiting_for_readiness 'focus=app updating_proxy'
    return
  fi
  # Only replace the exact worker from the released Muse v1 SH. Leave
  # unknown local versions and unrelated services alone.
  if [[ ${muse_tailscale_mode-no} == yes && -f $worker && ! -L $worker &&
        $(stat -c %u:%a:%h "$worker") == 0:644:1 &&
        $(sha256sum "$worker") == "0231ac72bd2d9e82363c26e3ce88632e8c8826b68eda0a2afba57d8f31c9222f  $worker" ]] &&
     muse_dynamic_checked_file "$dir/$app" 644 "$app_body" &&
     muse_standard_exact_loaded "$app" "$dir/$app"; then
    if [[ $view != *ActiveState=inactive* && $view != *ActiveState=failed* ]]; then
      timeout -k 0.1 0.7 systemctl --system --no-block --no-ask-password stop "$app" || return 2
      hold waiting_for_readiness 'focus=app updating_worker'
      return
    fi
    swap=$(mktemp "$pub/.worker.XXXXXXXX") || return 2
    trap 'rm -f -- "$swap"' EXIT
    printf %s "$work_text" > "$swap" && chmod 644 "$swap" &&
      [[ $(muse_provider_current_intent "$run") == running ]] &&
      mv -T "$swap" "$worker" && muse_standard_native_start "$app" || return 2
    return 2
  fi
  if ! muse_dynamic_checked_file "$dir/$app" 644 "$app_body"; then
    local previous_failure=
    if [[ $view == *SubState=auto-restart* || $view == *ActiveState=failed* ]]; then
      previous_failure=$(muse_app_failure "$app") || :
    fi
    if muse_dynamic_app_unit_upgrade "$run" "$dir" "$app" "$worker" "$upgraded_prefix" "$prefix" "$work_text"; then
      muse_auto_note dynamic_waiting_for_units "app unit upgraded ${previous_failure}" "action=retry_requested trigger=worker"
      return 2
    fi
    step="unit file mismatch or untrusted: $dir/$app"
  elif ! muse_dynamic_checked_file "$dir/$npm" 644 "$npm_body"; then step="unit file mismatch or untrusted: $dir/$npm"
  elif ! muse_dynamic_checked_file "$dir/$prep" 644 "$prep_body" &&
       ! muse_dynamic_checked_file "$dir/$prep" 644 "$legacy_body" &&
       ! muse_dynamic_checked_file "$dir/$prep" 644 "$protected_body"; then step="unit file mismatch or untrusted: $dir/$prep"
  elif ! muse_standard_exact_loaded "$app" "$dir/$app"; then step="unit not cleanly loaded: $app"
  fi
  if [[ -n $step ]]; then hold dynamic_setup_unavailable "$step"; return; fi
  # BindsTo stops the daemon and its route with the app. The normal ticks
  # restore them after the new app passes the listener and auth checks.
  if [[ ${muse_tailscale_mode-no} == yes && -f $HOME/workspace/muse-restart.txt ]] &&
     muse_dynamic_checked_file "$worker" 644 "$work_text" &&
     muse_standard_exact_loaded "$prep" "$dir/$prep" &&
     muse_standard_exact_loaded "$npm" "$dir/$npm" &&
     muse_requested_restart "$app"; then return 2; fi
  if ! ps=$(muse_standard_process_stamp "$app"); then
    if prep_view=$(muse_standard_native_show "$prep") && [[ $prep_view == *ActiveState=failed* ]]; then
      # Capture the failed invocation before starting its replacement clears it.
      phase=$(muse_dynamic_prep_status "$prep") || phase=dynamic_preparation_failed
      detail=$(muse_dynamic_unit_detail "$prep" "$run" .last-prep-error)
      if [[ $view == *ActiveState=inactive* || $view == *ActiveState=failed* ]] &&
         muse_standard_exact_loaded "$prep" "$dir/$prep" &&
         muse_standard_exact_loaded "$npm" "$dir/$npm" &&
         { ! muse_dynamic_checked_file "$worker" 644 "$work_text" || ! muse_dynamic_checked_file "$dir/$prep" 644 "$prep_body"; } &&
         { muse_dynamic_legacy_worker "$worker" "$upgraded_prefix" || muse_dynamic_legacy_worker "$worker" "$prefix"; }; then
        muse_download_ready || return 2
        if ! muse_dynamic_checked_file "$dir/$prep" 644 "$prep_body"; then
          swap=$(/usr/bin/mktemp "$dir/.prep.XXXXXXXX") || return 2
          trap '/usr/bin/rm -f -- "$swap"' EXIT
          printf '%s' "$prep_body" > "$swap" && /usr/bin/chmod 644 "$swap" &&
            { muse_dynamic_checked_file "$dir/$prep" 644 "$protected_body" || muse_dynamic_checked_file "$dir/$prep" 644 "$legacy_body"; } &&
            /usr/bin/mv -T -- "$swap" "$dir/$prep" &&
            muse_standard_native_reload && muse_standard_exact_loaded "$prep" "$dir/$prep" ||
            { hold dynamic_setup_unavailable "prepare unit upgrade failed"; return; }
        fi
        if ! { muse_dynamic_checked_file "$worker" 644 "$work_text" ||
           muse_dynamic_upgrade_worker "$worker" "$upgraded_prefix" "$work_text" ||
           muse_dynamic_upgrade_worker "$worker" "$prefix" "$work_text"; }; then
          hold dynamic_setup_unavailable "failed to upgrade worker $worker"; return
        fi
        if muse_standard_native_start "$app"; then
          muse_auto_note dynamic_waiting_for_units "previous=$phase $detail" "action=retry_requested trigger=worker"
          return 2
        else hold dynamic_prep_restart_not_accepted "systemctl start $app failed: ${muse_last_manager_err:-unknown error}"; fi
        return
      fi
      hold "$phase" "$detail"; return
    fi
    if view_npm=$(muse_standard_native_show "$npm") && [[ $view_npm == *ActiveState=failed* ]]; then
      detail=$(muse_dynamic_unit_detail "$npm" "$run" .last-npm-error)
      hold dynamic_npm_failed "$detail"; return
    fi
    if [[ $view == *ActiveState=failed* || $view == *SubState=auto-restart* ]]; then
      detail="app=$(muse_dynamic_state_label "$view") $(muse_app_failure "$app")"
      hold dynamic_app_failed "$detail"; return
    fi
    local prep_state npm_state app_state focus=app focus_unit=$app
    prep_state=$(muse_dynamic_state_label "$prep_view")
    npm_state=$(muse_dynamic_state_label "$view_npm")
    app_state=$(muse_dynamic_state_label "$view")
    if [[ $prep_state == activating/* ]]; then focus=prepare; focus_unit=$prep
    elif [[ $npm_state == activating/* ]]; then focus=npm; focus_unit=$npm
    elif [[ $app_state == active/* ]]; then focus=app_identity
    fi
    detail=$(muse_dynamic_job_progress "$focus_unit")
    hold dynamic_waiting_for_units "prepare=$prep_state npm=$npm_state app=$app_state focus=$focus $detail"; return
  fi
  IFS=$'\t' read -r _ app_id <<< "$ps"
  if [[ -n $cache ]]; then muse_bundle_snapshot >/dev/null 2>&1 || :; fi
  # The application has Requires+After on the actual network-off npm oneshot.
  # The Connector is not installed until that app is active and owns its listener.
  cv=$(muse_standard_native_show "$con") || {
    hold dynamic_setup_unavailable "systemctl show $con failed: $(muse_standard_native_show_err "$con")"
    return
  }
  marker=$(muse_recovery_state_from_snapshot running "$con" "$run" <<< "$cv")
  if [[ ${muse_tailscale_mode-no} == yes ]]; then
    muse_ts_tick
    return $?
  fi
  local migrate=no
  if [[ $cv == *LoadState=loaded* && $cv == *ActiveState=inactive* && $cv == *SubState=dead* ]] &&
     muse_dynamic_checked_file "$dir/$con" 644 "$muse_auto_connector_template" &&
     muse_standard_exact_loaded "$con" "$dir/$con"; then
    migrate=yes
  fi
  if [[ $marker == registration_absent || $migrate == yes ]]; then
    muse_standard_owns_listener "${ps%%$'\t'*}" 17866 || {
      hold waiting_for_readiness "focus=app_listener connector=absent port=17866 reason=${muse_listener_detail:-unknown} $(muse_dynamic_job_progress "$app")"
      return
    }
    muse_standard_mcp_probe || { hold waiting_for_readiness "focus=mcp_probe connector=absent"; return; }
    if [[ $migrate == yes ]]; then
      swap=$(/usr/bin/mktemp "$dir/.connector.XXXXXXXX") || return 2
      trap '/usr/bin/rm -f -- "$swap"' EXIT
      printf '%s' "$muse_prepared_connector_unit" > "$swap" && /usr/bin/chmod 644 "$swap" &&
        muse_dynamic_checked_file "$dir/$con" 644 "$muse_auto_connector_template" &&
        [[ $(muse_standard_native_show "$con") == "$cv" ]] &&
        [[ $(muse_provider_current_intent "$run") == running ]] &&
        /usr/bin/mv -T -- "$swap" "$dir/$con" ||
        { hold dynamic_setup_unavailable "connector unit upgrade failed"; return; }
    fi
    step=
    if ! muse_standard_stage_connector "$run"; then step="failed to stage connector credential"
    elif ! muse_dynamic_binary "$run"; then step="failed to stage verified cloudflared binary"
    elif ! muse_standard_stage_connector_unit "$run" "$dir"; then step="failed to stage $dir/$con"
    elif ! muse_standard_native_reload; then step="systemctl daemon-reload failed: ${muse_last_manager_err:-unknown error}"
    elif ! muse_standard_exact_loaded "$con" "$dir/$con"; then step="connector unit not cleanly loaded: $con"
    elif ! muse_standard_native_start "$con"; then step="systemctl start $con failed: ${muse_last_manager_err:-unknown error}"
    fi
    if [[ -n $step ]]; then hold dynamic_setup_unavailable "$step"; return; fi
    hold waiting_for_readiness "focus=connector_start_requested"; return
  fi
  local protocol=default candidate style matched=no current=no switch_detail muse_edge_http= iid= key value observed=unknown
  for candidate in auto quic http2 default; do
    for style in current relay direct legacy flagged; do
      # The current, relay-era and 6dced5c direct forms only exist as HTTP/2;
      # skipping non-http2 candidates here prevents the template function's
      # return 1 from aborting the tick without a status write (which
      # previously left status.txt unupdated). The reconstructed legacy and
      # flagged forms keep the candidate's literal protocol value, so a
      # "--protocol default/auto/quic" unit is recognized and migrated too.
      if [[ ( $style == current || $style == relay || $style == direct ) && $candidate != http2 ]]; then continue; fi
      muse_dynamic_connector_template "$run" "$candidate" "$style" || return 2
      if muse_dynamic_checked_file "$dir/$con" 644 "$muse_prepared_connector_unit"; then
        protocol=$candidate
        [[ $style != current ]] || current=yes
        matched=yes
        break 2
      fi
    done
  done
  while IFS='=' read -r key value; do
    if [[ $key == InvocationID ]]; then iid=$value; fi
  done <<< "$cv"
  observed=$(muse_connector_protocol "$iid")
  if [[ $matched != yes ]]; then
    hold dynamic_setup_unavailable "connector unit template unrecognized"
    return
  fi
  # QUIC (UDP 7844) is dead in this environment; force HTTP/2 everywhere.
  # A matching unit alone does not establish edge connectivity. Check /ready.
  # Non-current units (relay-era loopback forms, legacy or flagged templates,
  # or the intermediate direct form) still need the switch path.
  if [[ $current != yes || $protocol != http2 ]]; then
    if switch_detail=$(muse_connector_switch "$run" "$dir" "$con" http2 "$cv"); then
      # Retire relay-era leftovers best-effort (unit file, published relay JS,
      # staged egress config with proxy credentials); never block readiness.
      muse_dynamic_retire_relay "$run" "$dir" || :
      hold waiting_for_readiness "focus=connector_restart_requested next=http2 previous=$protocol observed=$observed"
    else
      hold dynamic_setup_unavailable "connector protocol change failed next=http2 previous=$protocol${switch_detail:+ stage=$switch_detail}"
    fi
    return
  fi
  if [[ $cv == *ActiveState=active* ]] && muse_standard_pair_ready "$run" "$app" "$app_id"; then
    [[ -d $pub/.edge-confirmed ]] || /usr/bin/mkdir -m 700 "$pub/.edge-confirmed" || return 2
    muse_auto_note ready "configured=$protocol observed=$observed"
    printf '%s\n' muse_helper_v1_ok
    return 0
  fi
  if [[ $cv == *ActiveState=failed* || $cv == *ActiveState=inactive* ]]; then
    detail="connector=$(muse_dynamic_state_label "$cv") $(muse_connector_progress "$con")"
    # Retire relay-era leftovers best-effort before starting: a lingering
    # relay unit would keep restarting with the connector via PartOf=, and
    # the staged egress config holds proxy credentials that must not linger.
    muse_dynamic_retire_relay "$run" "$dir" || :
    if muse_standard_native_start "$con"; then
      hold waiting_for_readiness "focus=connector_start_requested $detail"
    else
      hold dynamic_setup_unavailable "systemctl start $con failed: ${muse_last_manager_err:-unknown error}"
    fi
    return
  fi
  if [[ $cv != *ActiveState=active* ]]; then muse_ready_focus=connector_process; fi
  detail="focus=${muse_ready_focus:-unknown} connector=$(muse_dynamic_state_label "$cv")${muse_listener_detail:+ reason=$muse_listener_detail}"
  case ${muse_ready_focus:-} in
    connector_process|connector_listener|cloudflare_edge)
      detail+=" port=20241 $(muse_connector_progress "$con")" ;;
  esac
  if [[ ${muse_ready_focus:-} == cloudflare_edge ]]; then
    detail+=" configured=$protocol observed=$observed ready_http=${muse_edge_http:-unknown}"
    if [[ $muse_edge_http == 503 && ! -e $pub/.edge-confirmed && $detail == *'job=none '* &&
          $detail =~ elapsed_s=([0-9]+) && ${BASH_REMATCH[1]} -ge 120 ]]; then
      detail+=" trials=exhausted"
    fi
  fi
  hold waiting_for_readiness "$detail"
)
