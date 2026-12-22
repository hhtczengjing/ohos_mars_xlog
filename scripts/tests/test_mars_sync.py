import copy
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

PROJECT_SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT_SCRIPTS))

try:
    import mars_sync
except ModuleNotFoundError:
    mars_sync = None


class TempProjectTestCase(unittest.TestCase):
    def setUp(self):
        if mars_sync is None:
            self.fail("mars_sync module is not implemented")
        self.temp_dir = tempfile.TemporaryDirectory()
        self.root = Path(self.temp_dir.name)
        self.config_path = self.root / "mars-sync.json"
        self.config_data = {
            "upstream_url": "https://example.invalid/mars.git",
            "revision": "0123456789abcdef0123456789abcdef01234567",
            "upstream_prefix": "mars",
            "output_dir": "xlog/src/main/cpp/mars",
            "cache_dir": ".mars-sync",
            "patch_dir": "patches/mars",
            "series_file": "series",
            "export_dirs": ["xlog", "comm"],
        }
        self.write_config()

    def tearDown(self):
        self.temp_dir.cleanup()

    def write_config(self, **overrides):
        data = copy.deepcopy(self.config_data)
        data.update(overrides)
        self.config_path.write_text(json.dumps(data), encoding="utf-8")
        return data

    def load_config(self):
        return mars_sync.load_config(self.config_path)

    def write_series(self, *entries):
        patch_dir = self.root / self.config_data["patch_dir"]
        patch_dir.mkdir(parents=True, exist_ok=True)
        series_path = patch_dir / self.config_data["series_file"]
        series_path.write_text("\n".join(entries) + ("\n" if entries else ""), encoding="utf-8")
        return series_path


class ConfigValidationTest(TempProjectTestCase):
    def test_rejects_output_path_outside_project(self):
        self.write_config(output_dir="../outside")
        with self.assertRaises(ValueError):
            self.load_config()

    def test_rejects_export_dir_outside_upstream(self):
        self.write_config(export_dirs=["xlog", "../secret"])
        with self.assertRaises(ValueError):
            self.load_config()

    def test_rejects_duplicate_export_dirs(self):
        self.write_config(export_dirs=["xlog", "xlog"])
        with self.assertRaises(ValueError):
            self.load_config()

    def test_series_rejects_escaping_patch(self):
        self.write_series("../outside.patch")
        config = self.load_config()
        with self.assertRaises(ValueError):
            mars_sync.parse_series(config)

    def test_series_rejects_missing_patch(self):
        self.write_series("0001-missing.patch")
        config = self.load_config()
        with self.assertRaises(ValueError):
            mars_sync.parse_series(config)

    def test_rejects_absolute_output_and_export_paths(self):
        self.write_config(output_dir="/tmp/mars-output")
        with self.assertRaises(ValueError):
            self.load_config()

        self.write_config(export_dirs=["/tmp/mars-export"])
        with self.assertRaises(ValueError):
            self.load_config()

    def test_series_rejects_absolute_and_duplicate_entries(self):
        self.write_series("/tmp/outside.patch")
        with self.assertRaises(ValueError):
            mars_sync.parse_series(self.load_config())

        patch_dir = self.root / self.config_data["patch_dir"]
        patch_dir.mkdir(parents=True, exist_ok=True)
        (patch_dir / "0001-real.patch").write_text("diff --git a/a b/a\n", encoding="utf-8")
        self.write_series("0001-real.patch", "0001-real.patch")
        with self.assertRaises(ValueError):
            mars_sync.parse_series(self.load_config())

    def test_series_rejects_non_patch_file(self):
        self.write_series("notes.txt")
        patch_dir = self.root / self.config_data["patch_dir"]
        (patch_dir / "notes.txt").write_text("not a patch\n", encoding="utf-8")
        with self.assertRaises(ValueError):
            mars_sync.parse_series(self.load_config())


