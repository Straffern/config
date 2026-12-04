#!/usr/bin/env python3
"""Safe, dry-run-first reclamation of reconstructible build caches in idle workspaces.

Safety invariants (inspired by Th0rgal/orb's reclaim_worker_build_caches.py):
- Never deletes source files, .git/.jj repositories, logs, or active workspaces.
- Only deletes explicitly listed reconstructible cache directory names (default:
  node_modules, .vite, .turbo, .direnv; generic names such as _build or deps are
  opt-in because repositories often track them) and Nix GC-root
  symlinks (result / result-* pointing into /nix/store/).
- Skips any candidate whose enclosing directory or subtree has active processes
  (via /proc/[pid]/cwd and /proc/[pid]/fd/*) or was modified within min_idle_minutes.
- Enforces single-device / no-mount-boundary deletion via /proc/self/mountinfo,
  lstat st_dev checks, and dir_fd traversal (never follows symlinks).
- Dry-run by default; requires --apply to unlink/delete.
"""

from __future__ import annotations

import argparse
import json
import os
import stat
import sys
import time
from pathlib import Path
from typing import Iterable


DEFAULT_CACHE_DIRS = (
    "node_modules",
    ".vite",
    ".turbo",
    ".direnv",
)

SKIP_DESCEND_NAMES = frozenset({".git", ".jj", ".hg", ".svn"})


def _unescape_mountinfo(raw: str) -> str:
    return (
        raw.replace("\\040", " ")
        .replace("\\011", "\t")
        .replace("\\012", "\n")
        .replace("\\134", "\\")
    )


def discover_mountpoints(mountinfo_path: str = "/proc/self/mountinfo") -> frozenset[str]:
    info = Path(mountinfo_path)
    if not info.is_file():
        return frozenset()
    points: set[str] = set()
    try:
        for line in info.read_text(encoding="utf-8", errors="replace").splitlines():
            parts = line.split(" ")
            if len(parts) >= 5 and parts[4]:
                points.add(os.path.normpath(_unescape_mountinfo(parts[4])))
    except OSError:
        return frozenset()
    return frozenset(points)


def discover_active_paths(proc_root: str = "/proc") -> set[str]:
    """Collect real paths currently referenced by running processes (cwd + open fds)."""
    active: set[str] = set()
    proc = Path(proc_root)
    if not proc.is_dir():
        return active
    try:
        entries = os.listdir(proc)
    except OSError:
        return active

    for entry in entries:
        if not entry.isdigit():
            continue
        pdir = proc / entry
        for sub in ("cwd",):
            try:
                target = os.readlink(pdir / sub)
                if target.startswith("/"):
                    active.add(os.path.normpath(target))
            except OSError:
                pass
        fd_dir = pdir / "fd"
        try:
            fds = os.listdir(fd_dir)
        except OSError:
            continue
        for fd in fds:
            try:
                target = os.readlink(fd_dir / fd)
                if target.startswith("/"):
                    active.add(os.path.normpath(target))
            except OSError:
                continue
    return active


def is_path_active(candidate: Path, active_paths: set[str]) -> bool:
    """Return True if any active process holds cwd/fd inside candidate or its parent dir."""
    cand_str = os.path.normpath(str(candidate))
    cand_prefix = cand_str + os.sep
    parent_str = os.path.normpath(str(candidate.parent))
    for ap in active_paths:
        if ap == cand_str or ap.startswith(cand_prefix) or ap == parent_str:
            return True
    return False


def is_mount_boundary(
    path: Path,
    meta: os.stat_result,
    expected_dev: int,
    mountpoints: frozenset[str],
) -> bool:
    if meta.st_dev != expected_dev:
        return True
    if stat.S_ISDIR(meta.st_mode):
        norm = os.path.normpath(os.path.abspath(str(path)))
        if norm in mountpoints:
            return True
        if os.path.ismount(path):
            return True
    return False


