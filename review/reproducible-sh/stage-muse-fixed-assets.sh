#!/usr/bin/env bash
# Materialize only the two already-pinned public assets. No network and no service starts.
set -euo pipefail
umask 077
export LC_ALL=C
fail() { printf 'public_payload_refused=%s\n' "$1" >&2; exit 2; }
[[ $# == 3 ]] || fail arguments
project=$1; desktop=$2; connector=$3
[[ $project =~ ^(/[a-zA-Z0-9_.-]+)+/workspace/m-pc$ && $project/ != */../* &&
   $project/ != */./* && -d $project && ! -L $project &&
   $(/usr/bin/realpath -e -- "$project") == "$project" ]] || fail project
[[ -f $desktop && ! -L $desktop && ( $connector == none || ( -f $connector && ! -L $connector ) ) ]] || fail source_files
[[ ! -e $project/vendor && ! -L $project/vendor ]] || fail no_overwrite
stage=$(/usr/bin/mktemp -d -- "$project/.muse-public-assets.XXXXXXXX") || fail stage
trap '/usr/bin/rm -rf -- "$stage"' EXIT
/usr/bin/install -m 0600 -- "$desktop" "$stage/desktop.mcpb" || fail read_desktop
printf '%s  %s\n' a0bf4019363392f2fa6c0edc4d176334d7f3bc6c6e91e5519cfeb5c693588027 "$stage/desktop.mcpb" |
  /usr/bin/sha256sum --status -c - || fail desktop_release_sha
if [[ $connector != none ]]; then
  /usr/bin/install -m 0600 -- "$connector" "$stage/cloudflared" || fail read_connector
  printf '%s  %s\n' 758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2 "$stage/cloudflared" |
    /usr/bin/sha256sum --status -c - || fail connector_release_sha
fi
# Same archive rules as the verified closed official .mcpb preparation.
/usr/bin/unzip -Z -l "$stage/desktop.mcpb" | /usr/bin/awk '$1 ~ /^l/ {bad=1} END{exit bad}' || fail desktop_archive_links
/usr/bin/unzip -Z -1 "$stage/desktop.mcpb" |
  /usr/bin/awk '/^[\/\\]/ || /(^|\/)\.\.($|\/)/ || /\\/ || /^[A-Za-z]:/ {bad=1} END{exit bad}' || fail desktop_archive_members
/usr/bin/install -d -m 0755 -- "$stage/vendor" "$stage/vendor/desktop" "$stage/vendor/bin"
/usr/bin/unzip -q "$stage/desktop.mcpb" -d "$stage/vendor/desktop" || fail desktop_unpack
[[ -f $stage/vendor/desktop/dist/index.js && -f $stage/vendor/desktop/manifest.json ]] || fail desktop_entry
/usr/bin/jq -e '.version == "0.3.6" and .server.entry_point == "dist/index.js"' "$stage/vendor/desktop/manifest.json" >/dev/null || fail desktop_manifest
# These are published public files, not credentials or installer state.
/usr/bin/chmod -R a+rX,go-w -- "$stage/vendor"
if [[ $connector != none ]]; then /usr/bin/install -m 0755 -- "$stage/cloudflared" "$stage/vendor/bin/cloudflared"; fi
/usr/bin/mv -T --no-clobber -- "$stage/vendor" "$project/vendor" || fail publish
[[ ! -e $stage/vendor ]] || fail no_overwrite
printf 'public_payload_prepared\n'
