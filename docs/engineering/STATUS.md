# CampusCore — development status (single source of truth)

Read this file first in every session. It replaces re-analysing the whole repo.
Update it in the same commit as any work. Labels: VERIFIED (ran and passed), STATIC (read only), ASSUMED.

## 1. Project in one paragraph
Offline-first, multi-tenant school operating system, Pakistan-first. Source of truth is the CampusCore v9.0.0 kit (spec, design system, verified starter code), imported into this repo as the baseline. 566 features in 38 modules (`docs/spec/FEATURE_CATALOGUE.csv`, all `todo` at import). Build follows `prompts/` one prompt at a time in `prompts/RUN_ORDER.txt`, under `prompts/00_OPERATING_RULES.md`, `AGENTS.md` and `docs/engineering/DEFINITION_OF_DONE.md`.

## 2. Stack (fixed by the kit)
- Clients: Flutter 3.50 — `apps/campuscore` (tenant app: desktop, mobile), `apps/super_admin`; shared `packages/{domain,ui_kit,l10n,sync_client}`.
- Server: Go (`server/`, module `campuscore/server`), `cmd/api` cloud API, `cmd/edge` Campus Edge Node.
- Data: PostgreSQL (platform + tenant schemas with RLS), local SQLite workspace (`database/local`).
- ID cards: Node engine `packages/id_card_engine`.
- Contracts: `contracts/openapi.yaml`, JSON Schemas.

## 3. Working rules for this repo
- Pull from GitHub `MAbrar1/CampusCore` before work; push after every completed prompt.
- One prompt per commit (or a small, clearly named set). Commit message starts with the prompt ID.
- Never hand-edit generated files (list in `AGENTS.md` §3).
- No school identity in code; money in integer minor units; no last-write-wins for sensitive classes.

## 4. Environment facts (build workspace)
- Available and VERIFIED: Go 1.24.7, Node 22.23.5, Python 3.13, PostgreSQL 16.15.
- Not available: Flutter/Dart (SDK host and pub.dev blocked). Flutter work is STATIC here until CI (FND-05) or a developer machine runs it.
- DB tests: `service postgresql start`, then `PGHOST=localhost PGUSER=postgres PGPASSWORD=postgres database/tests/run.sh`.
- Brand build needs `npm i @fontsource/noto-nastaliq-urdu` in `/home/claude/fontcache` (hard-coded path, see finding F-1).

## 5. Prompt progress (RUN_ORDER)
| Prompt | State | Commit | Evidence |
|---|---|---|---|
| Baseline import (v9.0.0 kit) | done | baseline | all gates VERIFIED, see TOOLCHAIN_REPORT |
| FND-01 Toolchain and repo health | done | FND-01 | `docs/engineering/TOOLCHAIN_REPORT.md` |
| FND-05 Continuous integration | written, not yet run | FND-05 | `.github/workflows/ci.yml`; YAML parses (VERIFIED); jobs run only once pushed to GitHub (B-1) |
| FND-02 Tokens into Flutter theme | next | | |
| FND-03 … HRD-06, MON-07, MON-08, DAT-07, FAM-23…25 | todo | | |

Catalogue: 0 / 566 features done.

## 6. Open findings
- F-1 `tools/brand_lib.py` hard-codes `/home/claude/fontcache/...` font path.
- F-2 `.tool-versions` pins (Go 1.27.4, Node 24.22.3) ahead of README minimums; settle in FND-05.
- F-3 Flutter code never compiled; first real check due with FND-02 + CI.

## 7. Blockers
- B-1 GitHub write: Claude's own GitHub link is not set up, so `git push` is refused. The GitHub connector works for small commits but cannot carry the 21 MB baseline (99 binary files). Baseline must be pushed once by the owner, or GitHub linked to Claude.
- B-2 Flutter toolchain unavailable in the build workspace.

## 8. Session log
- 2026-12-10: Imported v9 kit locally, ran every gate (all pass), wrote FND-01 report and this file.
- 2026-12-10: Wrote FND-05 CI workflow (actions pinned by SHA, drift check, Flutter matrix). Not run yet: needs the repo on GitHub.
