#!/usr/bin/env bash
set -euo pipefail

# agent-sandbox — manage Tier 2 declarative systemd-nspawn agent workspaces.

CONFIGURED_WORKSPACES=(@workspaces@)
DEFAULT_USER="agent"

usage() {
  cat <<'EOF'
Usage: agent-sandbox <command> [workspace] [args...]

Commands:
  list                       List configured Tier 2 nspawn workspaces and status
  start <name>               Start container@<name>
  stop <name>                Stop container@<name>
  status <name>              Show systemd status and cgroup memory usage
  shell <name>               Open an interactive shell as 'agent' in /workspace
  run <name> -- <cmd...>     Execute a command as 'agent' inside /workspace
EOF
}

if [[ $# -eq 0 ]]; then
  usage
  exit 2
fi

subcmd="$1"
shift

case "$subcmd" in
  list)
    if [[ ${#CONFIGURED_WORKSPACES[@]} -eq 0 ]]; then
      echo "No Tier 2 workspaces configured."
      exit 0
    fi
    printf '%-16s %-12s %s\n' "WORKSPACE" "STATE" "UNIT"
    for ws in "${CONFIGURED_WORKSPACES[@]}"; do
      unit="container@${ws}.service"
      state="$(systemctl is-active "$unit" 2>/dev/null || true)"
      printf '%-16s %-12s %s\n' "$ws" "${state:-inactive}" "$unit"
    done
    ;;
  start)
    name="${1:?workspace name required}"
    exec systemctl start "container@${name}.service"
    ;;
  stop)
    name="${1:?workspace name required}"
    exec systemctl stop "container@${name}.service"
    ;;
  status)
    name="${1:?workspace name required}"
    systemctl status --no-pager "container@${name}.service" || true
    systemctl show "container@${name}.service" -p Slice -p MemoryCurrent -p MemoryHigh -p MemoryMax -p OOMPolicy
    ;;
  shell)
    name="${1:?workspace name required}"
    if ! systemctl is-active --quiet "container@${name}.service"; then
      echo "agent-sandbox: container@${name}.service is not running (run 'agent-sandbox start ${name}' first)" >&2
      exit 1
    fi
    exec machinectl shell --setenv=HOME="/home/${DEFAULT_USER}" --chdir=/workspace "${DEFAULT_USER}@${name}"
    ;;
  run)
    name="${1:?workspace name required}"
    shift
    if [[ "${1:-}" == "--" ]]; then
      shift
    fi
    if [[ $# -eq 0 ]]; then
      echo "agent-sandbox: missing command" >&2
      exit 2
    fi
    if ! systemctl is-active --quiet "container@${name}.service"; then
      echo "agent-sandbox: container@${name}.service is not running (run 'agent-sandbox start ${name}' first)" >&2
      exit 1
    fi
    if [[ "$(id -u)" -eq 0 ]]; then
      exec nixos-container run "$name" -- runuser -u "${DEFAULT_USER}" -- env HOME="/home/${DEFAULT_USER}" bash -lc 'cd /workspace && exec "$@"' -- "$@"
    else
      exec machinectl shell --pipe --quiet --setenv=HOME="/home/${DEFAULT_USER}" --chdir=/workspace "${DEFAULT_USER}@${name}" /run/current-system/sw/bin/bash -lc 'exec "$@"' -- "$@"
    fi
    ;;
  -h | --help)
    usage
    ;;
  *)
    echo "agent-sandbox: unknown command: $subcmd" >&2
    usage >&2
    exit 2
    ;;
esac
