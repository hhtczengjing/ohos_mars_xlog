import os
import subprocess
import tempfile
import unittest
from pathlib import Path


class FileSizePolicyTest(unittest.TestCase):
    def test_rotation_uses_same_inclusive_threshold(self):
        root = Path(__file__).resolve().parents[2]
        source_dir = root / "xlog" / "src" / "main" / "cpp" / "mars" / "xlog" / "src"
        test_source = root / "xlog" / "src" / "test" / "native" / "file_size_policy_test.cc"
        compiler = os.environ.get("CXX", "c++")

        with tempfile.TemporaryDirectory(prefix="xlog-size-policy-") as temp_dir:
            executable = Path(temp_dir) / "file_size_policy_test"
            build = subprocess.run(
                [compiler, "-std=c++14", "-Wall", "-Wextra", "-Werror",
                 "-I", str(source_dir), str(test_source), "-o", str(executable)],
                text=True, capture_output=True, check=False)
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)

            result = subprocess.run([str(executable)], text=True, capture_output=True, check=False)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("file size policy checks passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
