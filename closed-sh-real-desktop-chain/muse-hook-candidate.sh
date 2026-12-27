#!/usr/bin/env bash
exec /usr/bin/env -i HOME="${HOME-}" PATH=/usr/bin:/bin LC_ALL=C /usr/bin/bash --noprofile --norc -s -- "$@" < <(/usr/bin/sed -n '3,$ { s/\r$//; p; }' -- "$0") #
# Single-file, secret-free integration development source. Not a deployment artifact.
# Development source; direct execution has no authority and makes no changes.
# Sourced helper for reading a bounded response from an already-authorized observer.
# It runs no commands, reads only stdin, and does not start or identify a real unit.
# Pass the exact configured unit name and the independently established invocation ID.
systemd_unit_status() (
  local LC_ALL=C raw line key value code status
  local -A p=()
  local count=0
  local unit=${1-} invocation=${2-}
  if [[ $# != 2 || ! $unit =~ ^[A-Za-z0-9_][A-Za-z0-9_.@:-]{0,126}\.service$ ||
        ! $invocation =~ ^[0-9a-f]{32}$ || $invocation == 00000000000000000000000000000000 ]]; then
    printf "unknown\n"; return
  fi
  # Success means NUL or the byte limit was reached, neither is a valid snapshot.
  if IFS= read -r -d '' -n 1200 raw; then printf 'unknown\n'; return; fi
  while IFS= read -r line; do
    if (( ++count > 8 )) || [[ $line != *=* ]]; then printf "unknown\n"; return; fi
    key=${line%%=*}; value=${line#*=}
    case $key in
      Id|InvocationID|LoadState|ActiveState|SubState|Result|ExecMainCode|ExecMainStatus) ;;
      *) printf "unknown\n"; return ;;
    esac
    if [[ ${p[$key]+seen} || ! $value =~ ^[A-Za-z0-9_.@:-]+$ ]]; then printf "unknown\n"; return; fi
    p[$key]=$value
  done <<< "${raw%$'\n'}"
  if (( count != 8 )) || [[ ${p[Id]-} != "$unit" || ${p[InvocationID]-} != "$invocation" ||
      ${p[LoadState]-} != loaded || ! ${p[ExecMainCode]-} =~ ^(0|[1-9][0-9]{0,2})$ ||
      ! ${p[ExecMainStatus]-} =~ ^(0|[1-9][0-9]{0,2})$ ]]; then printf "unknown\n"; return; fi
  code=${p[ExecMainCode]}; status=${p[ExecMainStatus]}
  case ${p[ActiveState]}/${p[SubState]} in
    active/exited|inactive/dead)
      if [[ ${p[Result]} == success && $code == 1 && $status == 0 ]]; then
        printf "success\n"; return
      fi ;;
    activating/start|activating/start-pre|activating/start-post|active/running)
      if [[ ${p[Result]} == success ]]; then printf "pending\n"; return; fi ;;
    failed/failed)
      case ${p[Result]} in
        exit-code) if [[ $code == 1 && $status != 0 ]]; then printf "failure\n"; return; fi ;;
        signal|core-dump|timeout|watchdog|resources|protocol|start-limit-hit|oom-kill)
          printf "failure\n"; return ;;
      esac ;;
  esac
  printf "unknown\n"
)
# Read one pre-authorized service invocation. Source only; no direct entry point.
# A trusted caller may implement the local ownership proof hook after sourcing this.
# Its inputs must come from previously verified manager/installer state, not env/CLI.
# Until such a caller exists, the default below always refuses and no query runs.
_installer_authorize_systemd_status_read() { return 1; }

installer_read_owned_systemd_state() (
  local LC_ALL=C
  local unit=${1-} invocation=${2-} answer
  if [[ $# != 2 || ! $unit =~ ^[A-Za-z0-9_][A-Za-z0-9_.@:-]{0,126}\.service$ ||
        ! $invocation =~ ^[0-9a-f]{32}$ || $invocation == 00000000000000000000000000000000 ]] ||
     ! declare -F systemd_unit_status >/dev/null ||
     ! _installer_authorize_systemd_status_read "$unit" "$invocation" >/dev/null 2>&1; then
    printf "unknown\n"; return
  fi

  # If show fails or times out, even a valid-looking partial stdout is not usable.
  if answer=$(
    set -o pipefail
    # No callable transport seam: only the validated reader can reach this command.
    (
      [[ -x /usr/bin/env && -x /usr/bin/timeout && -x /usr/bin/systemctl ]] || exit 127
      exec /usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=1s 2s /usr/bin/systemctl \
        --system --no-pager --no-ask-password --all \
        --property=Id --property=InvocationID --property=LoadState \
        --property=ActiveState --property=SubState --property=Result \
        --property=ExecMainCode --property=ExecMainStatus -- show "$unit"
    ) 2>/dev/null | systemd_unit_status "$unit" "$invocation"
  ); then
    case $answer in
      success|failure|pending) printf "%s\n" "$answer"; return ;;
    esac
  fi
  printf "unknown\n"
)

