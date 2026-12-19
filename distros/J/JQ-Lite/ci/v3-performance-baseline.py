#!/usr/bin/env python3
"""Development-only, correctness-checked CLI measurements; Python stdlib only."""

import argparse
import datetime
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import random
import signal
import statistics
import subprocess
import tempfile
import time


QUERIES = {
    "extract": ".[0].name",
    "filter": "[.[] | select(.id > 10)]",
    "sum": "map(.value) | add",
    "sort": "sort_by(.id)",
}


def same_json(left, right):
    if isinstance(left, bool) or isinstance(right, bool):
        return left is right
    if isinstance(left, list) and isinstance(right, list):
        return len(left) == len(right) and all(
            same_json(a, b) for a, b in zip(left, right)
        )
    if isinstance(left, dict) and isinstance(right, dict):
        return left.keys() == right.keys() and all(
            same_json(left[key], right[key]) for key in left
        )
    return left == right


def checked_output(process):
    if process.returncode or process.stderr:
        raise ValueError(
            f"exit {process.returncode}; stderr: "
            + process.stderr.decode(errors="replace")[:300]
        )
    # Reject NaN/Infinity, which are not JSON numbers.
    def invalid_constant(value):
        raise ValueError("non-JSON constant: " + value)
    return json.loads(process.stdout, parse_constant=invalid_constant)


