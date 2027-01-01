#!/usr/bin/env bash
# Offline. Argument: tailscale-muse-linux-amd64.tgz from muse-v1.104.5-5
set -euo pipefail
umask 077
here=$(cd -P "$(dirname "$0")" && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir "$t/out"
builder=$here/build-muse-hook-review.sh
export MUSE_EXIT_IP=100.101.102.103 MUSE_EXIT_NAME=fixture-pc.demo.ts.net
source_sh=$here/../../closed-sh-real-desktop-chain/muse-hook-candidate.sh
if bash "$builder" "$source_sh" "$t/out" --native-tailscale <<<invalid 3<<<worker 2>/dev/null; then exit 1; fi
bash "$builder" "$source_sh" "$t/out" --native-tailscale <<<tskey-auth-fixture 3<<<worker
artifact=$t/out/muse-hook-helper-v1.sh
sed -n 's/^#|//p' "$artifact" | base64 -d | gzip -dc | sed '/^muse_main "\$@"$/d' > "$t/functions"
grep -q 'readonly muse_egress_exit_ip=100.101.102.103' "$t/functions"
grep -q 'readonly muse_egress_exit_name=' "$t/functions"
if grep -Eq 'sing-box|muse_sb_|muse_prepared_egress_uuid' "$t/functions"; then exit 1; fi
if grep -E 'tskey-auth-fixture' "$t/out/muse-hook-helper-v1.sh"; then exit 1; fi
for mode in 's/$/\r/' '2~2s/$/\r/' ''; do
  sed "$mode" "$artifact" | head -c -1 > "$t/input"
  rc=0
  HOME=$t bash "$t/input" invalid-argument >"$t/log" 2>&1 || rc=$?
  [[ $rc == 2 && ! -s $t/log ]]
done
source "$here/muse-tailscale.sh"
bin=$t/bin
muse_ts_install "$1" "$bin"
[[ $("$bin/tailscaled" --version) == *-muse* ]]
grep -q 'tailscale-muse/releases/download/muse-v1.104.5-5/' "$t/functions"
grep -q "$(sha256sum "$1" | cut -d' ' -f1)" "$here/muse-hook-download.js"
run=4d790870e486c076c563ade6b8014d2e
app=muse-m-pc-app-$run.service
daemon=muse-ts-$run.service
socket=/run/muse-ts-$run/local.sock
base=$t
store=$t
store_id=$(stat -c %d:%i "$store")
pub=$t
muse_region_map=$(base64 -w0 "$here/derp.json")
printf '[Service]\nExecStart=/usr/bin/true\n' > "$t/$app"
muse_ts_unit daemon > "$t/$daemon"
muse_ts_unit funnel > "$t/muse-funnel-$run.service"
systemd-analyze verify "$t"/*.service
if grep -E 'tskey|auth-key|--bg|exit-node|100.101.102.103' "$t"/*.service; then exit 1; fi
grep -Fx "BindReadOnlyPaths=$t/ssh-bashrc-v2:/etc/bash.bashrc" "$t/$daemon" >/dev/null
grep -Fx "WorkingDirectory=$t" "$t/$daemon" >/dev/null
daemon_prev=$(muse_ts_unit daemon previous)
[[ $daemon_prev != "$(<"$t/$daemon")" ]] || exit 1
if grep -q 'BindReadOnlyPaths' <<<"$daemon_prev"; then exit 1; fi
launcher_text=$(muse_ts_launcher)
grep -Fq './bin-muse-5/tailscaled' <<<"$launcher_text"
grep -Fq 'TS_MUSE_CONTROL_FILE' <<<"$launcher_text"
grep -Fq '/ts-launch-muse-5.sh' "$t/$daemon"
grep -Fxq 'RestrictAddressFamilies=~AF_INET6' "$t/$daemon"
grep -Fxq "Environment=TS_MUSE_DERP_MAP=$muse_region_map" "$t/$daemon"
grep -Fxq 'Environment=TS_FORCE_NOISE_443=true' "$t/$daemon"
grep -q 'outbound-http-proxy-listen=127.0.0.1:17868' <<<"$launcher_text"
bash -n <<<"$launcher_text"
source "$here/muse-native-dynamic.sh"
worker=/run/muse-m-pc-worker-$run/worker.sh
muse_tailscale_mode=no
app_unit_old=$(muse_dynamic_role_unit "$run" app "$worker")
muse_tailscale_mode=yes
app_unit_new=$(muse_dynamic_role_unit "$run" app "$worker")
app_unit_legacy=$(muse_dynamic_role_unit "$run" app "$worker" legacy)
[[ $app_unit_legacy == "$app_unit_old" && $app_unit_new != "$app_unit_old" ]]
grep -Fx 'BindPaths=/home/hatch/workspace/mcp:/mnt/mcp' <<<"$app_unit_new" >/dev/null
grep -Fx 'ReadWritePaths=/mnt/mcp' <<<"$app_unit_new" >/dev/null
[[ $app_unit_new != *LoadCredential* && $app_unit_new == *OpenFile=*:muse-key:read-only* ]]
[[ $(muse_dynamic_role_unit "$run" app "$worker" previous) == *StandardInput=file:* ]]
[[ $(muse_dynamic_role_unit "$run" app "$worker" nss) == *ownership-v2.sh* && $app_unit_new == *ownership-v3.sh* ]]
(
  name=$(muse_dynamic_user "$run")
  id() { return 1; }
  timeout() { [[ ${!#} == "$app" ]] && echo "$unit_uid"; }
  busctl() { [[ $* == *"LookupDynamicUserByName s $name" && -n $reply ]] && echo "$reply"; }
  readlink() { return 1; }
  stat() { echo "$runtime"; }
  unit_uid=61322 reply= runtime=65534:65534:700:directory
  [[ $(muse_ws_dynamic_uid "$name" "$run") == 61322 ]]
  unit_uid=4294967295 reply='u 62301'
  [[ $(muse_ws_dynamic_uid "$name" "$run") == 62301 ]]
  reply='u 0'
  if muse_ws_dynamic_uid "$name" "$run"; then exit 1; fi
  reply=
  if muse_ws_dynamic_uid "$name" "$run"; then exit 1; fi
  runtime=62222:62222:700:directory
  [[ $(muse_ws_dynamic_uid "$name" "$run") == 62222 ]]
  readlink() {
    case $1 in
      */direct:"$name") echo 62223 ;;
      */direct:62223) echo "$reverse_name" ;;
    esac
  }
  reverse_name=$name
  [[ $(muse_ws_dynamic_uid "$name" "$run") == 62223 ]]
  reverse_name=other
  if muse_ws_dynamic_uid "$name" "$run"; then exit 1; fi
  echo numeric_uid_without_nss=pass
)
fields=$(muse_app_failure_fields <<'FIELDS'
Result=exit-code
ExecStartPre={ argv[]=private-fixture ; status=0/SUCCESS ; } { status=89 ; }
NRestarts=9
ExecMainStatus=0
StatusText=private-fixture
FIELDS
)
[[ $fields == 'result=exit-code main_exit=0 pre_exit=89 restarts=9 stage=chown' ]]
[[ $(muse_app_failure_fields <<< 'ExecMainStatus=226') == *stage=namespace ]]
if grep -q 'ReadWritePaths' <<<"$app_unit_old"; then exit 1; fi
bwrap --unshare-user --uid 0 --gid 0 --unshare-net --die-with-parent --clearenv \
  --setenv PATH /usr/bin:/bin --setenv HOME /home/hatch --ro-bind /usr /usr \
  --symlink usr/lib /lib --symlink usr/lib64 /lib64 --symlink usr/bin /bin \
  --dev /dev --proc /proc --tmpfs /tmp --tmpfs /run --dir /home/hatch/workspace --dir /etc/profile.d \
  --ro-bind "$t/functions" /functions --ro-bind "$bin" /verified --chdir /tmp bash -euo pipefail <<'TEST'
