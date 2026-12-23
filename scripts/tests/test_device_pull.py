import tempfile
import unittest
from pathlib import Path

from scripts.device_test import HdcError, pull_logs

REMOTE_PATH = "/data/logs/stale.xlog"
REMOTE_DIR = "/data/logs"


class FakeHdc:
    def __init__(self, mode: str):
        self.mode = mode
        self.pull_calls = []

    def list_files(self, remote_dir: str, recursive: bool = False) -> list[str]:
        self.list_args = (remote_dir, recursive)
        return [REMOTE_PATH]

    def pull(self, remote_path: str, local_dir: Path) -> None:
        self.pull_calls.append((remote_path, Path(local_dir)))
        if self.mode == "partial_then_error":
            (Path(local_dir) / "stale.xlog").write_bytes(b"partial-new")
            raise HdcError("simulated transfer failure")
        if self.mode == "no_file_success":
            return
        if self.mode == "success":
            (Path(local_dir) / "stale.xlog").write_bytes(b"new-contents")
            return
        raise AssertionError(f"unknown fake mode: {self.mode}")


class PullLogsTest(unittest.TestCase):
    def setUp(self):
        self.temp_dir = tempfile.TemporaryDirectory(prefix="xlog-pull-test-")
        self.addCleanup(self.temp_dir.cleanup)
        self.root = Path(self.temp_dir.name)

    def test_unsuccessful_pull_never_reuses_or_corrupts_existing_target(self):
        for mode in ("no_file_success", "partial_then_error"):
            with self.subTest(mode=mode):
                out_dir = self.root / mode
                out_dir.mkdir()
                target = out_dir / "stale.xlog"
                target.write_bytes(b"stale-contents")
                unrelated = out_dir / "unrelated.txt"
                unrelated.write_bytes(b"keep-me")

                with self.assertRaises(HdcError):
                    pull_logs(FakeHdc(mode), REMOTE_DIR, out_dir)

                self.assertEqual(target.read_bytes(), b"stale-contents")
                self.assertEqual(unrelated.read_bytes(), b"keep-me")
                self.assertEqual(sorted(path.name for path in out_dir.iterdir()),
                                 ["stale.xlog", "unrelated.txt"])

    def test_successful_pull_replaces_target_with_downloaded_file(self):
        out_dir = self.root / "success"
        out_dir.mkdir()
        target = out_dir / "stale.xlog"
        target.write_bytes(b"stale-contents")
        unrelated = out_dir / "unrelated.txt"
        unrelated.write_bytes(b"keep-me")

        pulled = pull_logs(FakeHdc("success"), REMOTE_DIR, out_dir)

        self.assertEqual(pulled, [target])
        self.assertEqual(target.read_bytes(), b"new-contents")
        self.assertEqual(unrelated.read_bytes(), b"keep-me")
        self.assertEqual(sorted(path.name for path in out_dir.iterdir()),
                         ["stale.xlog", "unrelated.txt"])


if __name__ == "__main__":
    unittest.main()
