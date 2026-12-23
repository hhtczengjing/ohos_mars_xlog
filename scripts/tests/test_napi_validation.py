import os
import subprocess
import tempfile
import unittest
from pathlib import Path


class NapiValidationTest(unittest.TestCase):
    def test_native_validator_boundaries(self):
        root = Path(__file__).resolve().parents[2]
        napi_dir = root / "xlog" / "src" / "main" / "cpp" / "napi"
        test_source = root / "xlog" / "src" / "test" / "native" / "napi_validation_test.cc"
        compiler = os.environ.get("CXX", "c++")

        with tempfile.TemporaryDirectory(prefix="xlog-napi-validation-") as temp_dir:
            executable = Path(temp_dir) / "napi_validation_test"
            build = subprocess.run(
                [compiler, "-std=c++14", "-Wall", "-Wextra", "-Werror",
                 "-I", str(napi_dir), str(test_source), "-o", str(executable)],
                text=True, capture_output=True, check=False)
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)

            result = subprocess.run([str(executable)], text=True, capture_output=True, check=False)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("native validation checks passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
