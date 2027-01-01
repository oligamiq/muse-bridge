#!/bin/bash
set -euo pipefail
[[ $EUID == 0 && $HOME == /home/hatch && -f /case/spec && -f /hook ]]
ws=$HOME/workspace
status=$ws/muse-hook-status/status.txt
read -r ssh route exitMode rust regions auth </case/spec
fail(){
  echo "$*" >&2
  if [[ -f $status ]]; then head -c 300 "$status" >&2; fi
  exit 1
}
if [[ $1 == transport ]]; then
  cp /case/sh "$ws/muse-hook-helper-v1.sh"
  # Each transmitted variant must yield exactly the payload exercised by runtime.
  sed -n 's/\r$//;s/^#|//p' /case/sh | base64 -d | gzip -dc | cmp -s - /case/expected
  echo 'silent(){ printf "%s\n" "$2"; }' >/tmp/runtime
  HATCH_HOOK_RUNTIME=/tmp/runtime bash /hook > /tmp/result
  grep -q '"syntax_ok":true,"exit_code":2' /tmp/result || fail "$(cat /tmp/result)"
  # No proxy in this closed namespace: require the real hook to get as far
  # as the download boundary. Never count a generic exit 2 as success.
  grep -qx 'status=download_failed' "$status" || fail stage
  grep -q missing_proxy "$status" || fail proxy
  diff -u /case/plan "$ws/muse-network.txt" >&2 || fail plan
  if grep -q ':80 ' "$ws/muse-network.txt"; then fail portal; fi
  [[ -f /tmp/permission-job ]] || fail permissions
  if [[ $route == ssh ]]; then
    [[ -d $ws/.muse-tailscale/state ]] || fail ssh
  else
    [[ ! -d $ws/.muse-tailscale ]] || fail mcp
  fi
  [[ -e $ws/mcp/tools/no-exit ]] && actual=disabled || actual=ok
  [[ $actual == "$exitMode" ]] || fail exit
  ms=$(sed -n 's/.* duration_ms=\([0-9]*\) .*/\1/p' "$ws/muse-hook-helper-v1-results.txt")
  (( ms < 10000 )) || fail budget
  echo "pass $ms"
  exit
