#!/usr/bin/env python3
"""Synchronize a pinned mars source tree and apply project patch series."""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
from contextlib import contextmanager
from dataclasses import dataclass, replace
from pathlib import Path, PurePosixPath, PureWindowsPath
from typing import Iterator, List, Optional, Tuple


class MarsSyncError(RuntimeError):
    """Base error for invalid sync configuration or failed Git operations."""


class PatchConflictError(MarsSyncError):
    """Raised when a patch cannot apply to the selected upstream revision."""


@dataclass(frozen=True)
class SyncConfig:
    root: Path
    config_path: Path
    upstream_url: str
    revision: str
    upstream_prefix: str
    output_dir: Path
    cache_dir: Path
    patch_dir: Path
    series_file: Path
    export_dirs: Tuple[str, ...]


def _relative_posix_path(value: object, field: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"{field} must be a non-empty relative path")

    posix = PurePosixPath(value)
    windows = PureWindowsPath(value)
    if posix.is_absolute() or windows.is_absolute() or windows.drive:
        raise ValueError(f"{field} must be relative: {value!r}")
    if any(part == ".." for part in posix.parts):
        raise ValueError(f"{field} must not contain '..': {value!r}")
    if not posix.parts or posix.parts == (".",):
        raise ValueError(f"{field} must name a path: {value!r}")
    return posix.as_posix()


def _resolve_inside(root: Path, relative: str, field: str, preserve_leaf: bool = False) -> Path:
    candidate = root / relative
    if preserve_leaf:
        resolved = candidate.parent.resolve() / candidate.name
    else:
        resolved = candidate.resolve()
    try:
        resolved.relative_to(root)
    except ValueError as exc:
        raise ValueError(f"{field} escapes project root: {relative!r}") from exc
    return resolved


