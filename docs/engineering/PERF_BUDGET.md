# Performance budgets (AP-09, FAM-25)

These budgets are release gates. The CI `perf-budget` job runs
`apps/campuscore/test/platform/performance_budget_test.dart` and the server
budget smoke check. A measured value above a budget fails the build.

## Reference profiles

| Profile | Target hardware | Purpose |
|---|---|---|
| Android low-memory profile | Android device with 2 GB RAM, 4 CPU cores, release build | Lower-end mobile counter, teacher and guardian use |
| Older PC profile | 4 CPU cores, 8 GB RAM, integrated graphics, SSD, Windows 10 1809+ or supported macOS/Linux | Branch office desktop |

## Budgets

| Operation | Profile | Budget | Why |
|---|---|---|---|
| Resident memory | 2 GB Android profile | ≤ 2 GiB in the budget test host (and no unbounded lists) | Leave room for Android and the SQLCipher cache |
| Cold start to first usable shell | 2 GB Android profile | ≤ 3.0 s p95 | Counter staff open the app at a busy desk |
| Cold start to first usable shell | Older PC profile | ≤ 4.0 s p95 | Older office PCs and first-run Windows cache |
| Screen navigation to first frame | Older PC profile | ≤ 250 ms p95 | Keep the shell responsive |
| Counter write commit to durable outbox | Older PC profile | ≤ 500 ms p95, excluding printer hardware | PRODUCT_SPEC §4.4 |
| 10,000 notification preference decisions | CI runner (older PC proxy) | ≤ 250 ms | Preferences are checked before every alert |
| 1,000 About system summaries | CI runner (older PC proxy) | ≤ 500 ms | Dialog must work offline without blocking |
| Server fee allocation unit workload | CI Go runner | `BenchmarkAllocateFees` smoke run; the 20% regression threshold is manual until a recorded baseline is stored | Money path must stay fast |

## CI gate

* `.github/workflows/ci.yml` job `perf-budget`:
  * runs the Flutter platform budget test with `--concurrency=1`;
  * runs `go test ./internal/fees -run '^$' -bench BenchmarkAllocateFees -benchtime=100x`;
  * runs `python3 tools/validate_perf_budget.py` to check this document has the required profile rows and the budget test still exists.
* A budget regression fails the job. The CI runner is a proxy for the older PC
  and the memory assertion is a proxy for the 2 GB Android profile; real device
  profiling remains a release qualification item.

## Measurement notes

* Budget assertions use wall-clock limits with wide headroom, so a normal CI
  runner does not flake while a real algorithmic regression still fails.
* Do not add sleeps, fake timers or disabled assertions to pass the gate. Fix the
  cause or record a reviewed budget change in this file.
