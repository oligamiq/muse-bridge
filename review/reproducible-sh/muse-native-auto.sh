# Native automatic binding: no external TSVs, provider or privilege elevation.
muse_auto_scope_root=/var/lib/muse-sh-m-pc
muse_auto_failure=setup_unavailable
muse_auto_failure_detail=

muse_auto_os_root_path() {
  local p=$1 meta mode
  while :; do
    [[ ! -L $p ]] || return 1
    meta=$(/usr/bin/stat -c '%u:%a' -- "$p") || return 1
    [[ $meta =~ ^0:([0-7]{3,4})$ ]] || return 1
    mode=${BASH_REMATCH[1]}
    (( (8#$mode & 0022) == 0 )) || return 1
    [[ $p == / ]] && return 0
    p=${p%/*}; p=${p:-/}
  done
}
muse_auto_real_program() {
  local path=$1 real mode
  real=$(/usr/bin/timeout --kill-after=0.1s 0.4s /usr/bin/readlink -e -- "$path") || return 1
  [[ -f $real && -x $real && $real =~ ^(/[a-zA-Z0-9_.+@:-]+)+$ ]] || return 1
  mode=$(/usr/bin/stat -c '%a' -- "$real") || return 1
  [[ $mode =~ ^[0-7]{3,4}$ ]] && (( (8#$mode & 0002) == 0 )) || return 1
  printf '%s\n' "$real"
}
muse_auto_npm_entry() {
  local p
  for p in /opt/hatch-image/bin/npm /usr/bin/npm /usr/local/bin/npm; do
    [[ -e $p || -L $p ]] || continue
    muse_auto_real_program "$p" >/dev/null || return 1
    printf '%s\n' "$p"
    return
  done
  return 1
}
muse_auto_system_profile() (
  local n=/usr/bin/node p ne pe nd pd
  ne=$(muse_auto_real_program "$n") || return 1
  p=$(muse_auto_npm_entry) || return 1
  pe=$(muse_auto_real_program "$p") || return 1
  nd=$(/usr/bin/timeout --kill-after=0.1s 0.8s /usr/bin/sha256sum -- "$ne") || return 1
  pd=$(/usr/bin/timeout --kill-after=0.1s 0.4s /usr/bin/sha256sum -- "$pe") || return 1
  # Node compatibility and npm's actual exit are checked only in the systemd job.
  printf 'muse-npm-native-v1\t%s\t%s\t%s\tv0.0.0\t%s\t%s\t%s\t0.0.0\n' "$n" "$ne" "${nd%% *}" "$p" "$pe" "${pd%% *}"
)
muse_auto_identity_from_passwd() {
  local home=$1 euid=$2 name dummy uid gid info path shell match= count=0
  while IFS=: read -r name dummy uid gid info path shell; do
    [[ $path == "$home" && $uid =~ ^[1-9][0-9]{0,8}$ && $gid =~ ^[1-9][0-9]{0,8}$ ]] || continue
    [[ $euid == 0 || $euid == "$uid" ]] || continue
    (( ++count == 1 )) || return 1
    match="$uid"$'\t'"$gid"
  done
  [[ $count == 1 ]] || return 3
  printf '%s\n' "$match"
}

muse_auto_numeric_uid() {
  local h=$1 w=$2 a b
  [[ $h =~ ^([0-9]{1,9}):[0-9]{1,9}$ ]] || return 7
  a=${BASH_REMATCH[1]}
  [[ $w =~ ^([0-9]{1,9}):[0-9]{1,9}$ ]] || return 7
  b=${BASH_REMATCH[1]}
  if [[ $a != 0 && $b != 0 && $a != "$b" ]]; then return 5; fi
  if [[ $a != 0 ]]; then printf '%s\n' "$a"; return; fi
  if [[ $b != 0 ]]; then printf '%s\n' "$b"; return; fi
  return 4
}

muse_auto_identity_pair() {
  local uid=$1 gid=$2
  [[ $uid =~ ^[1-9][0-9]{0,8}$ && $gid =~ ^[1-9][0-9]{0,8}$ ]] || return 6
  printf '%s\t%s\n' "$uid" "$gid"
}

muse_auto_primary_from_row() {
  local expected=$1 row=$2 name pw uid gid label home shell
  [[ $row != *$'\n'* && $row != *$'\r'* && ${#row} -le 4096 ]] || return 6
  IFS=: read -r name pw uid gid label home shell <<< "$row"
  [[ -n $name && $uid == "$expected" ]] || return 6
  muse_auto_identity_pair "$uid" "$gid"
}

muse_auto_os_primary() {
  local uid=$1 row
  [[ $uid =~ ^[1-9][0-9]{0,8}$ ]] || return 6
  row=$(/usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C /usr/bin/timeout --kill-after=0.1s 0.5s /usr/bin/getent passwd "$uid" 2>/dev/null) || return 6
  muse_auto_primary_from_row "$uid" "$row"
}

muse_auto_local_identity() {
  local home=$1 row rc hu wu uid gid
  if (( EUID != 0 )); then
    # The existing OS process identity is authoritative, not HOME's group.
    gid=$(/usr/bin/id -g) || return 6
    if muse_auto_identity_pair "$EUID" "$gid"; then return 0; fi
    muse_auto_os_primary "$EUID"
    return $?
  fi

  muse_auto_os_root_path /etc/passwd || return 7
  if row=$(muse_auto_identity_from_passwd "$home" "$EUID" < /etc/passwd); then
    printf '%s\n' "$row"; return
  else
    rc=$?
    [[ $rc == 3 ]] || return 8
  fi
  # If HOME has no registered account, ownership identifies at most the UID.
  # Its group can be a setgid/project group; only the OS account may choose GID.
  hu=$(/usr/bin/stat -c '%u:%g' -- "$home") || return 7
  wu=$(/usr/bin/stat -c '%u:%g' -- "$home/workspace") || return 7
  uid=$(muse_auto_numeric_uid "$hu" "$wu") || return $?
  muse_auto_os_primary "$uid"
}

muse_auto_pick_state() {
  local primary=$1 alternative=$2 chosen
  local first=no second=no
  [[ ! -e $primary && ! -L $primary ]] || first=yes
  if [[ -n $alternative && ( -e $alternative || -L $alternative ) ]]; then second=yes; fi
  # An invalid or duplicate owner state must never cause intent to be reseeded.
  [[ $first != yes || $second != yes ]] || return 1
  if [[ $first == yes || $second == yes ]]; then
    chosen=$primary
    [[ $second != yes ]] || chosen=$alternative
    [[ -d $chosen && ! -L $chosen && $(/usr/bin/stat -c '%u:%a' -- "$chosen") == "$EUID:700" ]] || return 1
    printf '%s\texisting\n' "$chosen"; return
  fi
  if /usr/bin/mkdir -m 700 -- "$primary" 2>/dev/null; then
    printf '%s\tnew\n' "$primary"; return
  fi
  [[ ! -e $primary && ! -L $primary && -n $alternative ]] || return 1
  /usr/bin/mkdir -m 700 -- "$alternative" 2>/dev/null || return 1
  printf '%s\tnew\n' "$alternative"
}

muse_auto_private_state() {
  local alt=
  # Neither the workspace nor an untrusted HOME may authorize a privileged unit.
  muse_auto_os_root_path /var/lib || return 1
  if muse_auto_os_root_path "$HOME"; then
    alt=$HOME/.muse-sh-m-pc-control
  fi
  muse_auto_pick_state /var/lib/muse-sh-m-pc "$alt"
}

muse_auto_seed_intent() (
  local d=$1 state=$2 run=$3 name=$4 hash=$5 temp
  [[ $state == new ]] || return 0
  cd -P -- "$d" && [[ $(pwd -P) == "$d" && $(/usr/bin/stat -c '%u:%a' -- .) == "$EUID:700" ]] || return 1
  umask 077
  temp=$(/usr/bin/mktemp -- .native-intent.XXXXXXXX) || return 1
  trap '/usr/bin/rm -f -- "$temp"' EXIT
  printf 'muse-durable-intent-v1\t%s\t%s\t%s\trunning\n' "$name" "$run" "$hash" >"$temp" &&
    /usr/bin/ln -T -- "$temp" durable-desired-state 2>/dev/null
)
muse_auto_prepare() {
  local phys who uid gid run=$muse_auto_generation d mode st name hash ws row rc
  muse_auto_failure_detail=
  muse_auto_failure=credentials_unavailable
  if [[ $muse_build_native_auto != yes ]]; then
    muse_auto_failure_detail='muse_build_native_auto is not yes'
    return 1
  fi
  # A registered Tailscale node reuses its persistent state. If that state
  # was lost, muse_ts_tick requests a fresh key without resubmitting one.
  if [[ ( ${muse_tailscale_mode-no} != yes && -z $muse_prepared_connector ) || -z $muse_prepared_upstream ]]; then
    muse_auto_failure_detail='missing prepared connector or upstream credential'
    return 1
  fi
  muse_auto_failure=workspace_unusable
  if ! [[ $HOME =~ ^(/[a-zA-Z0-9_.-]+)+$ && $HOME != / ]]; then
    muse_auto_failure_detail="invalid HOME format: ${HOME:-unset}"
    return 1
  fi
  ws=$HOME/workspace
  if ! [[ -d $ws && ! -L $ws ]]; then
    muse_auto_failure_detail="missing or symlinked workspace: $ws"
    return 1
  fi
  if ! phys=$(cd -P -- "$ws" && pwd -P); then
    muse_auto_failure_detail="cannot enter workspace: $ws"
    return 1
  fi
  if [[ $phys != "$ws" ]]; then
    muse_auto_failure_detail="workspace realpath mismatch: $phys != $ws"
    return 1
  fi
  muse_auto_failure=service_identity_unavailable
  if who=$(muse_auto_local_identity "$HOME"); then
    :
  else
    rc=$?
    case $rc in
      4)
        muse_auto_failure=service_identity_no_nonroot_owner
        muse_auto_failure_detail="no non-root owner found on $HOME or $ws" ;;
      5)
        muse_auto_failure=service_identity_conflicting_owners
        muse_auto_failure_detail="conflicting non-root owners between $HOME and $ws" ;;
      6)
        muse_auto_failure=service_identity_os_account_unavailable
        muse_auto_failure_detail="OS account or primary group lookup failed (id/getent passwd)" ;;
      7)
        muse_auto_failure=service_identity_ownership_unavailable
        muse_auto_failure_detail="/etc/passwd root-ownership check or stat failed on $HOME or $ws" ;;
      8)
        muse_auto_failure=service_identity_home_account_ambiguous
        muse_auto_failure_detail="multiple /etc/passwd accounts share home $HOME" ;;
      *)
        muse_auto_failure_detail="local identity resolution failed (rc=$rc)" ;;
    esac
    return 1
  fi
  IFS=$'\t' read -r uid gid <<< "$who"
  muse_prepared_unit=${muse_auto_app_template//987654321/$uid}
  muse_prepared_unit=${muse_prepared_unit//987654322/$gid}
  muse_prepared_unit=${muse_prepared_unit//\/__muse_auto_home__/$HOME}
  muse_prepared_connector_unit=$muse_auto_connector_template
  muse_auto_failure=control_state_unavailable
  if ! row=$(muse_auto_private_state); then
    muse_auto_failure_detail="control state directory unavailable or untrusted (/var/lib/muse-sh-m-pc or $HOME/.muse-sh-m-pc-control)"
    return 1
  fi
  IFS=$'\t' read -r d mode <<< "$row"
  if ! [[ $d == "$muse_auto_scope_root" || $d == "$HOME/.muse-sh-m-pc-control" ]]; then
    muse_auto_failure_detail="unexpected control state root: $d"
    return 1
  fi
  muse_auto_scope_root=$d
  if ! st=$(/usr/bin/stat -c '%d:%i' -- "$d"); then
    muse_auto_failure_detail="stat failed on control state dir: $d"
    return 1
  fi
  name=muse-m-pc-app-$run.service
  hash=$(printf '%s' "$muse_prepared_unit" | /usr/bin/sha256sum) || return 1
  hash=${hash%% *}
  # In-memory inputs for the existing flow; OS and systemd alone authorize jobs.
  muse_prepared_admission=$(printf 'muse-standard-admission-v1\t%s\t%s\t%s\t%s\t1800\tm-pc-connector-token\t00000000-0000-0000-0000-000000000000' "$run" "$ws/m-pc" "$uid" "$gid")
  muse_prepared_context=$(printf 'muse-standard-context-v1\t%s\t%s\t%s' "$run" "$d" "$st")
  muse_prepared_intent=$(printf 'muse-standard-intent-v1\t%s\t%s\t%s\t%s\t%s' "$run" "$d" "$st" "$name" "$hash")
  muse_auto_failure=durable_intent_unavailable
  if ! muse_auto_seed_intent "$d" "$mode" "$run" "$name" "$hash"; then
    muse_auto_failure_detail="failed to seed durable-desired-state in $d"
    return 1
  fi
  [[ -n $muse_prepared_connector_unit ]]
}

# Fixed, secret-free current status. The wrapper's success output stays exact.
muse_auto_note() {
  local phase=$1 detail=${2-} marker=no retry=${3-}
  case $retry in
    'action=retry_requested trigger=worker'|'action=retry_requested trigger=egress'|'action=retry_requested trigger=egress+worker'|'action=retry_requested trigger=session'|'action=retry_requested trigger=session+worker') ;;
    *) retry= ;;
  esac
  [[ $muse_build_native_auto == yes ]] || return 0
  case $phase in
    ready) marker=yes ;;
    downloading|download_failed) ;;
    setup_unavailable|credentials_unavailable|workspace_unusable|service_identity_unavailable|service_identity_no_nonroot_owner|service_identity_conflicting_owners|service_identity_os_account_unavailable|service_identity_ownership_unavailable|service_identity_home_account_ambiguous|control_state_unavailable|durable_intent_unavailable|binding_unavailable|systemd_preparation_not_accepted|waiting_for_readiness|dynamic_setup_unavailable|dynamic_waiting_for_units|dynamic_app_failed|dynamic_preparation_failed|dynamic_npm_failed|dynamic_stopped_or_unknown|dynamic_prep_timeout|dynamic_prep_process_terminated|dynamic_prep_identity_failed|dynamic_prep_state_directory_failed|dynamic_prep_node_entry_unavailable|dynamic_prep_npm_entry_unavailable|dynamic_prep_npm_entry_untrusted|dynamic_prep_public_input_scope_failed|dynamic_prep_existing_bundle_invalid|dynamic_prep_scratch_unavailable|dynamic_prep_release_transfer_failed|dynamic_prep_release_http_failed|dynamic_prep_publish_failed|dynamic_prep_cache_or_asset_failed|dynamic_prep_exec_failed|dynamic_prep_isolation_failed|dynamic_prep_restart_not_accepted) ;;
    *) return 0 ;;
  esac
  if [[ -n $detail ]]; then
    local val raw_cred
    for val in "${muse_prepared_connector-}" "${muse_prepared_upstream-}" "${muse_device_key-}"; do
      [[ -n $val ]] || continue
      if (( ${#val} >= 8 )) && [[ $detail == *"$val"* ]]; then
        detail=${detail//"$val"/[REDACTED]}
      fi
      raw_cred=$(printf '%s' "$val" | /usr/bin/base64 -d 2>/dev/null || :)
      raw_cred=${raw_cred%$'\n'}
      if (( ${#raw_cred} >= 8 )) && [[ $detail == *"$raw_cred"* ]]; then
        detail=${detail//"$raw_cred"/[REDACTED]}
      fi
    done
  fi
  /usr/bin/timeout --kill-after=0.1s 0.5s /usr/bin/bash --noprofile --norc -c '
    set -eu
    umask 077
    set -P
    phase=$1 marker=$2 raw_detail=${3-} retry=${4-}
    temp= temp_log=
    workspace=${HOME%/}/workspace
    leaf=muse-hook-status
    [[ -d $workspace && ! -L $workspace ]] || exit 0
    cd -- "$workspace"
    [[ $PWD == "$workspace" && $(/usr/bin/stat -c %u -- .) == "$EUID" ]] || exit 0
    [[ -d $leaf ]] || /usr/bin/mkdir -m 700 -- "$leaf" 2>/dev/null || exit 0
    [[ ! -L $leaf ]] || exit 0
    cd -- "$leaf"
    [[ $PWD == "$workspace/$leaf" && $(/usr/bin/stat -c "%u:%a" -- .) =~ ^$EUID:(700|2700)$ ]] || exit 0
    [[ ! -L status.txt && ( ! -e status.txt || ( -f status.txt && $(/usr/bin/stat -c "%u:%a:%h" -- status.txt) == "$EUID:600:1" ) ) ]] || exit 0
    clean_multi=
    clean_line=
    if [[ $phase == ready && $raw_detail =~ ^configured=(default|auto|quic|http2)\ observed=(unknown|quic|http2)$ ]]; then
      clean_line=$raw_detail
    elif [[ $phase == ready && $raw_detail =~ ^ssh=(enabled|disabled)\ (host=|(private|upstream)=https://)[a-z0-9-]+\.[a-z0-9-]+\.ts\.net(/mcp)?(\ unauthenticated_http=401(\ via=proxy)?)?(\ egress=(disabled|ok|selecting|selection_failed|exit_(offline|unknown|unavailable)|probe_pending|probe_unavailable|probe_submission_failed|failed_curl=[0-9]{1,3}|failed))?(\ rust=(disabled|installed|pending|failed))?$ ]]; then
      clean_line=$raw_detail
    elif [[ $marker == no && -n $raw_detail ]]; then
      clean_multi=$(printf "%s" "$raw_detail" | /usr/bin/tr -d "\000-\010\013-\037\177" | /usr/bin/sed -E \
        -e "s/(MCP_PROXY_API_KEY=)[^[:space:]]+/\\1[REDACTED]/g" \
        -e "s/(Bearer[[:space:]]+)[^[:space:]]+/\\1[REDACTED]/g" \
        -e "s/((X-API-Key|x-api-key|Authorization|authorization)[:=][[:space:]]*)[^[:space:]]+/\\1[REDACTED]/g" \
        -e "s/(--token(=|[[:space:]]+))[^[:space:]]+/\\1[REDACTED]/g" | /usr/bin/head -c 4096)
      while IFS= read -r ln || [[ -n $ln ]]; do
        ln=${ln//$'\''\t'\''/ }
        while [[ $ln == " "* ]]; do ln=${ln# }; done
        while [[ $ln == *" " ]]; do ln=${ln% }; done
        [[ -n $ln ]] || continue
        if [[ -z $clean_line ]]; then clean_line=$ln
        else clean_line+=" | $ln"; fi
        if (( ${#clean_line} > 600 )); then
          clean_line="${clean_line:0:597}..."
          break
        fi
      done <<< "$clean_multi"
    fi
    temp=$(/usr/bin/mktemp -- .current.XXXXXXXX) || exit 0
    trap '\''/usr/bin/rm -f -- "$temp" "$temp_log"'\'' EXIT
    now=$(/usr/bin/date -u +%Y-%m-%dT%H:%M:%SZ)
    if [[ $phase == dynamic_waiting_for_units && -n $retry ]]; then
      printf "%s\n" "checked_at=$now" "status=$phase" "success_marker=$marker" "progress=$retry" "last_error=$clean_line" > "$temp"
    elif [[ ( $phase == ready || $phase == dynamic_waiting_for_units || $phase == downloading || ( $phase == waiting_for_readiness && $clean_line == focus=* ) ) && -n $clean_line ]]; then
      printf "%s\n" "checked_at=$now" "status=$phase" "success_marker=$marker" "progress=$clean_line" > "$temp"
      clean_line=
    elif [[ -n $clean_line ]]; then
      printf "%s\n" "checked_at=$now" "status=$phase" "success_marker=$marker" "error=$clean_line" > "$temp"
    else
      printf "%s\n" "checked_at=$now" "status=$phase" "success_marker=$marker" > "$temp"
    fi
    case $5 in ok|unavailable) printf "path_sync=%s\n" "$5" >> "$temp" ;; esac
    if [[ $6 == yes ]]; then
      case "$phase $raw_detail" in
        *recovery=auto_sent*) help="連続した通信異常のためTailscaleの再起動を要求しました。経過はconnection.logに記録します。" ;;
        *recovery=auto_failed*|*recovery=auto_blocked*|*recovery=watch_unavailable*) help="自動復旧できませんでした。connection.logと定期実行の状態を確認してください。" ;;
        *focus=tailscale\ offline*) help="Tailscaleがオフラインです。connection.logに経過を記録しています。" ;;
        *restart_submission_failed*) help="再起動要求を送れませんでした。muse-restart.txtを再度アップロードしてください。" ;;
        *focus=restart\ restart_requested*) help="Muse Bridgeの再起動を要求しました。readyに戻ったら再接続してください。" ;;
        *reauthentication_required*|*enrollment_pending_or_failed*) help="Tailscale登録を確認。失敗時は新しい一回用キーと再認証を選びSHを再生成してください。" ;;
        *identity_mismatch*|*offline_or_dns_name_mismatch*) help="Tailscaleの端末名、重複登録、オンライン状態を確認してください。" ;;
        *exit_offline*) help="選択したexit nodeのPCを起動してください。" ;;
        *exit_unavailable*|*selection_failed*) help="Tailscaleでexit nodeの広告・承認・DNS名を確認してください。" ;;
        *permission_or_route_pending*) help="TailscaleでHTTPSと選択したServeまたはFunnelの権限を確認してください。" ;;
        *rust=failed*) help="Rust取得失敗。exit nodeと空き容量を確認してください。" ;;
        *rust=pending*) help="Rustの準備中です。egress=okになると取得が始まります。" ;;
        downloading*) help="ダウンロード中です。次回のフックで続行します。" ;;
        waiting_for_readiness*) help="準備中です。通信許可の候補と結果はworkspace/muse-network.txtにあります。" ;;
        *) help= ;;
      esac
      if [[ -n $help ]]; then printf "help=%s\n" "$help" >> "$temp"; fi
    fi
    /usr/bin/mv -T -- "$temp" status.txt
    if [[ -n $clean_line ]]; then
      [[ ! -L error.log && ( ! -e error.log || ( -f error.log && $(/usr/bin/stat -c "%u:%a:%h" -- error.log) == "$EUID:600:1" ) ) ]] || exit 0
      temp_log=$(/usr/bin/mktemp -- .error.XXXXXXXX) || exit 0
      printf "%s\n" "checked_at=$now" "status=$phase" "success_marker=$marker" "---" "$clean_multi" > "$temp_log"
      /usr/bin/mv -T -- "$temp_log" error.log
    fi
  ' status-writer "$phase" "$marker" "$detail" "$retry" "${muse_path_status-}" "${muse_tailscale_mode-no}" >/dev/null 2>&1 || :
}
