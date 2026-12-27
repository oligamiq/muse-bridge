#!/usr/bin/env bash
# Maintainers only: generate a portable template with public placeholders.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
MUSE_EXIT_IP='' MUSE_EXIT_NAME='' bash review/reproducible-sh/build-muse-hook-review.sh \
  closed-sh-real-desktop-chain/muse-hook-candidate.sh "$tmp" --native-tailscale \
  <<<tskey-auth-template 3<<<template-upstream
cp "$tmp/muse-hook-helper-v1.sh" setup/template.txt
