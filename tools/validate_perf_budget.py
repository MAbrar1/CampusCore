#!/usr/bin/env python3
"""Static gate for docs/engineering/PERF_BUDGET.md (AP-09, FAM-25).

The Flutter and Go budget checks measure the code. This gate makes sure the
documented profiles and budget rows still exist and that the CI-referenced test
files are present, so a budget cannot be quietly deleted.
"""
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
DOC = ROOT / "docs/engineering/PERF_BUDGET.md"
TEST = ROOT / "apps/campuscore/test/platform/performance_budget_test.dart"
CI = ROOT / ".github/workflows/ci.yml"

REQUIRED_DOC_TEXT = [
    "2 GB Android profile",
    "Older PC profile",
    "Resident memory",
    "Cold start to first usable shell",
    "10,000 notification preference decisions",
    "1,000 About system summaries",
    "perf-budget",
]


def main() -> int:
    errors: list[str] = []
    if not DOC.is_file():
        errors.append(f"missing {DOC.relative_to(ROOT)}")
    else:
        text = DOC.read_text(encoding="utf-8")
        for needle in REQUIRED_DOC_TEXT:
            if needle not in text:
                errors.append(f"PERF_BUDGET.md missing required item: {needle!r}")
    if not TEST.is_file():
        errors.append(f"missing {TEST.relative_to(ROOT)}")
    else:
        dart = TEST.read_text(encoding="utf-8")
        for needle in ("2 * 1024 * 1024 * 1024", "lessThanOrEqualTo(250)", "lessThanOrEqualTo(500)"):
            if needle not in dart:
                errors.append(f"performance_budget_test.dart missing budget assertion: {needle}")
    if not CI.is_file():
        errors.append("missing .github/workflows/ci.yml")
    else:
        ci = CI.read_text(encoding="utf-8")
        if "perf-budget:" not in ci:
            errors.append("ci.yml has no perf-budget job")
        if "performance_budget_test.dart" not in ci:
            errors.append("ci.yml perf-budget job does not run the budget test")
    if errors:
        for error in errors:
            print(f"FAIL {error}", file=sys.stderr)
        return 1
    print("PASS performance budget gate")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
