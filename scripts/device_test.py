#!/usr/bin/env python3
"""Device orchestration helpers for xlog HarmonyOS tests."""

from __future__ import annotations

import argparse
import json
import os
import shlex
import subprocess
import sys
import tempfile
import time
from pathlib import Path

try:
    from xlog_decode import XLogDecodeError, decode_file
except ImportError:  # when imported as scripts.device_test
    from scripts.xlog_decode import XLogDecodeError, decode_file

DEFAULT_HDC = "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"
DEFAULT_HVIGOR = "/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw"


class HdcError(RuntimeError):
    pass


class Hdc:
    def __init__(self, executable: str):
        self.executable = executable

    def run(self, args: list[str], check: bool = True) -> str:
        result = subprocess.run(
            [self.executable, *args],
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        if check and result.returncode != 0:
            raise HdcError(result.stdout.strip())
        return result.stdout

    def shell(self, command: str, check: bool = True) -> str:
        return self.run(["shell", command], check=check)

    def pull(self, remote: str, local_dir: Path) -> None:
        local_dir.mkdir(parents=True, exist_ok=True)
        output = self.run(["file", "recv", remote, str(local_dir)])
        if "FileTransfer finish" not in output and "finish" not in output.lower():
            # hdc still returns 0 for some successful pulls; keep output in the error.
            if "error" in output.lower() or "fail" in output.lower():
                raise HdcError(output.strip())

    def list_files(self, remote_dir: str, recursive: bool = False) -> list[str]:
        quoted = shlex.quote(remote_dir)
        command = f"find {quoted} -type f 2>/dev/null" if recursive else f"ls -1 {quoted} 2>/dev/null"
        output = self.shell(command, check=False)
        return [line.strip() for line in output.splitlines() if line.strip()]


def pull_logs(hdc: Hdc, remote_dir: str, out_dir: Path, include_mmap: bool = False,
              recursive: bool = False) -> list[Path]:
    pulled: list[Path] = []
    remote_root = remote_dir.rstrip("/")
    for remote_path in hdc.list_files(remote_root, recursive=recursive):
        name = Path(remote_path).name
        if name in {".", ".."}:
            continue
        if name.endswith(".mmap3") and not include_mmap:
            continue
        if not (name.endswith(".xlog") or name.endswith(".json") or name.endswith(".txt")
                or name.endswith(".log") or include_mmap):
            continue
        relative = remote_path[len(remote_root):].lstrip("/") if recursive else name
        target = out_dir / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix=f".{name}.pull-", dir=target.parent) as temp_name:
            download_dir = Path(temp_name)
            hdc.pull(remote_path, download_dir)
            downloaded = download_dir / name
            if not downloaded.is_file():
                raise HdcError(f"hdc pull did not download {remote_path} to {downloaded}")
            os.replace(downloaded, target)
        pulled.append(target)
    return pulled


def verify_manifest(root: Path, private_key_hex: str | None = None) -> tuple[list[dict], list[dict]]:
    passed: list[dict] = []
    failed: list[dict] = []

    for manifest_path in sorted(root.rglob("manifest.json")):
        manifest = json.loads(manifest_path.read_text())
        case_dir = manifest_path.parent
        for prefix, raw_sentinels in manifest.items():
            sentinels = raw_sentinels if isinstance(raw_sentinels, list) else [raw_sentinels]
            decoded = bytearray()
            files = sorted(case_dir.rglob(f"{prefix}*.xlog"))
            decode_error = ""
            for path in files:
                try:
                    decoded.extend(decode_file(path, private_key_hex, strict=True))
                except (XLogDecodeError, OSError) as exc:
                    decode_error = str(exc)
            for sentinel in sentinels:
                item = {
                    "manifest": str(manifest_path),
                    "prefix": prefix,
                    "sentinel": sentinel,
                    "files": [str(path) for path in files],
                }
                if decode_error:
                    item["error"] = decode_error
                    failed.append(item)
                elif files and sentinel.encode("utf-8") in decoded:
                    passed.append(item)
                else:
                    item["error"] = "sentinel not found in decoded logs"
                    failed.append(item)

        forbidden_path = case_dir / "forbidden.json"
        if forbidden_path.exists():
            forbidden = json.loads(forbidden_path.read_text())
            for prefix, tokens in forbidden.items():
                decoded = bytearray()
                files = sorted(case_dir.rglob(f"{prefix}*.xlog"))
                forbidden_error = ""
                for path in files:
                    try:
                        decoded.extend(decode_file(path, private_key_hex, strict=True))
                    except (XLogDecodeError, OSError) as exc:
                        forbidden_error = str(exc)
                if forbidden_error:
                    failed.append({
                        "manifest": str(manifest_path),
                        "prefix": prefix,
                        "error": forbidden_error,
                    })
                    continue
                for token in tokens:
                    if token.encode("utf-8") in decoded:
                        failed.append({
                            "manifest": str(manifest_path),
                            "prefix": prefix,
                            "forbidden": token,
                            "error": "forbidden sentinel was found in decoded logs",
                        })

    return passed, failed