def load_config(config_path: Path) -> SyncConfig:
    config_path = config_path.resolve()
    root = config_path.parent
    try:
        raw = json.loads(config_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ValueError(f"cannot read config {config_path}: {exc}") from exc

    required_strings = ("upstream_url", "revision", "upstream_prefix")
    for key in required_strings:
        if not isinstance(raw.get(key), str) or not raw[key].strip():
            raise ValueError(f"{key} must be a non-empty string")

    upstream_prefix = _relative_posix_path(raw["upstream_prefix"], "upstream_prefix")

    output_rel = _relative_posix_path(raw.get("output_dir"), "output_dir")
    cache_rel = _relative_posix_path(raw.get("cache_dir"), "cache_dir")
    patch_rel = _relative_posix_path(raw.get("patch_dir"), "patch_dir")
    series_rel = _relative_posix_path(raw.get("series_file"), "series_file")

    export_values = raw.get("export_dirs")
    if not isinstance(export_values, list) or not export_values:
        raise ValueError("export_dirs must be a non-empty array")
    export_dirs: List[str] = []
    seen_exports = set()
    for value in export_values:
        normalized = _relative_posix_path(value, "export_dirs")
        if normalized in seen_exports:
            raise ValueError(f"duplicate export_dirs entry: {normalized!r}")
        seen_exports.add(normalized)
        export_dirs.append(normalized)

    patch_dir = _resolve_inside(root, patch_rel, "patch_dir")
    series_file = _resolve_inside(patch_dir, series_rel, "series_file")

    return SyncConfig(
        root=root,
        config_path=config_path,
        upstream_url=raw["upstream_url"].strip(),
        revision=raw["revision"].strip(),
        upstream_prefix=upstream_prefix,
        output_dir=_resolve_inside(root, output_rel, "output_dir", preserve_leaf=True),
        cache_dir=_resolve_inside(root, cache_rel, "cache_dir"),
        patch_dir=patch_dir,
        series_file=series_file,
        export_dirs=tuple(export_dirs),
    )


def parse_series(config: SyncConfig) -> List[Path]:
    try:
        lines = config.series_file.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise ValueError(f"cannot read patch series {config.series_file}: {exc}") from exc

    patches: List[Path] = []
    seen = set()
    for line_number, raw_line in enumerate(lines, start=1):
        entry = raw_line.strip()
        if not entry or entry.startswith("#"):
            continue
        try:
            relative = _relative_posix_path(entry, f"series line {line_number}")
        except ValueError as exc:
            raise ValueError(f"invalid patch series entry at line {line_number}: {entry!r}") from exc
        if PurePosixPath(relative).suffix != ".patch":
            raise ValueError(f"patch entry must end with .patch at line {line_number}: {entry!r}")
        if relative in seen:
            raise ValueError(f"duplicate patch entry: {relative!r}")
        seen.add(relative)
        patch_path = _resolve_inside(config.patch_dir, relative, f"series line {line_number}")
        if not patch_path.is_file():
            raise ValueError(f"patch listed in series does not exist: {patch_path}")
        patches.append(patch_path)
    return patches


def _run_git(args: List[str], cwd: Optional[Path] = None, check: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(
        ["git", *args],
        cwd=str(cwd) if cwd else None,
        text=True,
        capture_output=True,
    )
    if check and result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        raise MarsSyncError(f"git {' '.join(args)} failed:\n{detail}")
    return result


def _normalize_upstream(upstream: Optional[str]) -> Optional[str]:
    if upstream is None:
        return None
    if "://" in upstream or re.match(r"^[^/@\s]+@[^:/\s]+:.+", upstream):
        return upstream
    return str(Path(upstream).expanduser().resolve())


def _is_full_commit_sha(value: str) -> bool:
    return len(value) in (40, 64) and all(char in "0123456789abcdefABCDEF" for char in value)


def _ensure_upstream_repo(config: SyncConfig, upstream: Optional[str] = None) -> Path:
    config.cache_dir.mkdir(parents=True, exist_ok=True)
    repo = config.cache_dir / "upstream.git"
    url = _normalize_upstream(upstream) or config.upstream_url

    if not repo.exists():
        try:
            _run_git(["clone", "--bare", "--filter=blob:none", url, str(repo)])
        except MarsSyncError:
            shutil.rmtree(repo, ignore_errors=True)
            _run_git(["clone", "--bare", url, str(repo)])

    exists = _run_git(["cat-file", "-e", f"{config.revision}^{{commit}}"], cwd=repo, check=False)
    if exists.returncode != 0:
        _run_git(["fetch", "--no-tags", url, config.revision], cwd=repo)
    return repo


def _resolve_commit(repo: Path, ref: str) -> str:
    result = _run_git(["rev-parse", "--verify", f"{ref}^{{commit}}"], cwd=repo)
    return result.stdout.strip()


def _remove_worktree(repo: Path, worktree: Path) -> None:
    _run_git(["worktree", "remove", "--force", str(worktree)], cwd=repo, check=False)
    shutil.rmtree(worktree, ignore_errors=True)
    for suffix in (".base", ".exported"):
        _worktree_metadata_path(worktree, suffix).unlink(missing_ok=True)
    _run_git(["worktree", "prune"], cwd=repo, check=False)


def _create_worktree(repo: Path, config: SyncConfig, commit: str, worktree: Path) -> Path:
    worktree.parent.mkdir(parents=True, exist_ok=True)
    _run_git(
        ["worktree", "add", "--detach", "--no-checkout", str(worktree), commit],
        cwd=repo,
    )
    sparse_paths = [f"{config.upstream_prefix}/{directory}" for directory in config.export_dirs]
    _run_git(["sparse-checkout", "init", "--cone"], cwd=worktree)
    if sparse_paths:
        _run_git(["sparse-checkout", "set", *sparse_paths], cwd=worktree)
    _run_git(["checkout", "--detach", commit], cwd=worktree)
    return worktree


def _worktree_status(worktree: Path) -> str:
    return _run_git(["status", "--porcelain"], cwd=worktree).stdout.strip()


def _worktree_metadata_path(worktree: Path, suffix: str) -> Path:
    return worktree.with_name(worktree.name + suffix)


def _write_worktree_base(worktree: Path, base_revision: str) -> None:
    _worktree_metadata_path(worktree, ".base").write_text(base_revision + "\n", encoding="utf-8")


def _read_worktree_base(worktree: Path) -> Optional[str]:
    path = _worktree_metadata_path(worktree, ".base")
    try:
        value = path.read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return value or None


def _head_commit(worktree: Path) -> str:
    return _run_git(["rev-parse", "HEAD"], cwd=worktree).stdout.strip()


def _write_export_marker(worktree: Path) -> None:
    _worktree_metadata_path(worktree, ".exported").write_text(_head_commit(worktree) + "\n", encoding="utf-8")


def _is_exported_head(worktree: Path) -> bool:
    path = _worktree_metadata_path(worktree, ".exported")
    try:
        exported_head = path.read_text(encoding="utf-8").strip()
    except OSError:
        return False
    return exported_head == _head_commit(worktree)


def _can_remove_worktree(worktree: Path, base_revision: str) -> bool:
    if _worktree_status(worktree):
        return False
    if _is_exported_head(worktree):
        return True
    ahead = _run_git(["rev-list", "--count", f"{base_revision}..HEAD"], cwd=worktree)
    return ahead.stdout.strip() == "0"


def _apply_patches(worktree: Path, patches: List[Path], commit_each: bool = False) -> None:
    for patch in patches:
        checked = _run_git(["apply", "--check", str(patch)], cwd=worktree, check=False)
        if checked.returncode != 0:
            detail = (checked.stderr or checked.stdout).strip()
            raise PatchConflictError(f"cannot apply {patch.name}:\n{detail}")
        _run_git(["apply", str(patch)], cwd=worktree)
        if commit_each:
            _run_git(["add", "-A"], cwd=worktree)
            _run_git(["commit", "-qm", f"mars patch: {patch.stem}"], cwd=worktree)


@contextmanager
def _patched_worktree(
    config: SyncConfig,
    patches: List[Path],
    upstream: Optional[str] = None,
    revision: Optional[str] = None,
) -> Iterator[Tuple[Path, str]]:
    repo = _ensure_upstream_repo(config, upstream)
    revision = revision or config.revision
    commit = _resolve_commit(repo, revision)
    worktree = Path(tempfile.mkdtemp(prefix="worktree-", dir=config.cache_dir))
    try:
        _create_worktree(repo, config, commit, worktree)
        _apply_patches(worktree, patches)
        yield worktree, commit
    finally:
        _remove_worktree(repo, worktree)


def _is_generated_output(output_dir: Path) -> bool:
    manifest = output_dir / ".mars-sync-manifest.json"
    if not manifest.is_file():
        return False
    try:
        data = json.loads(manifest.read_text(encoding="utf-8"))
        return isinstance(data.get("revision"), str)
    except (OSError, json.JSONDecodeError):
        return False


def _ensure_output_replaceable(output_dir: Path, force: bool) -> None:
    if output_dir.is_symlink():
        return
    if output_dir.exists():
        if not output_dir.is_dir():
            raise MarsSyncError(f"output path is not a directory: {output_dir}")
        if not _is_generated_output(output_dir) and not force:
            raise MarsSyncError(
                f"refusing to replace unmarked output directory: {output_dir}; "
                "inspect it and rerun with --force if it is safe to delete"
            )


def _patch_digests(patches: List[Path]) -> List[dict]:
    return [
        {
            "file": patch.name,
            "sha256": hashlib.sha256(patch.read_bytes()).hexdigest(),
        }
        for patch in patches
    ]


def _export_worktree(config: SyncConfig, worktree: Path, commit: str, patches: List[Path]) -> Path:
    staging = Path(tempfile.mkdtemp(prefix="export-", dir=config.cache_dir))
    try:
        for directory in config.export_dirs:
            source = worktree / config.upstream_prefix / directory
            if not source.is_dir():
                raise MarsSyncError(f"upstream export directory is missing: {source}")
            shutil.copytree(source, staging / directory)

        manifest = {
            "revision": commit,
            "upstream_prefix": config.upstream_prefix,
            "export_dirs": list(config.export_dirs),
            "patches": _patch_digests(patches),
        }
        (staging / ".mars-sync-manifest.json").write_text(
            json.dumps(manifest, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
    except Exception:
        shutil.rmtree(staging, ignore_errors=True)
        raise
    return staging


def _replace_output(staging: Path, output_dir: Path) -> None:
    output_dir.parent.mkdir(parents=True, exist_ok=True)
    if output_dir.is_symlink():
        output_dir.unlink()
    elif output_dir.exists():
        shutil.rmtree(output_dir)
    os.replace(staging, output_dir)


def sync(config: SyncConfig, upstream: Optional[str] = None, force: bool = False) -> str:
    patches = parse_series(config)
    _ensure_output_replaceable(config.output_dir, force)
    with _patched_worktree(config, patches, upstream) as (worktree, commit):
        staging = _export_worktree(config, worktree, commit, patches)
    _replace_output(staging, config.output_dir)
    return commit


def check(config: SyncConfig, upstream: Optional[str] = None) -> None:
    patches = parse_series(config)
    with _patched_worktree(config, patches, upstream):
        pass


def edit(config: SyncConfig, upstream: Optional[str] = None) -> Path:
    repo = _ensure_upstream_repo(config, upstream)
    commit = _resolve_commit(repo, config.revision)
    worktree = config.cache_dir / "edit"

    if worktree.exists():
        if _worktree_status(worktree):
            raise ValueError(
                f"edit worktree has uncommitted changes: {worktree}; "
                "commit or discard them before recreating it"
            )
        base = _read_worktree_base(worktree)
        if base is None:
            ancestor = _run_git(
                ["merge-base", "--is-ancestor", config.revision, "HEAD"],
                cwd=worktree,
                check=False,
            )
            if ancestor.returncode == 0:
                base = config.revision
                _write_worktree_base(worktree, base)
        if base == commit:
            return worktree
        if base is None or not _can_remove_worktree(worktree, base):
            raise ValueError(
                f"edit worktree {worktree} is based on a different upstream revision and has "
                "unexported commits; export them or remove the worktree explicitly before recreating it"
            )
        _remove_worktree(repo, worktree)

    _create_worktree(repo, config, commit, worktree)
    _write_worktree_base(worktree, commit)
    try:
        _apply_patches(worktree, parse_series(config), commit_each=True)
    except PatchConflictError as exc:
        raise PatchConflictError(
            f"{exc}\nedit worktree preserved at {worktree}; resolve it, commit the change, "
            "then run export-patches"
        ) from exc
    return worktree


def export_patches(config: SyncConfig, worktree: Optional[Path] = None) -> List[Path]:
    worktree = (worktree or (config.cache_dir / "edit")).resolve()
    if not worktree.is_dir():
        raise ValueError(f"edit worktree does not exist: {worktree}")
    if _worktree_status(worktree):
        raise ValueError(f"worktree has uncommitted changes; commit them before exporting: {worktree}")

    old_patches = parse_series(config)
    _ensure_upstream_repo(config)
    base_revision = _read_worktree_base(worktree)
    if base_revision is None:
        ancestor = _run_git(
            ["merge-base", "--is-ancestor", config.revision, "HEAD"],
            cwd=worktree,
            check=False,
        )
        if ancestor.returncode != 0:
            raise ValueError(
                f"cannot determine the upstream base revision for worktree {worktree}; "
                "recreate it through edit or update"
            )
        base_revision = config.revision
        _write_worktree_base(worktree, base_revision)

    output_dir = Path(tempfile.mkdtemp(prefix="format-patch-", dir=config.cache_dir))
    try:
        _run_git(
            ["format-patch", f"{base_revision}..HEAD", "-o", str(output_dir)],
            cwd=worktree,
        )
        generated = sorted(output_dir.glob("*.patch"))
        config.patch_dir.mkdir(parents=True, exist_ok=True)
        managed_names = {patch.name for patch in old_patches}
        exported: List[Path] = []
        for patch in generated:
            destination = config.patch_dir / patch.name
            if destination.exists() and patch.name not in managed_names:
                raise MarsSyncError(
                    f"refusing to overwrite unmanaged patch file: {destination}; "
                    "move it aside or add it to the current series first"
                )
            if destination in exported:
                raise MarsSyncError(f"duplicate generated patch filename: {patch.name}")
            exported.append(destination)

        old_series = config.series_file.read_text(encoding="utf-8")
        backup_dir = Path(tempfile.mkdtemp(prefix="patch-backup-", dir=config.cache_dir))
        series_tmp: Optional[Path] = None
        try:
            for old_patch in old_patches:
                shutil.copy2(old_patch, backup_dir / old_patch.name)
            for old_patch in old_patches:
                old_patch.unlink()

            for patch, destination in zip(generated, exported):
                shutil.move(str(patch), str(destination))

            fd, series_tmp_name = tempfile.mkstemp(
                prefix=".series-", dir=str(config.patch_dir), text=True
            )
            os.close(fd)
            series_tmp = Path(series_tmp_name)
            series_tmp.write_text(
                "".join(f"{patch.name}\n" for patch in exported),
                encoding="utf-8",
            )
            os.replace(series_tmp, config.series_file)
            series_tmp = None
        except Exception:
            for destination in exported:
                if destination.exists():
                    destination.unlink()
            for old_patch in old_patches:
                backup_patch = backup_dir / old_patch.name
                if backup_patch.is_file():
                    shutil.copy2(backup_patch, old_patch)
            config.series_file.write_text(old_series, encoding="utf-8")
            raise
        finally:
            if series_tmp is not None:
                series_tmp.unlink(missing_ok=True)
            shutil.rmtree(backup_dir, ignore_errors=True)

        _write_export_marker(worktree)
        return exported
    finally:
        shutil.rmtree(output_dir, ignore_errors=True)


def _fetch_candidate(repo: Path, config: SyncConfig, ref: str, upstream: Optional[str]) -> str:
    url = _normalize_upstream(upstream) or config.upstream_url
    fetched = _run_git(["fetch", "--no-tags", url, ref], cwd=repo, check=False)
    if fetched.returncode == 0:
        return _resolve_commit(repo, "FETCH_HEAD")

    if _is_full_commit_sha(ref):
        local = _run_git(["rev-parse", "--verify", f"{ref}^{{commit}}"], cwd=repo, check=False)
        if local.returncode == 0:
            return local.stdout.strip()
    detail = (fetched.stderr or fetched.stdout).strip()
    raise MarsSyncError(f"cannot fetch upstream ref {ref!r}:\n{detail}")


def _write_revision(config: SyncConfig, revision: str) -> None:
    raw = json.loads(config.config_path.read_text(encoding="utf-8"))
    raw["revision"] = revision
    config.config_path.write_text(json.dumps(raw, indent=2) + "\n", encoding="utf-8")


def update(config: SyncConfig, ref: str, upstream: Optional[str] = None) -> str:
    patches = parse_series(config)
    repo = _ensure_upstream_repo(config, upstream)
    revision = _fetch_candidate(repo, config, ref, upstream)
    conflict_worktree = config.cache_dir / "conflict"

    if conflict_worktree.exists():
        base = _read_worktree_base(conflict_worktree)
        if base is None or not _can_remove_worktree(conflict_worktree, base):
            raise MarsSyncError(
                f"conflict worktree {conflict_worktree} contains unexported commits or changes; "
                "resolve and export them before retrying update, or remove the worktree explicitly "
                "if they are intentionally discarded"
            )
        _remove_worktree(repo, conflict_worktree)

    _create_worktree(repo, config, revision, conflict_worktree)
    _write_worktree_base(conflict_worktree, revision)
    try:
        _apply_patches(conflict_worktree, patches, commit_each=True)
    except PatchConflictError as exc:
        raise PatchConflictError(
            f"{exc}\nconflict worktree preserved at {conflict_worktree}. Resolve and commit the "
            f"remaining change, run export-patches --worktree {conflict_worktree}, then rerun update."
        ) from exc

    _remove_worktree(repo, conflict_worktree)
    candidate_config = replace(config, revision=revision)
    sync(candidate_config, upstream=upstream)
    _write_revision(config, revision)
    return revision


def _default_config_path() -> Path:
    return (Path(__file__).resolve().parent.parent / "mars-sync.json").resolve()


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, default=_default_config_path())
    subparsers = parser.add_subparsers(dest="command", required=True)

    sync_parser = subparsers.add_parser("sync", help="apply patches and regenerate upstream sources")
    sync_parser.add_argument("--upstream", help="temporary local path or alternate Git URL")
    sync_parser.add_argument("--force", action="store_true", help="replace an unmarked output directory")

    check_parser = subparsers.add_parser("check", help="verify that the patch series applies")
    check_parser.add_argument("--upstream", help="temporary local path or alternate Git URL")

    edit_parser = subparsers.add_parser("edit", help="prepare a committed patch worktree")
    edit_parser.add_argument("--upstream", help="temporary local path or alternate Git URL")

    export_parser = subparsers.add_parser("export-patches", help="export commits as the patch series")
    export_parser.add_argument("--worktree", type=Path, help="edit/conflict worktree path")

    update_parser = subparsers.add_parser("update", help="validate a new revision and update the pin")
    update_parser.add_argument("--ref", required=True, help="upstream branch, tag, or commit")
    update_parser.add_argument("--upstream", help="temporary local path or alternate Git URL")

    args = parser.parse_args(argv)
    try:
        config = load_config(args.config)
        if args.command == "sync":
            revision = sync(config, upstream=args.upstream, force=args.force)
            print(f"synced {revision}")
        elif args.command == "check":
            check(config, upstream=args.upstream)
            print("patch series applies cleanly")
        elif args.command == "edit":
            print(edit(config, upstream=args.upstream))
        elif args.command == "export-patches":
            exported = export_patches(config, worktree=args.worktree)
            print(f"exported {len(exported)} patches")
        elif args.command == "update":
            revision = update(config, args.ref, upstream=args.upstream)
            print(f"updated and synced {revision}")
    except (ValueError, MarsSyncError) as exc:
        parser.exit(1, f"mars-sync: {exc}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
