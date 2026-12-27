from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile


HERE = Path(__file__).resolve().parent
SOURCE = HERE.parent
REPO = SOURCE.parents[1]
PERL = os.environ.get("PERL") or shutil.which("perl") or r"D:\dev\msys64\usr\bin\perl.exe"
MAKE = os.environ.get("MAKE") or shutil.which("make") or r"D:\dev\msys64\usr\bin\make.exe"


def command(args, cwd, env, success=True):
    result = subprocess.run(
        args, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
        capture_output=True, text=True, timeout=120,
    )
    if success and result.returncode:
        raise AssertionError(f"{args}: {result.returncode}\n{result.stdout}\n{result.stderr}")
    return result


def perl_library(path, perl_os):
    value = path.as_posix()
    if perl_os in ("cygwin", "msys") and re.match(r"^[A-Za-z]:/", value):
        return f"/{value[0].lower()}/{value[3:]}"
    return value


def assert_no_exe(root):
    assert not list(root.rglob("*.exe")), "user prohibits generating executable artifacts"


def main():
    env = os.environ.copy()
    for key in ("PERL5LIB", "PERLLIB", "PERL5OPT", "PRAXO_SPEC_ROOT"):
        env.pop(key, None)
    preferred = Path(r"D:\Users\hanhw1\AppData\Local\Temp\opencode")
    with tempfile.TemporaryDirectory(prefix="perl04-artifact-", dir=preferred if preferred.exists() else None) as tmp:
        root = Path(tmp)
        assert not root.is_relative_to(REPO)
        stage = root / "stage"
        stage.mkdir()
        manifest = SOURCE.joinpath("MANIFEST").read_text().splitlines()
        for relative in manifest:
            src = SOURCE / relative
            assert src.is_file(), f"missing distribution file: {relative}"
            assert src.suffix.lower() not in (".exe", ".xs", ".c", ".cpp", ".cc"), relative
            dst = stage / relative
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(src, dst)
        for folder in ("contract-0.4.0", "portable-config"):
            shutil.copytree(REPO / "spec" / folder, stage / "spec" / folder,
                            ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
        archive = root / "Praxo-Core-0.21.0.tar.gz"
        with tarfile.open(archive, "w:gz") as tar:
            tar.add(stage, arcname="Praxo-Core-0.21.0")
        unpack = root / "unpack"
        with tarfile.open(archive) as tar:
            tar.extractall(unpack, filter="data")
        dist = unpack / "Praxo-Core-0.21.0"
        installed = root / "installed"
        command([PERL, "Makefile.PL", f"INSTALL_BASE={installed.as_posix()}"], dist, env)
        makefile = (dist / "Makefile").read_text()
        for name in ("XS_FILES", "C_FILES", "EXE_FILES"):
            matches = re.findall(rf"^{name}[ \t]*=[ \t]*(.*)$", makefile, re.MULTILINE)
            assert not any(value.strip() for value in matches), f"non-pure build prohibited: {name}"
        command([MAKE, "pure_install"], dist, env)
        assert_no_exe(root)
        consumer = root / "consumer"
        shutil.copytree(dist / "tests", consumer / "tests")
        shutil.copytree(dist / "spec", consumer / "spec")
        perl_os = command([PERL, "-e", "print $^O"], consumer, env).stdout
        env["PERL5LIB"] = perl_library(installed / "lib/perl5", perl_os)
        env["PRAXO_INSTALL_ROOT"] = installed.as_posix()
        env["PRAXO_SPEC_ROOT"] = (consumer / "spec").as_posix()
        origin = command([PERL, (consumer / "tests/spec04_consumer.pl").as_posix()], consumer, env)
        origin_count = int(re.search(r"^1\.\.(\d+)$", origin.stdout, re.MULTILINE)[1])
        native = command([sys.executable, str(consumer / "tests/run_spec04.py")], consumer, env)
        print(native.stdout, end="")
        mcp = command([sys.executable, str(consumer / "tests/run_spec04_mcp.py")], consumer, env)
        print(mcp.stdout.splitlines()[-1])
        omitted = root / "omitted"
        shutil.copytree(installed, omitted, ignore=shutil.ignore_patterns("ConfigValidator.pm"))
        env["PERL5LIB"] = perl_library(omitted / "lib/perl5", perl_os)
        env["PRAXO_INSTALL_ROOT"] = omitted.as_posix()
        negative = command([PERL, (consumer / "tests/spec04_consumer.pl").as_posix()], consumer, env, False)
        assert negative.returncode != 0
        assert "ConfigValidator.pm" in negative.stderr
        assert_no_exe(root)
        print(f"artifact consumer passed: archive + MakeMaker install, {origin_count} version/origin assertions")
        print("omission negative control passed: missing Contract04/ConfigValidator.pm exits nonzero")


if __name__ == "__main__":
    main()