def run_hvigor(task: str, module: str, product: str, build_mode: str) -> int:
    env = os.environ.copy()
    deveco = "/Applications/DevEco-Studio.app/Contents"
    env.setdefault("DEVECO_SDK_HOME", f"{deveco}/sdk")
    env["PATH"] = f"{deveco}/tools/ohpm/bin:{deveco}/tools/hvigor/bin:{deveco}/tools/node/bin:" + env.get("PATH", "")
    command = [
        env.get("HVIGORW", DEFAULT_HVIGOR),
        "--mode", "module",
        "-p", f"module={module}",
        "-p", f"product={product}",
        "-p", f"buildMode={build_mode}",
        task,
        "--no-daemon",
    ]
    return subprocess.run(command, env=env).returncode


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--hdc", default=os.environ.get("HDC", DEFAULT_HDC))
    sub = parser.add_subparsers(dest="command", required=True)

    pull = sub.add_parser("pull-logs")
    pull.add_argument("--remote-dir", required=True)
    pull.add_argument("--out", required=True, type=Path)
    pull.add_argument("--include-mmap", action="store_true")
    pull.add_argument("--recursive", action="store_true")

    stop = sub.add_parser("force-stop")
    stop.add_argument("--bundle", required=True)

    start = sub.add_parser("start")
    start.add_argument("--bundle", required=True)
    start.add_argument("--ability", default="EntryAbility")
    start.add_argument("--string-param", action="append", default=[], metavar="KEY=VALUE")

    tests = sub.add_parser("run-tests")
    tests.add_argument("--task", default="onDeviceTest")
    tests.add_argument("--module", default="xlog@default")
    tests.add_argument("--product", default="default")
    tests.add_argument("--build-mode", default="debug")

    verify = sub.add_parser("verify-content")
    verify.add_argument("--dir", required=True, type=Path)
    verify.add_argument("--report", type=Path)
    verify.add_argument("--private-key-file", type=Path)

    retention = sub.add_parser("check-retention")
    retention.add_argument("--run-id", required=True)
    retention.add_argument("--bundle", default="com.devzeng.xlog")
    retention.add_argument("--wait", type=int, default=125)
    retention.add_argument("--report", type=Path)

    args = parser.parse_args(argv)
    hdc = Hdc(args.hdc)

    try:
        if args.command == "pull-logs":
            files = pull_logs(hdc, args.remote_dir, args.out, args.include_mmap, args.recursive)
            print(f"pulled {len(files)} files to {args.out}")
            return 0
        if args.command == "force-stop":
            print(hdc.shell(f"aa force-stop {shlex.quote(args.bundle)}"))
            return 0
        if args.command == "start":
            command = f"aa start -a {shlex.quote(args.ability)} -b {shlex.quote(args.bundle)}"
            for parameter in args.string_param:
                key, value = parameter.split("=", 1)
                command += f" --ps {shlex.quote(key)} {shlex.quote(value)}"
            print(hdc.shell(command))
            return 0
        if args.command == "run-tests":
            return run_hvigor(args.task, args.module, args.product, args.build_mode)
        if args.command == "verify-content":
            private_key = args.private_key_file.read_text().strip() if args.private_key_file else None
            passed, failed = verify_manifest(args.dir, private_key)
            report = {"passed": passed, "failed": failed}
            if args.report:
                args.report.write_text(json.dumps(report, ensure_ascii=False, indent=2))
            print(f"sentinel checks: {len(passed)} passed, {len(failed)} failed")
            for item in failed:
                print(f"FAIL {item['prefix']}: {item['error']}", file=sys.stderr)
            return 1 if failed else 0
        if args.command == "check-retention":
            root = (f"/data/app/el2/100/base/{args.bundle}/haps/entry/files/"
                    f"xlog-device-tests/retention_{args.run_id}")
            if args.wait > 0:
                print(f"waiting {args.wait}s for retention cleanup in {root}")
                time.sleep(args.wait)
            files = hdc.list_files(root, recursive=True)
            expired = [name for name in files
                       if Path(name).name.startswith(f"expired_{args.run_id}")
                       and name.endswith(".xlog")]
            current = [name for name in files
                       if Path(name).name.startswith(f"current_{args.run_id}")
                       and name.endswith(".xlog")]
            result = {"expired": expired, "current": current}
            if args.report:
                args.report.write_text(json.dumps(result, ensure_ascii=False, indent=2))
            print(f"retention: expired={len(expired)} current={len(current)}")
            return 0 if not expired and current else 1
    except (HdcError, OSError, json.JSONDecodeError, ValueError) as exc:
        print(f"device_test: {exc}", file=sys.stderr)
        return 2

    return 2


if __name__ == "__main__":
    raise SystemExit(main())
