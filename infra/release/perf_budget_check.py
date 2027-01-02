#!/usr/bin/env python3
"""Check a CampusCore performance report against provisional budgets (AP-09).

The thresholds below are ASSUMED provisional limits, not measured baselines
and not product-approved. They live in one place so the document, tests and
future CI slice use the same numbers.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import math
import sys
from pathlib import Path
from typing import Any

SCHEMA_VERSION = 1

# Provisional budgets (ASSUMED). See docs/engineering/PERF_BUDGET.md.
# profile -> metric -> (limit, unit)
BUDGETS: dict[str, dict[str, tuple[float, str]]] = {
    "android_2gb": {
        "cold_start_ms": (3500, "ms"),
        "startup_peak_memory_mb": (512, "MB"),
        "scroll_jank_pct": (5.0, "%"),
        "battery_pct_per_hour": (10.0, "% per hour"),
        "network_kb_per_idle_minute": (60.0, "KB/min"),
    },
    "school_pc": {
        "cold_start_ms": (5000, "ms"),
        "startup_peak_memory_mb": (1024, "MB"),
        "scroll_jank_pct": (5.0, "%"),
        "network_kb_per_idle_minute": (120.0, "KB/min"),
    },
}


def check_report(report: Any) -> tuple[list[str], list[str]]:
    """Return (pass lines, fail lines) for one decoded JSON report."""
    passes: list[str] = []
    fails: list[str] = []

    if not isinstance(report, dict):
        return [], ["report must be a JSON object"]

    if report.get("schemaVersion") != SCHEMA_VERSION:
        fails.append(f"schemaVersion must be {SCHEMA_VERSION}")

    for field, max_length in (("device", 200), ("method", 300)):
        value = report.get(field)
        if not isinstance(value, str) or not value.strip():
            fails.append(f"{field} must be a non-empty string")
        elif len(value.strip()) > max_length:
            fails.append(f"{field} is longer than {max_length} characters")
        elif any(marker in value for marker in ("{{", "}}", "TODO", "TBD")):
            fails.append(f"{field} contains a placeholder marker")
    measured_at = report.get("measuredAt")
    valid_time = False
    if isinstance(measured_at, str) and measured_at.strip():
        try:
            parsed = dt.datetime.fromisoformat(measured_at.strip().replace("Z", "+00:00"))
            valid_time = parsed.tzinfo is not None
        except ValueError:
            valid_time = False
    if not valid_time:
        fails.append("measuredAt must be an ISO-8601 time with timezone")

    profile = report.get("profile")
    if not isinstance(profile, str) or profile not in BUDGETS:
        expected = ", ".join(sorted(BUDGETS))
        fails.append(f"unknown profile {profile!r}; expected one of {expected}")
        return passes, fails

    metrics = report.get("metrics")
    if not isinstance(metrics, dict):
        fails.append("metrics must be a JSON object")
        return passes, fails

    budgets = BUDGETS[profile]
    for name in sorted(budgets):
        limit, unit = budgets[name]
        if name not in metrics:
            fails.append(f"MISSING {name}: no value (budget {limit:g} {unit})")
            continue
        value = metrics[name]
        if (
            isinstance(value, bool)
            or not isinstance(value, (int, float))
            or not math.isfinite(value)
            or value < 0
        ):
            fails.append(
                f"INVALID {name}: {value!r} must be a non-negative finite number"
            )
            continue
        if value > limit:
            fails.append(f"FAIL {name}: {value:g} > {limit:g} {unit}")
        else:
            passes.append(f"PASS {name}: {value:g} <= {limit:g} {unit}")

    for name in sorted(metrics):
        if name not in budgets:
            fails.append(f"UNKNOWN {name}: not in the {profile} budget")

    return passes, fails


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Check a performance report JSON against provisional CampusCore budgets."
    )
    parser.add_argument("report", type=Path, help="path to the JSON report")
    args = parser.parse_args(argv)

    try:
        report = json.loads(args.report.read_text(encoding="utf-8"))
    except OSError as exc:
        print(f"ERROR cannot read {args.report}: {exc}", file=sys.stderr)
        return 2
    except json.JSONDecodeError as exc:
        print(f"ERROR invalid JSON in {args.report}: {exc}", file=sys.stderr)
        return 2

    passes, fails = check_report(report)
    for line in passes:
        print(line)
    for line in fails:
        print(line)

    if fails:
        print(f"RESULT: FAIL ({len(fails)} problem(s))")
        return 1
    print(f"RESULT: PASS ({len(passes)} metric(s))")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
