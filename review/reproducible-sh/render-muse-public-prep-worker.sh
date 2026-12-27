#!/usr/bin/env bash
# Emit a nonsecret long-running worker; no network, service, or caller key is handled here.
set -euo pipefail
[[ $# == 0 || ( $# == 1 && $1 =~ ^[a-f0-9]{32}$ ) ]] || exit 2
root=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
source_dir=$root/../../closed-mcp-proxy-systemd
manifest=$source_dir/package.json
lock=$source_dir/package-lock.json
[[ -f $manifest && -f $lock ]] || exit 2
bash "$root/prepare-muse-npm-cache.sh" --plan "$manifest" "$lock" >/dev/null || exit 2
printf '%s\n' 'set -euo pipefail' 'umask 077' 'export LC_ALL=C'
printf 'readonly manifest_data=%q\nreadonly lock_data=%q\nreadonly cache_script=%q\nreadonly asset_script=%q\n' \
  "$(/usr/bin/base64 -w0 -- "$manifest")" "$(/usr/bin/base64 -w0 -- "$lock")" \
  "$(<"$root/prepare-muse-npm-cache.sh")" "$(<"$root/stage-muse-fixed-assets.sh")"
cat <<'MUSE_PUBLIC_WORKER'
[[ $# -ge 1 && $# -le 4 && $1 == /*/workspace && -d $1 && ! -L $1 &&
  $(/usr/bin/realpath -e -- "$1") == "$1" ]] || { printf 'public_input_scope_failed workspace=%s\n' "${1-}" >&2; exit 61; }
workspace=$1
cred=${4-}
npmrc= extra=
if [[ -n $cred ]]; then
  [[ $cred =~ ^/run/credentials/muse-(public-prep|m-pc-prep)-[a-f0-9]{32}\.service$ ]] || exit 67
  npmrc=$cred/m-pc-egress_npmrc
  [[ -r $npmrc && -s $cred/m-pc-egress_node.env ]] || exit 67
  [[ ! -e $cred/m-pc-egress_extra ]] || extra=$cred/m-pc-egress_extra
fi
[[ ! -e $workspace/m-pc && ! -L $workspace/m-pc ]] || { printf 'existing_bundle_present path=%s\n' "$workspace/m-pc" >&2; exit 62; }
scratch=$(/usr/bin/mktemp -d -- "$workspace/.muse-public-prepare.XXXXXXXX") || { printf 'scratch_mktemp_failed workspace=%s\n' "$workspace" >&2; exit 63; }
trap '/usr/bin/rm -rf -- "$scratch"' EXIT
mkdir -m 700 -- "$scratch/workspace"
printf '%s' "$manifest_data" | /usr/bin/base64 -d > "$scratch/package.json"
printf '%s' "$lock_data" | /usr/bin/base64 -d > "$scratch/package-lock.json"
printf '%s\n' "$cache_script" > "$scratch/prepare-npm.sh"
printf '%s\n' "$asset_script" > "$scratch/prepare-assets.sh"

MUSE_PUBLIC_WORKER
if (( $# )); then
  printf 'export MUSE_PUBLIC_FILES=/run/muse-public-download-%s\n' "$1"
  cat <<'MUSE_PUBLIC_WORKER'
for asset in desktop.mcpb cloudflared; do
  if [[ $asset == cloudflared && ${MUSE_SKIP_CONNECTOR-no} == yes ]]; then continue; fi
  /usr/bin/install -m 600 -- "$MUSE_PUBLIC_FILES/$asset" "$scratch/$asset" || exit 64
done
MUSE_PUBLIC_WORKER
else
cat <<'MUSE_PUBLIC_WORKER'
node_flags=(--tls-min-v1.2)
node_env=(NODE_USE_ENV_PROXY=1)
if [[ -n $cred ]]; then
  node_flags+=("--env-file=$cred/m-pc-egress_node.env")
  if [[ -f $cred/m-pc-egress_bundle ]]; then
    node_env+=("SSL_CERT_FILE=$cred/m-pc-egress_bundle")
    node_flags+=(--use-openssl-ca)
  fi
  [[ -z $extra ]] || node_env+=("NODE_EXTRA_CA_CERTS=$extra")
  [[ ! -f $cred/m-pc-egress_system ]] || node_env+=(NODE_USE_SYSTEM_CA=1)
fi
/usr/bin/env "${node_env[@]}" /usr/bin/node "${node_flags[@]}" --input-type=module - "$scratch" <<'MUSE_NODE_FETCH'
MUSE_PUBLIC_WORKER
cat -- "$root/muse-fetch-release.js"
cat <<'MUSE_PUBLIC_WORKER'
MUSE_NODE_FETCH
MUSE_PUBLIC_WORKER
fi
cat <<'MUSE_PUBLIC_WORKER'
project=$scratch/workspace/m-pc
/usr/bin/bash "$scratch/prepare-npm.sh" --prepare "$scratch/package.json" "$scratch/package-lock.json" "$project" "${2-}" "${3-}" "$npmrc" "$extra"
if [[ ${MUSE_SKIP_CONNECTOR-no} == yes ]]; then
  /usr/bin/bash "$scratch/prepare-assets.sh" "$project" "$scratch/desktop.mcpb" none
else
  /usr/bin/bash "$scratch/prepare-assets.sh" "$project" "$scratch/desktop.mcpb" "$scratch/cloudflared"
fi
/usr/bin/mv -T --no-clobber -- "$project" "$workspace/m-pc" || { printf 'publish_mv_failed target=%s\n' "$workspace/m-pc" >&2; exit 66; }
[[ ! -e $project ]] || { printf 'publish_leftover_project path=%s\n' "$project" >&2; exit 66; }
printf 'muse_public_inputs_prepared\n'
MUSE_PUBLIC_WORKER
