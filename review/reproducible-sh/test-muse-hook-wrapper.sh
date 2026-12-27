#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
wrapper=$root/files/hooks/muse-hook-helper.sh
bash -n "$wrapper"
t=$(mktemp -d)
trap 'rm -rf -- "$t"' EXIT
export HOME=$t HATCH_HOOK_RUNTIME=$t/runtime HATCH_HOOK_DRY_RUN=0
mkdir "$HOME/workspace"
helper=$HOME/workspace/muse-hook-helper-v1.sh
results=${helper%.sh}-results.txt
cat > "$t/runtime" <<'RUNTIME'
silent() { printf '%s\n' "$1" >> "$HOME/calls"; printf '%s\n' "$2"; }
RUNTIME
poll() {
  : > "$t/calls"
  bash "$wrapper" > "$t/response" 2>"$t/errors"
  [[ $(wc -l < "$t/calls") == 1 && ! -s $t/errors ]]
  jq -se 'length == 1' "$t/response" >/dev/null
  if [[ $1 == dry ]]; then
    jq -e '.dry_run == true' "$t/response" >/dev/null
  else
    [[ $(<"$t/calls") == "muse_helper_v1_$1" ]]
    jq -e --arg s "$1" --arg d "$2" '.status==$s and .detail==$d' "$t/response" >/dev/null
  fi
}
printf 'touch %q\n' "$HOME/ran" > "$helper"
HATCH_HOOK_DRY_RUN=1 poll dry
[[ ! -e $t/ran && ! -e $results ]]
rm "$helper"
poll failed helper_not_found
printf 'echo muse_helper_v1_ok\n' > "$helper"
poll ok ok
printf 'echo secret_fixture >&2\n' > "$helper"
poll unexpected_output wrong_output
printf 'echo secret_fixture; exit 42\n' > "$helper"
poll failed nonzero_exit
grep -q 'exit_code=42 ' "$results"
printf 'if ) secret_fixture\n' > "$helper"
poll failed syntax_error
if grep -q secret_fixture "$results" "$t/response"; then exit 1; fi
printf 'exec sleep 60\n' > "$helper"
poll timeout timeout
printf 'echo muse_helper_v1_ok\n' > "$helper"
for _ in {1..19}; do poll ok ok; done
[[ $(grep -c '^\[' "$results") == 20 && $(stat -c %a "$results") == 600 ]]
head -1 "$results" | grep 'status=timeout ' >/dev/null
rm "$results"
mkdir "$results"
poll ok ok
echo hook_wrapper=pass
