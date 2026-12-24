# CampusCore v9

Offline-first, multi-tenant school operating system for Pakistan-first schools. This package is a **specification, design system and verified starter kit**. It is not a finished product: business features are requirements (`todo`) until built from the prompt library.

## What is inside

| Folder | What | Start here |
|---|---|---|
| `docs/spec` | Master spec, 566-feature catalogue, enhancement overlay, module packs, traceability | `PRODUCT_SPEC.md` |
| `docs/architecture` | Data model, sync, credentials, trial and licensing, roles, threats | `ARCHITECTURE.md` |
| `docs/design` | Design system, UI/UX blueprint, brand guidelines, contrast report | `DESIGN_SYSTEM.md` |
| `docs/engineering` | Definition of done, verification record, developer guide | `VERIFICATION.md` |
| `docs/pdf` | Seven print-ready PDFs of the above | `INDEX.md` |
| `design` | Tokens, brand kit, 116 icons with a contact sheet, responsive clickable prototype | `prototype/index.html`, `design/icons/contact-sheet.html` |
| `prompts` | 198 small build prompts, with run order and feature map | `INDEX.md` |
| `server` | Go packages: lease, trial, money, ledger, audit, credential, sync, http, cashier handover, governed AI plan validator | `internal/README.md` |
| `database` | PostgreSQL platform and tenant schemas, local SQLite schema, tests | `tests/run.sh` |
| `apps`, `packages` | Flutter apps and shared packages; Node ID card engine | per-folder files |
| `contracts` | OpenAPI and JSON Schemas | `openapi.yaml` |
| `assets/id-cards` | Calibration sheet, proofs, A4 demo sheet (demo data only) | `README.md` |
| `scripts` | Windows PowerShell bootstrap and verify | `verify.ps1` |
| `web/marketing` | Public marketing page | `index.html` |

## What v9 adds

- **Cashier desk and daily handover:** the fee collector tracks daily expenses (stationery, tea, anything), and closes the day with one click into a handover slip for the principal or owner. See `docs/architecture/CASHIER_HANDOVER.md`.
- **Owner private finance:** an AI-assisted personal vault for income from other sources, bank balances and home expenses, separate from school money. See `docs/architecture/PRIVATE_FINANCE.md`.
- **Governed AI copilot:** answers from your own records in plain English or Urdu, and prepares actions that a person must approve. See `docs/architecture/AI_COPILOT.md`. The prototype copilot is a scripted demo with no model.
- **Cross-checks:** `docs/spec/DATA_CLICK_CROSSCHECK.md` (43 mockup screens) and `docs/spec/APP_PILLARS_COVERAGE.md` (professional app pillars). The end-to-end flow is in `docs/spec/CORE_FLOW.md`.

## Quick start
```bash
make verify          # Go (race), PostgreSQL, design gates, catalogue, ID engine
make flutter-test    # Dart suites on the pinned Flutter 3.50.0 (.fvm or PATH)
open design/prototype/index.html
```
Needs Go, Python 3, Node 22+, PostgreSQL client and server for `make db`. Flutter code needs the repository pin, **Flutter 3.50.0** (`.fvmrc`, and the CI job): run `flutter` through `fvm`, or use `.fvm/flutter_sdk/bin/flutter`. Do not lower a package version to make tests run on an older SDK.

## Honest status
See `docs/engineering/VERIFICATION.md`. In short: server packages, SQL invariants, design gates, ID engine, prototype layout and the Flutter suites (shell, Sync centre, outbox, pull, backup) are verified by running them. Many feature screens, the API and Edge business routes, and edge mTLS are not implemented. Fonts are not bundled.

Read `AGENTS.md` before letting an AI assistant change anything.

## Team workflow

- `main` is the shared branch and must stay green. Do not push directly to `main`; use a branch and a pull request.
- Start from the latest `main`: `git switch main`, `git pull`, then `git switch -c feature/<short-name>`.
- Keep one branch for one change. Run the checks that cover your change: `make go`, `make db`, `make catalogue`, `make design`, `make flutter-test`.
- Commit with a clear message, push your branch, and open a pull request. Wait for all CI jobs to pass and one review before merge.
- Never commit secrets, `.env` files, local databases, build output, or hand edits to generated files. Regenerate derived docs with `python tools/build_catalogue_docs.py`.
