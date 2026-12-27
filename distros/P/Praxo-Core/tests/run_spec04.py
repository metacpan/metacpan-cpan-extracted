from __future__ import annotations

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


HERE = Path(__file__).resolve().parent
PERL = os.environ.get("PERL") or shutil.which("perl") or r"D:\dev\msys64\usr\bin\perl.exe"
SUITES = ("governance", "config", "delegation", "agent", "lifecycle")


def main():
    counts = {}
    for suite in SUITES:
        result = subprocess.run(
            [PERL, (HERE / f"spec04_{suite}.pl").as_posix()],
            cwd=HERE.parent, stdin=subprocess.DEVNULL,
            capture_output=True, text=True, timeout=90,
        )
        if result.returncode:
            print(result.stdout, end="")
            print(result.stderr, end="", file=sys.stderr)
            raise SystemExit(result.returncode)
        plan = re.findall(r"^1\.\.(\d+)$", result.stdout, flags=re.MULTILINE)
        assert len(plan) == 1 and "not ok" not in result.stdout, result.stdout
        counts[suite] = int(plan[0])
        print(f"{suite}: {counts[suite]} assertions passed")
    print(f"SPEC04 native suites passed: {sum(counts.values())} assertions")


if __name__ == "__main__":
    main()
