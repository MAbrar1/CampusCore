# Toolchain report (FND-01)

Date: 2026-12-10. Environment: Linux cloud build workspace (Claude session). Baseline: CampusCore v9.0.0 kit, unmodified.

## Tools and versions

| Tool | Pinned (`.tool-versions`) | Found | Note |
|---|---|---|---|
| Go | 1.27.4 | 1.24.7 | `server/go.mod` needs 1.22, so 1.24 builds and tests the module. Pin is ahead of this workspace. |
| Node | 24.22.3 (`.nvmrc`) | 22.23.5 | README says Node 22+. ID card engine tests pass on 22. |
| npm | – | 10.9.9 | |
| Python | – | 3.13.18 | `uharfbuzz` had to be installed for `tools/build_brand.py`. |
| PostgreSQL | – | 16.15 (client and server) | Server installed from the OS package manager for `make db`. |
| Flutter / Dart | 3.50.0 (`.fvmrc`) | **not available** | The Flutter SDK host and pub.dev are blocked by this workspace's network policy. Dart code cannot be compiled or tested here. |
| SQLite CLI | – | not installed | `database/tests/local_tests.py` uses Python's built-in `sqlite3` module instead. |

## `make verify` targets

| Target | Result | Label | Detail |
|---|---|---|---|
| `go` | pass | VERIFIED | `go vet ./...` clean; `go test ./... -race`: 11 packages ok (aiplan, audit, credential, handover, httpx, lease, ledger, money, serve, syncproc, trial). `cmd/api`, `cmd/edge` have no tests. |
| `db` | pass | VERIFIED | `database/tests/run.sh`: migrations apply cleanly, 61 PostgreSQL checks pass, local SQLite checks pass. |
| `design` | pass | VERIFIED | Tokens: 32 contrast checks pass, CSS and Dart regenerated identical. Icons: 70. Brand kit: 14 SVG, 17 PNG, identical output. |
| `catalogue` | pass | VERIFIED | Cross-check: 43 screens, 20 pillars, no missing IDs. Catalogue: 566 features, 38 modules. Derived docs regenerate identical. |
| `idcard` | pass | VERIFIED | `npm test`: 15 of 15 pass. |
| `check_pdfs.py` (not in `verify`) | pass | VERIFIED | All 7 PDFs pass page checks. |

After running every gate, `diff` against the original kit shows no changed file (only Python `__pycache__`).

## Findings to fix later (not fixed here: FND-01 changes no source)

1. `tools/brand_lib.py` hard-codes `/home/claude/fontcache/...` for the Nastaliq font. It works only on a machine with that exact path. Needs a repo-relative or environment-configured font path.
2. Version pins (`go 1.27.4`, `node 24.22.3`) are ahead of what the README requires. Decide whether CI uses the pins or the minimums (FND-05).
3. Flutter code (`apps/`, `packages/*` Dart) has never been compiled. The first Flutter prompt (FND-02) must be verified in CI or on a developer machine with Flutter 3.50.0.
