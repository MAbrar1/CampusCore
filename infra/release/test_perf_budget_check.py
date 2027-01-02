#!/usr/bin/env python3
"""Tests for the provisional performance budget checker (AP-09)."""

from __future__ import annotations

import json
import math
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent / "perf_budget_check.py"
sys.path.insert(0, str(SCRIPT.parent))

from perf_budget_check import BUDGETS, SCHEMA_VERSION, check_report  # noqa: E402


def make_report(profile: str = "android_2gb") -> dict:
    return {
        "schemaVersion": SCHEMA_VERSION,
        "profile": profile,
        "device": "synthetic test device",
        "measuredAt": "2026-12-30T10:00:00Z",
        "method": "synthetic test method",
        "metrics": {
            name: limit for name, (limit, _unit) in BUDGETS[profile].items()
        },
    }


class CheckReportTests(unittest.TestCase):
    def test_report_at_limits_passes_for_both_profiles(self):
        for profile, budgets in BUDGETS.items():
            with self.subTest(profile=profile):
                passes, fails = check_report(make_report(profile))
                self.assertEqual(fails, [])
                self.assertEqual(len(passes), len(budgets))

    def test_zero_values_pass(self):
        report = make_report()
        for name in report["metrics"]:
            report["metrics"][name] = 0
        passes, fails = check_report(report)
        self.assertEqual(fails, [])
        self.assertEqual(len(passes), len(report["metrics"]))

    def test_over_budget_reports_the_metric(self):
        report = make_report()
        limit, _unit = BUDGETS["android_2gb"]["scroll_jank_pct"]
        report["metrics"]["scroll_jank_pct"] = limit + 0.1
        passes, fails = check_report(report)
        self.assertTrue(any("FAIL scroll_jank_pct" in line for line in fails))
        self.assertFalse(any("scroll_jank_pct" in line for line in passes))

    def test_missing_metric_fails(self):
        report = make_report()
        del report["metrics"]["scroll_jank_pct"]
        _passes, fails = check_report(report)
        self.assertTrue(any("MISSING scroll_jank_pct" in line for line in fails))

    def test_unknown_metric_fails(self):
        report = make_report()
        report["metrics"]["cold_start_sec"] = 1
        _passes, fails = check_report(report)
        self.assertTrue(any("UNKNOWN cold_start_sec" in line for line in fails))

    def test_school_pc_rejects_android_only_metric(self):
        report = make_report("school_pc")
        report["metrics"]["battery_pct_per_hour"] = 1
        _passes, fails = check_report(report)
        self.assertTrue(
            any("UNKNOWN battery_pct_per_hour" in line for line in fails)
        )

    def test_unknown_profile_fails(self):
        report = make_report()
        report["profile"] = "old_pc"
        passes, fails = check_report(report)
        self.assertEqual(passes, [])
        self.assertTrue(any("unknown profile" in line for line in fails))

    def test_bad_values_fail(self):
        for value in (-1, True, "100", math.inf, math.nan):
            with self.subTest(value=value):
                report = make_report()
                report["metrics"]["cold_start_ms"] = value
                _passes, fails = check_report(report)
                self.assertTrue(
                    any("INVALID cold_start_ms" in line for line in fails)
                )

    def test_report_metadata_is_required_and_validated(self):
        for field in ("device", "method"):
            with self.subTest(field=field):
                report = make_report()
                del report[field]
                _passes, fails = check_report(report)
                self.assertTrue(any(field in line for line in fails))
        for value in (None, "", "   ", 7, "TODO device"):
            with self.subTest(device=value):
                report = make_report()
                report["device"] = value
                _passes, fails = check_report(report)
                self.assertTrue(any("device" in line for line in fails))
        for value in (None, "", "2026-12-30", "2026-12-30T10:00:00"):
            with self.subTest(measuredAt=value):
                report = make_report()
                report["measuredAt"] = value
                _passes, fails = check_report(report)
                self.assertTrue(any("measuredAt" in line for line in fails))

    def test_wrong_schema_fails(self):
        report = make_report()
        report["schemaVersion"] = 2
        _passes, fails = check_report(report)
        self.assertIn("schemaVersion must be 1", fails)

    def test_non_object_report_fails(self):
        passes, fails = check_report([])
        self.assertEqual(passes, [])
        self.assertEqual(fails, ["report must be a JSON object"])

    def test_metrics_must_be_an_object(self):
        report = make_report()
        report["metrics"] = []
        _passes, fails = check_report(report)
        self.assertIn("metrics must be a JSON object", fails)


class CliTests(unittest.TestCase):
    def run_cli(self, payload=None, raw=None):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "report.json"
            if raw is not None:
                path.write_text(raw, encoding="utf-8")
            elif payload is not None:
                path.write_text(json.dumps(payload), encoding="utf-8")
            return subprocess.run(
                [sys.executable, str(SCRIPT), str(path)],
                capture_output=True,
                text=True,
                check=False,
            )

    def test_cli_passes_at_limits(self):
        result = self.run_cli(make_report())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("RESULT: PASS", result.stdout)

    def test_cli_fails_over_budget(self):
        report = make_report()
        limit, _unit = BUDGETS["android_2gb"]["cold_start_ms"]
        report["metrics"]["cold_start_ms"] = limit + 1
        result = self.run_cli(report)
        self.assertEqual(result.returncode, 1)
        self.assertIn("FAIL cold_start_ms", result.stdout)
        self.assertIn("RESULT: FAIL", result.stdout)

    def test_cli_fails_on_missing_file(self):
        result = self.run_cli()
        self.assertEqual(result.returncode, 2)
        self.assertIn("cannot read", result.stderr)

    def test_cli_fails_on_malformed_json(self):
        result = self.run_cli(raw="{")
        self.assertEqual(result.returncode, 2)
        self.assertIn("invalid JSON", result.stderr)

    def test_cli_fails_on_json_array(self):
        result = self.run_cli(raw="[]")
        self.assertEqual(result.returncode, 1)
        self.assertIn("report must be a JSON object", result.stdout)


if __name__ == "__main__":
    unittest.main()
