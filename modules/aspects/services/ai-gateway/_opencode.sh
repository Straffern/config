#!/usr/bin/env bash
# Refresh CLIProxyAPI's chat models without making gateway startup depend on OpenCode.
set -euo pipefail
cd "$(dirname "$0")"
models=$(curl -fsS https://opencode.ai/inference/{go/,}v1/models | jq -es '
  def chat: [.data[] | select(.type == "chat") | .id] | unique;
  {go: (.[0] | chat), zen: (.[1] | chat)} | select(all(.[]; length > 0))
')
printf '%s\n' "$models" > _opencode.json