def process_group(command, source, output, diagnostics, limit):
    """Reap GNU time and the interpreter on timeout, keeping large stdout on disk."""
    with subprocess.Popen(
        command, stdin=source, stdout=output, stderr=subprocess.PIPE,
        start_new_session=True,
    ) as child:
        try:
            _, errors = child.communicate(timeout=limit)
            diagnostics.write(errors)
            return child.returncode
        except subprocess.TimeoutExpired:
            try:
                os.killpg(child.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            _, errors = child.communicate()
            diagnostics.write(errors)
            raise


def measure(command, fixture, directory, limit, rss=True):
    output, diagnostics = directory / "stdout", directory / "stderr"
    rss_file = directory / "rss"
    if rss:
        command = ["/usr/bin/time", "-f", "%M", "-o", str(rss_file), *command]
    with fixture.open("rb") as source, output.open("wb") as out, diagnostics.open("wb") as err:
        start = time.perf_counter()
        code = process_group(command, source, out, err, limit)
        elapsed = (time.perf_counter() - start) * 1000
    # JSON decoding and verification happen outside the wall-time measurement.
    process = subprocess.CompletedProcess(command, code, output.read_bytes(), diagnostics.read_bytes())
    actual = checked_output(process)
    sample = {"wall_ms": elapsed}
    if rss:
        sample["peak_rss_kib"] = int(rss_file.read_text().strip())
    return actual, sample


def summary(samples, key):
    values = [sample[key] for sample in samples]
    result = {"median": statistics.median(values), "min": min(values), "max": max(values)}
    if len(values) >= 2:
        quartiles = statistics.quantiles(values, n=4, method="inclusive")
        result.update(q1=quartiles[0], q3=quartiles[2])
    return result


def optional_command(command):
    try:
        return subprocess.check_output(command, stderr=subprocess.DEVNULL, timeout=10).decode().strip()
    except (OSError, subprocess.SubprocessError):
        return None


def runtime_metadata(root):
    files = sorted((root / "lib").rglob("*.pm")) + [root / "bin/jq-lite"]
    manifest = []
    for path in files:
        data = path.read_bytes()
        manifest.append({"path": str(path.relative_to(root)), "bytes": len(data),
                         "sha256": hashlib.sha256(data).hexdigest()})
    return {
        "git_revision": optional_command(["git", "-C", str(root), "rev-parse", "HEAD"]),
        "runtime_diff": optional_command(["git", "-C", str(root), "status", "--porcelain", "--untracked-files=all", "--ignored=matching", "--", "lib", "bin"]),
        "runtime_files": manifest,
        "runtime_bytes": sum(item["bytes"] for item in manifest),
    }


def verify_runtime_revision(name, metadata, expected):
    """Reject a wrong SHA or modified runtime when an immutable pin is requested."""
    if expected is None:
        return
    if metadata["git_revision"] != expected:
        raise ValueError(f"{name} revision mismatch: expected {expected}, "
                         f"got {metadata['git_revision']}")
    if metadata["runtime_diff"] != "":
        raise ValueError(f"{name} runtime checkout is dirty or could not be verified")


def file_sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def environment(commands, roots):
    perl = optional_command([
        "perl", "-MConfig", "-MJSON::PP", "-e",
        'print JSON::PP->new->canonical->encode({version=>"$^V",'
        'arch=>$Config::Config{archname},json_pp=>$JSON::PP::VERSION})',
    ])
    return {
        "platform": platform.platform(), "machine": platform.machine(),
        "python": platform.python_version(), "perl": json.loads(perl) if perl else None,
        "cpu": optional_command(["lscpu"]), "memory": optional_command(["free", "-b"]),
        "jq": optional_command(commands["jq"] + ["--version"]),
        "gnu_time": optional_command(["/usr/bin/time", "--version"]),
        "settings": {key: os.environ.get(key) for key in ("PERL5LIB", "PERL5OPT", "LANG", "LC_ALL")},
        "implementations": {name: runtime_metadata(root) for name, root in roots.items()},
    }


def fixture_file(directory, target):
    # Keep the original #964 generator and bytes unchanged for comparability.
    row = {"id": 123, "value": 7, "name": "example"}
    count = max(1, target // len(json.dumps(row)))
    fixture = directory / "input.json"
    # Write incrementally so generating 100 MiB does not retain millions of dicts.
    with fixture.open("w", encoding="utf-8", newline="") as output:
        output.write("[")
        for index in range(count):
            if index:
                output.write(", ")
            output.write(json.dumps(dict(row, id=index % 1000)))
        output.write("]")
    return fixture


def preflight(commands):
    rows = [{"id": 2, "name": "second-key"}, {"id": 1, "name": "first-tie"},
            {"id": 1, "name": "second-tie"}]
    expected = [rows[1], rows[2], rows[0]]
    for name, command in commands.items():
        process = subprocess.run(command + ["-c", "sort_by(.id)"], input=json.dumps(rows).encode(),
                                 capture_output=True, timeout=10)
        if not same_json(checked_output(process), expected):
            raise ValueError("sort-tie correctness failure: " + name)


def save(report, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    temporary.replace(path)


def run_workload(commands, fixture, directory, query, trials, limit, budget, rng, rss,
                 on_progress=lambda records: None):
    reference, _ = measure(commands["jq"] + ["-c", query], fixture, directory, limit, rss=False)
    records = {name: {"status": "running", "samples": [], "warmup": None} for name in commands}
    used = {name: 0 for name in commands}
    on_progress(records)
    for trial in range(trials + 1):
        order = list(commands)
        rng.shuffle(order)
        for name in order:
            record = records[name]
            if record["status"] == "failed":
                continue
            budget_left = budget - used[name]
            remaining = min(limit, budget_left)
            started = time.perf_counter()
            try:
                if remaining <= 0:
                    raise ValueError(f"{budget}-second workload budget exhausted")
                actual, sample = measure(commands[name] + ["-c", query], fixture, directory, remaining, rss)
                used[name] += sample["wall_ms"] / 1000
                if not same_json(actual, reference):
                    raise ValueError("ordered, typed JSON output differs from jq 1.7")
                if trial:
                    record["samples"].append(sample)
                else:
                    record["warmup"] = sample
            except (ValueError, OSError, subprocess.SubprocessError) as error:
                record["status"] = "failed"
                if isinstance(error, subprocess.TimeoutExpired):
                    reason = "workload_budget" if budget_left < limit else "trial_timeout"
                    record["error"] = f"{reason}: timeout after {remaining:.3f}s"
                else:
                    reason = "workload_budget" if remaining <= 0 else "command_or_output"
                    record["error"] = str(error)
                record["failure_kind"] = reason
                record["attempt_limit_seconds"] = max(0, remaining)
                record["used_process_seconds"] = used[name]
                record["failed_trial"] = trial
                record["failed_attempt_wall_ms"] = (time.perf_counter() - started) * 1000
            finally:
                on_progress(records)
    for record in records.values():
        record["completed_trials"] = len(record["samples"])
        if record["status"] != "failed":
            record["status"] = "passed"
            record["wall_ms"] = summary(record["samples"], "wall_ms")
            if rss:
                record["peak_rss_kib"] = summary(record["samples"], "peak_rss_kib")
    on_progress(records)
    return records


def positive_int(value):
    number = int(value)
    if number <= 0:
        raise argparse.ArgumentTypeError("must be positive")
    return number


def measurement_limits(fixture_bytes, trials, trial_timeout=None, workload_budget=None):
    slow = fixture_bytes >= 10485760
    limit = trial_timeout if trial_timeout is not None else (120 if slow else 30)
    # Allow every requested large-input trial plus its warmup to finish.
    budget = workload_budget if workload_budget is not None else ((trials + 1) * limit if slow else 90)
    return limit, budget


def positive_float(value):
    number = float(value)
    if not math.isfinite(number) or number <= 0:
        raise argparse.ArgumentTypeError("must be positive and finite")
    return number


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--v2-root", type=Path, required=True)
    parser.add_argument("--v3-root", type=Path, required=True)
    parser.add_argument("--expect-v2-revision", help="require this exact clean v2 runtime commit")
    parser.add_argument("--expect-v3-revision", help="require this exact clean v3 runtime commit")
    parser.add_argument("--fixture-bytes", type=positive_int, default=1024)
    parser.add_argument("--workload", choices=["all", *QUERIES], default="all")
    parser.add_argument("--trials", type=positive_int, default=10)
    parser.add_argument("--startup-trials", type=int, default=100)
    parser.add_argument("--trial-timeout", type=positive_float)
    parser.add_argument("--workload-budget", type=positive_float)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.startup_trials < 0:
        parser.error("--startup-trials must be nonnegative")
    return args


def main():
    args = arguments()
    roots = {"v2": args.v2_root.resolve(), "v3": args.v3_root.resolve()}
    commands = {name: ["perl", "-I" + str(root / "lib"), str(root / "bin/jq-lite")]
                for name, root in roots.items()}
    commands["jq"] = ["jq"]
    limit, budget = measurement_limits(args.fixture_bytes, args.trials,
                                      args.trial_timeout, args.workload_budget)
    report = {
        "schema_version": 1, "status": "running",
        "started_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "protocol": {"seed": 963, "warmups": 1, "trials": args.trials,
                     "requested_bytes": args.fixture_bytes, "trial_timeout_seconds": limit,
                     "expected_revisions": {"v2": args.expect_v2_revision, "v3": args.expect_v3_revision},
                     "workload_budget_seconds": budget,
                     "wall_scope": "launch through process exit; excludes Python JSON decoding and verification",
                     "rss_scope": "GNU time %M per CLI process, in KiB; excludes the Python harness",
                     "startup_scope": "identity query with tiny JSON I/O, without GNU time"},
        "workloads": {},
    }
    save(report, args.output)
    try:
        report["environment"] = environment(commands, roots)
        for name, expected in (("v2", args.expect_v2_revision), ("v3", args.expect_v3_revision)):
            verify_runtime_revision(name, report["environment"]["implementations"][name], expected)
        if report["environment"]["jq"] != "jq-1.7":
            raise ValueError("requires exactly jq 1.7")
        if not report["environment"]["gnu_time"]:
            raise ValueError("requires GNU time at /usr/bin/time")
        preflight(commands)
        rng = random.Random(963)
        with tempfile.TemporaryDirectory(prefix="jq-lite-benchmark-") as temporary:
            directory = Path(temporary)
            if args.fixture_bytes == 1024 and args.startup_trials:
                tiny = directory / "tiny.json"
                tiny.write_bytes(b"null\n")
                def startup_progress(records):
                    report["startup"] = records
                    save(report, args.output)
                report["startup"] = run_workload(commands, tiny, directory, ".", args.startup_trials,
                                               min(10, limit), max(budget, args.startup_trials * 10), rng, False,
                                               startup_progress)
                save(report, args.output)
            fixture = fixture_file(directory, args.fixture_bytes)
            report["fixture"] = {"bytes": fixture.stat().st_size,
                                 "sha256": file_sha256(fixture)}
            selected = QUERIES if args.workload == "all" else {args.workload: QUERIES[args.workload]}
            for name, query in selected.items():
                def workload_progress(records):
                    report["workloads"][name] = {"query": query, "implementations": records}
                    save(report, args.output)
                records = run_workload(commands, fixture, directory, query, args.trials, limit, budget, rng, True,
                                       workload_progress)
                report["workloads"][name] = {"query": query, "implementations": records}
                save(report, args.output)
                print(json.dumps({"workload": name, "implementations": records}), flush=True)
        groups = [item["implementations"] for item in report["workloads"].values()]
        if "startup" in report:
            groups.append(report["startup"])
        report["status"] = "passed" if all(r["status"] == "passed" for group in groups for r in group.values()) else "failed"
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        report["status"] = "failed"
        report["error"] = str(error)
    finally:
        report["finished_utc"] = datetime.datetime.now(datetime.timezone.utc).isoformat()
        save(report, args.output)
    print(json.dumps({"status": report["status"], "output": str(args.output)}), flush=True)
    return 0 if report["status"] == "passed" else 1


if __name__ == "__main__":
    raise SystemExit(main())
