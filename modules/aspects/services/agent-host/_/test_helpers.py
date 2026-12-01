#!/usr/bin/env python3
"""Unit tests for agent-host cache-reclaim.py and host-monitor.py."""

from __future__ import annotations

import importlib.util
import os
import tempfile
import time
import unittest
from pathlib import Path


HERE = Path(__file__).resolve().parent


def load_module(name: str, filename: str):
    spec = importlib.util.spec_from_file_location(name, HERE / filename)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


cache_reclaim = load_module("cache_reclaim", "cache-reclaim.py")
host_monitor = load_module("host_monitor", "host-monitor.py")


class CacheReclaimTests(unittest.TestCase):
    def test_reclaims_stale_caches_and_preserves_sources_and_recent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ws_old = root / "mission-old"
            ws_old.mkdir()
            (ws_old / "src").mkdir()
            (ws_old / "src" / "app.ex").write_text("defmodule App do end\n")
            (ws_old / ".git").mkdir()
            (ws_old / ".git" / "HEAD").write_text("ref: refs/heads/main\n")

            for d in ("_build", "deps", "node_modules", ".vite", ".turbo", ".direnv"):
                cdir = ws_old / d
                cdir.mkdir()
                (cdir / "artifact.bin").write_bytes(b"x" * 128)

            # Nix store symlink -> eligible; ordinary file named result -> must be preserved.
            os.symlink("/nix/store/00000000000000000000000000000000-demo", ws_old / "result")
            os.symlink("/nix/store/00000000000000000000000000000000-demo", ws_old / "result-bin")

            ws_recent = root / "mission-recent"
            ws_recent.mkdir()
            (ws_recent / "_build").mkdir()
            (ws_recent / "_build" / "beam").write_bytes(b"y" * 64)
            (ws_recent / "result").write_text("not a symlink\n")

            old_ts = time.time() - 86400
            for p in [ws_old, *ws_old.rglob("*")]:
                os.utime(p, (old_ts, old_ts), follow_symlinks=False)

            dry = cache_reclaim.reclaim_roots(
                [str(root)],
                min_idle_minutes=60,
                apply=False,
                mountpoints=frozenset(),
                active_paths=set(),
            )
            self.assertEqual(dry["reclaimed_count"], 0)
            self.assertEqual(dry["would_reclaim_count"], 8)  # 6 dirs + 2 nix symlinks
            self.assertTrue((ws_old / "_build").exists())

            applied = cache_reclaim.reclaim_roots(
                [str(root)],
                min_idle_minutes=60,
                apply=True,
                mountpoints=frozenset(),
                active_paths=set(),
            )
            self.assertEqual(applied["reclaimed_count"], 8)
            self.assertFalse((ws_old / "_build").exists())
            self.assertFalse((ws_old / "deps").exists())
            self.assertFalse((ws_old / "node_modules").exists())
            self.assertFalse((ws_old / ".vite").exists())
            self.assertFalse((ws_old / ".turbo").exists())
            self.assertFalse((ws_old / ".direnv").exists())
            self.assertFalse((ws_old / "result").is_symlink())
            self.assertFalse((ws_old / "result-bin").is_symlink())
            # Source, .git, and recent workspace untouched.
            self.assertTrue((ws_old / "src" / "app.ex").is_file())
            self.assertTrue((ws_old / ".git" / "HEAD").is_file())
            self.assertTrue((ws_recent / "_build" / "beam").is_file())
            self.assertTrue((ws_recent / "result").is_file())

    def test_protects_active_process_and_mount_boundary(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ws = root / "ws1"
            ws.mkdir()
            nm = ws / "node_modules"
            nm.mkdir()
            (nm / "pkg").write_text("ok")
            mnt_cache = ws / "_build"
            mnt_cache.mkdir()
            (mnt_cache / "obj").write_text("ok")

            old_ts = time.time() - 86400
            for p in [ws, *ws.rglob("*")]:
                os.utime(p, (old_ts, old_ts), follow_symlinks=False)

            res = cache_reclaim.reclaim_roots(
                [str(root)],
                min_idle_minutes=60,
                apply=True,
                mountpoints=frozenset({os.path.normpath(str(mnt_cache))}),
                active_paths={os.path.normpath(str(nm / "pkg"))},
            )
            self.assertEqual(res["reclaimed_count"], 0)
            self.assertTrue(nm.exists())
            self.assertTrue(mnt_cache.exists())


class HostMonitorTests(unittest.TestCase):
    def test_stateful_transitions_and_psi_parsing(self) -> None:
        some_60, full_60 = host_monitor.parse_pressure_avg60(
            "some avg10=1.20 avg60=28.50 avg300=5.00 total=100\n"
            "full avg10=0.10 avg60=12.00 avg300=1.00 total=20\n"
        )
        self.assertEqual(some_60, 28.5)
        self.assertEqual(full_60, 12.0)

        with tempfile.TemporaryDirectory() as tmp:
            cg = Path(tmp) / "agent-jobs.slice"
            cg.mkdir()
            (cg / "memory.current").write_text(str(512 * 1024 * 1024))
            (cg / "memory.pressure").write_text(
                "some avg10=0.00 avg60=1.00 avg300=0.00 total=0\n"
                "full avg10=0.00 avg60=0.00 avg300=0.00 total=0\n"
            )
            (cg / "memory.events").write_text("high 0\noom_kill 0\n")

            state1, tr1 = host_monitor.evaluate_checks(
                disk_paths=[],
                disk_warn_pct=80,
                disk_crit_pct=90,
                slice_name="agent-jobs.slice",
                cgroup_root=Path(tmp),
                psi_warn_some=25.0,
                psi_warn_full=10.0,
                psi_crit_full=30.0,
                watched_units=[],
                prev_state={},
            )
            self.assertEqual(tr1, [])

            # Spike PSI -> transition ok -> warn
            (cg / "memory.pressure").write_text(
                "some avg10=50.00 avg60=35.00 avg300=10.00 total=10\n"
                "full avg10=15.00 avg60=12.00 avg300=5.00 total=5\n"
            )
            state2, tr2 = host_monitor.evaluate_checks(
                disk_paths=[],
                disk_warn_pct=80,
                disk_crit_pct=90,
                slice_name="agent-jobs.slice",
                cgroup_root=Path(tmp),
                psi_warn_some=25.0,
                psi_warn_full=10.0,
                psi_crit_full=30.0,
                watched_units=[],
                prev_state=state1,
            )
            self.assertEqual(len(tr2), 1)
            self.assertEqual(tr2[0]["to"], "warn")

            # Same state -> no duplicate transition alert
            state3, tr3 = host_monitor.evaluate_checks(
                disk_paths=[],
                disk_warn_pct=80,
                disk_crit_pct=90,
                slice_name="agent-jobs.slice",
                cgroup_root=Path(tmp),
                psi_warn_some=25.0,
                psi_warn_full=10.0,
                psi_crit_full=30.0,
                watched_units=[],
                prev_state=state2,
            )
            self.assertEqual(tr3, [])

            # New OOM kill while still warn -> fires transition
            (cg / "memory.events").write_text("high 5\noom_kill 1\n")
            _, tr4 = host_monitor.evaluate_checks(
                disk_paths=[],
                disk_warn_pct=80,
                disk_crit_pct=90,
                slice_name="agent-jobs.slice",
                cgroup_root=Path(tmp),
                psi_warn_some=25.0,
                psi_warn_full=10.0,
                psi_crit_full=30.0,
                watched_units=[],
                prev_state=state3,
            )
            self.assertEqual(len(tr4), 1)
            self.assertEqual(tr4[0]["data"]["oom_delta"], 1)


if __name__ == "__main__":
    unittest.main()
