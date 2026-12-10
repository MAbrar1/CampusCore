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
| `design` | Tokens, brand kit, 70 icons, responsive clickable prototype | `prototype/index.html` |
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
open design/prototype/index.html
```
Needs Go, Python 3, Node 22+, PostgreSQL client and server for `make db`. Flutter is needed for `apps/` and `packages/` Dart code, which has not been executed in this build.

## Honest status
See `docs/engineering/VERIFICATION.md`. In short: server packages, SQL invariants, design gates, ID engine and prototype layout are verified by running them. Flutter code is statically reviewed only. API and Edge business routes are not implemented. Fonts are not bundled.

Read `AGENTS.md` before letting an AI assistant change anything.