class SyncIntegrationTest(TempProjectTestCase):
    def setUp(self):
        super().setUp()
        for name in ("sync", "check"):
            if not hasattr(mars_sync, name):
                self.fail(f"mars_sync.{name} is not implemented")
        self.upstream_temp = tempfile.TemporaryDirectory()
        self.upstream = Path(self.upstream_temp.name)
        self.git("init", "-q")
        self.git("config", "user.name", "Mars Sync Test")
        self.git("config", "user.email", "mars-sync@example.invalid")
        self.write_upstream("mars/xlog/a.txt", "base\n")
        self.write_upstream("mars/comm/b.txt", "comm\n")
        self.write_upstream("mars/stn/ignored.txt", "stn\n")
        self.git("add", "-A")
        self.git("commit", "-qm", "initial upstream")
        self.revision = self.git("rev-parse", "HEAD")
        self.config_data["revision"] = self.revision
        self.config_data["upstream_url"] = str(self.upstream)
        self.write_config()
        self.write_series()
        self.git_env_keys = (
            "GIT_AUTHOR_NAME",
            "GIT_AUTHOR_EMAIL",
            "GIT_COMMITTER_NAME",
            "GIT_COMMITTER_EMAIL",
        )
        self.old_git_env = {key: os.environ.get(key) for key in self.git_env_keys}
        for key in self.git_env_keys:
            os.environ[key] = "mars-sync@example.invalid" if "EMAIL" in key else "Mars Sync Test"

    def tearDown(self):
        for key, old_value in self.old_git_env.items():
            if old_value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = old_value
        self.upstream_temp.cleanup()
        super().tearDown()

    def git(self, *args, cwd=None):
        result = subprocess.run(
            ["git", *args],
            cwd=cwd or self.upstream,
            check=True,
            text=True,
            capture_output=True,
        )
        return result.stdout.strip()

    def write_upstream(self, relative, content):
        path = self.upstream / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")

    def commit_upstream(self, message):
        self.git("add", "-A")
        self.git("commit", "-qm", message)
        return self.git("rev-parse", "HEAD")

    @property
    def output(self):
        return self.root / self.config_data["output_dir"]

    def prepare_ordered_patches(self):
        patch_dir = self.root / self.config_data["patch_dir"]
        patch_dir.mkdir(parents=True, exist_ok=True)
        for name, old, new in (
            ("0001-first.patch", "base", "first"),
            ("0002-second.patch", "first", "second"),
        ):
            patch = (
                "diff --git a/mars/xlog/a.txt b/mars/xlog/a.txt\n"
                "--- a/mars/xlog/a.txt\n"
                "+++ b/mars/xlog/a.txt\n"
                "@@ -1 +1 @@\n"
                f"-{old}\n"
                f"+{new}\n"
            )
            (patch_dir / name).write_text(patch, encoding="utf-8")
        self.write_series("0001-first.patch", "0002-second.patch")

    def test_sync_applies_patches_in_order_and_exports_only_allowed_dirs(self):
        self.prepare_ordered_patches()

        revision = mars_sync.sync(self.load_config(), upstream=str(self.upstream))

        self.assertEqual(self.revision, revision)
        self.assertEqual("second", (self.output / "xlog/a.txt").read_text(encoding="utf-8").strip())
        self.assertTrue((self.output / "comm/b.txt").is_file())
        self.assertFalse((self.output / "stn").exists())
        manifest = json.loads((self.output / ".mars-sync-manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(self.revision, manifest["revision"])

    def test_repeated_sync_succeeds_and_restores_patched_output(self):
        self.prepare_ordered_patches()
        config = self.load_config()

        mars_sync.sync(config, upstream=str(self.upstream))
        (self.output / "xlog/a.txt").write_text("direct local edit\n", encoding="utf-8")
        mars_sync.sync(config, upstream=str(self.upstream))

        self.assertEqual("second", (self.output / "xlog/a.txt").read_text(encoding="utf-8").strip())

    def test_sync_refuses_unmarked_real_output_directory(self):
        self.output.mkdir(parents=True)
        sentinel = self.output / "user-work.txt"
        sentinel.write_text("do not delete\n", encoding="utf-8")

        with self.assertRaises(mars_sync.MarsSyncError):
            mars_sync.sync(self.load_config(), upstream=str(self.upstream))

        self.assertEqual("do not delete\n", sentinel.read_text(encoding="utf-8"))

    def test_sync_replaces_symlink_without_deleting_target(self):
        with tempfile.TemporaryDirectory() as target_name:
            target = Path(target_name)
            keep = target / "keep.txt"
            keep.write_text("external\n", encoding="utf-8")
            self.output.parent.mkdir(parents=True, exist_ok=True)
            self.output.symlink_to(target, target_is_directory=True)

            mars_sync.sync(self.load_config(), upstream=str(self.upstream))

            self.assertTrue(keep.is_file())
            self.assertFalse(self.output.is_symlink())
            self.assertTrue((self.output / ".mars-sync-manifest.json").is_file())

    def test_check_does_not_modify_existing_output(self):
        self.output.mkdir(parents=True)
        sentinel = self.output / "sentinel.txt"
        sentinel.write_text("unchanged\n", encoding="utf-8")
        self.prepare_ordered_patches()

        mars_sync.check(self.load_config(), upstream=str(self.upstream))

        self.assertEqual("unchanged\n", sentinel.read_text(encoding="utf-8"))


    def require_patch_workflow(self):
        for name in ("edit", "export_patches", "update", "PatchConflictError"):
            if not hasattr(mars_sync, name):
                self.fail(f"mars_sync.{name} is not implemented")

    def test_edit_commit_export_sync_round_trip(self):
        self.require_patch_workflow()
        self.prepare_ordered_patches()
        config = self.load_config()

        worktree = mars_sync.edit(config, upstream=str(self.upstream))
        self.assertEqual(config.cache_dir / "edit", worktree)
        (worktree / "mars/xlog/a.txt").write_text("third\n", encoding="utf-8")
        self.git("add", "-A", cwd=worktree)
        self.git("commit", "-qm", "third change", cwd=worktree)

        exported = mars_sync.export_patches(config)
        self.assertEqual(3, len(exported))
        self.assertEqual(3, len(mars_sync.parse_series(self.load_config())))

        mars_sync.sync(config, upstream=str(self.upstream))
        self.assertEqual("third", (self.output / "xlog/a.txt").read_text(encoding="utf-8").strip())

    def test_export_refuses_dirty_worktree(self):
        self.require_patch_workflow()
        config = self.load_config()
        worktree = mars_sync.edit(config, upstream=str(self.upstream))
        (worktree / "mars/xlog/a.txt").write_text("uncommitted\n", encoding="utf-8")
        series_path = config.series_file
        before = series_path.read_text(encoding="utf-8")

        with self.assertRaises(ValueError):
            mars_sync.export_patches(config)

        self.assertEqual(before, series_path.read_text(encoding="utf-8"))
        self.assertEqual([], list(config.patch_dir.glob("*.patch")))

    def test_update_conflict_does_not_change_revision(self):
        self.require_patch_workflow()
        self.prepare_ordered_patches()
        config = self.load_config()
        self.write_upstream("mars/xlog/a.txt", "upstream changed base\n")
        candidate = self.commit_upstream("conflicting upstream change")

        with self.assertRaises(mars_sync.PatchConflictError):
            mars_sync.update(config, candidate, upstream=str(self.upstream))

        raw = json.loads(self.config_path.read_text(encoding="utf-8"))
        self.assertEqual(self.revision, raw["revision"])
        self.assertTrue((config.cache_dir / "conflict").is_dir())

    def test_update_success_updates_revision_and_manifest(self):
        self.require_patch_workflow()
        self.prepare_ordered_patches()
        config = self.load_config()
        self.write_upstream("mars/comm/b.txt", "upstream comm\n")
        candidate = self.commit_upstream("compatible upstream change")

        result = mars_sync.update(config, candidate, upstream=str(self.upstream))

        self.assertEqual(candidate, result)
        raw = json.loads(self.config_path.read_text(encoding="utf-8"))
        self.assertEqual(candidate, raw["revision"])
        manifest = json.loads((self.output / ".mars-sync-manifest.json").read_text(encoding="utf-8"))
        self.assertEqual(candidate, manifest["revision"])
        self.assertEqual("second", (self.output / "xlog/a.txt").read_text(encoding="utf-8").strip())


    def test_conflict_resolution_export_and_retry_excludes_upstream_commits(self):
        self.require_patch_workflow()
        self.prepare_ordered_patches()
        config = self.load_config()
        self.write_upstream("mars/xlog/a.txt", "upstream changed base\n")
        self.commit_upstream("conflicting upstream change")
        self.write_upstream("mars/comm/upstream-only.txt", "upstream\n")
        candidate = self.commit_upstream("second upstream change")

        with self.assertRaises(mars_sync.PatchConflictError):
            mars_sync.update(config, candidate, upstream=str(self.upstream))

        conflict = config.cache_dir / "conflict"
        (conflict / "mars/xlog/a.txt").write_text("second\n", encoding="utf-8")
        self.git("add", "-A", cwd=conflict)
        self.git("commit", "-qm", "resolve xlog patch conflict", cwd=conflict)

        exported = mars_sync.export_patches(config, worktree=conflict)
        self.assertEqual(1, len(exported))
        patch_text = exported[0].read_text(encoding="utf-8")
        self.assertNotIn("mars/comm/upstream-only.txt", patch_text)

        result = mars_sync.update(config, candidate, upstream=str(self.upstream))
        self.assertEqual(candidate, result)
        raw = json.loads(self.config_path.read_text(encoding="utf-8"))
        self.assertEqual(candidate, raw["revision"])
        self.assertEqual("second", (self.output / "xlog/a.txt").read_text(encoding="utf-8").strip())


    def test_edit_refuses_old_base_with_unexported_commits_then_recreates_after_export(self):
        self.require_patch_workflow()
        config = self.load_config()
        worktree = mars_sync.edit(config, upstream=str(self.upstream))
        (worktree / "mars/xlog/a.txt").write_text("edited\n", encoding="utf-8")
        self.git("add", "-A", cwd=worktree)
        self.git("commit", "-qm", "custom edit", cwd=worktree)
        old_head = self.git("rev-parse", "HEAD", cwd=worktree)

        self.write_upstream("mars/comm/b.txt", "new base\n")
        candidate = self.commit_upstream("new compatible base")
        self.config_data["revision"] = candidate
        self.write_config()
        new_config = self.load_config()

        with self.assertRaises(ValueError):
            mars_sync.edit(new_config, upstream=str(self.upstream))
        self.assertEqual(old_head, self.git("rev-parse", "HEAD", cwd=worktree))

        mars_sync.export_patches(config, worktree=worktree)
        recreated = mars_sync.edit(new_config, upstream=str(self.upstream))
        self.assertEqual(candidate, self.git("rev-parse", "HEAD~1", cwd=recreated))

    def test_export_refuses_to_overwrite_unmanaged_patch_collision(self):
        self.require_patch_workflow()
        config = self.load_config()
        worktree = mars_sync.edit(config, upstream=str(self.upstream))
        (worktree / "mars/xlog/a.txt").write_text("custom\n", encoding="utf-8")
        self.git("add", "-A", cwd=worktree)
        self.git("commit", "-qm", "custom change", cwd=worktree)

        collision = config.patch_dir / "0001-custom-change.patch"
        collision.write_text("unmanaged patch\n", encoding="utf-8")

        with self.assertRaises(mars_sync.MarsSyncError):
            mars_sync.export_patches(config, worktree=worktree)
        self.assertEqual("unmanaged patch\n", collision.read_text(encoding="utf-8"))

    def test_update_fetch_failure_does_not_use_stale_local_branch(self):
        self.require_patch_workflow()
        config = self.load_config()
        mars_sync.sync(config, upstream=str(self.upstream))
        branch = self.git("symbolic-ref", "--short", "HEAD")

        with self.assertRaises(mars_sync.MarsSyncError):
            mars_sync.update(config, branch, upstream="/definitely/missing/mars-remote")

        raw = json.loads(self.config_path.read_text(encoding="utf-8"))
        self.assertEqual(self.revision, raw["revision"])

    def test_update_accepts_relative_local_upstream_path(self):
        self.require_patch_workflow()
        config = self.load_config()
        mars_sync.sync(config, upstream=str(self.upstream))
        self.write_upstream("mars/comm/b.txt", "relative upstream\n")
        candidate = self.commit_upstream("relative path update")
        link = Path.cwd() / f".mars-relative-upstream-{os.getpid()}"
        if link.exists() or link.is_symlink():
            link.unlink()
        link.symlink_to(self.upstream, target_is_directory=True)
        try:
            result = mars_sync.update(config, candidate, upstream=link.name)
        finally:
            link.unlink()

        self.assertEqual(candidate, result)
        raw = json.loads(self.config_path.read_text(encoding="utf-8"))
        self.assertEqual(candidate, raw["revision"])


class CMakeScopeTest(unittest.TestCase):
    def test_cmake_does_not_add_unrelated_modules_or_openssl(self):
        cmake_path = PROJECT_SCRIPTS.parent / "xlog/src/main/cpp/CMakeLists.txt"
        text = cmake_path.read_text(encoding="utf-8")

        for module in ("app", "baseevent", "boot", "sdt", "stn"):
            with self.subTest(module=module):
                self.assertNotRegex(text, rf"add_subdirectory\([^\n]*/{module}(?:\s|\))")
        self.assertNotIn("mars/openssl/include", text)
        self.assertNotIn("${NAPI_MARS_PATH}/comm/network", text)

    def test_cmake_explains_how_to_generate_missing_sources(self):
        cmake_path = PROJECT_SCRIPTS.parent / "xlog/src/main/cpp/CMakeLists.txt"
        text = cmake_path.read_text(encoding="utf-8")
        self.assertIn("Run python3 scripts/mars_sync.py sync first.", text)


if __name__ == "__main__":
    unittest.main()
