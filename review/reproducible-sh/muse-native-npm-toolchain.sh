# Node and npm are system tools here, not input selected by a requester.
muse_dynamic_readable_cli() {
  local p=$1 real mode
  real=$(/usr/bin/timeout --kill-after=0.1s 0.4s /usr/bin/readlink -e -- "$p") || return 1
  [[ -f $real && -r $real && $real =~ ^(/[a-zA-Z0-9_.+@:-]+)+/npm-cli\.js$ ]] || return 1
  mode=$(/usr/bin/stat -c '%a' -- "$real") || return 1
  [[ $mode =~ ^[0-7]{3,4}$ ]] && (( (8#$mode & 0002) == 0 )) || return 1
  printf "%s\n" "$real"
}
muse_dynamic_npm_candidates() {
  local node=$1 p real missing=yes
  shift
  while (( $# )); do
    p=$1; shift
    [[ -e $p || -L $p ]] || continue
    missing=no
    if real=$(muse_dynamic_readable_cli "$p" 2>/dev/null); then
      printf 'cli\t%s\t%s\n' "$node" "$real"; return 0
    fi
  done
  [[ $missing == yes ]] && return 68
  return 69
}
muse_dynamic_npm_toolchain() {
  local node npm p rc=68 seen=()
  if ! node=$(muse_auto_real_program /usr/bin/node); then
    printf 'node_entry_unavailable: /usr/bin/node missing, non-executable, or world-writable\n' >&2
    return 67
  fi
  if npm=$(muse_dynamic_npm_candidates "$node" /opt/hatch-image/bin/npm /opt/hatch-image/lib/node_modules/npm/bin/npm-cli.js \
    /opt/hatch-image/share/nodejs/npm/bin/npm-cli.js /usr/bin/npm /usr/share/nodejs/npm/bin/npm-cli.js \
    /usr/lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm /usr/local/lib/node_modules/npm/bin/npm-cli.js); then
    printf "%s\n" "$npm"; return 0
  else rc=$?; fi
  for p in /opt/hatch-image/bin/npm /usr/bin/npm /usr/local/bin/npm; do
    [[ -e $p || -L $p ]] || continue
    rc=69
    seen+=("$p")
    # A trusted standard launcher is also supported. Never execute a rejected path.
    if muse_auto_real_program "$p" >/dev/null 2>&1; then
      printf 'launcher\t%s\t%s\n' "$node" "$p"; return 0
    fi
  done
  if (( rc == 68 )); then
    printf 'npm_entry_unavailable: no npm candidate found in standard or /opt/hatch-image paths\n' >&2
  else
    printf 'npm_entry_untrusted: candidate(s) failed trust/readability check (%s)\n' "${seen[*]:-cli_candidate}" >&2
  fi
  return "$rc"
}
