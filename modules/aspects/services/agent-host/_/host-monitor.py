#!/usr/bin/env python3
"""Stateful host health monitor for agent-host (disk, cgroup memory PSI/OOM, watched units).

Persists the latest check status in a local JSON state file and emits alert lines
only when a check changes state (ok <-> warn <-> critical) or records new OOM kills.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import subprocess
import sys
import time
from pathlib import Path


SEVERITY_PREFIX = {
    "ok": "<6>",
    "warn": "<4>",
    "critical": "<3>",
}


def parse_pressure_avg60(text: str) -> tuple[float, float]:
    """Parse Linux PSI file (`some avg10=... avg60=...` / `full avg10=... avg60=...`)."""
    some_60 = 0.0
    full_60 = 0.0
    for line in text.splitlines():
        parts = line.split()
        if not parts:
            continue
        kind = parts[0]
        kv = {}
        for token in parts[1:]:
            if "=" in token:
                k, v = token.split("=", 1)
                kv[k] = v
        if "avg60" in kv:
            try:
                val = float(kv["avg60"])
            except ValueError:
                continue
            if kind == "some":
                some_60 = val
            elif kind == "full":
                full_60 = val
    return some_60, full_60


def parse_memory_events(text: str) -> dict[str, int]:
    events: dict[str, int] = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) == 2:
            try:
                events[parts[0]] = int(parts[1])
            except ValueError:
                pass
    return events


def check_disk(path: str, warn_pct: int, crit_pct: int) -> dict:
    try:
        st = os.statvfs(path)
    except OSError as exc:
        return {"status": "warn", "detail": f"statvfs failed: {exc.strerror}"}
    total = st.f_blocks * st.f_frsize
    avail = st.f_bavail * st.f_frsize
    if total <= 0:
        return {"status": "ok", "used_pct": 0.0, "avail_gib": 0.0}
    used_pct = round(((total - avail) / total) * 100.0, 1)
    avail_gib = round(avail / (1024**3), 2)
    if used_pct >= crit_pct:
        status = "critical"
    elif used_pct >= warn_pct:
        status = "warn"
    else:
        status = "ok"
    return {"status": status, "used_pct": used_pct, "avail_gib": avail_gib}


def check_slice_cgroup(
    cgroup_dir: Path,
    psi_warn_some: float,
    psi_warn_full: float,
    psi_crit_full: float,
    prev_oom: int,
) -> dict:
    result: dict = {"status": "ok", "exists": cgroup_dir.is_dir()}
    if not cgroup_dir.is_dir():
        return result

    cur_file = cgroup_dir / "memory.current"
    if cur_file.is_file():
        try:
            result["memory_mib"] = round(int(cur_file.read_text().strip()) / (1024**2), 1)
        except (OSError, ValueError):
            pass

    pressure_file = cgroup_dir / "memory.pressure"
    some_60, full_60 = 0.0, 0.0
    if pressure_file.is_file():
        try:
            some_60, full_60 = parse_pressure_avg60(pressure_file.read_text())
        except OSError:
            pass
    result["psi_some_avg60"] = some_60
    result["psi_full_avg60"] = full_60

    events_file = cgroup_dir / "memory.events"
    oom_kills = 0
    high_events = 0
    if events_file.is_file():
        try:
            ev = parse_memory_events(events_file.read_text())
            oom_kills = ev.get("oom_kill", 0)
            high_events = ev.get("high", 0)
        except OSError:
            pass
    result["oom_kill"] = oom_kills
    result["high_events"] = high_events
    result["oom_delta"] = max(0, oom_kills - prev_oom)

    if full_60 >= psi_crit_full:
        result["status"] = "critical"
    elif full_60 >= psi_warn_full or some_60 >= psi_warn_some or result["oom_delta"] > 0:
        result["status"] = "warn"
    return result


def check_unit(unit: str) -> dict:
    try:
        proc = subprocess.run(
            ["systemctl", "is-active", unit],
            capture_output=True,
            text=True,
            timeout=10,
            check=False,
        )
        state = proc.stdout.strip() or "unknown"
    except (OSError, subprocess.SubprocessError) as exc:
        return {"status": "warn", "unit_state": f"error:{exc}"}

    if state in ("active", "reloading"):
        status = "ok"
    elif state in ("activating", "deactivating"):
        status = "warn"
    else:
        status = "critical"
    return {"status": status, "unit_state": state}


def evaluate_checks(
    *,
    disk_paths: list[str],
    disk_warn_pct: int,
    disk_crit_pct: int,
    slice_name: str,
    cgroup_root: Path,
    psi_warn_some: float,
    psi_warn_full: float,
    psi_crit_full: float,
    watched_units: list[str],
    prev_state: dict,
) -> tuple[dict, list[dict]]:
    prev_checks = prev_state.get("checks", {})
    checks: dict[str, dict] = {}

    for path in disk_paths:
        checks[f"disk:{path}"] = check_disk(path, disk_warn_pct, disk_crit_pct)

    # System slice + any active user manager slices for the same slice name.
    slice_dirs: list[tuple[str, Path]] = [(f"cgroup:system:{slice_name}", cgroup_root / slice_name)]
    user_pattern = str(cgroup_root / "user.slice" / "user-*.slice" / "user@*.service" / slice_name)
    for match in sorted(glob.glob(user_pattern)):
        p = Path(match)
        uid_label = p.parent.name
        slice_dirs.append((f"cgroup:{uid_label}:{slice_name}", p))

    for key, cdir in slice_dirs:
        prev_oom = int(prev_checks.get(key, {}).get("oom_kill", 0))
        checks[key] = check_slice_cgroup(
            cdir, psi_warn_some, psi_warn_full, psi_crit_full, prev_oom
        )

    for unit in watched_units:
        checks[f"unit:{unit}"] = check_unit(unit)

    transitions: list[dict] = []
    for key, current in checks.items():
        prev_status = prev_checks.get(key, {}).get("status", "ok")
        cur_status = current["status"]
        oom_delta = current.get("oom_delta", 0)
        if cur_status != prev_status or oom_delta > 0:
            transitions.append(
                {
                    "check": key,
                    "from": prev_status,
                    "to": cur_status,
                    "data": current,
                }
            )

    new_state = {
        "updated_at": int(time.time()),
        "checks": checks,
    }
    return new_state, transitions


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Stateful agent-host disk/PSI/unit monitor.")
    parser.add_argument("--state-file", required=True, help="JSON state file path")
    parser.add_argument("--disk", action="append", default=[], help="Mountpoint to check (repeatable)")
    parser.add_argument("--disk-warn-pct", type=int, default=80)
    parser.add_argument("--disk-crit-pct", type=int, default=90)
    parser.add_argument("--slice-name", default="agent-jobs.slice")
    parser.add_argument("--cgroup-root", default="/sys/fs/cgroup")
    parser.add_argument("--psi-warn-some", type=float, default=25.0)
    parser.add_argument("--psi-warn-full", type=float, default=10.0)
    parser.add_argument("--psi-crit-full", type=float, default=30.0)
    parser.add_argument("--unit", action="append", default=[], help="Watched systemd unit (repeatable)")
    parser.add_argument("--on-transition", default="", help="Optional command executed with JSON on stdin per transition")
    args = parser.parse_args(argv)

    disk_paths = args.disk if args.disk else ["/"]
    state_path = Path(args.state_file)
    prev_state: dict = {}
    if state_path.is_file():
        try:
            prev_state = json.loads(state_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError):
            prev_state = {}

    new_state, transitions = evaluate_checks(
        disk_paths=disk_paths,
        disk_warn_pct=args.disk_warn_pct,
        disk_crit_pct=args.disk_crit_pct,
        slice_name=args.slice_name,
        cgroup_root=Path(args.cgroup_root),
        psi_warn_some=args.psi_warn_some,
        psi_warn_full=args.psi_warn_full,
        psi_crit_full=args.psi_crit_full,
        watched_units=args.unit,
        prev_state=prev_state,
    )

    state_path.parent.mkdir(parents=True, exist_ok=True)
    tmp_path = state_path.with_suffix(".tmp")
    tmp_path.write_text(json.dumps(new_state, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    os.replace(tmp_path, state_path)

    for tr in transitions:
        prefix = SEVERITY_PREFIX.get(tr["to"], "<5>")
        payload = json.dumps(tr, sort_keys=True)
        print(f"{prefix}agent-host-monitor transition: {payload}", flush=True)
        if args.on_transition:
            subprocess.run(
                [args.on_transition],
                input=payload + "\n",
                text=True,
                timeout=30,
                check=False,
            )

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
