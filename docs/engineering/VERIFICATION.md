# Verification record

Labels: **VERIFIED** (executed in this build), **STATIC** (read or generated, not executed), **ASSUMED**.

| Area | Label | How |
|---|---|---|
| Go server packages (lease, trial, money, ledger, audit, credential, syncproc, httpx, serve) | VERIFIED | `cd server && go vet ./... && go test ./... -race` |
| PostgreSQL platform, tenant and local schemas: RLS, ledger append-only, audit chain, trial and role invariants | VERIFIED | `database/tests/run.sh` against a real PostgreSQL |
| Design tokens and contrast gate (32 checks) | VERIFIED | `python3 tools/build_tokens.py` |
| Icon sprite and brand kit build | VERIFIED | `tools/build_icons.py`, `tools/build_brand.py` |
| Prototype layout at 1440, 820, 390 px; no horizontal overflow | VERIFIED | `tools/shots_proto.py` |
| Catalogue: 566 unique IDs, derived docs regenerate | VERIFIED | `tools/build_catalogue_docs.py` |
| PDFs: no blank, near-empty or clipped pages | VERIFIED | `tools/build_pdfs.py` page checks |
| Dart and Flutter code (apps, packages) | STATIC | No Flutter toolchain was available |
| Node ID card engine (preflight, templates, custom fields, imposition) | VERIFIED | `cd packages/id_card_engine && npm test` (15 tests) |
| Catalogue integrity (566 rows, enums, P0 implies day one) | VERIFIED | `python3 tools/validate_catalogue.py` |
| Enhancement overlay (10 controls, 38 module rows) | VERIFIED | Present in `docs/spec/`, referenced by prompts and Definition of Done |
| ID card print assets (calibration, proofs, A4 8-up, preflight JSON) | VERIFIED | `python3 tools/build_id_assets.py`; physical print calibration is ASSUMED |
| Prototype: all screens including 38 module detail views | VERIFIED | `tools/build_prototype.py`, screenshot checks |
| Prototype behaviour: 29 browser checks (cashier maths, handover, copilot refusal, vault PIN, setup) | VERIFIED | Playwright run of the prototype; the copilot is a scripted demo, no model |
| Cashier, owner-draw and vault database tests (25 new, 61 in total) | VERIFIED | `database/tests/run.sh` |
| Go handover and AI plan packages | VERIFIED | `go vet ./... && go test ./... -race` |
| Data Click cross-check and pillar coverage reference valid IDs | VERIFIED | `tools/validate_crosscheck.py` |
| Real AI model, Flutter screens, client-side vault encryption | Not implemented | Specified and prompted only |
| PDFs: 7, no empty pages, no overflow | VERIFIED | `python3 tools/check_pdfs.py` |
| Edge and API business routes | Not implemented | Only health and bootstrap skeletons exist |
| Fonts | Not bundled | Licence and add before release |
| Prompt library: 198 prompts, no dependency cycle, all 566 features mapped | VERIFIED | `tools/build_prompts.py` |
| Production load, security penetration, device hardware | ASSUMED | Never run |

Run order for a full check: `make verify`.
