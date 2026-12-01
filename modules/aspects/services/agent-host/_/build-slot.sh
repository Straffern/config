#!/usr/bin/env bash
set -euo pipefail

# build-slot — host-wide flock concurrency gate for heavy builds/checks
# (Elixir mix/test, JS/Vue vite/tsc, Nix builds, etc.).

SLOT_DIR="@slotDir@"
DEFAULT_TIMEOUT="@defaultTimeout@"
declare -A POOL_SLOTS=(@poolMap@)

pool="default"
timeout="$DEFAULT_TIMEOUT"

usage() {
  cat <<'EOF'
Usage:
  build-slot [--pool <name>] [--timeout <secs>] [--] <command> [args...]
  build-slot --list
  build-slot --status

Serialize heavy builds/checks across concurrent agents using host-wide flock slots.
EOF
}

list_pools() {
  for key in "${!POOL_SLOTS[@]}"; do
    printf '%s=%s\n' "$key" "${POOL_SLOTS[$key]}"
  done | sort
}

status_pools() {
  for key in $(printf '%s\n' "${!POOL_SLOTS[@]}" | sort); do
    count="${POOL_SLOTS[$key]}"
    busy=0
    for ((i = 0; i < count; i++)); do
      lockfile="${SLOT_DIR}/${key}-${i}.lock"
      if [[ -r "$lockfile" ]]; then
        if ! flock -n "$lockfile" true 2>/dev/null; then
          busy=$((busy + 1))
        fi
      fi
    done
    printf '%-12s %d/%d busy\n' "$key" "$busy" "$count"
  done
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pool | -p)
      pool="$2"
      shift 2
      ;;
    --timeout | -t)
      timeout="$2"
      shift 2
      ;;
    --list)
      list_pools
      exit 0
      ;;
    --status)
      status_pools
      exit 0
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
      echo "build-slot: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

if [[ $# -eq 0 ]]; then
  echo "build-slot: missing command" >&2
  usage >&2
  exit 2
fi

if [[ -z "${POOL_SLOTS[$pool]+x}" ]]; then
  echo "build-slot: unknown pool '$pool'. Configured pools:" >&2
  list_pools >&2
  exit 2
fi

slots="${POOL_SLOTS[$pool]}"

# Fast path: try each slot non-blocking.
for ((i = 0; i < slots; i++)); do
  lockfile="${SLOT_DIR}/${pool}-${i}.lock"
  if [[ ! -r "$lockfile" ]]; then
    echo "build-slot: cannot read lock file $lockfile (ensure user is in group @slotGroup@)" >&2
    exit 71
  fi
  exec 9<"$lockfile"
  if flock -n 9; then
    exec "$@"
  fi
  exec 9<&-
done

# Contended path: spread waiters deterministically across slots using PID hash.
wait_idx=$(($$ % slots))
lockfile="${SLOT_DIR}/${pool}-${wait_idx}.lock"
exec 9<"$lockfile"
if ! flock -w "$timeout" 9; then
  echo "build-slot: timed out after ${timeout}s waiting for pool '${pool}' (slot ${wait_idx})" >&2
  exit 75
fi

exec "$@"
