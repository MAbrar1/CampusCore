# Performance budgets and startup targets (AP-09, FAM-25)

Status (2026-12-31): provisional budgets, a local report checker and a CI
platform budget job exist. **AP-09 stays `in_progress`** because no run was
measured on target hardware and real signed release profiles are not verified.

The thresholds below are **ASSUMED provisional limits**, not measured baselines
and not product-approved. They give the checker and tests a stable shape.
Product and engineering must confirm them after baseline runs on the two target
profiles. Raise or lower them only with the checker and tests in the same change.

## Reference profiles

| Profile | Target hardware | Purpose |
|---|---|---|
| 2 GB Android profile | Low-cost Android phone with 2 GB RAM, 4 CPU cores, release build | Lower-end mobile counter, teacher and guardian use |
| Older PC profile | 4 CPU cores, 8 GB RAM, integrated graphics, SSD, Windows 10 1809+ or supported macOS/Linux | Older school Windows 10 x64 office PCs |

## Target profiles and provisional limits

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

The exact measurement scripts and devices are not built yet. Record the device,
OS build and test method in the report.

## Budgets enforced by the CI proxy

| Operation | Profile | Budget | Why |
|---|---|---|---|
| Resident memory | 2 GB Android profile (test host proxy) | ≤ 2 GiB in the budget test host (and no unbounded lists) | Leave room for Android and the SQLCipher cache |
| Cold start to first usable shell | 2 GB Android profile | ≤ 3.0 s p95 | Counter staff open the app at a busy desk |
| Cold start to first usable shell | Older PC profile | ≤ 4.0 s p95 | Older office PCs and first-run Windows cache |
| Screen navigation to first frame | Older PC profile | ≤ 250 ms p95 | Keep the shell responsive |
| Counter write commit to durable outbox | Older PC profile | ≤ 500 ms p95, excluding printer hardware | PRODUCT_SPEC §4.4 |
| 10,000 notification preference decisions | CI runner (older PC proxy) | ≤ 250 ms | Preferences are checked before every alert |
| 1,000 About system summaries | CI runner (older PC proxy) | ≤ 500 ms | Dialog must work offline without blocking |
| Server fee allocation unit workload | CI Go runner | `BenchmarkAllocateFees` smoke run; the 20% regression threshold is manual until a recorded baseline is stored | Money path must stay fast |

## Report format

The report is a local JSON file with schema version 1. Unknown or missing
metrics fail the check so a typo or skipped metric cannot pass.

```json
{
  "schemaVersion": 1,
  "profile": "android_2gb",
  "device": "synthetic test device",
  "measuredAt": "2026-12-30T10:00:00Z",
  "method": "synthetic test method",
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
- `device` and `method` must be non-empty strings with no placeholder markers. `device` is at most 200 characters and `method` is at most 300.
- `measuredAt` must be an ISO-8601 date-time with a timezone, such as `2026-12-30T10:00:00Z`.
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
python3 -m unittest discover -s infra/release -p 'test_*.py'
```

Tests use synthetic reports only: pass, equal-to-limit, over-budget, missing
metric, unknown metric, unknown profile, invalid values, wrong schema, malformed
JSON and file errors.

## CI gate

* `.github/workflows/ci.yml` job `perf-budget`:
  * runs the Flutter platform budget test with `--concurrency=1`;
  * runs `go test ./internal/fees -run '^$' -bench BenchmarkAllocateFees -benchtime=100x`;
  * runs the synthetic report checker tests;
  * runs `python3 tools/validate_perf_budget.py` to check this document has the required profile rows and the budget test still exists.
* A budget regression fails the job. The CI runner is a proxy for the older PC
  and the memory assertion is a proxy for the 2 GB Android profile; real device
  profiling and measured JSON reports remain a release qualification item.

## Measurement notes

* Budget assertions use wall-clock limits with wide headroom, so a normal CI
  runner does not flake while a real algorithmic regression still fails.
* Do not add sleeps, fake timers or disabled assertions to pass the gate. Fix the
  cause or record a reviewed budget change in this file.

## Stop points and honest limits

- No run was measured on a 2 GB Android phone or an older school PC.
- These numbers are **ASSUMED** provisional limits. Do not mark AP-09 done or
  claim a budget is met without a measured report from the target hardware and
  a real device run.
