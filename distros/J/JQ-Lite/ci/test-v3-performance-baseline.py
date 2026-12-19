#!/usr/bin/env python3
"""Tests for correctness and failure reporting in the development benchmark."""

import importlib.util
import io
import json
from pathlib import Path
import random
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("baseline", Path(__file__).with_name("v3-performance-baseline.py"))
baseline = importlib.util.module_from_spec(spec)
spec.loader.exec_module(baseline)


class BenchmarkTests(unittest.TestCase):
    def test_required_revision_rejects_wrong_or_unverifiable_runtime(self):
        pin = "a" * 40
        baseline.verify_runtime_revision("v3", {"git_revision": pin, "runtime_diff": ""}, pin)
        for metadata in ({"git_revision": "b" * 40, "runtime_diff": ""},
                         {"git_revision": None, "runtime_diff": None},
                         {"git_revision": pin, "runtime_diff": " M lib/JQ/Lite.pm"},
                         {"git_revision": pin, "runtime_diff": None}):
            with self.subTest(metadata=metadata), self.assertRaisesRegex(ValueError, "v3"):
                baseline.verify_runtime_revision("v3", metadata, pin)
        # Unpacked sources remain supported if no exact revision was requested.
        baseline.verify_runtime_revision("v3", {"git_revision": None, "runtime_diff": None}, None)

    def test_runtime_revision_checks_actual_git_checkout(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "lib").mkdir()
            (root / "bin").mkdir()
            module = root / "lib" / "Example.pm"
            module.write_text("1;\n")
            (root / "bin" / "jq-lite").write_text("#!/usr/bin/perl\n")
            subprocess.run(["git", "init", "-q", str(root)], check=True, capture_output=True)
            subprocess.run(["git", "-C", str(root), "add", "."], check=True, capture_output=True)
            subprocess.run(["git", "-C", str(root), "-c", "user.name=Benchmark test",
                            "-c", "user.email=test@example.invalid", "commit", "-qm", "fixture"],
                           check=True, capture_output=True)
            metadata = baseline.runtime_metadata(root)
            pin = metadata["git_revision"]
            self.assertRegex(pin, "^[0-9a-f]{40}$")
            baseline.verify_runtime_revision("v3", metadata, pin)
            module.write_text("2;\n")
            with self.assertRaisesRegex(ValueError, "dirty"):
                baseline.verify_runtime_revision("v3", baseline.runtime_metadata(root), pin)
            module.write_text("1;\n")
            (root / "lib" / "Untracked.pm").write_text("1;\n")
            with self.assertRaisesRegex(ValueError, "dirty"):
                baseline.verify_runtime_revision("v3", baseline.runtime_metadata(root), pin)
            (root / ".git" / "info" / "exclude").write_text("lib/Untracked.pm\n")
            with self.assertRaisesRegex(ValueError, "dirty"):
                baseline.verify_runtime_revision("v3", baseline.runtime_metadata(root), pin)

    def test_large_budget_fits_all_trials_and_warmup(self):
        self.assertEqual(baseline.measurement_limits(10485760, 10), (120, 1320))
        self.assertEqual(baseline.measurement_limits(1024, 10), (30, 90))
        self.assertEqual(baseline.measurement_limits(104857600, 1, 180, 240), (180, 240))

    def test_distinguishes_trial_timeout_from_budget_exhaustion(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            for budget, expected in ((150, 'workload_budget'), (500, 'trial_timeout')):
                with self.subTest(budget=budget):
                    measured = []
                    def measure(command, fixture, directory, limit, rss=True):
                        if not rss:
                            return None, {'wall_ms': 0}
                        measured.append(limit)
                        if len(measured) > 1:
                            raise subprocess.TimeoutExpired(command, limit)
                        return None, {'wall_ms': 80000, 'peak_rss_kib': 1}
                    with patch.object(baseline, 'measure', side_effect=measure):
                        records = baseline.run_workload({'jq': ['mock']}, directory / 'input',
                                                        directory, '.', 2, 120, budget,
                                                        random.Random(963), True)
                    record = records['jq']
                    self.assertEqual(record['status'], 'failed')
                    self.assertEqual(record['failure_kind'], expected)
                    self.assertEqual(record['used_process_seconds'], 80)
                    self.assertEqual(record['completed_trials'], 0)
                    self.assertEqual(record['attempt_limit_seconds'], min(120, budget - 80))
                    self.assertNotIn('wall_ms', record)

    def test_json_type_and_order_verification(self):
        for left, right in (({"a": [True]}, {"a": [1]}),
                            ({"a": {"b": False}}, {"a": {"b": 0}}),
                            ([1, 2], [2, 1]), ([None], [])):
            self.assertFalse(baseline.same_json(left, right))
        self.assertTrue(baseline.same_json({"a": 1, "b": True}, {"b": True, "a": 1.0}))

    def test_rejects_warnings_failure_and_invalid_json(self):
        for code, output, diagnostics in ((0, b"null", b"warning"), (1, b"null", b""),
                                          (0, b"NaN", b""), (0, b"null\nnull", b"")):
            with self.subTest(output=output, diagnostics=diagnostics):
                with self.assertRaises(ValueError):
                    baseline.checked_output(subprocess.CompletedProcess([], code, output, diagnostics))

    def test_fixture_preserves_original_bytes(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            target = 1048576
            row = {"id": 123, "value": 7, "name": "example"}
            original = json.dumps([dict(row, id=i % 1000)
                                   for i in range(max(1, target // len(json.dumps(row))))])
            fixture = baseline.fixture_file(directory, target)
            self.assertEqual(fixture.read_bytes(), original.encode())
            self.assertEqual(fixture.stat().st_size, 1095754)

    def test_timeout_also_stops_descendant(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            marker = directory / "descendant-survived"
            descendant = "import time,pathlib; time.sleep(0.7); pathlib.Path(" + repr(str(marker)) + ").touch()"
            parent = "import subprocess,sys,time; subprocess.Popen([sys.executable,'-c'," + repr(descendant) + "]); time.sleep(10)"
            with self.assertRaises(subprocess.TimeoutExpired):
                baseline.process_group([sys.executable, "-c", parent], subprocess.DEVNULL,
                                       subprocess.DEVNULL, io.BytesIO(), 0.2)
            time.sleep(0.8)
            self.assertFalse(marker.exists())

    def test_failure_keeps_other_implementations_and_partial_samples(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            fixture = directory / "null.json"
            fixture.write_bytes(b"null\n")
            counter = directory / "counter"
            # v2 passes its warmup and first trial, then emits stderr on trial 2.
            code = ("import pathlib,sys; p=pathlib.Path(" + repr(str(counter)) + "); "
                    "n=int(p.read_text()) if p.exists() else 0; p.write_text(str(n+1)); "
                    "print('null'); sys.stderr.write('warning' if n==2 else '')")
            good = [sys.executable, "-c", "print('null')"]
            commands = {"v2": [sys.executable, "-c", code], "v3": good, "jq": good}
            output = directory / "result.json"
            def progress(records):
                baseline.save({"implementations": records}, output)
            records = baseline.run_workload(commands, fixture, directory, ".", 3, 5, 10,
                                            random.Random(963), False, progress)
            self.assertEqual(records["v2"]["status"], "failed")
            self.assertEqual(records["v2"]["completed_trials"], 1)
            self.assertIn("warning", records["v2"]["error"])
            self.assertNotIn("wall_ms", records["v2"])
            self.assertEqual(records["v3"]["status"], "passed")
            self.assertEqual(records["jq"]["completed_trials"], 3)
            persisted = json.loads(output.read_text())["implementations"]
            self.assertEqual(len(persisted["v2"]["samples"]), 1)
            self.assertEqual(persisted["v2"]["status"], "failed")


if __name__ == "__main__":
    unittest.main()
