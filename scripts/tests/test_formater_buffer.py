import os
import subprocess
import tempfile
import unittest
from pathlib import Path


class FormaterBufferTest(unittest.TestCase):
    def test_long_tag_does_not_truncate_body_tail(self):
        root = Path(__file__).resolve().parents[2]
        cpp = root / "xlog" / "src" / "main" / "cpp"
        mars = cpp / "mars"
        test_source = root / "xlog" / "src" / "test" / "native" / "formater_buffer_test.cc"
        compiler = os.environ.get("CXX", "c++")

        includes = [
            cpp,
            mars,
            mars / "comm",
            mars / "comm" / "xlogger",
            mars / "xlog",
            mars / "xlog" / "src",
            mars / "xlog" / "export_include",
        ]
        sources = [
            test_source,
            mars / "xlog" / "src" / "formater.cc",
            mars / "comm" / "ptrbuffer.cc",
            mars / "comm" / "xlogger" / "loginfo_extract.c",
        ]

        with tempfile.TemporaryDirectory(prefix="xlog-formater-") as temp_dir:
            executable = Path(temp_dir) / "formater_buffer_test"
            command = [compiler, "-std=c++14", "-DOHOS", "-DMARS_XLOG_MINIMAL"]
            command.extend(f"-I{path}" for path in includes)
            command.extend(str(path) for path in sources)
            command.extend(["-o", str(executable)])
            build = subprocess.run(command, text=True, capture_output=True, check=False)
            self.assertEqual(build.returncode, 0, build.stdout + build.stderr)

            result = subprocess.run([str(executable)], text=True, capture_output=True, check=False)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("formater long-tag buffer checks passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
