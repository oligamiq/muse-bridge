# Drain the private pipe before any manager calls. Keep values shell-local.
declare -a muse_egress_input=()
if [[ ${MUSE_EGRESS_FD-} == 3 ]]; then
  mapfile -d '' -t muse_egress_input <&3
  exec 3<&-
  unset MUSE_EGRESS_FD
fi

muse_egress_read() {
  local row key
  for row in "${muse_egress_input[@]}"; do
    key=${row%%=*}
    case $key in
      HTTP_PROXY|HTTPS_PROXY|ALL_PROXY|NO_PROXY|NODE_EXTRA_CA_CERTS|SSL_CERT_FILE|CURL_CA_BUNDLE|NODE_USE_SYSTEM_CA)
        cfg[$key]=${row#*=} ;;
      http_proxy|https_proxy|all_proxy|no_proxy)
        key=${key^^}
        [[ ${cfg[$key]+set} ]] || cfg[$key]=${row#*=} ;;
    esac
  done
}
