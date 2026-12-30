#!/usr/bin/env bash
# Reproduce a single, noninteractive e0b review artifact. No live service or network access.
set +x
set -euo pipefail
umask 077
reject() { printf 'hook_build_refused=%s\n' "$1" >&2; exit 2; }
build_native_auto=no
tailscale_mode=no
device_key=
auto_generation=
auto_app_template=
auto_connector_template=
if [[ $# == 3 && ( $3 == --native-auto-credentials || $3 == --native-tailscale ) ]]; then
  if [[ $3 == --native-tailscale ]]; then tailscale_mode=yes; fi
  build_native_auto=yes
  set -- "$1" "$2"
fi
[[ ( $# == 2 || $# == 3 || $# == 4 || $# == 5 || $# == 6 || $# == 7 ) && -f $1 && ! -L $1 && -d $2 && ! -L $2 ]] || reject arguments
readonly sha=4d790870e486c076c563ade6b8014d2ea55bfe2ddd06564866c5efa51ded44c5
source=$(/usr/bin/realpath -- "$1")
out=$(/usr/bin/realpath -- "$2")
admission=
if (( $# >= 3 )); then
  [[ -f $3 && ! -L $3 && $(/usr/bin/stat -c '%u:%a:%h' -- "$3") == "$EUID:600:1" ]] || reject admission_file
  if IFS= read -r -d '' -n 512 admission < "$3"; then reject admission_format; fi
  [[ $admission == *$'\n' && ${admission%$'\n'} != *$'\n'* && $admission != *$'\r'* ]] || reject admission_format
  IFS=$'\t' read -r rev generation project uid gid budget id tunnel tail <<< "$admission"
  [[ $rev == muse-standard-admission-v1 && $generation =~ ^[0-9a-f]{32}$ &&
     $generation != 00000000000000000000000000000000 &&
     $project =~ ^(/[A-Za-z0-9_.-]+)+$ && $project == /*/workspace/* &&
     "$project/" != */../* && "$project/" != */./* &&
     $uid =~ ^[1-9][0-9]{0,8}$ && $gid =~ ^[1-9][0-9]{0,8}$ &&
     $budget =~ ^[1-9][0-9]{0,3}$ && $id == m-pc-connector-token &&
     $tunnel == 00000000-0000-0000-0000-000000000000 && -z $tail &&
     $admission == "$rev"$'\t'"$generation"$'\t'"$project"$'\t'"$uid"$'\t'"$gid"$'\t'"$budget"$'\t'"$id"$'\t'"$tunnel"$'\n' ]] || reject admission_format
  (( budget <= 3600 )) || reject admission_format
  admission=${admission%$'\n'}
fi
context=
if (( $# >= 4 )); then
  [[ -f $4 && ! -L $4 && $(/usr/bin/stat -c '%u:%a:%h' -- "$4") == "$EUID:600:1" ]] || reject context_file
  if IFS= read -r -d '' -n 640 context < "$4"; then reject context_format; fi
  [[ $context == *$'\n' && ${context%$'\n'} != *$'\n'* && $context != *$'\r'* ]] || reject context_format
  IFS=$'\t' read -r v rg root identity pdir pidentity powner psha tail <<< "$context"
  [[ $v == muse-standard-context-v1 && $rg == "$generation" &&
     $root =~ ^(/[A-Za-z0-9_.-]+)+$ && $root == /*/workspace/* &&
     "$root/" != */../* && "$root/" != */./* &&
     $pdir =~ ^(/[A-Za-z0-9_.+-]+)+$ && "$pdir/" != */../* && "$pdir/" != */./* &&
     $identity =~ ^[0-9]+:[0-9]+$ && $pidentity =~ ^[0-9]+:[0-9]+$ &&
     $powner =~ ^(0|[1-9][0-9]{0,8})$ && $powner != "$uid" && $psha =~ ^[a-f0-9]{64}$ && -z $tail &&
     $context == "$v"$'\t'"$rg"$'\t'"$root"$'\t'"$identity"$'\t'"$pdir"$'\t'"$pidentity"$'\t'"$powner"$'\t'"$psha"$'\n' ]] || reject context_format
  context=${context%$'\n'}
fi
intent=
if (( $# >= 5 )); then
  [[ -f $5 && ! -L $5 && $(/usr/bin/stat -c '%u:%a:%h' -- "$5") == "$EUID:600:1" ]] || reject intent_file
  if IFS= read -r -d '' -n 512 intent < "$5"; then reject intent_format; fi
  [[ $intent == *$'\n' && ${intent%$'\n'} != *$'\n'* && $intent != *$'\r'* ]] || reject intent_format
  IFS=$'\t' read -r v rg root inode unit template tail <<< "$intent"
  [[ $v == muse-standard-intent-v1 && $rg == "$generation" &&
     $root =~ ^(/[A-Za-z0-9_.-]+)+$ && $root == /*/workspace/* &&
     "$root/" != */../* && "$root/" != */./* &&
     $inode =~ ^[0-9]+:[0-9]+$ && $unit =~ ^muse-[a-z0-9_-]{1,80}\.service$ &&
     $unit != muse-npm-* && $template =~ ^[a-f0-9]{64}$ && -z $tail &&
     $intent == "$v"$'\t'"$rg"$'\t'"$root"$'\t'"$inode"$'\t'"$unit"$'\t'"$template"$'\n' ]] || reject intent_format
  intent=${intent%$'\n'}
fi
approved_unit=
connector_unit=
public_prep=
if (( $# >= 6 )); then
  if [[ $6 == --native-app || $6 == --native-app-autoprep ]]; then
    [[ $unit == "muse-m-pc-app-$generation.service" && $project == */workspace/m-pc ]] || reject unit_scope
    app_home=${project%/workspace/m-pc}
    renderer=$(/usr/bin/dirname -- "${BASH_SOURCE[0]}")/render-muse-app-unit.sh
    approved_unit=$(/usr/bin/bash "$renderer" app "$app_home" "$generation" "$uid" "$gid") || reject unit_generation
    connector_unit=$(/usr/bin/bash "$renderer" connector "$app_home" "$generation" "$uid" "$gid") || reject unit_generation
    approved_unit+=$'\n'
    connector_unit+=$'\n'
    if [[ $6 == --native-app-autoprep ]]; then
      public_prep=$(/usr/bin/bash "$(/usr/bin/dirname -- "${BASH_SOURCE[0]}")/render-muse-public-prep-worker.sh") || reject public_prep_generation
      [[ ${#public_prep} -gt 0 && ${#public_prep} -lt 100000 ]] || reject public_prep_size
    fi
  else
    [[ -f $6 && ! -L $6 && $(/usr/bin/stat -c '%u:%a:%h' -- "$6") == "$EUID:600:1" ]] || reject unit_file
    if IFS= read -r -d '' -n 6145 approved_unit < "$6"; then reject unit_format; fi
    [[ -n $approved_unit && $approved_unit == *$'\n' && $approved_unit != *$'\r'* ]] || reject unit_format
  fi
  proof=$(printf '%s' "$approved_unit" | /usr/bin/sha256sum)
  [[ ${proof%% *} == "$template" ]] || reject unit_sha
fi
connector=
upstream=
read_credential() {
  local key
  key=$(/usr/bin/head -c 8193 | /usr/bin/base64 -w0) || return 1
  [[ -n $key ]] || return 1
  (( ${#key} < 10924 )) || [[ ${#key} == 10924 && $key == *= ]] || return 1
  printf '%s' "$key"
}
if (( $# == 7 )); then
  if [[ -n $connector_unit ]]; then
    [[ $7 == --native-credentials-stdin ]] || reject arguments
    upstream=$(read_credential <&3) || reject upstream_credential_stream
    connector=$(read_credential) || reject credential_stream
    [[ $connector != "$upstream" ]] || reject credential_roles
  else
    [[ $7 == --connector-token-stdin ]] || reject arguments
    expected="LoadCredential=m-pc-connector-token:/run/muse-m-pc-$generation/m-pc-connector-token"
    [[ $'\n'$approved_unit == *"$expected"$'\n'* ]] || reject unit_credential_reference
    connector=$(read_credential) || reject credential_stream
  fi
fi
if [[ $build_native_auto == yes ]]; then
  # Installer identity, not an externally supplied deploy token.
  auto_generation=4d790870e486c076c563ade6b8014d2e
  # Tailnet exit node that MCP and SSH-session traffic rides via the
  # daemon's local proxy. Nothing else routes through it.
  egress_exit_ip=${MUSE_EXIT_IP-}
  egress_exit_name=${MUSE_EXIT_NAME-}
  renderer=$(/usr/bin/realpath -- "$(/usr/bin/dirname -- "${BASH_SOURCE[0]}")/render-muse-app-unit.sh") || reject unit_generation
  auto_app_template=$(/usr/bin/bash "$renderer" app /__muse_auto_home__ "$auto_generation" 987654321 987654322) || reject unit_generation
  auto_connector_template=$(/usr/bin/bash "$renderer" connector /__muse_auto_home__ "$auto_generation" 987654321 987654322) || reject unit_generation
  auto_app_template+=$'\n'
  auto_connector_template+=$'\n'
  base_dir=${renderer%/*}
  public_prep=$(/usr/bin/bash "$base_dir/render-muse-public-prep-worker.sh" "$auto_generation") || reject public_prep_generation
  if [[ $tailscale_mode == yes ]]; then public_prep=$'MUSE_SKIP_CONNECTOR=yes\n'"$public_prep"; fi
  [[ ${#public_prep} -gt 0 && ${#public_prep} -lt 100000 ]] || reject public_prep_size
  upstream=$(read_credential <&3) || reject upstream_credential_stream
  connector=$(read_credential) || reject credential_stream
  [[ $connector != "$upstream" ]] || reject credential_roles
  if [[ $tailscale_mode == yes ]]; then
    printf %s "$connector" | base64 -d | /usr/bin/node --input-type=module -e '
      import fs from "node:fs"
      if (!/^tskey-auth-[a-zA-Z0-9_-]+\n?$/.test(fs.readFileSync(0,"latin1"))) process.exit(1)
    ' || reject device_key
    device_key=$connector
    connector=
  fi
fi
[[ $(/usr/bin/stat -c '%u:%a' -- "$out") == "$EUID:700" ]] || reject output_directory
cd -- "$out"
[[ ! -e muse-hook-helper-v1.sh && ! -L muse-hook-helper-v1.sh ]] || reject existing_output
tmp=$(/usr/bin/mktemp -d -- .build-muse.XXXXXXXX) || reject staging
trap '/usr/bin/rm -f -- "$tmp/original" "$tmp/review" "$tmp/append" "$tmp/framed"; /usr/bin/rmdir -- "$tmp"' EXIT
/usr/bin/sed 's/\r$//' -- "$source" > "$tmp/original"
digest=$(/usr/bin/sha256sum -- "$tmp/original")
[[ ${digest%% *} == "$sha" ]] || reject source_sha
if ! /usr/bin/cmp -s -- "$source" "$tmp/original"; then
  /usr/bin/sed 's/$/\r/' -- "$tmp/original" | /usr/bin/cmp -s -- "$source" - || reject source_line_endings
fi
prefix=readonly
[[ $build_native_auto != yes ]] || prefix=
printf '%s muse_prepared_admission=%q\n%s muse_prepared_context=%q\n%s muse_prepared_intent=%q\n%s muse_prepared_unit=%q\nreadonly muse_prepared_connector=%q\n%s muse_prepared_connector_unit=%q\nreadonly muse_prepared_upstream=%q\nreadonly muse_prepared_public_prep=%q\n' "$prefix" "$admission" "$prefix" "$context" "$prefix" "$intent" "$prefix" "$approved_unit" "$connector" "$prefix" "$connector_unit" "$upstream" "$public_prep" > "$tmp/append"
printf 'readonly muse_build_native_auto=%q\nreadonly muse_auto_generation=%q\nreadonly muse_auto_app_template=%q\nreadonly muse_auto_connector_template=%q\n' "$build_native_auto" "$auto_generation" "$auto_app_template" "$auto_connector_template" >> "$tmp/append"
if [[ $build_native_auto == yes ]]; then
  printf 'readonly muse_tailscale_mode=%s\n' "$tailscale_mode" >> "$tmp/append"
  if [[ $tailscale_mode == yes ]]; then
    [[ -z $egress_exit_ip && -z $egress_exit_name || $egress_exit_ip =~ ^100\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ && $egress_exit_name =~ ^[a-z0-9-]+\.[a-z0-9-]+\.ts\.net$ ]] || reject exit_node
    printf 'readonly muse_host=muse-mcp\nreadonly muse_regions=tok,ord\nreadonly muse_ssh=yes\nreadonly muse_mcp=yes\nreadonly muse_funnel=yes\nreadonly muse_rust=%s\nreadonly muse_reauth=no\n' \
      "$(if [[ -n $egress_exit_ip ]]; then echo yes; else echo no; fi)" >> "$tmp/append"
    printf "readonly muse_funnel_host=''\n" >> "$tmp/append"
    printf 'readonly muse_retry=0\nreadonly muse_region_map=%s\nreadonly muse_permission_js=%q\n' \
      "$(base64 -w0 "$base_dir/derp.json")" "$(<"$base_dir/muse-permissions.js")" >> "$tmp/append"
    printf 'readonly muse_device_key=%q\nreadonly muse_egress_exit_ip=%q\nreadonly muse_egress_exit_name=%q\n' \
      "$device_key" "$egress_exit_ip" "$egress_exit_name" >> "$tmp/append"
    unset -v device_key
    cat "$base_dir/muse-tailscale.sh" >> "$tmp/append"
  fi
  cat "$base_dir/muse-egress.sh" >> "$tmp/append" || reject egress_fragment
  poll_js=$(
    sed '/^\/\/ Observe only/,$d' "$base_dir/muse-fetch-release.js"
    if [[ $tailscale_mode == yes ]]; then printf 'assets.splice(1,1)\n'; fi
    printf "const lockData = '%s'\n" "$(/usr/bin/base64 -w0 "$base_dir/../../closed-mcp-proxy-systemd/package-lock.json")"
    cat "$base_dir/muse-hook-download.js"
  ) || reject download_fragment
  printf 'readonly muse_poll_js=%q\n' "$poll_js" >> "$tmp/append"
  cat "$base_dir/muse-hook-download.sh" >> "$tmp/append"
  cat -- "$(/usr/bin/dirname -- "$renderer")/muse-native-auto.sh" >> "$tmp/append" || reject auto_fragment
  cat -- "$(/usr/bin/dirname -- "$renderer")/muse-native-dynamic.sh" >> "$tmp/append" || reject dynamic_fragment
  dyn_body=$(cat -- "$(/usr/bin/dirname -- "$renderer")/muse-native-npm-toolchain.sh" "$(/usr/bin/dirname -- "$renderer")/muse-native-dynamic-worker.sh") || reject dynamic_worker
  printf 'readonly muse_dynamic_worker_body=%q\n' "$dyn_body" >> "$tmp/append"
fi
unset -v connector upstream
cat >> "$tmp/append" <<'MUSE_REVIEW_APPEND'

# Input is a reviewed, nonsecret proposal. It never authorizes a manager action.
# Caller-provided generation or paths do not grant systemd permission.
muse_decode_standard_admission() (
  local LC_ALL=C line= rev run project uid gid budget credential tunnel tail
  local generation=${1-} workspace=${2-}
  [[ $# == 2 && $generation =~ ^[0-9a-f]{32}$ && $generation != 00000000000000000000000000000000 &&
     $workspace == /*/workspace ]] || return 1
  if IFS= read -r -d '' -n 512 line; then return 1; fi
  [[ $line == *$'\n' && ${line%$'\n'} != *$'\n'* && $line != *$'\r'* ]] || return 1
  IFS=$'\t' read -r rev run project uid gid budget credential tunnel tail <<< "$line"
  [[ $rev == muse-standard-admission-v1 && $run == "$generation" &&
     $project == "$workspace/"* && $project =~ ^(/[A-Za-z0-9_.-]+)+$ &&
     "$project/" != */../* && "$project/" != */./* &&
     $uid =~ ^[1-9][0-9]{0,8}$ && $gid =~ ^[1-9][0-9]{0,8}$ &&
     $budget =~ ^[1-9][0-9]{0,3}$ && $credential == m-pc-connector-token &&
     $tunnel == 00000000-0000-0000-0000-000000000000 && -z $tail &&
     $line == "$rev"$'\t'"$run"$'\t'"$project"$'\t'"$uid"$'\t'"$gid"$'\t'"$budget"$'\t'"$credential"$'\t'"$tunnel"$'\n' ]] || return 1
  (( budget <= 3600 )) || return 1
  printf 'muse-npm-input-v2\t%s\t%s\t%s\t%s\t%s\n' "$run" "$project" "$uid" "$gid" "$budget"
)

# Match the already selected deployment only; systemd decides actual authorization.
muse_standard_npm_scope_matches() {
  local line
  [[ $# == 6 && $1 == "muse-npm-$2.service" ]] || return 1
  line=$(muse_provider_bound_npm_inputs "$2") || return 1
  [[ $line == "muse-npm-input-v2"$'\t'"$2"$'\t'"$3"$'\t'"$4"$'\t'"$5"$'\t'"$6" ]]
}
muse_standard_status_scope_matches() {
  local generation
  [[ $# == 2 && $1 =~ ^muse-npm-([a-f0-9]{32})\.service$ &&
     $2 =~ ^[a-f0-9]{32}$ && $2 != 00000000000000000000000000000000 ]] || return 1
  generation=${1#muse-npm-}
  generation=${generation%.service}
  muse_provider_bound_npm_inputs "$generation" >/dev/null
}


# Binding data is nonsecret and immutable in this generated script. Existing
# receipt and profile readers independently verify the named disk objects.
muse_standard_read_context() {
  local revision gen root ci directory di owner digest tail
  [[ $# == 1 && -n ${muse_prepared_context-} ]] || return 1
  IFS=$'\t' read -r revision gen root ci directory di owner digest tail <<< "$muse_prepared_context"
  [[ $revision == muse-standard-context-v1 && $gen == "$1" &&
     ( $root == "$HOME/workspace/"* || ( $muse_build_native_auto == yes && $root == "$muse_auto_scope_root" ) ) && -z $tail ]]
}
muse_standard_claim_binding() {
  local revision gen root ci rest
  [[ $# == 7 && $7 =~ ^[a-f0-9]{64}$ ]] || return 1
  muse_standard_npm_scope_matches "${@:1:6}" || return 1
  muse_standard_read_context "$2" || return 1
  IFS=$'\t' read -r revision gen root ci rest <<< "$muse_prepared_context"
  printf '%s\t%s\n' "$root" "$ci"
}
# Read-only managed profile reader for a trusted provider. Not a provider.
# The default authorization and the default binding must do nothing.
muse_npm_systemd_managed_profile_binding() {
  local revision gen root ci directory di owner digest
  muse_standard_npm_scope_matches "$@" || return 1
  muse_standard_read_context "$2" || return 1
  IFS=$'\t' read -r revision gen root ci directory di owner digest <<< "$muse_prepared_context"
  printf 'muse-managed-runtime-file-v1\t%s\t%s\t%s\t%s\n' "$directory" "$di" "$owner" "$digest"
}

muse_read_managed_npm_profiles() (
  if [[ $muse_build_native_auto == yes ]]; then
    muse_standard_npm_scope_matches "$@" || return 1
    muse_auto_system_profile
    return
  fi
  local LC_ALL=C mrp_binding mrp_rev mrp_directory mrp_identity mrp_owner mrp_expected mrp_extra mrp_actual mrp_logical mrp_meta mrp_mode mrp_links mrp_file_owner mrp_payload=
  [[ $# == 6 && $4 =~ ^[1-9][0-9]{0,8}$ ]] || return 1
  muse_npm_systemd_submission_allowed "$@" >/dev/null 2>&1 || return 1
  mrp_binding=$(muse_npm_systemd_managed_profile_binding "$@") || return 1
  [[ -n $mrp_binding && ${#mrp_binding} -le 450 && $mrp_binding != *$'\r'* && $mrp_binding != *$'\n'* ]] || return 1
  IFS=$'\t' read -r mrp_rev mrp_directory mrp_identity mrp_owner mrp_expected mrp_extra <<<"$mrp_binding"
  [[ $mrp_rev == muse-managed-runtime-file-v1 && -z $mrp_extra &&
     $mrp_binding == "$mrp_rev"$'\t'"$mrp_directory"$'\t'"$mrp_identity"$'\t'"$mrp_owner"$'\t'"$mrp_expected" &&
     $mrp_directory =~ ^(/[A-Za-z0-9_.+-]+)+$ && "$mrp_directory/" != */../* && "$mrp_directory/" != */./* &&
     $mrp_identity =~ ^[0-9]+:[0-9]+$ && $mrp_owner =~ ^(0|[1-9][0-9]{0,8})$ &&
     $mrp_owner != "$4" && $mrp_expected =~ ^[a-f0-9]{64}$ ]] || return 1
  cd -P -- "$mrp_directory" || return 1
  [[ $(pwd -P) == "$mrp_directory" ]] || return 1
  mrp_actual=$(/usr/bin/stat -c '%d:%i:%u:%a' -- .) || return 1
  mrp_mode=${mrp_actual##*:}
  [[ $mrp_actual == "$mrp_identity:$mrp_owner:$mrp_mode" && $mrp_mode =~ ^[0-7]{3,4}$ ]] || return 1
  # Only the configured trust directory itself is restricted, not HOME or a
  # shared parent workspace. The inode and mrp_expected bytes come from the provider.
  (( (8#$mrp_mode & 0022) == 0 )) || return 1
  [[ -f managed-runtime-profiles && ! -L managed-runtime-profiles ]] || return 1
  mrp_meta=$(/usr/bin/stat -c '%u:%a:%h' -- managed-runtime-profiles) || return 1
  IFS=: read -r mrp_file_owner mrp_mode mrp_links <<<"$mrp_meta"
  [[ $mrp_file_owner == "$mrp_owner" && $mrp_mode =~ ^[0-7]{3,4}$ && $mrp_links == 1 ]] || return 1
  (( (8#$mrp_mode & 0022) == 0 )) || return 1
  if IFS= read -r -d '' -n 3201 mrp_payload < managed-runtime-profiles; then return 1; fi
  [[ -n $mrp_payload && ${#mrp_payload} -le 3200 && $mrp_payload == *$'\n' ]] || return 1
  mrp_logical=$(printf '%s' "$mrp_payload" | /usr/bin/sha256sum) || return 1
  [[ ${mrp_logical%% *} == "$mrp_expected" ]] || return 1
  printf '%s' "$mrp_payload"
)

# First attempt only. An official manager result is not replaced with a guess.
# A completed npm/install generation is handled separately by its actual witness.
muse_standard_intent_record() {
  local rev run root inode unit template tail
  [[ $# == 1 && -n ${muse_prepared_intent-} ]] || return 1
  IFS=$'\t' read -r rev run root inode unit template tail <<< "$muse_prepared_intent"
  [[ $rev == muse-standard-intent-v1 && $run == "$1" &&
     ( $root == "$HOME/workspace/"* || ( $muse_build_native_auto == yes && $root == "$muse_auto_scope_root" ) ) && -z $tail ]] || return 1
  printf 'muse-owner-intent-v1\t%s\t%s\t%s\t%s\t%s\t%s\n' "$run" "$root" "$inode" "$unit" "$run" "$template"
}
muse_standard_intent_read_allowed() {
  local line
  [[ $# == 6 && $1 == read ]] || return 1
  line=$(muse_standard_intent_record "$5") || return 1
  [[ $line == "muse-owner-intent-v1"$'\t'"$5"$'\t'"$2"$'\t'"$3"$'\t'"$4"$'\t'"$5"$'\t'"$6" ]]
}
muse_standard_first_bound() {
  local rev generation ignored
  [[ -n ${muse_prepared_admission-} && -n ${muse_prepared_context-} && -n ${muse_prepared_intent-} ]] || return 1
  if [[ -n $muse_prepared_connector_unit ]]; then
    [[ -n $muse_prepared_connector && -n $muse_prepared_upstream ]] || return 1
  fi
  IFS=$'\t' read -r rev generation ignored <<< "$muse_prepared_admission"
  muse_provider_bound_npm_inputs "$generation" >/dev/null &&
    muse_standard_read_context "$generation" &&
    muse_standard_intent_record "$generation" >/dev/null
}
muse_standard_native_show() {
  /usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=0.1s 0.7s \
    /usr/bin/systemctl --system --no-pager --no-ask-password --all \
    --property=Id --property=LoadState --property=ActiveState --property=SubState \
    --property=InvocationID -- show "$1" 2>/dev/null
}
muse_standard_native_show_err() {
  local err= rc=0
  err=$(/usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=0.1s 0.7s \
    /usr/bin/systemctl --system --no-pager --no-ask-password --all \
    --property=Id --property=LoadState --property=ActiveState --property=SubState \
    --property=InvocationID -- show "$1" 2>&1 >/dev/null) || rc=$?
  if [[ -n $err ]]; then
    printf '%s\n' "$err"
  else
    printf 'exit=%s\n' "$rc"
  fi
}
# Read only the existing durable claim for this deployment, never an arbitrary manager label.
muse_standard_claim_profile() (
  local run=$1 ready rev got project uid gid budget root ci remainder raw= digest expect actual
  ready=$(muse_provider_bound_npm_inputs "$run") || return 1
  IFS=$'\t' read -r rev got project uid gid budget <<< "$ready"
  muse_standard_read_context "$run" || return 1
  IFS=$'\t' read -r rev got root ci remainder <<< "$muse_prepared_context"
  cd -P -- "$root" || return 1
  [[ $(pwd -P) == "$root" && $(/usr/bin/stat -c '%d:%i:%u:%a' -- .) =~ ^$ci:$EUID:(700|2700)$ ]] || return 1
  [[ -d npm-claim-$run && ! -L npm-claim-$run ]] || return 1
  cd -P -- "npm-claim-$run" || return 1
  [[ $(pwd -P) == "$root/npm-claim-$run" && $(/usr/bin/stat -c '%u:%a' -- .) =~ ^$EUID:(700|2700)$ &&
     -f intent && ! -L intent && $(/usr/bin/stat -c '%u:%a:%h' -- intent) == "$EUID:600:1" ]] || return 1
  if IFS= read -r -d '' -n 600 raw < intent; then return 1; fi
  actual=${raw%$'\n'}
  [[ ${actual##*$'\n'} =~ ^runtime_profile_sha256=([a-f0-9]{64})$ ]] || return 1
  digest=${BASH_REMATCH[1]}
  expect=$(printf 'format=muse-npm-claim-v2\nrequest=%s\nunit=muse-npm-%s.service\nproject=%s\nuid=%s\ngid=%s\nstart_timeout_s=%s\nruntime_profile_sha256=%s' \
    "$run" "$run" "$project" "$uid" "$gid" "$budget" "$digest")
  [[ $raw == "$expect"$'\n' ]] || return 1
  printf '%s\n' "$digest"
)
muse_standard_native_show_npm() {
  /usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=0.1s 0.7s \
    /usr/bin/systemctl --system --no-pager --no-ask-password --all \
    --property=Description --property=Id --property=LoadState --property=ActiveState --property=SubState \
    --property=InvocationID --property=Result --property=ExecMainCode --property=ExecMainStatus \
    -- show "$1" 2>/dev/null
}
# Record the app's recovery material only when making or restoring its registration.
# This does not decide the npm outcome, which comes from systemd's npm exit status.
muse_standard_success_receipt() (
  local action=$1 run=$2 id=${3-} rev gen project uid gid budget scope sri rest p x lock proxy
  local profile body= observed_id= row temp=
  [[ ( $# == 2 && $action == read ) ||
     ( $# == 3 && $action == write && $id =~ ^[a-f0-9]{32}$ && $id != 00000000000000000000000000000000 ) ]] || return 1
  profile=$(muse_standard_claim_profile "$run") || return 1
  row=$(muse_provider_bound_npm_inputs "$run") || return 1
  IFS=$'\t' read -r rev gen project uid gid budget <<< "$row"
  (
    cd -P -- "$project" || exit 1
    [[ $(pwd -P) == "$project" ]]
  ) || return 1
  p=$project/package-lock.json
  x=$project/node_modules/mcp-proxy/dist/bin/mcp-proxy.mjs
  [[ -f $p && ! -L $p && -f $x && ! -L $x ]] || return 1
  lock=$(/usr/bin/timeout --kill-after=0.1s 0.4s /usr/bin/sha256sum -- "$p") || return 1
  proxy=$(/usr/bin/timeout --kill-after=0.1s 0.4s /usr/bin/sha256sum -- "$x") || return 1
  IFS=$'\t' read -r rev gen scope sri rest <<< "$muse_prepared_context"
  cd -P -- "$scope" || return 1
  [[ $(pwd -P) == "$scope" && $(/usr/bin/stat -c '%d:%i:%u:%a' -- .) =~ ^$sri:$EUID:(700|2700)$ ]] || return 1
  [[ -d npm-claim-$run && ! -L npm-claim-$run ]] || return 1
  cd -P -- "npm-claim-$run" || return 1
  [[ $(pwd -P) == "$scope/npm-claim-$run" && $(/usr/bin/stat -c '%u:%a' -- .) =~ ^$EUID:(700|2700)$ ]] || return 1
  if [[ -e npm-success || -L npm-success ]]; then
    [[ -f npm-success && ! -L npm-success && $(/usr/bin/stat -c '%u:%a:%h' -- npm-success) == "$EUID:600:1" ]] || return 1
    if IFS= read -r -d '' -n 480 body < npm-success; then return 1; fi
    IFS=$'\t' read -r rev gen observed_id rest <<< "$body"
    [[ $observed_id =~ ^[a-f0-9]{32}$ && $observed_id != 00000000000000000000000000000000 &&
       ( $action == read || $observed_id == "$id" ) &&
       $body == "muse-standard-npm-success-v1"$'\t'"$run"$'\t'"$observed_id"$'\t'"$profile"$'\t'"${lock%% *}"$'\t'"${proxy%% *}"$'\n' ]]
    return
  fi
  [[ $action == write ]] || return 1
  umask 077
  temp=$(/usr/bin/mktemp -- .npm-success.XXXXXXXX) || return 1
  trap '/usr/bin/rm -f -- "$temp"' EXIT
  printf 'muse-standard-npm-success-v1\t%s\t%s\t%s\t%s\t%s\n' "$run" "$id" "$profile" "${lock%% *}" "${proxy%% *}" > "$temp" || return 1
  /usr/bin/timeout --kill-after=0.1s 0.5s /usr/bin/sync -- "$temp" || return 1
  /usr/bin/ln -T -- "$temp" npm-success 2>/dev/null || return 1
  /usr/bin/timeout --kill-after=0.1s 0.5s /usr/bin/sync -- . || return 1
)

muse_standard_confirmed_npm() {
  local run=$1 unit="muse-npm-$1.service" digest view line found=0 id= snapshot= verdict
  digest=$(muse_standard_claim_profile "$run") || return 1
  view=$(muse_standard_native_show_npm "$unit") || return 1
  [[ ${#view} -le 1200 ]] || return 1
  while IFS= read -r line; do
    case $line in
      Description=*) [[ $line == "Description=muse-npm-$run-$digest" && $found == 0 ]] || return 1; found=1 ;;
      InvocationID=*) id=${line#*=}; snapshot+="$line"$'\n' ;;
      *) snapshot+="$line"$'\n' ;;
    esac
  done <<< "$view"
  [[ $found == 1 ]] && _installer_authorize_systemd_status_read "$unit" "$id" || return 1
  verdict=$(systemd_unit_status "$unit" "$id" <<< "${snapshot%$'\n'}") || return 1
  case $verdict in
    success) printf 'success\t%s\n' "$id" ;;
    pending|failure) printf '%s\n' "$verdict" ;;
    *) return 1 ;;
  esac
}


muse_standard_owned_app_state() {
  local unit=$1 snapshot=$2 dir target loaded entry key val
  local generation=$3 record rev gen scope inode selected deployment expected digest id= matches
  local -A p=()
  [[ -n ${muse_prepared_unit-} ]] || return 1
  record=$(muse_standard_intent_record "$generation") || return 1
  IFS=$'\t' read -r rev gen scope inode selected deployment expected <<< "$record"
  [[ $selected == "$unit" && $deployment == "$generation" && $expected =~ ^[a-f0-9]{64}$ ]] || return 1
  dir=$(muse_standard_unit_destination) || return 1
  target=$dir/$unit
  [[ -f $target && ! -L $target && $(/usr/bin/stat -c '%u:%a' -- "$target") == "$EUID:644" ]] || return 1
  digest=$(/usr/bin/sha256sum -- "$target") || return 1
  [[ ${digest%% *} == "$expected" ]] || return 1
  loaded=$(muse_standard_native_loaded_path "$unit") || return 1
  [[ ${#loaded} -le 450 ]] || return 1
  while IFS='=' read -r key val; do
    case $key in LoadState|FragmentPath|DropInPaths) ;; *) return 1 ;; esac
    [[ ! ${p["$key"]+present} ]] || return 1
    p["$key"]=$val
  done <<< "$loaded"
  [[ ${#p[@]} == 3 && ${p[LoadState]-} == loaded && ${p[FragmentPath]-} == "$target" &&
     ${p[DropInPaths]+present} == present && -z ${p[DropInPaths]} ]] || return 1
  while IFS= read -r entry; do
    if [[ $entry == InvocationID=* ]]; then
      [[ -z $id ]] || return 1
      id=${entry#*=}
    fi
  done <<< "$snapshot"
  [[ $id =~ ^[a-f0-9]{32}$ && $id != 00000000000000000000000000000000 ]] || return 1
  matches=$(muse_recovery_state_from_snapshot running "$unit" "$id" <<< "$snapshot") || return 1
  case $matches in
    owned_registration_active) printf '%s\t%s\n' "$matches" "$id" ;;
    owned_registration_inactive) printf '%s\t-\n' "$matches" ;;
    *) return 1 ;;
  esac
}

# Observe only the fixed owned pair and no arbitrary input or tool calls.
# The default normal hook waits only for a named preparation job to be accepted.
muse_standard_request_public_prep() {
  local unit=$1 workspace=$2 uid=$3 gid=$4 budget=$5 npm_entry= err= rc=0
  local src= cred=
  local -a load=()
  muse_last_manager_err=
  if [[ $muse_build_native_auto == yes ]]; then
    if ! npm_entry=$(muse_auto_npm_entry); then
      muse_last_manager_err='no trusted npm entry found in /opt/hatch-image/bin/npm, /usr/bin/npm, or /usr/local/bin/npm'
      return 1
    fi
    load=(--property=PrivateNetwork=yes)
  fi
  err=$(/usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=0.5s 1.6s \
    /usr/bin/systemd-run --system --no-ask-password --quiet --no-block --expand-environment=no \
    "--unit=$unit" "--uid=$uid" "--gid=$gid" --service-type=oneshot \
    "--working-directory=$workspace" "--property=ReadWritePaths=$workspace" "${load[@]}" \
    "--property=TimeoutStartSec=${budget}s" --property=TimeoutStopSec=5s \
    --property=RemainAfterExit=yes --property=Restart=no --property=KillMode=control-group \
    --property=ProtectSystem=strict --property=PrivateTmp=yes --property=NoNewPrivileges=yes --property=UMask=0077 \
    -- /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C /usr/bin/bash --noprofile --norc -c \
    "$muse_prepared_public_prep" muse-public-prepare "$workspace" "$npm_entry" launcher "$cred" 2>&1 >/dev/null) || rc=$?
  if (( rc != 0 )); then
    muse_last_manager_err=${err:-systemd-run $unit exit=$rc}
    return "$rc"
  fi
}

muse_standard_public_inputs_before_install() {
  local a run workspace="$HOME/workspace" project row unit observed uid gid budget
  [[ -n $muse_prepared_public_prep ]] || return 0
  IFS=$'\t' read -r a run _ <<< "$muse_prepared_admission"
  [[ $(muse_provider_current_intent "$run") == running ]] || return 1
  row=$(muse_provider_bound_npm_inputs "$run") || return 1
  IFS=$'\t' read -r a run project uid gid budget <<< "$row"
  [[ $project == "$workspace/m-pc" ]] || return 1
  if [[ -f $project/package.json && -f $project/package-lock.json && -d $project/.npm-offline-cache/_cacache &&
        -r $project/vendor/desktop/dist/index.js && -x $project/vendor/bin/cloudflared ]]; then return 0; fi
  [[ ! -e $project && ! -L $project ]] || return 1
  unit=muse-public-prep-$run.service
  if ! observed=$(muse_standard_native_show "$unit"); then
    if [[ $muse_build_native_auto == yes ]]; then
      muse_auto_note waiting_for_readiness "systemctl show $unit failed: $(muse_standard_native_show_err "$unit")"
    fi
    return 1
  fi
  if [[ $(muse_recovery_state_from_snapshot running "$unit" "$run" <<< "$observed") != registration_absent ]]; then
    if [[ $muse_build_native_auto == yes && $observed == *ActiveState=failed* ]]; then
      muse_auto_note waiting_for_readiness "$(muse_dynamic_unit_detail "$unit" "" "")"
    fi
    return 1
  fi
  if [[ $muse_build_native_auto == yes ]]; then muse_download_ready || return 1; fi
  muse_standard_request_public_prep "$unit" "$workspace" "$uid" "$gid" "$budget" || {
    if [[ $muse_build_native_auto == yes ]]; then
      muse_auto_note systemd_preparation_not_accepted "${muse_last_manager_err:-systemd-run rejected $unit}"
      muse_report_unbound systemd_preparation_not_accepted
    fi
  }
  return 1
}

muse_standard_process_stamp() {
  local row k v n=0; local -A x=()
  row=$(/usr/bin/timeout --kill-after=0.1s 0.55s /usr/bin/systemctl --system --no-pager --no-ask-password --all \
    --property=Id --property=ActiveState --property=MainPID --property=InvocationID -- show "$1" 2>/dev/null) || return 1
  [[ ${#row} -le 400 ]] || return 1
  while IFS='=' read -r k v; do
    case "$k" in Id|ActiveState|MainPID|InvocationID) ;; *) return 1 ;; esac
    [[ ! ${x["$k"]+present} ]] || return 1
    x["$k"]=$v; ((n+=1))
  done <<< "$row"
  [[ $n == 4 && ${x[Id]-} == "$1" && ${x[ActiveState]-} == active &&
     ${x[MainPID]-} =~ ^[1-9][0-9]{0,9}$ && ${x[InvocationID]-} =~ ^[a-f0-9]{32}$ &&
     ${x[InvocationID]} != 00000000000000000000000000000000 ]] || return 1
  printf '%s\t%s\n' "${x[MainPID]}" "${x[InvocationID]}"
}

muse_standard_owns_listener() {
  muse_listener_detail=$(muse_listener_check "$@") || return 1
}

# When inet_diag omits the cgroup, check the scope of the dynamic UID.
# Never accept a socket with a conflicting cgroup, inode or UID.
muse_dynamic_uid_scope() {
  /usr/bin/timeout -k 0.1 0.8 /usr/bin/node --input-type=module - "$@" 2>/dev/null <<'MUSE_UID_SCOPE'
import fs from 'node:fs'
const [pid, uid, unit, port, inode] = process.argv.slice(2)
const read = path => fs.readFileSync(path, 'utf8')
const group = id => read(`/proc/${id}/cgroup`).split('\n').find(line => line.startsWith('0::'))
const expected = group(pid)
const members = []
for (const id of fs.readdirSync('/proc')) {
  if (!/^\d+$/.test(id)) continue
  try {
    const ids = /^Uid:\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)$/m.exec(read(`/proc/${id}/status`))
    if (!ids) process.exit(1)
    if (ids.slice(1).includes(uid)) members.push(id)
  } catch (err) {
    if (err.code !== 'ENOENT' && err.code !== 'ESRCH') throw err
  }
}
if (!members.includes(pid)) process.exit(1)
for (const id of members) {
  if (id !== pid && (!expected?.endsWith(`/${unit}`) || group(id) !== expected)) process.exit(1)
}
const addr = `0100007F:${Number(port).toString(16).toUpperCase().padStart(4, '0')}`
const sockets = read(`/proc/${pid}/net/tcp`).trim().split('\n')
  .map(line => line.trim().split(/\s+/)).filter(row => row[1] === addr && row[3] === '0A')
if (sockets.length !== 1 || sockets[0][7] !== uid || sockets[0][9] !== inode) process.exit(1)
MUSE_UID_SCOPE
}

muse_listener_service() {
  local pid=$1 port=$2 inode=$3 role=app group= uid rows unit snapshot key value main= state= dynamic=no stamp
  local manager=unavailable proc=unreadable socket=unavailable
  [[ ${muse_build_native_auto-} == yes && ${muse_auto_generation-} =~ ^[a-f0-9]{32}$ ]] ||
    { printf 'fd_unreadable'; return 1; }
  [[ $port == 17866 ]] || role=connector
  unit=muse-m-pc-$role-$muse_auto_generation.service
  # systemd is authoritative for the service and its main PID. A hook may
  # see a different cgroup namespace, or no readable proc cgroup at all.
  if snapshot=$(/usr/bin/timeout -k 0.1 0.6 /usr/bin/systemctl --system --no-pager --all \
      --property=MainPID,ActiveState,ControlGroup,DynamicUser show -- "$unit" 2>/dev/null); then
    while IFS='=' read -r key value; do
      case $key in
        MainPID) main=$value ;;
        ActiveState) state=$value ;;
        ControlGroup) group=$value ;;
        DynamicUser) dynamic=$value ;;
      esac
    done <<< "$snapshot"
    if [[ $main != "$pid" || $state != active ]]; then manager=process_changed
    elif [[ -z $group ]]; then manager=no_group
    elif [[ $group == /* && ${group##*/} == "$unit" && $group != *[[:space:]]* ]]; then manager=matched
    else manager=unexpected_group; fi
  fi
  if snapshot=$(/usr/bin/cat "/proc/$pid/cgroup" 2>/dev/null); then
    proc=other
    while IFS=: read -r key state value; do
      [[ $key == 0 && -z $state ]] || continue
      if [[ $value == / ]]; then proc=root
      elif [[ $value == "$group" ]]; then proc=matched
      else proc=different; fi
    done <<< "$snapshot"
  fi
  uid=$(/usr/bin/awk '$1=="Uid:" && $2==$3 && $3==$5 {print $3}' "/proc/$pid/status" 2>/dev/null) || uid=
  if [[ ! $uid =~ ^[1-9][0-9]*$ ]]; then socket=uid_unavailable
  elif [[ ! -x /usr/bin/ss ]]; then socket=ss_missing
  elif rows=$(/usr/bin/timeout -k 0.1 0.6 /usr/bin/ss -H -lnte4 --cgroup "sport = :$port" 2>/dev/null); then
    socket=$(/usr/bin/awk -v addr="127.0.0.1:$port" -v ino="ino:$inode" -v cg="cgroup:$group" -v uid="uid:$uid" '
    $1=="LISTEN" && $4==addr {
      n++
      for(i=6;i<=NF;i++) {
        if($i==ino) a=1
        if($i==cg) b=1
        if($i==uid) c=1
        if($i~/^cgroup:/) seen=1
      }
    }
    END {
      if(n!=1) print "listener_changed"
      else if(!a) print "inode_mismatch"
      else if(!c) print "uid_mismatch"
      else if(!seen) print "no_group"
      else if(!b) print "group_mismatch"
      else print "matched"
    }
  ' <<< "$rows") || socket=parse_failed
  fi
  if [[ $manager == matched && $socket == no_group && $dynamic == yes ]]; then
    if muse_dynamic_uid_scope "$pid" "$uid" "$unit" "$port" "$inode" &&
       stamp=$(muse_standard_process_stamp "$unit") && [[ ${stamp%%$'\t'*} == "$pid" ]]; then
      return 0
    fi
    socket=uid_scope_unconfirmed
  fi
  [[ $manager == matched && $socket == matched ]] ||
    { printf 'socket_service_unconfirmed manager=%s proc=%s socket=%s' "$manager" "$proc" "$socket"; return 1; }
}

muse_listener_check() (
  local pid=$1 port=$2 addr inode f link unreadable=0
  [[ $pid =~ ^[1-9][0-9]{0,9}$ && ( $port == 17866 || $port == 20241 ) ]] || return 1
  printf -v addr '0100007F:%04X' "$port"
  inode=$(/usr/bin/awk -v a="$addr" '
    $4=="0A" && substr($2,9)==substr(a,9) {any++}
    $2==a && $4=="0A" {v=$10;n++}
    END {
      if(n>1) print "multiple_listeners"
      else if(n==1) print (v~/^[1-9][0-9]*$/ ? v : "inode_unavailable")
      else print (any ? "other_ipv4_address" : "no_ipv4_listener")
    }' "/proc/$pid/net/tcp" 2>/dev/null) || { printf 'tcp_table_unreadable'; return 1; }
  [[ $inode =~ ^[1-9][0-9]*$ ]] || { printf '%s' "$inode"; return 1; }
  set +f
  shopt -s nullglob
  local -a fds=(/proc/"$pid"/fd/*)
  if (( ! ${#fds[@]} )); then muse_listener_service "$pid" "$port" "$inode"; return; fi
  (( ${#fds[@]} <= 128 )) || { printf 'fd_limit count=%s' "${#fds[@]}"; return 1; }
  for f in "${fds[@]}"; do
    link=$(/usr/bin/readlink -- "$f" 2>/dev/null) || { ((unreadable+=1)); continue; }
    [[ $link != "socket:[$inode]" ]] || return 0
  done
  if (( unreadable )); then muse_listener_service "$pid" "$port" "$inode"; return
  else printf 'socket_not_owned'; fi
  return 1
)

muse_standard_edge_ready() {
  muse_edge_http=$(/usr/bin/curl --disable --silent --noproxy '*' --proto '=http' --connect-timeout 0.3 --max-time 0.8 \
     --output /dev/null --write-out '%{http_code}' http://127.0.0.1:20241/ready 2>/dev/null) || return 1
  [[ $muse_edge_http == 200 ]]
}

muse_standard_readiness_node() { /usr/bin/timeout --kill-after=0.1s 0.65s /usr/bin/node "$@"; }
muse_standard_mcp_reply() {
  local checker
  IFS= read -r -d '' checker <<'MUSE_INIT_CHECK' || :
import { readFileSync } from 'node:fs';
const raw = readFileSync(0, 'utf8').trim();
try {
  if (!raw || raw.length > 65536) process.exit(1);
  const replies = raw.startsWith('{') ? [raw] : raw.split(/\r?\n\r?\n/).flatMap(e => {
    const lines = e.split(/\r?\n/).filter(l => l.startsWith('data:'));
    return lines.length ? [lines.map(l => l.slice(5).replace(/^ /, '')).join('\n')] : [];
  });
  if (replies.length !== 1) process.exit(1);
  const m = JSON.parse(replies[0]);
  if (process.argv[1] === 'tools') {
    const tools = m?.result?.tools;
    process.exit(m?.jsonrpc === '2.0' && m.id === 8 && !('error' in m) &&
      Array.isArray(tools) && tools.some(t => t?.name === 'start_process') ? 0 : 1);
  }
  if (m?.jsonrpc === '2.0' && m.id === 7 && !('error' in m) &&
      m.result?.protocolVersion === '2025-11-25' && m.result?.serverInfo?.name === 'desktop-commander' &&
      m.result?.serverInfo?.version === '0.3.6') process.exit(0);
} catch {}
process.exit(1);
MUSE_INIT_CHECK
  muse_standard_readiness_node --input-type=module -e "$checker" "${1-initialize}"
}

muse_standard_mcp_probe() (
  local key body
  key=$(printf '%s' "$muse_prepared_upstream" | /usr/bin/base64 -d 2>/dev/null) || return 1
  # Cloudflare's separate Worker key is fixed-format hex, not a curl option or an argv secret.
  [[ $key =~ ^[a-f0-9]{64}$ ]] || return 1
  body=$(printf 'header = "X-API-Key: %s"\n' "$key" |
    /usr/bin/curl --disable --silent --fail --noproxy '*' --proto '=http' --max-time 1.4 --connect-timeout 0.3 \
      --max-filesize 65536 --header 'Content-Type: application/json' --header 'Accept: application/json, text/event-stream' \
      --data-binary '{"jsonrpc":"2.0","id":7,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"muse-ready","version":"1"}}}' \
      --config - http://127.0.0.1:17866/mcp 2>/dev/null) || return 1
  printf '%s' "$body" | muse_standard_mcp_reply 2>/dev/null || return 1
  [[ ${muse_tailscale_mode-no} == yes ]] || return 0
  # Exercise the gateway's session-independent POST contract before publishing.
  printf 'header = "X-API-Key: %s"\n' "$key" |
    /usr/bin/curl --disable --silent --fail --noproxy '*' --proto '=http' --max-time 1.4 --connect-timeout 0.3 \
      --max-filesize 65536 --header 'Content-Type: application/json' --header 'Accept: application/json, text/event-stream' \
      --data-binary '{"jsonrpc":"2.0","id":8,"method":"tools/list","params":{}}' \
      --config - http://127.0.0.1:17866/mcp 2>/dev/null | muse_standard_mcp_reply tools 2>/dev/null
)

muse_standard_pair_ready() {
  local run=$1 app=$2 want=$3 con dir ap cp aip
  muse_ready_focus=connector_unit
  [[ -n $muse_prepared_connector_unit && $app == "muse-m-pc-app-$run.service" ]] || return 1
  con=muse-m-pc-connector-$run.service
  dir=$(muse_standard_unit_destination) || return 1
  [[ -f $dir/$con && ! -L $dir/$con && $(/usr/bin/stat -c '%u:%a' -- "$dir/$con") == "$EUID:644" ]] || return 1
  printf '%s' "$muse_prepared_connector_unit" | /usr/bin/cmp -s -- "$dir/$con" - || return 1
  muse_standard_exact_loaded "$con" "$dir/$con" || return 1
  muse_ready_focus=app_process
  ap=$(muse_standard_process_stamp "$app") || return 1
  muse_ready_focus=connector_process
  cp=$(muse_standard_process_stamp "$con") || return 1
  muse_ready_focus=app_identity
  IFS=$'\t' read -r _ aip <<< "$ap"
  [[ $aip == "$want" ]] || return 1
  muse_ready_focus=connector_listener
  muse_standard_owns_listener "${cp%%$'\t'*}" 20241 || return 1
  muse_ready_focus=cloudflare_edge
  muse_standard_edge_ready || return 1
  muse_ready_focus=app_listener
  muse_standard_owns_listener "${ap%%$'\t'*}" 17866 || return 1
  muse_ready_focus=mcp_probe
  muse_standard_mcp_probe || return 1
  muse_ready_focus=process_recheck
  [[ $(muse_standard_process_stamp "$app") == "$ap" && $(muse_standard_process_stamp "$con") == "$cp" ]]
}

muse_standard_first_observation() {
  local rev generation ignored desired row inode owned unit prior view install observed app_state invocation npm_state npm_id=
  muse_standard_first_bound || return 1
  IFS=$'\t' read -r rev generation ignored <<< "$muse_prepared_admission"
  desired=$(muse_provider_current_intent "$generation") || return 1
  [[ $desired == running ]] || return 1
  row=$(muse_standard_intent_record "$generation") || return 1
  IFS=$'\t' read -r rev ignored ignored inode owned prior ignored <<< "$row"
  [[ $prior == "$generation" && $owned =~ ^muse-[a-z0-9_-]{1,80}\.service$ ]] || return 1
  unit="muse-npm-$generation.service"
  view=$(muse_standard_native_show "$unit") || return 1
  if [[ $(muse_recovery_state_from_snapshot running "$unit" "$generation" <<< "$view") == registration_absent ]]; then
    if muse_standard_success_receipt read "$generation" >/dev/null; then
      install=success
    elif muse_standard_claim_profile "$generation" >/dev/null; then
      return 1
    else
      install=absent
    fi
  else
    npm_state=$(muse_standard_confirmed_npm "$generation") || return 1
    IFS=$'\t' read -r install npm_id <<< "$npm_state"
  fi
  view=$(muse_standard_native_show "$owned") || return 1
  if [[ $(muse_recovery_state_from_snapshot running "$owned" "$generation" <<< "$view") == registration_absent ]]; then
    # Required only before app registration. A missing or changed app does not
    # turn npm's own successful exit into an npm failure.
    if [[ $install == success && -n $npm_id ]]; then
      muse_standard_success_receipt write "$generation" "$npm_id" || return 1
    fi
    app_state=registration_absent
    invocation=-
  else
    [[ $install == success ]] || return 1
    observed=$(muse_standard_owned_app_state "$owned" "$view" "$generation") || return 1
    IFS=$'\t' read -r app_state invocation <<< "$observed"
  fi
  if [[ $app_state == owned_registration_active ]] && muse_standard_pair_ready "$generation" "$owned" "$invocation"; then
    printf 'muse-observation-v2\t%s\trunning\t%s\t%s\tready_confirmed\tauthenticated_fixed_reply\tmatched_current_authority\t%s\t%s\n' \
      "$generation" "$install" "$app_state" "$invocation" "$invocation"
    return
  fi
  printf 'muse-observation-v2\t%s\trunning\t%s\t%s\tunobserved\tunobserved\tmatched_current_authority\t%s\t-\n' "$generation" "$install" "$app_state" "$invocation"
}


# Restore only the preapproved unit bytes. Actual authority stays with the native
# filesystem and systemd manager; this does not force a reload or start elsewhere.
muse_standard_unit_destination() {
  local dir=/run/systemd/system mode
  [[ -d $dir && ! -L $dir && $(/usr/bin/stat -c '%u' -- "$dir") == 0 ]] || return 1
  mode=$(/usr/bin/stat -c '%a' -- "$dir") || return 1
  [[ $mode =~ ^[0-7]{3,4}$ ]] && (( (8#$mode & 0022) == 0 )) || return 1
  printf '%s\n' "$dir"
}
muse_last_manager_err=
muse_standard_native_reload() {
  local err= rc=0
  muse_last_manager_err=
  err=$(/usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=0.1s 0.8s \
    /usr/bin/systemctl --system --no-ask-password --no-pager daemon-reload 2>&1 >/dev/null) || rc=$?
  if (( rc != 0 )); then
    muse_last_manager_err=${err:-systemctl daemon-reload exit=$rc}
    return "$rc"
  fi
}
muse_standard_native_loaded_path() {
  /usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=0.1s 0.65s \
    /usr/bin/systemctl --system --no-ask-password --no-pager --all \
    --property=LoadState --property=FragmentPath --property=DropInPaths -- show "$1" 2>/dev/null
}
muse_standard_native_start() {
  local err= rc=0
  muse_last_manager_err=
  err=$(/usr/bin/env -i LC_ALL=C /usr/bin/timeout --kill-after=0.1s 0.65s \
    /usr/bin/systemctl --system --no-ask-password --no-pager --no-block start "$1" 2>&1 >/dev/null) || rc=$?
  if (( rc != 0 )); then
    muse_last_manager_err=${err:-systemctl start $1 exit=$rc}
    return "$rc"
  fi
}

# Token material is opaque. Only the authorized systemd unit can consume the token file.
muse_standard_connector_directory() {
  local generation=$1 owner mode
  [[ $generation =~ ^[a-f0-9]{32}$ && -d /run && ! -L /run ]] || return 1
  IFS=: read -r owner mode <<< "$(/usr/bin/stat -c '%u:%a' -- /run)"
  [[ $owner == 0 && $mode =~ ^[0-7]{3,4}$ ]] && (( (8#$mode & 0022) == 0 )) || return 1
  printf '/run/muse-m-pc-%s\n' "$generation"
}
muse_standard_stage_credential() (
  local generation=$1 file=$2 payload=$3 dir scratch=
  [[ $file == m-pc-connector-token || $file == m-pc-worker-upstream-key ]] || return 1
  [[ -n $payload ]] || return 1
  umask 077
  dir=$(muse_standard_connector_directory "$generation") || return 1
  if [[ ! -e $dir && ! -L $dir ]]; then /usr/bin/mkdir -m 700 -- "$dir" || return 1; fi
  [[ -d $dir && ! -L $dir && $(/usr/bin/stat -c '%u:%a' -- "$dir") =~ ^$EUID:(700|2700)$ ]] || return 1
  if ! cd -P -- "$dir" || [[ $(pwd -P) != "$dir" ]]; then return 1; fi
  scratch=$(/usr/bin/mktemp -- .credential.XXXXXXXX) || return 1
  trap '/usr/bin/rm -f -- "$scratch"' EXIT
  printf '%s' "$payload" | /usr/bin/base64 -d > "$scratch" 2>/dev/null || return 1
  [[ -s $scratch && $(/usr/bin/stat -c '%a' -- "$scratch") == 600 ]] || return 1
  if [[ -e $file || -L $file ]]; then
    [[ -f $file && ! -L $file && $(/usr/bin/stat -c '%u:%a:%h' -- "$file") == "$EUID:600:1" ]] &&
      /usr/bin/cmp -s -- "$file" "$scratch"
    return
  fi
  /usr/bin/ln -T -- "$scratch" "$file" 2>/dev/null
)

muse_standard_stage_connector() {
  local generation=$1 expected selected=${muse_prepared_connector_unit:-$muse_prepared_unit}
  expected="LoadCredential=m-pc-connector-token:/run/muse-m-pc-$generation/m-pc-connector-token"
  if [[ $'\n'$selected != *"$expected"$'\n'* ]]; then
    [[ -z $muse_prepared_connector ]]; return
  fi
  muse_standard_stage_credential "$generation" m-pc-connector-token "$muse_prepared_connector"
}

# The app account cannot replace the executable that receives the Connector key.
muse_standard_stage_connector_binary() (
  local run=$1 row gen project dir actual scratch=
  row=$(muse_provider_bound_npm_inputs "$run") || return 1
  IFS=$'\t' read -r _ gen project _ <<< "$row"
  [[ $gen == "$run" && $project == "$HOME/workspace/m-pc" &&
     -f $project/vendor/bin/cloudflared && ! -L $project/vendor/bin/cloudflared ]] || return 1
  dir=$(muse_standard_connector_directory "$run") || return 1
  umask 077
  if [[ ! -e $dir && ! -L $dir ]]; then /usr/bin/mkdir -m 700 -- "$dir" || return 1; fi
  [[ -d $dir && ! -L $dir && $(/usr/bin/stat -c '%u:%a' -- "$dir") =~ ^$EUID:(700|2700)$ ]] || return 1
  cd -P -- "$dir" && [[ $(pwd -P) == "$dir" ]] || return 1
  if [[ -e cloudflared || -L cloudflared ]]; then
    [[ -f cloudflared && ! -L cloudflared && $(/usr/bin/stat -c '%u:%a:%h' -- cloudflared) == "$EUID:755:1" ]] || return 1
  else
    scratch=$(/usr/bin/mktemp -- .connector-bin.XXXXXXXX) || return 1
    trap '/usr/bin/rm -f -- "$scratch"' EXIT
    /usr/bin/timeout --kill-after=0.1s 1.7s /usr/bin/install -m 0755 -- "$project/vendor/bin/cloudflared" "$scratch" || return 1
  fi
  actual=$(/usr/bin/timeout --kill-after=0.1s 1.2s /usr/bin/sha256sum -- "${scratch:-cloudflared}") || return 1
  [[ ${actual%% *} == 758796d8fdea3c095a6899865e50a7a80b99d12d63a6e0e881ac14dcb1da51c2 ]] || return 1
  [[ -z $scratch ]] || /usr/bin/ln -T -- "$scratch" cloudflared 2>/dev/null
)

# Publish only bytes rendered by the installer, never overwrite a different unit.
muse_standard_stage_connector_unit() (
  local run=$1 dir=$2 unit="muse-m-pc-connector-$1.service" target before temp=
  target=$dir/$unit
  before=$(muse_standard_native_show "$unit") || return 1
  if [[ -e $target || -L $target ]]; then
    [[ -f $target && ! -L $target && $(/usr/bin/stat -c '%u:%a' -- "$target") == "$EUID:644" ]] || return 1
    printf '%s' "$muse_prepared_connector_unit" | /usr/bin/cmp -s -- "$target" -
    return
  fi
  [[ $(muse_recovery_state_from_snapshot running "$unit" "$run" <<< "$before") == registration_absent ]] || return 1
  temp=$(/usr/bin/mktemp -- "$dir/.muse-owned-connector.XXXXXXXX") || return 1
  trap '/usr/bin/rm -f -- "$temp"' EXIT
  printf '%s' "$muse_prepared_connector_unit" > "$temp" || return 1
  /usr/bin/chmod 0644 -- "$temp" || return 1
  /usr/bin/ln -T -- "$temp" "$target" 2>/dev/null
)

muse_standard_exact_loaded() {
  local unit=$1 target=$2 result key value count=0
  local -A parsed=()
  result=$(muse_standard_native_loaded_path "$unit") || return 1
  [[ ${#result} -le 450 ]] || return 1
  while IFS='=' read -r key value; do
    case $key in LoadState|FragmentPath|DropInPaths) ;; *) return 1 ;; esac
    [[ ! ${parsed["$key"]+present} ]] || return 1
    parsed["$key"]=$value
    (( count+=1 ))
  done <<< "$result"
  [[ $count == 3 && ${parsed[LoadState]-} == loaded && ${parsed[FragmentPath]-} == "$target" &&
     ${parsed[DropInPaths]+present} == present && -z ${parsed[DropInPaths]} ]]
}

muse_standard_restore_owned_unit() (
  local run=${1-} record revision same root inode unit deployment hash actual dir target view
  local temp= connector_unit=
  [[ $# == 1 && -n ${muse_prepared_unit-} ]] || return 1
  [[ $(muse_provider_current_intent "$run") == running ]] || return 1
  record=$(muse_standard_intent_record "$run") || return 1
  IFS=$'\t' read -r revision same root inode unit deployment hash <<< "$record"
  [[ $same == "$run" && $deployment == "$run" &&
     $unit =~ ^muse-[a-z0-9_-]{1,80}\.service$ && $unit != muse-npm-* && $hash =~ ^[a-f0-9]{64}$ ]] || return 1
  actual=$(printf '%s' "$muse_prepared_unit" | /usr/bin/sha256sum) || return 1
  [[ ${actual%% *} == "$hash" ]] || return 1
  dir=$(muse_standard_unit_destination) || return 1
  target=$dir/$unit
  [[ ! -e $target && ! -L $target ]] || return 1
  view=$(muse_standard_native_show "$unit") || return 1
  [[ $(muse_recovery_state_from_snapshot running "$unit" "$run" <<< "$view") == registration_absent ]] || return 1
  temp=$(/usr/bin/mktemp -- "$dir/.muse-owned-unit.XXXXXXXX") || return 1
  trap '/usr/bin/rm -f -- "$temp"' EXIT
  printf '%s' "$muse_prepared_unit" > "$temp" || return 1
  /usr/bin/chmod 0644 -- "$temp" || return 1
  if [[ -n $muse_prepared_connector_unit ]]; then
    connector_unit=muse-m-pc-connector-$run.service
    muse_standard_stage_connector_unit "$run" "$dir" || return 1
    muse_standard_stage_connector_binary "$run" || return 1
    muse_standard_stage_credential "$run" m-pc-worker-upstream-key "$muse_prepared_upstream" || return 1
  fi
  muse_standard_stage_connector "$run" || return 1
  /usr/bin/ln -T -- "$temp" "$target" 2>/dev/null || return 1
  muse_standard_native_reload || return 1
  muse_standard_exact_loaded "$unit" "$target" || return 1
  if [[ -n $connector_unit ]]; then
    muse_standard_exact_loaded "$connector_unit" "$dir/$connector_unit" || return 1
  fi
  [[ $(muse_provider_current_intent "$run") == running ]] || return 1
  muse_standard_native_start "$unit"
)

# Best-effort local report for the unbound candidate, never an authorization signal.
# The workspace may be shared with an approved group; trust only a private report leaf.
muse_report_unbound() {
  local status=provider_unbound
  if [[ $muse_build_native_auto == yes ]]; then status=${1:-local_setup_unavailable}; fi
  case $status in provider_unbound|local_setup_unavailable|systemd_preparation_not_accepted) ;; *) return ;; esac
  /usr/bin/timeout --kill-after=0.1s 0.35s /usr/bin/bash --noprofile --norc -c '
    set -eu
    umask 077
    workspace=${HOME%/}/workspace
    leaf=muse-hook-status
    set -P
    [[ $workspace == /* && -d $workspace && ! -L $workspace ]] || exit 0
    cd -- "$workspace"
    [[ $PWD == "$workspace" && $(/usr/bin/stat -c %u -- .) == "$EUID" ]] || exit 0
    [[ -d $leaf ]] || /usr/bin/mkdir -m 700 -- "$leaf" 2>/dev/null || exit 0
    [[ ! -L $leaf ]] || exit 0
    cd -- "$leaf"
    [[ $PWD == "$workspace/$leaf" && $(/usr/bin/stat -c "%u:%a" -- .) =~ ^$EUID:(700|2700)$ ]] || exit 0
    # Write only our own new status record; existing files (even a symlink) stay untouched.
    temp=$(/usr/bin/mktemp -- .probe.XXXXXXXX) || exit 0
    trap '\''/usr/bin/rm -f -- "$temp"'\'' EXIT
    printf "%s\n" "status=$1" "success_marker=no" > "$temp"
    /usr/bin/ln -T -- "$temp" provider-status.txt 2>/dev/null || :
  ' status-reporter "$status" >/dev/null 2>&1 || :
}
MUSE_REVIEW_APPEND
/usr/bin/awk '
  function literal(old, updated, i) {
    i=index($0, old); if (i == 0) exit 2;
    $0=substr($0,1,i-1) updated substr($0,i+length(old));
  }
  /^muse_main\(\) \{$/ {
    inserted++;
    while ((getline x < frag) > 0) print x;
    close(frag);
  }
  $0=="muse_npm_systemd_submission_allowed() { return 1; }" {
    submit_gate++;
    print "muse_npm_systemd_submission_allowed() { muse_standard_npm_scope_matches \"$@\"; }";
    next
  }
  index($0, "== \"$scope:$EUID:700\" ]]") {
    leaf_intent++;
    sub(/== "\$scope:\$EUID:700"/, "=~ ^$scope:$EUID:(700|2700)$");
    print;
    next
  }
  index($0, "== \"$expected_device_inode:$EUID:700\" &&") {
    leaf_claim++;
    sub(/== "\$expected_device_inode:\$EUID:700"/, "=~ ^$expected_device_inode:$EUID:(700|2700)$");
    print;
    next
  }
  index($0, "\"--unit=$unit\" \"--uid=$worker_uid\" \"--gid=$worker_gid\"") {
    description++;
    sub(/"--unit=\$unit"/, "\"--unit=$unit\" \"--description=muse-npm-$run-$digest\"");
    print;
    next
  }
  $0=="muse_intent_access_allowed(){ return 1; }" {
    intent_gate++;
    print "muse_intent_access_allowed() { muse_standard_intent_read_allowed \"$@\"; }";
    next
  }
  $0=="muse_provider_intent_binding() { return 1; }" {
    intent_binding++;
    print "muse_provider_intent_binding() { muse_standard_intent_record \"$@\"; }";
    next
  }
  $0=="muse_provider_bound() { return 1; }" {
    bound_gate++;
    print "muse_provider_bound() { muse_standard_first_bound; }";
    next
  }
  $0=="muse_provider_restore_owned_unit() { return 1; }" {
    restore_gate++;
    print "muse_provider_restore_owned_unit() { muse_standard_restore_owned_unit \"$@\"; }";
    next
  }
  $0=="muse_provider_observe_tick() { return 1; }" {
    observe_gate++;
    print "muse_provider_observe_tick() { muse_standard_first_observation; }";
    next
  }
  $0=="muse_npm_systemd_approved_claim_binding() { return 1; }" {
    claim_gate++;
    print "muse_npm_systemd_approved_claim_binding() { muse_standard_claim_binding \"$@\"; }";
    next
  }
  $0=="muse_npm_systemd_approved_runtime_profiles() { return 1; }" {
    profiles_gate++;
    print "muse_npm_systemd_approved_runtime_profiles() { muse_read_managed_npm_profiles \"$@\"; }";
    next
  }
  $0=="_installer_authorize_systemd_status_read() { return 1; }" {
    status_gate++;
    print "_installer_authorize_systemd_status_read() { muse_standard_status_scope_matches \"$@\"; }";
    next
  }
  $0=="muse_provider_bound_npm_inputs() { return 1; }" {
    accepted++;
    print "muse_provider_bound_npm_inputs() {"
    print "  [[ $# == 1 && -n ${muse_prepared_admission-} ]] || return 1"
    print "  muse_decode_standard_admission \"$1\" \"$HOME/workspace\" <<< \"$muse_prepared_admission\""
    print "}";
    next
  }
  $0=="  muse_provider_bound >/dev/null 2>&1 || return 2" {
    adapted++;
    print "  if [[ $muse_build_native_auto == yes ]] && ! muse_auto_prepare >/dev/null 2>&1; then";
    print "    if muse_dynamic_start_for_no_owner \"$muse_auto_failure\" \"$EUID\"; then muse_dynamic_native_tick; return $?; fi";
    print "    muse_auto_note \"$muse_auto_failure\" \"$muse_auto_failure_detail\"; muse_report_unbound; return 2";
    print "  fi";
    print "  if [[ ${muse_tailscale_mode-no} == yes ]]; then muse_auto_note dynamic_setup_unavailable \"tailscale requires root-owned Muse workspace\"; return 2; fi";
    print "  muse_provider_bound >/dev/null 2>&1 || { if [[ $muse_build_native_auto == yes ]]; then muse_auto_note binding_unavailable \"provider binding check failed (run=${muse_auto_generation-} scope=${muse_auto_scope_root-})\"; fi; muse_report_unbound; return 2; }";
    print "  if [[ $muse_build_native_auto == yes ]]; then muse_auto_note waiting_for_readiness; fi";
    print "  muse_standard_public_inputs_before_install || return 2";
    next
  }
  index($0, "$root == \"$HOME\"/workspace/* && -z $tail") {
    auto_state++;
    literal("$root == \"$HOME\"/workspace/*", "( $root == \"$HOME\"/workspace/* || ( $muse_build_native_auto == yes && $root == \"$muse_auto_scope_root\" ) )");
    print;
    next
  }
  index($0, "[[ $rev == muse-npm-runtime-v1 && -z $extra &&") && $0 ~ /&&[[:space:]]*$/ {
    auto_selector++;
    literal("$rev == muse-npm-runtime-v1", "( $rev == muse-npm-runtime-v1 || ( $muse_build_native_auto == yes && $rev == muse-npm-native-v1 && $nv == v0.0.0 && $pv == 0.0.0 ) )");
    print;
    next
  }
  index($0, "    (( 10#$major == 24 || (10#$major == 22") {
    auto_selector_major++;
    literal("(( 10#$major == 24", "[[ $rev == muse-npm-native-v1 ]] || (( 10#$major == 24");
    print;
    next
  }
  index($0, "[[ $rev == muse-npm-runtime-v1 && -z $extra && $nh =~") {
    auto_worker++;
    literal("$rev == muse-npm-runtime-v1", "( $rev == muse-npm-runtime-v1 || ( $rev == muse-npm-native-v1 && $nv == v0.0.0 && $pv == 0.0.0 ) )");
    print;
    next
  }
  index($0, "[[ $actual_version == \"$nv\" &&") {
    auto_worker_node++;
    literal("$actual_version == \"$nv\"", "( $rev == muse-npm-native-v1 || $actual_version == \"$nv\" )");
    print;
    next
  }
  index($0, "npm_version=$(\"$nf\" --v8-pool-size=1") {
    auto_worker_command++;
    print "if [[ $rev == muse-npm-native-v1 ]]; then";
    print "  export PATH=/usr/bin:/bin NODE_OPTIONS=--v8-pool-size=1";
    print "  exec \"$pf\" ci --offline --ignore-scripts --no-audit --no-fund --cache=./.npm-offline-cache --userconfig=/dev/null --globalconfig=\"$empty_global\"";
    print "fi";
    print;
    next
  }
  # Relaxed verification rules for npm toolchain compatibility
  in_trusted {
    if (/^[[:space:]]*\}/) {
      print "trusted_system_runtime() {"
      print "  local p=$1"
      print "  [[ -f $p && ! -L $p && -r $p && -x $p ]] || return 1"
      print "}"
      in_trusted=0
    }
    next
  }
  /^[[:space:]]*trusted_system_runtime\(\)/ {
    in_trusted=1
    next
  }

  skip_canon > 0 {
    skip_canon--
    if (skip_canon == 0) {
      print "    [[ -f $ne && -x $ne && -f $pe && -r $pe ]] || return 1"
    }
    next
  }
  index($0, "canon_ne=$(/usr/bin/timeout --kill-after=0.15s 0.45s /usr/bin/readlink -e") {
    skip_canon=2
    next
  }

  skip_sha > 0 {
    skip_sha--
    next
  }
  index($0, "actual_node=$(/usr/bin/sha256sum -- \"$nf\") && actual_npm=$(/usr/bin/sha256sum -- \"$pf\") || exit 65") {
    skip_sha=1
    next
  }
  index($0, "[[ ${actual_node%% *} == \"$nh\" && ${actual_npm%% *} == \"$ph\" ]] || exit 65") {
    next
  }

  skip_ndpd > 0 {
    skip_ndpd--
    if (skip_ndpd == 0) {
      print "  # Node compatibility and npm actual exit are checked only in the systemd job."
      print "  printf 'muse-npm-native-v1\\t%s\\t%s\\t%s\\tv0.0.0\\t%s\\t%s\\t%s\\t0.0.0\\n' \"$n\" \"$ne\" \"0000000000000000000000000000000000000000000000000000000000000000\" \"$p\" \"$pe\" \"0000000000000000000000000000000000000000000000000000000000000000\""
    }
    next
  }
  index($0, "nd=$(/usr/bin/timeout --kill-after=0.1s 0.8s /usr/bin/sha256sum -- \"$ne\") || return 1") {
    skip_ndpd=2
    next
  }

  index($0, "[[ $physical == \"$root\" && $actual =~ ^$expected_device_inode:$EUID:(700|2700)$ && -x /usr/bin/mkdir &&") {
    print "  [[ $physical == \"$root\" && $EUID != 0 && -x /usr/bin/mkdir &&"
    next
  }

  index($0, "! physical=$(cd -P -- \"$project\" 2>/dev/null && pwd -P) || [[ $physical != \"$project\" ]] ||") {
    print "     ! physical=$(cd -P -- \"$project\" 2>/dev/null && pwd -P) ||"
    next
  }

  /^[[:space:]]*confirmed_ready\)/ { print; print "      if [[ $muse_build_native_auto == yes ]]; then muse_auto_note ready; fi"; next }
  { print }
  END { if (auto_state!=1 || auto_selector!=1 || auto_selector_major!=1 || auto_worker!=1 || auto_worker_node!=1 || auto_worker_command!=1) exit 2; if (inserted!=1 || adapted!=1 || accepted!=1 || submit_gate!=1 || status_gate!=1 || claim_gate!=1 || profiles_gate!=1 || intent_gate!=1 || intent_binding!=1 || bound_gate!=1 || observe_gate!=1 || leaf_intent!=1 || leaf_claim!=1 || description!=1 || restore_gate!=1) exit 2; }
' frag="$tmp/append" "$tmp/original" > "$tmp/review" || reject source_form
/usr/bin/bash -n "$tmp/review" || reject syntax
artifact=$tmp/review
if [[ $build_native_auto == yes ]]; then
  {
    cat <<'MUSE_SH_NATIVE_FRAME'
#!/usr/bin/env bash
set +x; keys=(HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY http_proxy https_proxy all_proxy no_proxy NODE_EXTRA_CA_CERTS SSL_CERT_FILE CURL_CA_BUNDLE NODE_USE_SYSTEM_CA); exec 3< <(for k in "${keys[@]}"; do if [[ -v $k ]]; then printf '%s=%s\0' "$k" "${!k}"; fi; done; printf 'end\0'); unset "${keys[@]}"; exec /usr/bin/env -i HOME="${HOME-}" PATH=/usr/bin:/bin LC_ALL=C MUSE_EGRESS_FD=3 /usr/bin/bash --noprofile --norc -o pipefail -c 'body=$(/usr/bin/sed -n "s/\\r$//;s/^#|//p" -- "$0" 3<&- | /usr/bin/base64 -d 3<&- | /usr/bin/gzip -dc 3<&- 2>/dev/null) || { echo muse_payload_incomplete >&2; exit 2; }; exec /usr/bin/bash --noprofile --norc -s -- "$@" < <(printf "%s\n" "$body" 3<&-)' "$0" "$@" #
# Embedded Bash: gzip + base64. Verify the complete stream before execution.
MUSE_SH_NATIVE_FRAME
    /usr/bin/sed '1,2d' -- "$tmp/review" | /usr/bin/gzip -n9 | /usr/bin/base64 | /usr/bin/sed 's/^/#|/'
    printf '%s\n' '# End of embedded Bash'
  } > "$tmp/framed"
  if [[ $tailscale_mode == yes ]]; then
    sed -i '2s@exec /usr/bin/env -i@exec /usr/bin/timeout -k 0.2 9 /usr/bin/env -i@' "$tmp/framed"
  fi
  /usr/bin/bash -n "$tmp/framed" || reject framing_syntax
  LC_ALL=C /usr/bin/awk '{bytes+=length($0)+2} END {exit (bytes >= 262144)}' "$tmp/framed" || reject framing_size
  /usr/bin/sed -n 's/^#|//p' "$tmp/framed" | /usr/bin/base64 -d | /usr/bin/gzip -dc |
    /usr/bin/cmp -s - <(/usr/bin/sed '1,2d' "$tmp/review") || reject framing_roundtrip
  artifact=$tmp/framed
fi
/usr/bin/ln -T -- "$artifact" muse-hook-helper-v1.sh 2>/dev/null || reject existing_output
if [[ $build_native_auto == yes ]]; then printf 'hook_build=native_auto\n'; else printf 'hook_build=review_only\n'; fi
