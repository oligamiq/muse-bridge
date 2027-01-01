# The sanitized launcher supplies only allowlisted caller settings on fd 3.
muse_fetch_poll() (
  set +x
  local -A cfg=()
  local key dir=/run/muse-public-download-$muse_auto_generation
  if [[ ${1-app} != permissions && -n ${cache-} && ( ${cached-no} == yes || ${1-app} == tailscale ) ]]; then dir=$cache/downloads; fi
  local -a flags=(--tls-min-v1.2)
  [[ ${#muse_egress_input[@]} -gt 0 && ${muse_egress_input[-1]} == end ]] || return 1
  muse_egress_read || return 1
  [[ -d $dir ]] || /usr/bin/mkdir -m 755 -- "$dir" || return 1
  [[ ! -L $dir && $(/usr/bin/stat -c %u:%a "$dir") =~ ^$EUID:2?755$ ]] || return 1
  exec 8<"$dir" || return 1
  /usr/bin/flock -nx 8 || { printf 'busy\n'; return; }
  cfg[HTTPS_PROXY]=${cfg[HTTPS_PROXY]:-${cfg[ALL_PROXY]:-${cfg[HTTP_PROXY]-}}}
  if [[ ! ${cfg[HTTPS_PROXY]} =~ ^https?://[^[:space:]]+$ ]]; then
    if [[ ${1-app} == app && ${cached-no} == yes && -f $dir/desktop.mcpb ]]; then
      /usr/bin/timeout -k 0.1s 5.5s /usr/bin/node --input-type=module - "$dir" app offline <<< "$muse_poll_js"
    else printf 'missing_proxy\n'; fi
    return
  fi
  [[ ${cfg[HTTPS_PROXY]} != *[[:cntrl:]]* ]] || return 1
  cfg[SSL_CERT_FILE]=${cfg[CURL_CA_BUNDLE]:-${cfg[SSL_CERT_FILE]-}}
  [[ -z ${cfg[SSL_CERT_FILE]} ]] || flags+=(--use-openssl-ca)
  for key in HTTPS_PROXY HTTP_PROXY NO_PROXY SSL_CERT_FILE NODE_EXTRA_CA_CERTS NODE_USE_SYSTEM_CA; do
    [[ -z ${cfg[$key]-} ]] || export "$key=${cfg[$key]}"
  done
  export NODE_USE_ENV_PROXY=1
  if [[ ${1-} == permissions ]]; then
    shift
    /usr/bin/timeout -k 0.1s 1.4s /usr/bin/node "${flags[@]}" "$@"
    return
  fi
  /usr/bin/timeout -k 0.1s 5.5s /usr/bin/node "${flags[@]}" --input-type=module - "$dir" "${1-app}" <<< "$muse_poll_js"
)

muse_download_ready() {
  local result
  result=$(muse_fetch_poll "${1-app}" 2>/dev/null) || result=download_interrupted
  case $result in
    verified|verified_reused|verified_downloaded)
      if [[ -n ${cache-} ]]; then muse_install_note "${1-app}_$result" || :; fi
      return 0 ;;
    busy|*'reason=budget'|*'reason=partial') muse_auto_note downloading "$result" ;;
    *) muse_auto_note download_failed "${result:-download_interrupted}" ;;
  esac
  return 1
}
