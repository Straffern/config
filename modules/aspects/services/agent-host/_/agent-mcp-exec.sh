#!/usr/bin/env bash
set -euo pipefail

# agent-mcp-exec — launch an MCP server (or sensitive helper) with a scrubbed
# environment (`env -i`), loading only explicitly mapped secret files and
# allowlisted environment variables.

DEFAULT_PATH="@defaultPath@"

env_files=()
secret_maps=()
pass_vars=()
extra_envs=()
workdir=""

usage() {
  cat <<'EOF'
Usage: agent-mcp-exec [OPTIONS] -- <command> [args...]

Launch an MCP server with a clean environment (`env -i`), preventing ambient
credentials from leaking into or out of agent tool processes.

Options:
  --env-file <path>      Load KEY=VALUE lines from a 0400/0600 file (repeatable)
  --secret <KEY=path>    Read single secret file into env var KEY (repeatable)
  --pass-env <KEY>       Forward KEY from caller environment if set (repeatable)
  --set-env <KEY=VALUE>  Set literal non-secret env var (repeatable)
  --chdir <dir>          Working directory for the launched command
  -h, --help             Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env-file)
      env_files+=("$2")
      shift 2
      ;;
    --secret)
      secret_maps+=("$2")
      shift 2
      ;;
    --pass-env)
      pass_vars+=("$2")
      shift 2
      ;;
    --set-env)
      extra_envs+=("$2")
      shift 2
      ;;
    --chdir)
      workdir="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "agent-mcp-exec: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

if [[ $# -eq 0 ]]; then
  echo "agent-mcp-exec: missing command" >&2
  usage >&2
  exit 2
fi

env_args=(
  "PATH=${DEFAULT_PATH}"
  "HOME=${HOME:-/tmp}"
  "LANG=${LANG:-C.UTF-8}"
  "TERM=${TERM:-dumb}"
)

for var in "${pass_vars[@]}"; do
  if [[ -n "${!var+x}" ]]; then
    env_args+=("${var}=${!var}")
  fi
done

for kv in "${extra_envs[@]}"; do
  env_args+=("$kv")
done

for ef in "${env_files[@]}"; do
  if [[ ! -r "$ef" ]]; then
    echo "agent-mcp-exec: unreadable env file: $ef" >&2
    exit 66
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" == \#* ]] && continue
    env_args+=("$line")
  done <"$ef"
done

for mapping in "${secret_maps[@]}"; do
  key="${mapping%%=*}"
  path="${mapping#*=}"
  if [[ -z "$key" || "$key" == "$mapping" || ! -r "$path" ]]; then
    echo "agent-mcp-exec: invalid or unreadable --secret mapping: $mapping" >&2
    exit 66
  fi
  val="$(tr -d '\r\n' <"$path")"
  env_args+=("${key}=${val}")
done

if [[ -n "$workdir" ]]; then
  cd "$workdir"
fi

exec env -i "${env_args[@]}" "$@"
