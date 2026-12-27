#!/usr/bin/env bash
# Muse hook helper 生成用コマンド例
# このスクリプト内の DEVICE_KEY_FILE と WORKER_UPSTREAM_KEY_FILE のパスを、
# 実際の保護されたファイルの場所に変更してから実行してください。
set -euo pipefail
umask 077

# 1. このスクリプトがある ZIP 展開ルート
REPO="$(cd -- "$(/usr/bin/dirname -- "${BASH_SOURCE[0]}")" && /usr/bin/pwd -P)"

# 2. 固定パス（変更不要）
BUILDER="${REPO}/review/reproducible-sh/build-muse-hook-review.sh"
CANDIDATE="${REPO}/closed-sh-real-desktop-chain/muse-hook-candidate.sh"

# 3. リポジトリ直下の保護された資格情報ファイル
SECRETS_DIR="${REPO}/.secrets"
DEVICE_KEY_FILE="${SECRETS_DIR}/tailscale-device-key"
WORKER_UPSTREAM_KEY_FILE="${SECRETS_DIR}/worker-upstream-key"

# 4. 出力先の親と入力を事前確認
OUT_PARENT="${HOME}/out"
[[ -d "${OUT_PARENT}" && ! -L "${OUT_PARENT}" ]] || { echo "out が存在しないかリンクです"; exit 2; }
[[ $(/usr/bin/stat -c '%u:%a' -- "${OUT_PARENT}") == "${EUID}:700" ]] || { echo "out の所有者または権限が不正です"; exit 2; }
[[ -f "${BUILDER}" && ! -L "${BUILDER}" ]] || { echo "builder が見つかりません: ${BUILDER}"; exit 2; }
[[ -f "${CANDIDATE}" && ! -L "${CANDIDATE}" ]] || { echo "candidate が見つかりません: ${CANDIDATE}"; exit 2; }
[[ -d "${SECRETS_DIR}" && ! -L "${SECRETS_DIR}" &&
   $(/usr/bin/stat -c '%u:%a' -- "${SECRETS_DIR}") == "${EUID}:700" ]] ||
  { echo ".secrets の所有者または権限が不正です"; exit 2; }
for secret_file in "${DEVICE_KEY_FILE}" "${WORKER_UPSTREAM_KEY_FILE}"; do
  [[ -f "${secret_file}" && ! -L "${secret_file}" &&
     $(/usr/bin/stat -c '%u:%a:%h' -- "${secret_file}") == "${EUID}:600:1" ]] ||
    { echo "秘密ファイルの所有者または権限が不正です: ${secret_file}"; exit 2; }
done

# 5. 出力先を安全に作成
BUILD_DIR=$(/usr/bin/mktemp -d -- "${OUT_PARENT}/.muse-hook-build.XXXXXXXX")
OUTPUT="${BUILD_DIR}/output"
/usr/bin/mkdir -m 700 -- "${OUTPUT}"

# 6. 生成実行
if [[ -f $SECRETS_DIR/exit-node ]]; then
  read -r MUSE_EXIT_IP MUSE_EXIT_NAME < "$SECRETS_DIR/exit-node"
  export MUSE_EXIT_IP MUSE_EXIT_NAME
fi
/usr/bin/bash "${BUILDER}" "${CANDIDATE}" "${OUTPUT}" \
  --native-tailscale \
  < "${DEVICE_KEY_FILE}" \
  3< "${WORKER_UPSTREAM_KEY_FILE}"

echo "生成完了: ${OUTPUT}/muse-hook-helper-v1.sh"
/usr/bin/stat -c '%a %n' "${OUTPUT}/muse-hook-helper-v1.sh"
