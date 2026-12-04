#!/usr/bin/env python3
"""Unit tests for cache-reclaim.py."""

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

            for d in ("node_modules", ".vite", ".turbo", ".direnv"):
                cdir = ws_old / d
                cdir.mkdir()
                (cdir / "artifact.bin").write_bytes(b"x" * 128)

            # Generic names that repositories often track are not reclaimed by default.
            for d in ("_build", "deps"):
                cdir = ws_old / d
                cdir.mkdir()
                (cdir / "tracked.ex").write_text("defmodule Tracked do end\n")

            # Nix store symlink -> eligible; ordinary file named result -> must be preserved.
            os.symlink("/nix/store/00000000000000000000000000000000-demo", ws_old / "result")
            os.symlink("/nix/store/00000000000000000000000000000000-demo", ws_old / "result-bin")

            ws_recent = root / "mission-recent"
            ws_recent.mkdir()
            (ws_recent / "node_modules").mkdir()
            (ws_recent / "node_modules" / "pkg.js").write_bytes(b"y" * 64)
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
            self.assertEqual(dry["would_reclaim_count"], 6)  # 4 dirs + 2 nix symlinks
            self.assertTrue((ws_old / "node_modules").exists())

            applied = cache_reclaim.reclaim_roots(
                [str(root)],
                min_idle_minutes=60,
                apply=True,
                mountpoints=frozenset(),
                active_paths=set(),
            )
            self.assertEqual(applied["reclaimed_count"], 6)
            self.assertTrue((ws_old / "_build" / "tracked.ex").is_file())
            self.assertTrue((ws_old / "deps" / "tracked.ex").is_file())
            self.assertFalse((ws_old / "node_modules").exists())
            self.assertFalse((ws_old / ".vite").exists())
            self.assertFalse((ws_old / ".turbo").exists())
            self.assertFalse((ws_old / ".direnv").exists())
            self.assertFalse((ws_old / "result").is_symlink())
            self.assertFalse((ws_old / "result-bin").is_symlink())
            # Source, .git, and recent workspace untouched.
            self.assertTrue((ws_old / "src" / "app.ex").is_file())
            self.assertTrue((ws_old / ".git" / "HEAD").is_file())
            self.assertTrue((ws_recent / "node_modules" / "pkg.js").is_file())
            self.assertTrue((ws_recent / "result").is_file())

    def test_protects_active_process_and_mount_boundary(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ws = root / "ws1"
            ws.mkdir()
            nm = ws / "node_modules"
            nm.mkdir()
            (nm / "pkg").write_text("ok")
            mnt_cache = ws / ".vite"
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


if __name__ == "__main__":
    unittest.main()