# The real provider, not the hook environment or request, supplies the ordered
# runtime profiles for its managed image. No raw PATH/command invocation.
muse_npm_systemd_submission_allowed() { return 1; }
muse_npm_systemd_approved_claim_binding() { return 1; }
muse_npm_systemd_approved_runtime_profiles() { return 1; }

muse_select_approved_npm_runtime() (
  local LC_ALL=C profiles=${1-} row rev ne nf nh nv pe pf ph pv extra x
  local chosen= count=0 canon_ne canon_pe major minor patch
  local -A seen=()
  [[ $# == 1 && -n $profiles && ${#profiles} -le 3200 && $profiles != *$'\r'* ]] || return 1
  while IFS= read -r row; do
    (( ++count <= 4 )) || return 1
    IFS=$'\t' read -r rev ne nf nh nv pe pf ph pv extra <<<"$row"
    [[ $rev == muse-npm-runtime-v1 && -z $extra &&
       $row == "$rev"$'\t'"$ne"$'\t'"$nf"$'\t'"$nh"$'\t'"$nv"$'\t'"$pe"$'\t'"$pf"$'\t'"$ph"$'\t'"$pv" &&
       $nh =~ ^[a-f0-9]{64}$ && $ph =~ ^[a-f0-9]{64}$ &&
       $nv =~ ^v[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ && $pv =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || return 1
    [[ $nv =~ ^v([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || return 1
    major=${BASH_REMATCH[1]}; minor=${BASH_REMATCH[2]}; patch=${BASH_REMATCH[3]}
    (( 10#$major == 24 || (10#$major == 22 && (10#$minor > 22 || (10#$minor == 22 && 10#$patch >= 3))) )) || return 1
    for x in "$ne" "$nf" "$pe" "$pf"; do
      [[ ${#x} -le 180 && $x =~ ^(/[A-Za-z0-9_+.-]+)+$ &&
        "$x/" != */../* && "$x/" != */./* ]] || return 1
    done
    [[ ! ${seen[$ne:$pe]+x} ]] || return 1
    seen[$ne:$pe]=1
    [[ -z $chosen ]] || continue
    # Fallback is only between registered profiles absent at their entrances.
    # Present-but-mismatched or dangling paths are not silently downgraded.
    if [[ ! -e $ne && ! -L $ne ]] || [[ ! -e $pe && ! -L $pe ]]; then continue; fi
    canon_ne=$(/usr/bin/timeout --kill-after=0.15s 0.45s /usr/bin/readlink -e -- "$ne") || return 1
    canon_pe=$(/usr/bin/timeout --kill-after=0.15s 0.45s /usr/bin/readlink -e -- "$pe") || return 1
    [[ $canon_ne == "$nf" && $canon_pe == "$pf" && -f $nf && -x $nf && -f $pf && -r $pf ]] || return 1
    chosen=$row
  done <<<"$profiles"
  [[ -n $chosen ]] || return 1
  printf '%s\n' "$chosen"
)

muse_npm_systemd_claim_once() (
  local LC_ALL=C unit=${1-} run=${2-} project=${3-} uid=${4-} gid=${5-} budget=${6-} profile=${7-}
  local binding root expected_device_inode actual physical reservation
  if [[ $# != 7 || ! $run =~ ^[a-f0-9]{32}$ || $run == 00000000000000000000000000000000 ||
        $unit != "muse-npm-$run.service" || ! $project =~ ^/[A-Za-z0-9_./-]+$ || $project == / ||
        ! $uid =~ ^[1-9][0-9]{0,8}$ || ! $gid =~ ^[1-9][0-9]{0,8}$ ||
        ! $budget =~ ^[1-9][0-9]{0,3}$ || ! $profile =~ ^[a-f0-9]{64}$ ]] ||
     (( budget > 3600 )); then return 1; fi
  binding=$(muse_npm_systemd_approved_claim_binding "$unit" "$run" "$project" "$uid" "$gid" "$budget" "$profile") || return 1
  IFS=$'\t' read -r root expected_device_inode <<< "$binding"
  [[ $binding == "$root"$'\t'"$expected_device_inode" && $root =~ ^/[A-Za-z0-9_./-]+$ && $root != / &&
     $expected_device_inode =~ ^[0-9]+:[0-9]+$ ]] || return 1
  cd -P -- "$root" || return 1
  physical=$(pwd -P) || return 1
  actual=$(/usr/bin/stat -c "%d:%i:%u:%a" -- .) || return 1
  [[ $physical == "$root" && $actual == "$expected_device_inode:$EUID:700" && -x /usr/bin/mkdir &&
     -x /usr/bin/sync && -x /usr/bin/timeout ]] || return 1
  umask 077
  reservation="npm-claim-$run"
  # Only the first mkdir wins. Errors and lost acknowledgement consume this attempt.
  /usr/bin/mkdir -m 700 -- "$reservation" || return 1
  if ! (
    set -o noclobber
    printf 'format=muse-npm-claim-v2\nrequest=%s\nunit=%s\nproject=%s\nuid=%s\ngid=%s\nstart_timeout_s=%s\nruntime_profile_sha256=%s\n' \
      "$run" "$unit" "$project" "$uid" "$gid" "$budget" "$profile" > "$reservation/intent"
  ); then return 1; fi
  /usr/bin/timeout --kill-after=1s 2s /usr/bin/sync -- "$reservation/intent" "$reservation" . || return 1
)

muse_npm_systemd_submit() (
  local LC_ALL=C run=${1-} project=${2-} worker_uid=${3-} worker_gid=${4-} budget=${5-}
  local unit physical owner profiles runtime digest worker
  failed() { printf 'unknown\n'; return 2; }
  if [[ $# != 5 || ! $run =~ ^[a-f0-9]{32}$ || $run == 00000000000000000000000000000000 ||
        ! $project =~ ^/[a-zA-Z0-9_./-]+$ || $project == / || ! $worker_uid =~ ^[1-9][0-9]{0,8}$ ||
        ! $worker_gid =~ ^[1-9][0-9]{0,8}$ || ! $budget =~ ^[1-9][0-9]{0,3}$ ]] ||
     (( budget > 3600 )); then failed; return; fi
  unit="muse-npm-$run.service"
  if ! muse_npm_systemd_submission_allowed "$unit" "$run" "$project" "$worker_uid" "$worker_gid" "$budget" >/dev/null 2>&1 ||
     ! physical=$(cd -P -- "$project" 2>/dev/null && pwd -P) || [[ $physical != "$project" ]] ||
     ! owner=$(/usr/bin/stat -c %u -- "$project" 2>/dev/null) || [[ $owner != "$worker_uid" ]] ||
     [[ ! -f $project/package.json || -L $project/package.json ||
        ! -f $project/package-lock.json || -L $project/package-lock.json ]]; then failed; return; fi
  profiles=$(muse_npm_systemd_approved_runtime_profiles "$unit" "$run" "$project" "$worker_uid" "$worker_gid" "$budget") ||
    { failed; return; }
  runtime=$(muse_select_approved_npm_runtime "$profiles") || { failed; return; }
  digest=$(printf '%s\n' "$runtime" | /usr/bin/sha256sum) || { failed; return; }
  digest=${digest%% *}
  if ! muse_npm_systemd_claim_once "$unit" "$run" "$project" "$worker_uid" "$worker_gid" "$budget" "$digest" >/dev/null 2>&1; then
    failed; return
  fi
  # Executable files are checked only after dropping to the provider-selected
  # worker identity, within the existing systemd job deadline and isolation.
  # This is fixed worker source, never shell code from a profile or caller.
  IFS= read -r -d '' worker <<'MUSE_NPM_WORKER' || :
set -euo pipefail
export LC_ALL=C
[ "$#" = 5 ] || exit 64
project=$1; worker_uid=$2; worker_gid=$3; runtime=$4; digest=$5
[[ $EUID != 0 && $EUID == "$worker_uid" && $(/usr/bin/id -g) == "$worker_gid" &&
   $(pwd -P) == "$project" ]] || exit 64
actual=$(printf '%s\n' "$runtime" | /usr/bin/sha256sum) || exit 64
[[ ${actual%% *} == "$digest" ]] || exit 64
IFS=$'\t' read -r rev ne nf nh nv pe pf ph pv extra <<<"$runtime"
[[ $rev == muse-npm-runtime-v1 && -z $extra && $nh =~ ^[a-f0-9]{64}$ && $ph =~ ^[a-f0-9]{64}$ ]] || exit 64
trusted_system_runtime() {
  local p=$1 meta mode
  [[ -f $p && ! -L $p && -r $p ]] || return 1
  while :; do
    meta=$(/usr/bin/stat -Lc '%u:%a' -- "$p") || return 1
    [[ $meta =~ ^0:([0-7]{3,4})$ ]] || return 1
    mode=${BASH_REMATCH[1]}
    (( (8#$mode & 0022) == 0 )) || return 1
    [[ $p != / ]] || return 0
    p=${p%/*}; p=${p:-/}
  done
}
[[ $(/usr/bin/readlink -e -- "$ne") == "$nf" && $(/usr/bin/readlink -e -- "$pe") == "$pf" &&
   -x $nf ]] && trusted_system_runtime "$nf" && trusted_system_runtime "$pf" || exit 65
actual_node=$(/usr/bin/sha256sum -- "$nf") && actual_npm=$(/usr/bin/sha256sum -- "$pf") || exit 65
[[ ${actual_node%% *} == "$nh" && ${actual_npm%% *} == "$ph" ]] || exit 65
actual_version=$("$nf" --version) || exit 66
[[ $actual_version == "$nv" && $actual_version =~ ^v([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})$ ]] || exit 66
major=${BASH_REMATCH[1]}; minor=${BASH_REMATCH[2]}; patch=${BASH_REMATCH[3]}
(( 10#$major == 24 || (10#$major == 22 && (10#$minor > 22 || (10#$minor == 22 && 10#$patch >= 3))) )) || exit 66
empty_global=$(/usr/bin/mktemp -- /tmp/muse-npm-empty.XXXXXXXXXX) || exit 67
export HOME="$project" npm_config_update_notifier=false
npm_version=$("$nf" --v8-pool-size=1 "$pf" --userconfig=/dev/null --globalconfig="$empty_global" --version) || exit 66
[[ $npm_version == "$pv" ]] || exit 66
exec "$nf" --v8-pool-size=1 "$pf" ci --offline --ignore-scripts --no-audit --no-fund --cache=./.npm-offline-cache --userconfig=/dev/null --globalconfig="$empty_global"
MUSE_NPM_WORKER
  # Keep the consumed claim even when the manager refuses or acknowledgement is lost.
  if (
    [[ -x /usr/bin/env && -x /usr/bin/timeout && -x /usr/bin/systemd-run && -x /usr/bin/bash ]] || exit 127
    exec /usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=1s 2s \
      /usr/bin/systemd-run --system --no-ask-password --quiet --no-block --expand-environment=no \
      "--unit=$unit" "--uid=$worker_uid" "--gid=$worker_gid" --service-type=oneshot \
      "--working-directory=$project" "--property=ReadWritePaths=$project" \
      "--property=TimeoutStartSec=${budget}s" --property=TimeoutStopSec=5s \
      --property=RemainAfterExit=yes --property=Restart=no --property=KillMode=control-group \
      --property=ProtectSystem=strict --property=PrivateTmp=yes --property=PrivateNetwork=yes \
      --property=NoNewPrivileges=yes --property=UMask=0077 \
      -- /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C /usr/bin/bash --noprofile --norc -c \
      "$worker" npm-worker "$project" "$worker_uid" "$worker_gid" "$runtime" "$digest"
  ) >/dev/null 2>&1; then
    printf "submitted\n"; return
  fi
  failed
)

# Non-deployable development storage seam. A caller must supply independent owner binding.
# This module neither calls a manager nor authorizes any unit changes.
muse_intent_access_allowed(){ return 1; }
muse_intent_scope() {
  local op=$1 root=$2 scope=$3 unit=$4 id=$5 template=$6
  [[ $root =~ ^/[a-zA-Z0-9_/.-]+$ && $root != / &&
     $scope =~ ^[0-9]+:[0-9]+$ && $unit =~ ^muse-[a-z0-9_-]{1,80}\.service$ &&
     $id =~ ^[0-9a-f]{32}$ && $id != 00000000000000000000000000000000 &&
     $template =~ ^[0-9a-f]{64}$ ]] || return 1
  muse_intent_access_allowed "$op" "$root" "$scope" "$unit" "$id" "$template" >/dev/null 2>&1 || return 1
  cd -P -- "$root" && [[ $(pwd -P) == "$root" &&
    $(/usr/bin/stat -c '%d:%i:%u:%a' -- .) == "$scope:$EUID:700" ]]
}
muse_intent_clock(){
  local boot up unused
  IFS= read -r boot </proc/sys/kernel/random/boot_id || return 1
  read -r up unused </proc/uptime || return 1
  up=${up%%.*}
  [[ $boot =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ &&
     $up =~ ^(0|[1-9][0-9]{0,11})$ ]] || return 1
  printf '%s\t%s\n' "$boot" "$up"
}
muse_intent_save() (
  [[ $# == 6 && ($6 == running || $6 == stopped) ]] || return 1
  local boot when scratch now fd
  umask 077
  muse_intent_scope write "$1" "$2" "$3" "$4" "$5" || return 1
  exec {fd}< . || return 1
  /usr/bin/flock -x -w 2 "$fd" || return 1
  [[ ! -L desired-state && ( ! -e desired-state || -f desired-state ) ]] || return 1
  now=$(muse_intent_clock) || return 1
  IFS=$'\t' read -r boot when <<< "$now"
  scratch=$(/usr/bin/mktemp -- .intent.XXXXXXXX) || return 1
  trap '/usr/bin/rm -f -- "$scratch"' EXIT
  printf 'muse-intent-v1\t%s\t%s\t%s\t%s\t%s\t%s\n' "$6" "$3" "$4" "$5" "$boot" "$when" > "$scratch" &&
  /usr/bin/timeout --kill-after=1s 2s /usr/bin/sync -- "$scratch" &&
  /usr/bin/mv -T -- "$scratch" desired-state &&
  /usr/bin/timeout --kill-after=1s 2s /usr/bin/sync -- . || return 1
)
muse_intent_load() (
  local raw rev desired unit id template boot when live live_boot live_when fd
  unknown(){ printf 'unknown\n'; }
  if [[ $# != 6 || ! $6 =~ ^[1-9][0-9]{0,3}$ ]] || (( $6 > 3600 )) ||
     ! muse_intent_scope read "$1" "$2" "$3" "$4" "$5"; then unknown; return; fi
  exec {fd}< . || { unknown; return; }
  /usr/bin/flock -s -w 2 "$fd" || { unknown; return; }
  [[ -f desired-state && ! -L desired-state &&
     $(/usr/bin/stat -c '%u:%a:%h' -- desired-state) == "$EUID:600:1" ]] || { unknown; return; }
  # A hit means either a NUL or the read cap. Neither is allowed.
  if IFS= read -r -d '' -n 512 raw < desired-state; then unknown; return; fi
  IFS=$'\t' read -r rev desired unit id template boot when <<< "$raw"
  if [[ $rev != muse-intent-v1 || ( $desired != running && $desired != stopped ) ||
        $unit != "$3" || $id != "$4" || $template != "$5" ||
        ! $when =~ ^(0|[1-9][0-9]{0,11})$ ||
        $raw != "$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s' "$rev" "$desired" "$unit" "$id" "$template" "$boot" "$when")"$'\n' ]]; then unknown; return; fi
  live=$(muse_intent_clock) || { unknown; return; }
  IFS=$'\t' read -r live_boot live_when <<< "$live"
  if [[ $boot != "$live_boot" ]] || (( live_when < when || live_when - when > $6 )); then unknown; return; fi
  printf '%s\n' "$desired"
)

# Read-only development adapter. It never registers, starts, stops or recreates anything.
# A trusted owner must bind its desired-state and prior identity to the exact approved unit.
muse_recovery_identity_is_well_formed() {
  [[ $# == 3 && ($1 == running || $1 == stopped) &&
     $2 =~ ^muse-[a-z0-9_-]{1,80}\.service$ &&
     $3 =~ ^[a-f0-9]{32}$ && $3 != 00000000000000000000000000000000 ]]
}
muse_recovery_state_from_snapshot() (
  export LC_ALL=C
  local desired=${1-} unit=${2-} prior=${3-} raw line key value count=0
  local -A p=()
  unknown(){ printf 'unknown\n'; }
  if ! muse_recovery_identity_is_well_formed "$@"; then unknown; return; fi
  if [[ $desired == stopped ]]; then printf 'suppressed_by_stop_intent\n'; return; fi
  if IFS= read -r -d '' -n 850 raw; then unknown; return; fi
  while IFS= read -r line; do
    if [[ $line != *=* || $((++count)) -gt 5 ]]; then unknown; return; fi
    key=${line%%=*}; value=${line#*=}
    case $key in Id|LoadState|ActiveState|SubState|InvocationID) ;; *) unknown; return;; esac
    if [[ ${p[$key]+has_value} || ! $value =~ ^[a-zA-Z0-9_.@:-]*$ ]]; then unknown; return; fi
    p[$key]=$value
  done <<< "${raw%$'\n'}"
  if [[ $count != 5 || ${p[Id]-} != "$unit" || \
        ! ${p[InvocationID]-} =~ ^([a-f0-9]{32})?$ ]]; then unknown; return; fi
  case "${p[LoadState]-}/${p[ActiveState]-}/${p[SubState]-}" in
    not-found/inactive/dead)
      if [[ -z ${p[InvocationID]-} || ${p[InvocationID]} == 00000000000000000000000000000000 ]]; then
        printf 'registration_absent\n'; return
      fi ;;
    loaded/active/exited|loaded/active/running)
      if [[ ${p[InvocationID]} == "$prior" ]]; then printf 'owned_registration_active\n'; return; fi ;;
    loaded/inactive/dead|loaded/failed/failed)
      if [[ ${p[InvocationID]} == "$prior" ]]; then printf 'owned_registration_inactive\n'; return; fi ;;
  esac
  # Inactive, unreadable, stale, replaced, wrong owner or malformed are never inferred to be absent.
  unknown
)
muse_recovery_read_allowed() { return 1; }
muse_recovery_observe() (
  local desired=${1-} unit=${2-} prior=${3-} snapshot
  if ! muse_recovery_identity_is_well_formed "$@" ||
     ! muse_recovery_read_allowed "$desired" "$unit" "$prior" >/dev/null 2>&1; then
    printf 'unknown\n'; return
  fi
  if [[ $desired == stopped ]]; then printf 'suppressed_by_stop_intent\n'; return; fi
  if ! snapshot=$(
    /usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=1s 2s \
      /usr/bin/systemctl --system --no-pager --no-ask-password --all \
      --property=Id --property=LoadState --property=ActiveState --property=SubState \
      --property=InvocationID -- show "$unit" 2>/dev/null
  ); then printf 'unknown\n'; return; fi
  muse_recovery_state_from_snapshot "$desired" "$unit" "$prior" <<< "$snapshot"
)

# This development file deliberately has no Muse/provider authority. The policy
# never trusts an environment variable, filesystem path, UID or public request
# as proof that service writes, jobs or protected-route credentials are allowed.
# When an official adapter is implemented it must bind the observation and
# action to the same independently authorized generation; none is supplied here.
muse_provider_bound() { return 1; }
muse_provider_observe_tick() { return 1; }
muse_provider_bound_npm_inputs() { return 1; }
muse_provider_queue_install() {
  [[ $# == 1 && $1 =~ ^[a-f0-9]{32}$ ]] || return 1
  local line revision run project worker_uid worker_gid budget tail
  line=$(muse_provider_bound_npm_inputs "$1" 2>/dev/null) || return 1
  [[ ${#line} -le 512 && $line != *$'\n'* && $line != *$'\r'* ]] || return 1
  IFS=$'\t' read -r revision run project worker_uid worker_gid budget tail <<< "$line"
  [[ $revision == muse-npm-input-v2 && $run == "$1" && -z $tail &&
     $line == "$revision"$'\t'"$run"$'\t'"$project"$'\t'"$worker_uid"$'\t'"$worker_gid"$'\t'"$budget" ]] || return 1
  muse_npm_systemd_submit "$run" "$project" "$worker_uid" "$worker_gid" "$budget"
}
muse_provider_restore_owned_unit() { return 1; }
muse_provider_intent_binding() { return 1; }
muse_provider_current_intent() {
  [[ $# == 1 && $1 =~ ^[a-f0-9]{32}$ && ${HOME-} == /* ]] || return 1
  local line revision run root inode unit deployment template tail
  line=$(muse_provider_intent_binding "$1" 2>/dev/null) || return 1
  [[ ${#line} -le 650 && $line != *$'\n'* && $line != *$'\r'* ]] || return 1
  IFS=$'\t' read -r revision run root inode unit deployment template tail <<<"$line"
  [[ $revision == muse-owner-intent-v1 && $run == "$1" && $root == "$HOME"/workspace/* && -z $tail &&
     $line == "$revision"$'\t'"$run"$'\t'"$root"$'\t'"$inode"$'\t'"$unit"$'\t'"$deployment"$'\t'"$template" ]] || return 1
  muse_durable_intent_load "$root" "$inode" "$unit" "$deployment" "$template"
}

# Persistent intent is a separate owner-bound record. It is not a freshness
# proof for a past npm attempt and never grants manager permissions by itself.
muse_durable_intent_save() (
  [[ $# == 6 && ( $6 == running || $6 == stopped ) ]] || return 1
  local stage fd
  umask 077
  muse_intent_scope write "$1" "$2" "$3" "$4" "$5" || return 1
  exec {fd}< . || return 1
  /usr/bin/flock -x -w 1 "$fd" || return 1
  [[ ! -L durable-desired-state && ( ! -e durable-desired-state ||
        ( -f durable-desired-state && $(/usr/bin/stat -c '%u:%a:%h' -- durable-desired-state) == "$EUID:600:1" ) ) ]] || return 1
  stage=$(/usr/bin/mktemp -- .durable-intent.XXXXXXXX) || return 1
  trap '/usr/bin/rm -f -- "$stage"' EXIT
  printf 'muse-durable-intent-v1\t%s\t%s\t%s\t%s\n' "$3" "$4" "$5" "$6" >"$stage" &&
    /usr/bin/timeout --kill-after=1s 2s /usr/bin/sync -- "$stage" &&
    /usr/bin/mv -T -- "$stage" durable-desired-state &&
    /usr/bin/timeout --kill-after=1s 2s /usr/bin/sync -- .
)
muse_durable_intent_load() (
  local line revision unit deployment template intent tail fd
  unknown(){ printf '%s\n' unknown; }
  [[ $# == 5 ]] && muse_intent_scope read "$1" "$2" "$3" "$4" "$5" || { unknown; return; }
  exec {fd}< . || { unknown; return; }
  /usr/bin/flock -s -w 1 "$fd" || { unknown; return; }
  [[ -f durable-desired-state && ! -L durable-desired-state &&
     $(/usr/bin/stat -c '%u:%a:%h' -- durable-desired-state) == "$EUID:600:1" ]] || { unknown; return; }
  if IFS= read -r -d '' -n 512 line <durable-desired-state; then unknown; return; fi
  IFS=$'\t' read -r revision unit deployment template intent tail <<< "$line"
  [[ $revision == muse-durable-intent-v1 && $unit == "$3" && $deployment == "$4" && $template == "$5" &&
     ( $intent == running || $intent == stopped ) && -z $tail &&
     $line == "$revision"$'\t'"$unit"$'\t'"$deployment"$'\t'"$template"$'\t'"$intent"$'\n' ]] || { unknown; return; }
  printf '%s\n' "$intent"
)

# Long-lived desired state belongs to the official owner binding. The existing
# same-boot receipt is only evidence for a specific attempt, never that intent.
muse_tick_decision() {
  [[ $# == 6 ]] || { printf '%s\n' unknown; return; }
  local intent=$1 install=$2 unit=$3 connector=$4 mcp=$5 binding=$6
  case $intent in
    stopped) printf '%s\n' suppressed_by_stop_intent; return ;;
    running) ;;
    *) printf '%s\n' unknown; return ;;
  esac
  [[ $binding == matched_current_authority ]] || { printf '%s\n' unknown; return; }
  case $install in
    absent)
      if [[ $unit == registration_absent && $connector == unobserved && $mcp == unobserved ]]; then
        printf '%s\n' queue_install
      else printf '%s\n' unknown; fi
      return ;;
    pending) printf '%s\n' pending_install; return ;;
    failure) printf '%s\n' install_failed; return ;;
    success) ;;
    *) printf '%s\n' unknown; return ;;
  esac
  case $unit in
    registration_absent)
      if [[ $connector == unobserved && $mcp == unobserved ]]; then
        printf '%s\n' restore_owned_unit
      else printf '%s\n' unknown; fi
      return ;;
    owned_registration_inactive) printf '%s\n' inactive_not_restarted; return ;;
    owned_registration_active) ;;
    *) printf '%s\n' unknown; return ;;
  esac
  if [[ $connector == ready_confirmed && $mcp == same_trial_authenticated_reply ]]; then
    printf '%s\n' confirmed_ready
  else printf '%s\n' pending_readiness
  fi
}

# This is a closed fixture gate, NOT a general MCP server or token verifier.
# The caller supplies the verdict of the approved MCP-side verifier, not a
# request header or a request body value. Health is static and is not readiness.
muse_fixture_request_decision() {
  [[ $# == 4 ]] || { printf '%s\n' reject; return; }
  local method=$1 path=$2 authentication=$3 phase=$4
  if [[ $method == GET && $path == /health ]]; then printf '%s\n' static_health; return; fi
  if [[ $path != /mcp || $method != POST ]]; then printf '%s\n' reject; return; fi
  if [[ $authentication != verified_mcp_principal ]]; then printf '%s\n' unauthorized; return; fi
  case $phase in fresh|initialized) ;; *) printf '%s\n' reject; return;; esac
  local LC_ALL=C input expected
  # Canonical, fixed fixture bytes only: this is not a general JSON parser.
  # A successful read means a NUL was met or the size cap reached: reject both.
  if IFS= read -r -d '' -n 1025 input; then printf '%s\n' reject; return; fi
  case $phase in
    fresh) expected='{"jsonrpc":"2.0","id":4101,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"isolated-loopback-fixture","version":"1.0.0"}}}' ;;
    initialized) expected='{"jsonrpc":"2.0","id":4102,"method":"ping"}' ;;
  esac
  if [[ $input != "$expected" ]]; then printf '%s\n' reject; return; fi
  if [[ $phase == fresh ]]; then printf '%s\n' fixture_initialize; else printf '%s\n' fixture_ping; fi
}

# A readiness sub-gate: stdin must already be an authenticated, owner-bound,
# private local witness. Expected IDs must come from independent manager and
# generation state, not from the witness or caller-controlled HTTP input.
# Caller still owns authorization, unit membership, freshness, and Connector.
muse_compare_owned_generation_witness() (
  local LC_ALL=C generation=${1-} npm_invocation=${2-} service_invocation=${3-}
  local witness id
  [[ $# == 3 ]] || return 1
  for id in "$generation" "$npm_invocation" "$service_invocation"; do
    [[ $id =~ ^[0-9a-f]{32}$ && $id != 00000000000000000000000000000000 ]] || return 1
  done
  [[ $npm_invocation != "$service_invocation" ]] || return 1
  # Canonical data is 99 bytes. Full 100 bytes or NUL always implies rejection.
  if IFS= read -r -d '' -n 100 witness; then return 1; fi
  [[ $witness == "$generation"$'\t'"$npm_invocation"$'\t'"$service_invocation"$'\n' ]]
)

# Trusted provider result only. Compare the actual service incarnation used for
# the authenticated MCP observation with the independently read owned unit. These
# labels are not credentials or provider authorization; the default provider denies.
muse_bind_proxy_trial() {
  [[ $# == 4 ]] || return 1
  local unit=$1 proof=$2 manager_id=$3 probe_id=$4
  if [[ $unit != owned_registration_active ]]; then
    [[ $manager_id == - && $probe_id == - && $proof == unobserved ]] || return 1
    printf '%s\n' unobserved
    return
  fi
  [[ $manager_id =~ ^[a-f0-9]{32}$ && $manager_id != 00000000000000000000000000000000 ]] || return 1
  case $proof in
    unobserved|proxy_transport_only)
      [[ $probe_id == - ]] || return 1
      printf '%s\n' unobserved ;;
    authenticated_fixed_reply)
      [[ $probe_id == "$manager_id" ]] || return 1
      printf '%s\n' same_trial_authenticated_reply ;;
    *) return 1 ;;
  esac
}

muse_main() {
  [[ $# == 0 ]] || return 2
  muse_provider_bound >/dev/null 2>&1 || return 2
  local evidence revision generation intent install unit connector proof binding manager_id probe_id mcp tail decision durable
  evidence=$(muse_provider_observe_tick 2>/dev/null) || return 2
  [[ ${#evidence} -le 450 && $evidence != *$'\n'* && $evidence != *$'\r'* ]] || return 2
  IFS=$'\t' read -r revision generation intent install unit connector proof binding manager_id probe_id tail <<<"$evidence"
  [[ $revision == muse-observation-v2 && $generation =~ ^[a-f0-9]{32}$ &&
     $generation != 00000000000000000000000000000000 && -z $tail &&
     $evidence == "$revision"$'\t'"$generation"$'\t'"$intent"$'\t'"$install"$'\t'"$unit"$'\t'"$connector"$'\t'"$proof"$'\t'"$binding"$'\t'"$manager_id"$'\t'"$probe_id" ]] || return 2
  mcp=$(muse_bind_proxy_trial "$unit" "$proof" "$manager_id" "$probe_id") || return 2
  durable=$(muse_provider_current_intent "$generation" 2>/dev/null) || return 2
  [[ ( $durable == running || $durable == stopped ) && $durable == "$intent" ]] || return 2
  decision=$(muse_tick_decision "$durable" "$install" "$unit" "$connector" "$mcp" "$binding") || return 2
  case $decision in
    queue_install)
      # The official adapter must bind the generation and use the existing
      # durable-claim/proven manager path; no alternate submission on failure.
      muse_provider_queue_install "$generation" >/dev/null 2>&1 || :
      return 2 ;;
    restore_owned_unit)
      muse_provider_restore_owned_unit "$generation" >/dev/null 2>&1 || :
      return 2 ;;
    confirmed_ready)
      printf '%s\n' 'muse_helper_v1_ok'
      return 0 ;;
    *) return 2 ;;
  esac
}
muse_main "$@"