def inspect_dir_subtree(
    cache_dir: Path,
    expected_dev: int,
    mountpoints: frozenset[str],
) -> tuple[bool, str, int, float]:
    """Verify subtree has no nested mounts/device crossings; return (ok, reason, bytes, max_mtime)."""
    try:
        root_meta = cache_dir.lstat()
    except OSError:
        return False, "stat_error", 0, 0.0

    if not stat.S_ISDIR(root_meta.st_mode):
        return False, "not_a_directory", 0, 0.0
    if is_mount_boundary(cache_dir, root_meta, expected_dev, mountpoints):
        return False, "nested_mount_protected", 0, 0.0

    total_bytes = root_meta.st_size
    max_mtime = root_meta.st_mtime
    walk_errors = 0

    def onerror(_err: OSError) -> None:
        nonlocal walk_errors
        walk_errors += 1

    for current, dirs, files in os.walk(cache_dir, followlinks=False, onerror=onerror):
        kept: list[str] = []
        for name in dirs:
            child = Path(current, name)
            try:
                meta = child.lstat()
            except OSError:
                return False, "stat_error", 0, 0.0
            if is_mount_boundary(child, meta, expected_dev, mountpoints):
                return False, "nested_mount_protected", 0, 0.0
            if meta.st_mtime > max_mtime:
                max_mtime = meta.st_mtime
            if stat.S_ISDIR(meta.st_mode):
                kept.append(name)
        dirs[:] = kept

        for name in files:
            child = Path(current, name)
            try:
                meta = child.lstat()
            except OSError:
                return False, "stat_error", 0, 0.0
            if meta.st_dev != expected_dev:
                return False, "nested_mount_protected", 0, 0.0
            total_bytes += meta.st_size
            if meta.st_mtime > max_mtime:
                max_mtime = meta.st_mtime

    if walk_errors:
        return False, "walk_error", 0, 0.0
    return True, "", total_bytes, max_mtime


def _rmtree_dirfd(parent_fd: int, name: str, expected_dev: int) -> None:
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    dir_fd = os.open(name, flags, dir_fd=parent_fd)
    try:
        st = os.fstat(dir_fd)
        if st.st_dev != expected_dev:
            raise RuntimeError(f"device boundary crossed while deleting {name}")
        with os.scandir(dir_fd) as it:
            for entry in it:
                est = os.lstat(entry.name, dir_fd=dir_fd)
                if est.st_dev != expected_dev:
                    raise RuntimeError(f"device boundary crossed at {entry.name}")
                if stat.S_ISDIR(est.st_mode):
                    _rmtree_dirfd(dir_fd, entry.name, expected_dev)
                else:
                    os.unlink(entry.name, dir_fd=dir_fd)
    finally:
        os.close(dir_fd)
    os.rmdir(name, dir_fd=parent_fd)


