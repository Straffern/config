#!/usr/bin/env bash
set -euo pipefail

# agent-run — run a command inside a transient systemd scope under agent-jobs.slice
# with OOMPolicy=continue and memory/swap caps so runaway child builds fail with
# exit 137 instead of killing the parent agent or starving the host.

DEFAULT_SLICE="@defaultSlice@"
DEFAULT_MEMORY_HIGH="@defaultMemoryHigh@"
DEFAULT_MEMORY_MAX="@defaultMemoryMax@"
DEFAULT_MEMORY_SWAP_MAX="@defaultMemorySwapMax@"
DEFAULT_TASKS_MAX="@defaultTasksMax@"

slice="$DEFAULT_SLICE"
memory_high="$DEFAULT_MEMORY_HIGH"
memory_max="$DEFAULT_MEMORY_MAX"
memory_swap_max="$DEFAULT_MEMORY_SWAP_MAX"
tasks_max="$DEFAULT_TASKS_MAX"
cpu_quota=""
unit_name=""
description=""
bus_mode="auto"
strict=0

usage() {
  cat <<'EOF'
Usage: agent-run [OPTIONS] -- <command> [args...]

Run a command inside a transient systemd cgroup scope with OOMPolicy=continue.

Options:
  --slice <name>           Target slice (default: agent-jobs.slice)
  --memory-high <size>     Soft memory throttle limit (e.g. 1800M, 4G, 50%)
  --memory-max <size>      Hard memory ceiling; child gets exit 137 on OOM
  --memory-swap-max <size> Swap ceiling (default: 0)
  --tasks-max <count>      Maximum tasks/PIDs in scope
  --cpu-quota <pct>        Optional CPUQuota (e.g. 200%)
  --unit <name>            Optional transient scope unit name prefix
  --description <text>     Optional unit description
  --user                   Force systemd user bus
  --system                 Force systemd system bus
  --strict                 Fail if systemd scope cannot be created (no direct fallback)
  -h, --help               Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --slice)
      slice="$2"
      shift 2
      ;;
    --memory-high)
      memory_high="$2"
      shift 2
      ;;
    --memory-max)
      memory_max="$2"
      shift 2
      ;;
    --memory-swap-max)
      memory_swap_max="$2"
      shift 2
      ;;
    --tasks-max)
      tasks_max="$2"
      shift 2
      ;;
    --cpu-quota)
      cpu_quota="$2"
      shift 2
      ;;
    --unit)
      unit_name="$2"
      shift 2
      ;;
    --description)
      description="$2"
      shift 2
      ;;
    --user)
      bus_mode="user"
      shift
      ;;
    --system)
      bus_mode="system"
      shift
      ;;
    --strict)
      strict=1
      shift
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
      echo "agent-run: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

if [[ $# -eq 0 ]]; then
  echo "agent-run: missing command" >&2
  usage >&2
  exit 2
fi

if [[ "$bus_mode" == "auto" ]]; then
  if [[ "$(id -u)" -eq 0 ]]; then
    bus_mode="system"
  else
    bus_mode="user"
  fi
fi

can_use_systemd=0
if [[ "$bus_mode" == "system" ]]; then
  if [[ -d /run/systemd/system ]]; then
    can_use_systemd=1
  fi
else
  if [[ -z "${XDG_RUNTIME_DIR:-}" ]]; then
    XDG_RUNTIME_DIR="/run/user/$(id -u)"
    export XDG_RUNTIME_DIR
  fi
  if [[ -S "${XDG_RUNTIME_DIR}/bus" ]]; then
    can_use_systemd=1
  fi
fi

if [[ "$can_use_systemd" -ne 1 ]]; then
  if [[ "$strict" -eq 1 ]]; then
    echo "agent-run: systemd ${bus_mode} bus unavailable (--strict set)" >&2
    exit 71
  fi
  echo "agent-run: warning: systemd ${bus_mode} bus unavailable; executing directly without scope" >&2
  exec "$@"
fi

cmd=(
  systemd-run
  "--${bus_mode}"
  --scope
  --quiet
  --collect
  "--slice=${slice}"
  "-p" "OOMPolicy=continue"
  "-p" "MemoryAccounting=yes"
  "-p" "IOAccounting=yes"
  "-p" "TasksAccounting=yes"
  "-p" "MemoryHigh=${memory_high}"
  "-p" "MemoryMax=${memory_max}"
  "-p" "MemorySwapMax=${memory_swap_max}"
  "-p" "TasksMax=${tasks_max}"
)

if [[ -n "$cpu_quota" ]]; then
  cmd+=("-p" "CPUQuota=${cpu_quota}")
fi

if [[ -n "$unit_name" ]]; then
  cmd+=("--unit=${unit_name}")
fi

if [[ -n "$description" ]]; then
  cmd+=("--description=${description}")
else
  cmd+=("--description=agent-run: $1")
fi

exec "${cmd[@]}" -- "$@"
