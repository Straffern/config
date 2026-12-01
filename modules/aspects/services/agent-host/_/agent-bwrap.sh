#!/usr/bin/env bash
set -euo pipefail

# agent-bwrap — Tier 1 lightweight bubblewrap filesystem/namespace sandbox.
# Exposes /nix/store and minimal /etc read-only, mounts only the target
# workspace read-write, and gives the process a private /tmp, PID, and IPC ns.

workspace=""
share_net=1
ro_binds=()
rw_binds=()

usage() {
  cat <<'EOF'
Usage: agent-bwrap [OPTIONS] -- <command> [args...]

Run a command inside a Tier 1 bubblewrap sandbox.

Options:
  --workspace <dir>  Workspace directory mounted read-write (default: $PWD)
  --unshare-net      Disable network access inside the sandbox
  --ro-bind <path>   Additional read-only bind mount at same path (repeatable)
  --rw-bind <path>   Additional read-write bind mount at same path (repeatable)
  -h, --help         Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --workspace | -w)
      workspace="$2"
      shift 2
      ;;
    --unshare-net)
      share_net=0
      shift
      ;;
    --ro-bind)
      ro_binds+=("$2")
      shift 2
      ;;
    --rw-bind)
      rw_binds+=("$2")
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
      echo "agent-bwrap: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

if [[ $# -eq 0 ]]; then
  echo "agent-bwrap: missing command" >&2
  usage >&2
  exit 2
fi

if [[ -z "$workspace" ]]; then
  workspace="$(pwd -P)"
else
  workspace="$(realpath "$workspace")"
fi

args=(
  --unshare-pid
  --unshare-ipc
  --unshare-uts
  --unshare-cgroup-try
  --die-with-parent
  --new-session
  --proc /proc
  --dev /dev
  --tmpfs /tmp
  --tmpfs /run
  --tmpfs /home
  --dir /home/agent
  --ro-bind /nix /nix
  --ro-bind /run/current-system/sw/bin /run/current-system/sw/bin
  --ro-bind /etc/resolv.conf /etc/resolv.conf
  --ro-bind /etc/hosts /etc/hosts
  --ro-bind /etc/ssl /etc/ssl
  --ro-bind /etc/static/ssl /etc/static/ssl
  --ro-bind /etc/passwd /etc/passwd
  --ro-bind /etc/group /etc/group
  --symlink /run/current-system/sw/bin /bin
  --symlink /run/current-system/sw/bin /usr/bin
  --bind "$workspace" /workspace
  --chdir /workspace
  --setenv HOME /home/agent
  --setenv TMPDIR /tmp
  --setenv PATH "/run/current-system/sw/bin"
)

if [[ "$share_net" -eq 0 ]]; then
  args+=(--unshare-net)
fi

for p in "${ro_binds[@]}"; do
  args+=(--ro-bind "$p" "$p")
done

for p in "${rw_binds[@]}"; do
  args+=(--bind "$p" "$p")
done

exec bwrap "${args[@]}" -- "$@"
