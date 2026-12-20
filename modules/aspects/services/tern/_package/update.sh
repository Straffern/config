#!/usr/bin/env bash
# Pins source.json to the newest stable Linux x86_64 Tern build.
set -euo pipefail
curl -fsSL 'https://build.stencil.so/api/products/tern/latest/linux-x86_64?channel=stable' |
  jq '.build | {version} + (.files[] | select(.name | endswith("-linux-x86_64.tar.gz")) | {url: ("https://build.stencil.so" + .url), sha256})' \
  > "$(dirname "$0")/source.json"
cat "$(dirname "$0")/source.json"