def rmtree_same_device(target: Path, expected_dev: int) -> None:
    parent_fd = os.open(str(target.parent), os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        _rmtree_dirfd(parent_fd, target.name, expected_dev)
    finally:
        os.close(parent_fd)


def is_nix_result_symlink(path: Path) -> bool:
    name = path.name
    if name != "result" and not name.startswith("result-"):
        return False
    try:
        st = path.lstat()
    except OSError:
        return False
    if not stat.S_ISLNK(st.st_mode):
        return False
    try:
        target = os.readlink(path)
    except OSError:
        return False
    return target.startswith("/nix/store/")


def reclaim_roots(
    roots: Iterable[str],
    *,
    cache_dir_names: Iterable[str] = DEFAULT_CACHE_DIRS,
    reclaim_nix_result_links: bool = True,
    min_idle_minutes: int = 720,
    max_depth: int = 4,
    apply: bool = False,
    now: float | None = None,
    mountpoints: frozenset[str] | None = None,
    active_paths: set[str] | None = None,
) -> dict:
    current_time = time.time() if now is None else now
    cutoff = current_time - (min_idle_minutes * 60)
    target_dirs = frozenset(cache_dir_names)
    mounts = discover_mountpoints() if mountpoints is None else mountpoints
    active = discover_active_paths() if active_paths is None else active_paths

    summary: dict = {
        "apply": apply,
        "min_idle_minutes": min_idle_minutes,
        "scanned_roots": [],
        "reclaimed_bytes": 0,
        "reclaimed_count": 0,
        "would_reclaim_bytes": 0,
        "would_reclaim_count": 0,
        "skipped": [],
        "actions": [],
    }

    for raw_root in roots:
        root = Path(raw_root)
        if not root.exists() or not root.is_dir():
            summary["skipped"].append({"path": raw_root, "reason": "root_missing"})
            continue
        try:
            root_meta = root.lstat()
        except OSError:
            summary["skipped"].append({"path": raw_root, "reason": "root_stat_error"})
            continue
        if stat.S_ISLNK(root_meta.st_mode):
            summary["skipped"].append({"path": raw_root, "reason": "root_is_symlink"})
            continue

        root_dev = root_meta.st_dev
        summary["scanned_roots"].append(str(root))
        root_depth = len(root.parts)

        for current, dirs, files in os.walk(root, followlinks=False):
            cur_path = Path(current)
            rel_depth = len(cur_path.parts) - root_depth
            # Snapshot parent mtime before deleting any sibling symlinks/caches in cur_path.
            try:
                parent_mtime = cur_path.lstat().st_mtime
            except OSError:
                parent_mtime = current_time

            # Inspect Nix result symlinks in files (and symlinked dirs in dirs).
            if reclaim_nix_result_links:
                for name in list(files) + list(dirs):
                    cand = cur_path / name
                    if not is_nix_result_symlink(cand):
                        continue
                    try:
                        st = cand.lstat()
                    except OSError:
                        continue
                    if st.st_dev != root_dev:
                        summary["skipped"].append({"path": str(cand), "reason": "nested_mount_protected"})
                        continue
                    if st.st_mtime > cutoff:
                        summary["skipped"].append({"path": str(cand), "reason": "too_recent"})
                        continue
                    if is_path_active(cand, active):
                        summary["skipped"].append({"path": str(cand), "reason": "active_process_protected"})
                        continue
                    action_record = {"path": str(cand), "kind": "nix_result_symlink", "bytes": 0}
                    if apply:
                        try:
                            os.unlink(cand)
                            action_record["status"] = "removed"
                            summary["reclaimed_count"] += 1
                        except OSError as exc:
                            action_record["status"] = f"error:{exc.strerror}"
                    else:
                        action_record["status"] = "would_remove"
                        summary["would_reclaim_count"] += 1
                    summary["actions"].append(action_record)
                    if name in dirs:
                        dirs.remove(name)

            next_dirs: list[str] = []
            for name in dirs:
                if name in SKIP_DESCEND_NAMES:
                    continue
                child = cur_path / name
                try:
                    cmeta = child.lstat()
                except OSError:
                    continue
                if stat.S_ISLNK(cmeta.st_mode):
                    continue
                if is_mount_boundary(child, cmeta, root_dev, mounts):
                    summary["skipped"].append({"path": str(child), "reason": "nested_mount_protected"})
                    continue

                if name in target_dirs:
                    ok, reason, size_bytes, max_mtime = inspect_dir_subtree(child, root_dev, mounts)
                    if not ok:
                        summary["skipped"].append({"path": str(child), "reason": reason})
                        continue
                    effective_mtime = max(max_mtime, parent_mtime)
                    if effective_mtime > cutoff:
                        summary["skipped"].append({"path": str(child), "reason": "too_recent"})
                        continue
                    if is_path_active(child, active):
                        summary["skipped"].append({"path": str(child), "reason": "active_process_protected"})
                        continue

                    action_record = {
                        "path": str(child),
                        "kind": "cache_dir",
                        "bytes": size_bytes,
                    }
                    if apply:
                        try:
                            rmtree_same_device(child, root_dev)
                            action_record["status"] = "removed"
                            summary["reclaimed_count"] += 1
                            summary["reclaimed_bytes"] += size_bytes
                        except (OSError, RuntimeError) as exc:
                            action_record["status"] = f"error:{exc}"
                    else:
                        action_record["status"] = "would_remove"
                        summary["would_reclaim_count"] += 1
                        summary["would_reclaim_bytes"] += size_bytes
                    summary["actions"].append(action_record)
                elif rel_depth < max_depth:
                    next_dirs.append(name)

            dirs[:] = next_dirs

    return summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Safe, dry-run-first build cache reclaimer for idle workspaces."
    )
    parser.add_argument("--root", action="append", default=[], help="Workspace root to scan (repeatable)")
    parser.add_argument(
        "--cache-dir",
        action="append",
        default=[],
        help="Reconstructible cache directory name (repeatable; defaults to node_modules, .vite, .turbo, .direnv)",
    )
    parser.add_argument(
        "--no-nix-result-links",
        action="store_true",
        help="Do not prune stale Nix result / result-* GC-root symlinks",
    )
    parser.add_argument(
        "--min-idle-minutes",
        type=int,
        default=720,
        help="Skip caches modified more recently than this many minutes (default: 720)",
    )
    parser.add_argument(
        "--max-depth",
        type=int,
        default=4,
        help="Maximum recursion depth below each root (default: 4)",
    )
    parser.add_argument(
        "--apply",
        action="store_true",
        help="Actually delete eligible caches (default is dry-run)",
    )
    args = parser.parse_args(argv)

    cache_dirs = args.cache_dir if args.cache_dir else list(DEFAULT_CACHE_DIRS)
    result = reclaim_roots(
        args.root,
        cache_dir_names=cache_dirs,
        reclaim_nix_result_links=not args.no_nix_result_links,
        min_idle_minutes=args.min_idle_minutes,
        max_depth=args.max_depth,
        apply=args.apply,
    )
    print(json.dumps(result, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
