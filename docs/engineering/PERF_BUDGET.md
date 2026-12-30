# Performance budgets and startup targets (AP-09)

Status (2026-12-30): provisional budgets and a local checker exist. **AP-09 stays `todo`** because no budget is enforced in CI and no run was measured on target hardware.

The thresholds below are **ASSUMED provisional limits**, not measured baselines and not product-approved. They give the checker and tests a stable shape. Product and engineering must confirm them after baseline runs on the two target profiles. Raise or lower them only with the checker and tests in the same change.

## Target profiles

| Profile id | Target device | Metric | Provisional limit | Unit |
|---|---|---|---|---|
| `android_2gb` | Low-cost Android phone with 2 GB memory | `cold_start_ms` | 3500 | ms |
| `android_2gb` | Low-cost Android phone with 2 GB memory | `startup_peak_memory_mb` | 512 | MB |
| `android_2gb` | Low-cost Android phone with 2 GB memory | `scroll_jank_pct` | 5.0 | % |
| `android_2gb` | Low-cost Android phone with 2 GB memory | `battery_pct_per_hour` | 10.0 | % per hour |
| `android_2gb` | Low-cost Android phone with 2 GB memory | `network_kb_per_idle_minute` | 60.0 | KB/min |
| `school_pc` | Older school Windows 10 x64 PC | `cold_start_ms` | 5000 | ms |
| `school_pc` | Older school Windows 10 x64 PC | `startup_peak_memory_mb` | 1024 | MB |
| `school_pc` | Older school Windows 10 x64 PC | `scroll_jank_pct` | 5.0 | % |
| `school_pc` | Older school Windows 10 x64 PC | `network_kb_per_idle_minute` | 120.0 | KB/min |

Definitions used by the checker:

- `cold_start_ms`: time from app launch until the first usable screen.
- `startup_peak_memory_mb`: peak process memory reported by the OS during startup.
- `scroll_jank_pct`: share of slow frames during a scripted scroll.
- `battery_pct_per_hour`: battery drop during the scripted one-hour run. Android only.
- `network_kb_per_idle_minute`: data used while idle and syncing for one minute.

The exact measurement scripts and devices are not built yet. Record the device, OS build and test method in the report.

## Report format

The report is a local JSON file with schema version 1. Unknown or missing metrics fail the check so a typo or skipped metric cannot pass.

```json
{
  "schemaVersion": 1,
  "profile": "android_2gb",
  "device": "synthetic test device",
  "measuredAt": "2026-12-30T10:00:00Z",
  "metrics": {
    "cold_start_ms": 3200,
    "startup_peak_memory_mb": 480,
    "scroll_jank_pct": 4.5,
    "battery_pct_per_hour": 9.5,
    "network_kb_per_idle_minute": 50
  }
}
```

Rules:

- `schemaVersion` must be `1`.
- `profile` must be `android_2gb` or `school_pc`.
- `metrics` must contain every required metric for the chosen profile and no other metric.
- Every metric value must be a non-negative finite number. Booleans, strings and missing values fail.
- A value equal to the limit passes. A value above the limit fails.

## Checker

```bash
python3 infra/release/perf_budget_check.py path/to/report.json
```

Exit codes:

- `0`: all metrics pass (`RESULT: PASS`).
- `1`: at least one missing, unknown, invalid or over-budget metric (`RESULT: FAIL`).
- `2`: file cannot be read or is not valid JSON.

The checker reads one local file. It does not measure a device, use the network or change CI.

## Tests

```bash
python3 infra/release/test_perf_budget_check.py
# or
python3 -m unittest discover -s infra/release -p 'test_*.py'
```

Tests use synthetic reports only: pass, equal-to-limit, over-budget, missing metric, unknown metric, unknown profile, invalid values, wrong schema, malformed JSON and file errors.

## Stop points and honest limits

- No `.github/workflows/ci.yml` change was made. Linking the checker to CI needs a separate approved slice.
- No run was measured on a 2 GB Android phone or an older school PC. No runner or device exists in this workspace.
- These numbers are **ASSUMED** provisional limits. Do not mark AP-09 done or claim a budget is met without a measured report from the target hardware and a CI gate.
- Stop before adding CI enforcement if the target device or runner is unavailable.
