# Release checks (FAM-25)

This folder holds local checks for app craft and distribution slices.

## Contents

- `perf_budget_check.py`: checks one performance report JSON against the provisional budgets for `android_2gb` or `school_pc` (S2, AP-09).
- `test_perf_budget_check.py`: unit and command-line tests for the checker.

## Usage

```bash
python3 infra/release/perf_budget_check.py path/to/report.json
python3 infra/release/test_perf_budget_check.py
# or:
python3 -m unittest discover -s infra/release -p 'test_*.py'
```

The checker exits `0` when every metric passes, `1` for a missing, unknown, invalid or over-budget metric, and `2` when the file cannot be read or is not valid JSON. It reads one local file only.

## Status and limits

- The budgets are **ASSUMED provisional limits**. See `docs/engineering/PERF_BUDGET.md`.
- No CI job, signing tool, packaging script or store tool is in this folder yet.
- No device run was measured. `AP-09` stays `todo`.
