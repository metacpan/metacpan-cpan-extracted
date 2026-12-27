from __future__ import annotations

import json
import os
from pathlib import Path
import queue
import shutil
import subprocess
import sys
import tempfile
import threading


HERE = Path(__file__).resolve().parent
SPEC = Path(os.environ.get("PRAXO_SPEC_ROOT", HERE.parents[2] / "spec"))
PERL = os.environ.get("PERL") or shutil.which("perl") or r"D:\dev\msys64\usr\bin\perl.exe"


def run(args, env):
    result = subprocess.run(
        [PERL, (HERE / "spec04_lifecycle.pl").as_posix(), *args],
        cwd=HERE.parent, env=env, stdin=subprocess.DEVNULL,
        capture_output=True, text=True, timeout=60,
    )
    print(result.stdout, end="")
    if result.stderr:
        print(result.stderr, file=sys.stderr, end="")
    if result.returncode:
        raise AssertionError(f"MCP lifecycle failed: {result.returncode}")
    return result.stdout


def main():
    env = os.environ.copy()
    for key in list(env):
        if key.lower() in ("http_proxy", "https_proxy", "all_proxy"):
            del env[key]
    env["NO_PROXY"] = "*"
    with tempfile.TemporaryDirectory(prefix="praxo-perl-mcp-") as tmp:
        log = Path(tmp) / "stdio.jsonl"
        env["PRAXO_FAKE_MCP_LOG"] = str(log)
        run(["stdio", sys.executable, str(SPEC / "portable-config/fixtures/fake_mcp_server.py")], env)
        messages = [json.loads(line) for line in log.read_text().splitlines()]
        assert sum(m["method"] == "tools/call" for m in messages) == 1
        assert sum(m["method"] == "initialize" for m in messages) == 3
        log = Path(tmp) / "http.jsonl"
        env["PRAXO_FAKE_MCP_LOG"] = str(log)
        process = subprocess.Popen(
            [sys.executable, "-u", str(SPEC / "portable-config/fixtures/fake_mcp_http_server.py")],
            env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True,
        )
        try:
            lines = queue.Queue()
            threading.Thread(target=lambda: lines.put(process.stdout.readline()), daemon=True).start()
            url = json.loads(lines.get(timeout=10))["url"]
            run(["http", sys.executable, "", url], env)
            messages = [json.loads(line) for line in log.read_text().splitlines()]
            assert sum(m["method"] == "tools/call" for m in messages) == 1
            assert sum(m["method"] == "initialize" for m in messages) == 3
            assert sum(m["method"] == "DELETE" for m in messages) == 3
        finally:
            process.terminate()
            process.communicate(timeout=10)
    print("MCP lifecycle passed: stdio + loopback HTTP, allow/deny/rollback, 3 reaps, 3 DELETEs")


if __name__ == "__main__":
    main()