source /functions
[[ $muse_tailscale_mode == yes && -n $muse_device_key && -z $muse_prepared_connector ]]
[[ $muse_dynamic_worker_body == *'--stateless'* ]]
printf '%s\n' '{"jsonrpc":"2.0","id":8,"result":{"tools":[{"name":"start_process"}]}}' | muse_standard_mcp_reply tools
if printf '%s\n' '{"jsonrpc":"2.0","id":8,"result":{"tools":[]}}' | muse_standard_mcp_reply tools; then exit 1; fi
ws=$HOME/workspace
chmod 0750 "$HOME"
chmod 3777 "$ws"
muse_workspace_guard
[[ $(stat -c %a "$HOME") == 750 && $(stat -c %a "$ws") == 3777 ]]
(
  cache=$ws/.muse-bridge
  ln -s /tmp "$cache"
  if muse_cache_prepare; then exit 1; fi
  unlink "$cache"
  muse_cache_prepare
  muse_cache_prepare
  pub=/tmp/test-install
  mkdir "$pub"
  printf 'runtime_restored\nprivate-fixture\n' >"$pub/prepare.events"
  printf 'runtime_reused\n' >"$pub/npm.events"
  muse_bundle_events
  muse_bundle_events
  log=$ws/muse-hook-status/install.log
  [[ $(wc -l <"$log") == 2 && $(stat -c %a "$log") == 600 ]]
  grep -q 'event=prepare_runtime_restored$' "$log"
  grep -q 'event=npm_runtime_reused$' "$log"
  echo persistent_cache_and_install_log=pass
)
# Pre-migration layout that muse_ws_prepare must fold into the lent dir.
mkdir -m 700 "$ws/bin" "$ws/path.d"
printf '%s\n' '#!/bin/sh' 'echo demo' > "$ws/bin/muse-example"
chmod 700 "$ws/bin/muse-example"
printf 'mcp/rust/cargo/bin\r\n../../tmp\n$(touch /tmp/unwanted)\n' > "$ws/path.d/rust.path"
ln -s /usr/bin/true "$ws/bin/unsafe"
mkdir -p "$HOME/bin"
touch "$HOME/bin/rustup"
muse_ws_prepare
[[ -d $ws/mcp && $(stat -c %a $ws/mcp) =~ ^(755|2755)$ && $(stat -c %u $ws/mcp) == 0 ]]
[[ $(stat -c %a $ws/mcp/bin) =~ ^(755|2755)$ && $(stat -c %a $ws/mcp/rust) =~ ^(700|2700)$ ]]
[[ $(stat -c %a $ws/mcp/path.d) =~ ^(755|2755)$ ]]
[[ -f $ws/mcp/bin/muse-example && ! -e $ws/bin && ! -e $ws/path.d ]]
[[ -f $ws/mcp/path.d/rust.path ]]
[[ -f $ws/mcp/README.md && $(stat -c %u:%a $ws/mcp/README.md) == 0:644 ]]
muse_ws_prepare
mkdir -p "$ws/mcp/rust/cargo/bin"
cp "$ws/mcp/bin/muse-example" "$ws/mcp/rust/cargo/bin/rustup"
ln -s rustup "$ws/mcp/rust/cargo/bin/cargo"
muse_workspace_path
[[ ! -e /tmp/unwanted && ! -L $HOME/bin/unsafe && ! -L $HOME/bin/rustup ]]
[[ $(PATH="$HOME/bin:$PATH" bash --norc --noprofile -c 'cargo') == demo ]]
[[ $(stat -c %a "$ws/mcp/bin/muse-example") == 700 ]]
ln -sfn "$ws/bin/muse-example" "$HOME/bin/muse-example"
muse_workspace_path
[[ $(readlink "$HOME/bin/muse-example") == "$ws/mcp/bin/muse-example" ]]
rm -r "$HOME/bin" /etc/profile.d/muse-workspace-path.sh
muse_workspace_path
[[ $(. /etc/profile.d/muse-workspace-path.sh; muse-example; cargo) == $'demo\ndemo' ]]
[[ -z $(. /etc/profile.d/muse-workspace-path.sh; echo "${HTTPS_PROXY-}") ]]
pub=/run
muse_ts_ssh_env
[[ -z $(. /run/ssh-bashrc-v2; echo "${HTTPS_PROXY-}") ]]
[[ $(SSH_CONNECTION=fixture; . /run/ssh-bashrc-v2; echo "$https_proxy") == http://127.0.0.1:17868 ]]
chmod 0777 /home
if muse_workspace_guard; then exit 1; fi
[[ $muse_workspace_error == 'path=/home uid_gid_mode=0:0:777' ]]
chmod 0755 /home
echo workspace_path_reset=pass
run=$muse_auto_generation
(
  pub=/run
  req=$ws/muse-restart.txt
  muse_provider_current_intent(){ echo running; }
  muse_auto_note(){ echo "$2" > /tmp/note; }
  systemctl(){ echo "$*" >>/tmp/restarts; }
  timeout(){
    if [[ $4 == systemctl ]]; then shift 4; systemctl "$@"; else command timeout "$@"; fi
  }
  printf 'restart\n' >/tmp/original
  ln -s /tmp/original "$req"
  if muse_requested_restart fixture; then exit 1; fi
  rm "$req"
  cp /tmp/original "$ws/original"
  ln "$ws/original" "$req"
  if muse_requested_restart fixture; then exit 1; fi
  rm "$req"
  printf 'restart; touch /tmp/injected\n' >"$req"
  if muse_requested_restart fixture; then exit 1; fi
  printf 'restart' >"$req"
  chmod 666 "$req"
  if muse_requested_restart fixture; then exit 1; fi
  [[ ! -e /tmp/restarts && ! -e /tmp/injected ]]
  chmod 600 "$req"
  for text in restart $'restart\n' $'\xef\xbb\xbfrestart\r\n'; do
    printf %s "$text" >"$req"
    muse_requested_restart fixture
    [[ ! -e $req && $(</tmp/note) == 'focus=restart restart_requested' ]]
    if muse_requested_restart fixture; then exit 1; fi
  done
  [[ $(wc -l </tmp/restarts) == 3 ]]
  echo restart_file_guard=pass
)
(
  # Simulate elapsed time inside the closed test namespace.
  mkdir /tmp/watch
  mkdir /tmp/watch/workspace
  HOME=/tmp/watch
  log=$HOME/workspace/muse-hook-status/connection.log
  watch_state=${log%/*}/.connection-state.json
  cat >/tmp/watch-clock.js <<'JS'
Date.now=()=>Number(process.env.TEST_CLOCK)*1000
JS
  export TEST_CLOCK=1800000000
  timeout(){
    if [[ $4 == systemctl ]]; then
      [[ ${*: -2} == "try-restart $daemon" ]] || return 1
      echo request >>/tmp/watch/requests
      return 0
    fi
    NODE_OPTIONS=--import=/tmp/watch-clock.js command timeout "$@"
  }
  daemon=muse-ts-$run.service
  dir=/run
  muse_watch_stamp=$'123\t11111111111111111111111111111111'
  muse_standard_process_stamp(){ echo "$muse_watch_stamp"; }
  muse_provider_current_intent(){ echo running; }
  muse_standard_exact_loaded(){ return 0; }
  muse_ts_unit(){ echo verified; }
  muse_dynamic_checked_file(){ [[ $1 == "$dir/$daemon" && $3 == $'verified\n' ]]; }
  tick(){ TEST_CLOCK=$((TEST_CLOCK+60)); muse_watch "$1"; }
  three(){ tick "$1"; tick "$1"; tick "$1"; }
  three offline
  tick ready
  tick offline
  tick offline
  TEST_CLOCK=$((TEST_CLOCK+200))
  tick offline
  tick ready
  grep -q 'gap_s=260 .*failures=1' "$log"
  grep -q 'action=self_recovered' "$log"
  tick identity_mismatch
  three local_api_unavailable
  tick ready
  tick reauthentication_required
  three offline
  tick ready
  muse_watch_probe='http=000 curl=60 dns=0.1 tcp=0.2 tls=0 first=0 total=0.3'
  three https_probe_failed
  [[ ! -e /tmp/watch/requests ]]
  muse_watch_probe=${muse_watch_probe/curl=60/curl=28}
  three https_probe_failed
  grep -q 'event=auto_sent' "$log"
  grep -q 'http=000 curl=28' "$log"
  muse_watch_probe=
  tick ready
  grep -q 'action=recovered' "$log"
  three offline
  grep -q 'action=cooldown' "$log"
  [[ $(wc -l </tmp/watch/requests) == 1 ]]
  for i in 1 2 3; do
    TEST_CLOCK=$((TEST_CLOCK+600))
    three offline
  done
  grep -q 'action=hourly_limit' "$log"
  [[ $(wc -l </tmp/watch/requests) == 3 ]]
  TEST_CLOCK=$((TEST_CLOCK+3600))
  three offline
  [[ $(wc -l </tmp/watch/requests) == 4 ]]
  [[ $(stat -c %a "$log") == 600 && $(stat -c %a "$watch_state") == 600 ]]
  TEST_CLOCK=$((TEST_CLOCK+600))
  muse_provider_current_intent(){ echo stopped; }
  three offline
  grep -q 'event=auto_blocked' "$log"
  [[ $(wc -l </tmp/watch/requests) == 4 ]]
  seq 1 240 >"$log"
  tick ready
  [[ $(wc -l <"$log") == 240 && $(head -1 "$log") == 2 ]]
  rm "$log"
  ln -s /tmp/original "$log"
  tick offline
  [[ -L $log && $(</tmp/original) == restart ]]
  echo recovery_limits_and_log=pass
)
(
  pub=/run
  cat >/tmp/head.js <<'JS'
globalThis.fetch = async (url, options) => {
  if (!/^https:\/\/(github.com|registry.npmjs.org|release-assets.githubusercontent.com)\/$/.test(url) ||
      options.method !== 'HEAD' || options.redirect !== 'manual' || options.headers) throw Error()
  return new Response(null,{status:404})
}
JS
  muse_fetch_poll(){
    [[ $1 == permissions ]] || return 1
    shift
    HTTPS_PROXY=http://127.0.0.1:9 node --import /tmp/head.js "$@"
  }
  systemd_mock(){
    local arg out
    for arg in "$@"; do
      case "$arg" in StandardOutput=truncate:*) out=${arg#*=truncate:} ;; esac
    done
    [[ $out == /run/network-*.direct.next ]]
    echo "$out" >>/tmp/attempts
    sed '1s/^pending /ok /;1s/DNS$/192.0.2.1/;2s/^pending /denied /;2s/DNS$/192.0.2.2/' "${out%.next}" | sed '/^END$/d' >"$out"
    echo END >>"$out"
  }
  timeout(){
    [[ $4 == systemd-run ]] || return 1
    systemd_mock "$@"
  }
  for i in {1..5}; do muse_permissions; done
  [[ $(wc -l </tmp/attempts) == 3 ]]
  [[ $(grep -c '^ok download ' "$ws/muse-network.txt") == 3 ]]
  grep -q '^ok control controlplane.tailscale.com:443 ' "$ws/muse-network.txt"
  [[ $(<"$pub/control-v5") == 'ok control controlplane.tailscale.com:443 192.0.2.1' ]]
  [[ $(stat -c %a "$pub/control-v5") == 600 ]]
  if grep -q ':80 ' "$ws/muse-network.txt"; then exit 1; fi
  grep -q '^pending tok .*:443 ' "$ws/muse-network.txt"
  grep -q '^pending exit index.crates.io:443 ' "$ws/muse-network.txt"
  echo permission_batches=pass
)
base=$HOME/workspace/.muse-tailscale
bin=$base/bin-muse-5
socket=/tmp/local.sock
mkdir -m 700 "$base" "$base/state" "$base/bin"
touch "$base/bin/official"
cp -a /verified "$bin"
pub=/run
store_id=$(stat -c %d:%i "$base")
muse_ts_launcher > /tmp/launcher
if (cd "$base" && bash /tmp/launcher daemon "$socket" 1:2); then exit 1; fi
(
  store=$base
  dir=/run
  daemon=muse-ts-$run.service
  app=muse-m-pc-app-$run.service
  muse_standard_exact_loaded() { return 0; }
  muse_provider_current_intent() { echo running; }
  muse_standard_native_show() { echo ActiveState=inactive; }
  muse_standard_native_reload() { return 0; }
  (
    worker=/run/muse-m-pc-worker-$run/worker.sh
    mkdir "${worker%/*}"
    printf 'checked\n' >"$worker"
    chmod 644 "$worker"
    muse_standard_native_show() {
      if [[ -f /tmp/stopped ]]; then echo ActiveState=inactive
      else printf 'ActiveState=activating\nSubState=auto-restart\n'; fi
    }
    timeout() { [[ ${*: -2} == "stop $app" ]] && touch /tmp/stopped; }
    muse_standard_native_start() { [[ $1 == "$app" && -f /tmp/stopped ]]; }
    for form in previous nss; do
      rm -f /tmp/stopped
      muse_dynamic_role_unit "$run" app "$worker" "$form" >"$dir/$app"
      chmod 644 "$dir/$app"
      muse_dynamic_app_unit_upgrade "$run" "$dir" "$app" "$worker" '' '' $'checked\n'
      muse_dynamic_checked_file "$dir/$app" 644 "$(muse_dynamic_role_unit "$run" app "$worker")"$'\n'
    done
    echo app_auto_restart_migration=pass
  )
  for role in daemon funnel serve; do
    unit=muse-$role-$run.service
    for form in legacy previous official muse1 muse2 muse3 muse4 unmarked on off v2-on v2-off v2-unmarked v3-on v3-off v4-on v4-off map-change; do
      case "$form" in
        v4-*)
          [[ $role == daemon ]] || continue
          muse_ts_unit daemon muse4 tok:7e "${form#v4-}" W10= > "$dir/$unit" ;;
        map-change)
          [[ $role == daemon ]] || continue
          muse_ts_unit daemon '' tok:7e on W10= > "$dir/$unit" ;;
        v3-*)
          [[ $role == daemon ]] || continue
          muse_ts_unit daemon muse3 tok:7e "${form#v3-}" > "$dir/$unit"
          grep -q TS_FORCE_NOISE "$dir/$unit"
          if grep -q TS_MUSE_DERP_MAP "$dir/$unit"; then exit 1; fi ;;
        v2-*)
          [[ $role == daemon ]] || continue
          muse_ts_unit daemon muse2 tok:7e "${form#v2-}" > "$dir/$unit"
          if grep -q TS_FORCE_NOISE "$dir/$unit"; then exit 1; fi ;;
        unmarked|on|off)
          [[ $role == daemon ]] || continue
          muse_ts_unit daemon '' tok:7e "$form" > "$dir/$unit" ;;
        *)
          [[ $role == funnel && $form == previous ]] && continue
          muse_ts_unit "$role" "$form" > "$dir/$unit" ;;
      esac
      chmod 644 "$dir/$unit"
      new=$(muse_ts_unit "$role")
      muse_ts_upgrade_unit "$unit" "$role" "$new"$'\n'
      muse_dynamic_checked_file "$dir/$unit" 644 "$new"$'\n'
      printf 'unexpected\n' >> "$dir/$unit"
      if muse_ts_upgrade_unit "$unit" "$role" "$new"$'\n'; then exit 1; fi
      rm -- "$dir/$unit"
    done
  done
  printf 'old\n' > "$dir/ts-launch.sh"
  printf 'old\n' > "$dir/ts-launch-muse-2.sh"
  printf 'old\n' > "$dir/ts-launch-muse-3.sh"
  printf 'old\n' > "$dir/ts-launch-muse-4.sh"
  muse_dynamic_publish "$dir/ts-launch-muse-5.sh" "$(muse_ts_launcher)"$'\n'
  [[ $(<"$dir/ts-launch.sh") == old && $(<"$dir/ts-launch-muse-2.sh") == old && -f $base/bin/official ]]
  [[ $(<"$dir/ts-launch-muse-3.sh") == old ]]
  [[ $(<"$dir/ts-launch-muse-4.sh") == old ]]
  printf 'unexpected\n' >> "$dir/ts-launch-muse-5.sh"
  if muse_dynamic_publish "$dir/ts-launch-muse-5.sh" "$(muse_ts_launcher)"$'\n'; then exit 1; fi
  rm -f -- "$dir/ts-launch-muse-5.sh"
  echo tailscale_unit_migration=pass
)
start() {
  (cd "$base" && exec bash /tmp/launcher daemon "$socket" "$store_id") >/dev/null 2>&1 &
  pid=$!
  for i in {1..80}; do [[ ! -S $socket ]] || break; sleep .05; done
  [[ $(muse_ts_status) == NeedsLogin ]]
}
proxy_listening() {
  grep -Eq '^[[:space:]]*[0-9]+: 0100007F:45CC [^ ]+ 0A ' /proc/net/tcp
}
start
proxy_listening
[[ /proc/$pid/cwd -ef $base ]]
muse_ts_cli 1 set --ssh
muse_ts_register || :
muse_ts_cli 1 debug prefs | jq -e '.RunSSH and .Hostname=="muse-mcp" and (.CorpDNS|not)' >/dev/null
kill "$pid"
wait "$pid"
printf 'disabled\n' > "$ws/mcp/tools/no-exit"
start
if proxy_listening; then exit 1; fi
[[ -z $(SSH_CONNECTION=fixture; . /run/ssh-bashrc-v2; echo "${https_proxy-}") ]]
# No profile is committed without control-plane registration. The attempt
# marker must still prevent submission after restarting an unregistered node.
[[ -d $base/enrollment ]]
kill "$pid"
wait "$pid"
rm "$ws/mcp/tools/no-exit"
start
proxy_listening
kill "$pid"
wait "$pid"
echo tailscale_proxy_toggle=pass
marker=registration_absent
ps=fake
app=fake
dir=/run
backend=NeedsLogin
muse_ts_service() { touch "/tmp/$2"; }
muse_ts_status() { echo "$backend"; }
muse_rust_tick() { muse_rust_status=pending; }
muse_ts_cli() {
  case $2 in
    status) printf '%s\n' "$peer" ;;
    set) [[ $3 == --ssh || $3 == --exit-node=* ]] ;;
    funnel) echo '{"Foreground":{"abc":{"AllowFunnel":{"muse-mcp.demo.ts.net:443":true},"Web":{"muse-mcp.demo.ts.net:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:17866"}}}}}}}' ;;
    *) touch /tmp/unexpected; return 1 ;;
  esac
}
peer='{"Peer":{"k":{"ID":"p","DNSName":"fixture-pc.demo.ts.net.","TailscaleIPs":["100.101.102.103"],"ExitNodeOption":true,"ExitNode":true,"Online":true}},"ExitNodeStatus":{"ID":"p","Online":true}}'
[[ $(muse_exit_status) == selected ]]
[[ $(peer=${peer/fixture/other}; muse_exit_status) == unavailable ]]
[[ $(peer=${peer/\"Online\":true/\"Online\":false}; muse_exit_status) == offline ]]
[[ $(peer=${peer/\"ExitNode\":true/\"ExitNode\":false}; muse_exit_status) == select ]]
muse_standard_owns_listener() { return 0; }
session=0123456789abcdef0123456789abcdef
egress_session=abcdef0123456789abcdef0123456789
egress_http=200
egress_curl=0
muse_standard_process_stamp() {
  if [[ $1 == "$funnel" ]]; then printf '123\t%s\n' "$session"
  elif [[ $1 == "$daemon" ]]; then printf '321\t%s\n' "$egress_session"
  else echo fake; fi
}
muse_egress_probe_start() {
  echo exit >> /tmp/checked
  mkdir -p "${1%/*}"
  printf '%s egress http=%s curl=%s tls=1.2 total=2.5\n' "$egress_session" "$egress_http" "$egress_curl" > "$1"
}
muse_ts_probe_start() {
  echo https >> /tmp/checked
  mkdir -p "${3%/*}"
  printf '%s %s %s dns=0.001 tcp=0.3 tls=5.7 first=6.0 total=6.1\n' "$1" "$2" "$response" > "$3"
}
muse_standard_mcp_probe() { echo mcp >> /tmp/checked; }
muse_ts_denied() { [[ $deny == yes ]]; }
status=$HOME/workspace/muse-hook-status/status.txt
muse_ts_tick || [[ $? == 2 ]]
grep -q reauthentication_required "$status"
[[ ! -e /tmp/unexpected ]]
backend=muse-mcp.demo.ts.net
deny=no
muse_ts_tick || [[ $? == 2 ]]
grep -q mcp_auth_check_failed "$status"
[[ ! -e /tmp/funnel ]]
deny=yes
response='http=000 curl=28'
muse_ts_tick || [[ $? == 2 ]]
grep -q https_probe_pending "$status"
response='http=401 curl=0'
muse_ts_tick || [[ $? == 2 ]]
grep -q 'https_probe_failed http=000 curl=28' "$status"
session=1123456789abcdef0123456789abcdef
muse_ts_tick || [[ $? == 2 ]]
grep -q https_probe_pending "$status"
touch -d '8 minutes ago' "/run/muse-ts-$run/https-probe"
muse_ts_tick || [[ $? == 2 ]]
grep -q https_probe_pending "$status"
[[ $(muse_ts_tick) == muse_helper_v1_ok ]]
grep -Fq 'upstream=https://muse-mcp.demo.ts.net/mcp' "$status"
[[ -f /tmp/funnel ]]
[[ ! -e $base/resolv.conf ]]
: >/tmp/checked
[[ $(muse_ts_tick) == muse_helper_v1_ok && ! -s /tmp/checked ]]
touch -d '5 minutes ago' "/run/muse-ts-$run/https-probe" "$pub/mcp-checked"
[[ $(muse_ts_tick) == muse_helper_v1_ok ]]
[[ $(cat /tmp/checked) == $'mcp\nhttps' ]]
echo healthy_probe_spacing=pass
egress_http=200
egress_curl=0
[[ $(muse_ts_tick) == muse_helper_v1_ok ]]
grep -Fq 'unauthenticated_http=401 egress=ok' "$status"
(
  peer=${peer/\"Online\":true/\"Online\":false}
  [[ $(muse_ts_tick) == muse_helper_v1_ok ]]
  grep -Fq 'egress=exit_offline rust=pending' "$status"
)
egress_http=000
egress_curl=35
touch -d '15 minutes ago' "/run/muse-ts-$run/egress-probe"
[[ $(muse_ts_tick) == muse_helper_v1_ok ]]
[[ $(muse_ts_tick) == muse_helper_v1_ok ]]
grep -Fq 'egress=failed_curl=35' "$status"
egress_session=ffffffffffffffffffffffffffffffff
muse_ts_tick >/dev/null || [[ $? == 2 ]]
grep -Fq 'egress=probe_pending' "$status"
printf 'egress exit_node=pass\n'

(
  response='http=000 curl=35'
  touch -d '5 minutes ago' "/run/muse-ts-$run/https-probe"
  [[ $(muse_ts_tick) == muse_helper_v1_ok ]]
  muse_egress_input=(end)
  muse_ts_tick || [[ $? == 2 ]]
  grep -Fq 'proxy=unavailable' "$status"
  eval "$(declare -f muse_ts_proxy_probe | sed 's@/usr/bin/curl@fake_curl@')"
  fake_curl() {
    [[ $HTTPS_PROXY == http://user:fixture@proxy:3128 && $* != *fixture* &&
       $* != *X-API-Key* && $* != *--insecure* && $* != *--location* &&
       ${!#} == https://muse-mcp.demo.ts.net/mcp ]] || return 1
    printf '%s' "$reply"
  }
  muse_egress_input=('HTTPS_PROXY=http://user:fixture@proxy:3128' end)
  for reply in '407 000 56' '200 200 0' '200 401 35' '000 401 0' 'fixture'; do
    muse_ts_tick || [[ $? == 2 ]]
    grep -q https_probe_failed "$status"
    if grep -q fixture "$status"; then exit 1; fi
  done
  reply='200 401 0'
  [[ $(muse_ts_tick) == muse_helper_v1_ok ]]
  grep -Fq 'unauthenticated_http=401 via=proxy' "$status"
  echo tailscale_proxy_probe=pass
)
backend=muse-mcp.other.ts.net
muse_ts_tick || [[ $? == 2 ]]
grep -q identity_mismatch "$status"
printf x >> "$bin/tailscale"
muse_ts_tick || [[ $? == 2 ]]
grep -q binary_integrity_failed "$status"
echo tailscale_offline=pass
TEST

# No workspace mounts or mount privileges.
bwrap --unshare-user --uid 0 --gid 0 --unshare-net --die-with-parent --clearenv \
  --setenv PATH /usr/bin:/bin --setenv HOME /home/hatch --ro-bind /usr /usr \
  --symlink usr/lib /lib --symlink usr/lib64 /lib64 --symlink usr/bin /bin \
  --dev /dev --proc /proc --tmpfs /tmp --tmpfs /run --dir /etc/profile.d \
  --dir /home/hatch/workspace \
  --ro-bind "$t/functions" /functions --chdir /tmp bash -euo pipefail <<'TEST'
source /functions
chmod 2770 "$HOME" "$HOME/workspace"
# Only HOME needs a simulated GID. The workspace really is 0:0:2770.
shared=$HOME
stat() {
  if [[ $1 == -c && $2 == %u:%g:%a && $4 == "$shared" ]]; then
    command stat "$@" | sed 's/^0:0:/0:65534:/'
  else command stat "$@"; fi
}
muse_workspace_guard
muse_ws_prepare
muse_workspace_path
[[ $(stat -c %a "$HOME") == 2770 && $(stat -c %a "$HOME/workspace") == 2770 ]]
[[ -d $HOME/workspace/mcp/bin && -d $HOME/workspace/mcp/path.d ]]
shared=$HOME/workspace
if muse_workspace_guard; then exit 1; fi
[[ $muse_workspace_error == "path=$HOME uid_gid_mode=0:0:2770" ]]
chmod 2750 "$HOME"
if muse_workspace_guard; then exit 1; fi
[[ $muse_workspace_error == "path=$HOME/workspace uid_gid_mode=0:65534:2770" ]]
shared=$HOME
chmod 2770 "$HOME"
muse_workspace_guard
mv "$HOME/workspace" "$HOME/replaced"
ln -s "$HOME/replaced" "$HOME/workspace"
if muse_workspace_guard; then exit 1; fi
echo shared_home_guard=pass
TEST