fi
# Run the decoded functions with real unit rendering, file validation, intent
# tracking, registration markers and status writer. Fake the external services.
suite=$1
profile() (
  read -r ssh route exitMode rust regions auth <"$1"
  source "$2"
  set +f
  run=$muse_auto_generation
  store=$ws/.muse-tailscale
  units=/run/systemd/system
  local app=muse-m-pc-app-$run.service daemon=muse-ts-$run.service
  local dnsName=muse-demo.demo.ts.net outage=no
  mkdir -p -m 700 "$store" "$store/bin-muse-5" "/run/muse-ts-$run"
  if [[ $auth != first ]]; then
    mkdir -p "$store/enrollment"
    printf %s "$dnsName" >"$store/identity"
    chmod 600 "$store/identity"
  fi
  if [[ $auth == saved ]]; then touch /tmp/logged-in; fi
  muse_download_ready(){ [[ ${1-app} == app ]]; }
  muse_ts_bins_ok(){ [[ -d $1 ]]; }
  muse_standard_owns_listener(){ [[ $1 == 111 && $2 == 17866 ]]; }
  muse_standard_mcp_probe(){ touch /tmp/mcp-probed; }
  muse_ts_denied(){ [[ $1 == http://127.0.0.1:17866 ]]; }
  muse_ts_cli(){
    case "$2" in
      up)
        [[ $3 == --auth-key=file:/dev/stdin && $5 == --hostname=muse-demo ]] || return 1
        [[ $(cat) == "tskey-auth-$auth" ]] || return 1
        echo "$4" >> /tmp/register
        touch /tmp/logged-in ;;
      set)
        case "$3" in
          --ssh|--ssh=false) echo "$3" >/tmp/ssh ;;
          --exit-node=) rm -f /tmp/selected ;;
          --exit-node=100.101.102.103) touch /tmp/selected ;;
          *) return 1 ;;
        esac ;;
      status)
        if [[ ! -f /tmp/logged-in ]]; then echo '{"BackendState":"NeedsLogin"}'; return; fi
        if [[ $outage == yes ]]; then
          printf '{"BackendState":"Running","Self":{"Online":false,"DNSName":"%s."},"Health":["coordination failed: private-value-must-not-appear"]}\n' "$dnsName"
          return
        fi
        local selected=false
        [[ ! -e /tmp/selected ]] || selected=true
        printf '{"BackendState":"Running","Self":{"Online":true,"DNSName":"%s."},"Peer":{"k":{"ID":"p","DNSName":"pc.demo.ts.net.","TailscaleIPs":["100.101.102.103"],"ExitNodeOption":true,"ExitNode":%s,"Online":true}},"ExitNodeStatus":{"ID":"p","Online":true}}\n' "$dnsName" "$selected" ;;
      serve|funnel)
        [[ -f /tmp/muse-$2-$run.service && $3 == status ]] || return 1
        local public=false
        [[ $2 != funnel ]] || public=true
        printf '{"Foreground":{"abc":{"AllowFunnel":{"%s:443":%s},"Web":{"%s:443":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:17866"}}}}}}}\n' "$dnsName" "$public" "$dnsName" ;;
      *) return 1 ;;
    esac
  }
  muse_egress_probe_start(){
    printf '%s egress http=200 curl=0 tls=1.2 total=2.5\n' "$2" > "$1"
  }
  muse_ts_probe_start(){
    printf '%s %s http=401 curl=0 dns=0.001 tcp=0.3 tls=5.7 first=6.0 total=6.1\n' "$1" "$2" > "$3"
  }
  local rc start elapsed max=0 result requested=no
  for tick in {1..18}; do
    start=$(date +%s%3N)
    rc=0
    (muse_main) >/tmp/output 2>/tmp/error || rc=$?
    elapsed=$(( $(date +%s%3N) - start ))
    if ((elapsed>max)); then max=$elapsed; fi
    ((elapsed < 10000)) || fail budget
    if [[ $rc == 2 ]]; then
      [[ ! -s /tmp/output ]] || fail unexpected
      continue
    fi
    [[ $rc == 0 && $(</tmp/output) == muse_helper_v1_ok ]] || fail "rc=$rc $(head -c 180 /tmp/error)"
    result=$(<"$status")
    [[ $result == *"egress=$exitMode rust=$rust"* ]] || continue
    if [[ $suite == restart && $requested == no ]]; then
      printf 'restart\r\n' >"$ws/muse-restart.txt"
      requested=yes
      continue
    fi
    break
  done
  [[ $rc == 0 && $result == *status=ready* && $result == *success_marker=yes* && $result == *path_sync=ok* &&
     $result == *"ssh=$ssh "* && $result == *"egress=$exitMode rust=$rust"* ]] || fail "not ready $(head -c 180 /tmp/error)"
  if [[ $ssh == enabled ]]; then expected=--ssh; else expected=--ssh=false; fi
  [[ $(</tmp/ssh) == "$expected" ]] || fail ssh
  if [[ $auth == saved ]]; then
    [[ ! -e /tmp/register && -z $muse_device_key ]] || fail resubmission
  else
    [[ $(</tmp/register) == "$expected" ]] || fail registration
    if [[ $auth == renew ]]; then
      compgen -G "$store/enrollment-*" >/dev/null || fail renew
    else
      [[ -d $store/enrollment ]] || fail enrollment
    fi
  fi
  grep -Fxq "Environment=TS_MUSE_DERP_REGIONS=$regions" "$units/$daemon" || fail regions
  grep -Fxq 'Environment=TS_FORCE_NOISE_443=true' "$units/$daemon" || fail control
  grep -Fxq "Environment=TS_MUSE_DERP_MAP=$muse_region_map" "$units/$daemon" || fail snapshot
  grep -Fxq 'RestrictAddressFamilies=~AF_INET6' "$units/$daemon" || fail families
  [[ -e /tmp/$daemon && $(<"/tmp/$daemon.proxy") == "$exitMode" ]] || fail daemon-proxy
  if [[ $exitMode == ok ]]; then [[ -e /tmp/selected ]] || fail selection
  else [[ ! -e /tmp/selected ]] || fail clearing; fi
  if [[ $route == ssh ]]; then
    [[ ! -e /tmp/$app && ! -e /tmp/mcp-probed && $result == *"host=$dnsName "* ]] || fail ssh-only
    if grep -q 'BindsTo=' "$units/$daemon"; then fail dependency; fi
  else
    [[ -e /tmp/$app && -e /tmp/mcp-probed && $(<"/tmp/$app.proxy") == "$exitMode" ]] || fail app
    grep -Fxq "BindsTo=$app" "$units/$daemon" || fail dependency
    if [[ $route == serve ]]; then
      [[ $result == *"private=https://$dnsName/mcp "* ]] || fail private
    else
      [[ $result == *"upstream=https://$dnsName/mcp unauthenticated_http=401"* ]] || fail public
    fi
  fi
  for role in serve funnel; do
    if [[ $route == "$role" ]]; then [[ -f /tmp/muse-$role-$run.service ]] || fail "missing $role"
    else [[ ! -f /tmp/muse-$role-$run.service ]] || fail "unexpected $role"; fi
  done
  if [[ $rust == installed ]]; then
    [[ -f /tmp/rust-job ]] || fail rust
    grep -q 'event=rust_install_complete$' "$ws/muse-hook-status/install.log" || fail rust_log
  fi
  if [[ $suite == watch ]]; then
    local log=$ws/muse-hook-status/connection.log
    grep -q 'event=ready' "$log" || fail unarmed
    outage=yes
    for tick in 1 2 3; do
      start=$(date +%s%3N)
      rc=0
      (muse_main) >/tmp/output 2>/tmp/error || rc=$?
      elapsed=$(( $(date +%s%3N) - start ))
      if ((elapsed>max)); then max=$elapsed; fi
      ((elapsed < 10000)) || fail budget
      [[ $rc == 2 ]] && grep -q 'focus=tailscale offline' "$status" || fail offline
      if ((tick<3)) && [[ -e /tmp/restarted ]]; then fail premature-restart; fi
    done
    [[ -f /tmp/restarted && $(</tmp/restarted) == "$daemon" ]] || fail auto-restart
    grep -q 'event=offline .*health=control failures=3 action=request' "$log" || fail diagnostic
    grep -q 'event=auto_sent' "$log" || fail submission
    outage=no
    for tick in {1..5}; do
      if (muse_main) >/tmp/output 2>/tmp/error; then break; fi
    done
    grep -q 'event=ready .*action=recovered' "$log" || fail recovery
    grep -qx 'status=ready' "$status" || fail not-ready
    if grep -Eq 'private-value|tskey-|muse-demo|demo.ts.net|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$log"; then fail disclosure; fi
  fi
  if [[ $suite == restart ]]; then
    local target=$app
    [[ $route != ssh ]] || target=$daemon
    [[ ! -e $ws/muse-restart.txt && $(</tmp/restarted) == "$target" ]] || fail restart
    [[ ! -f /tmp/premature ]] || fail premature
    if [[ $exitMode == ok ]]; then [[ -f /tmp/exit-job ]] || fail exit-job
    else [[ ! -f /tmp/exit-job ]] || fail unexpected-exit; fi
  fi
  if grep -Eq 'tskey-|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' "$units"/* "$status"; then fail leaked; fi
  echo "$max" >>/tmp/max
)
profile /case/spec /case/body
if [[ $1 == change ]]; then profile /case/target /case/next; fi
echo "pass $(sort -nr /tmp/max | head -1)"
