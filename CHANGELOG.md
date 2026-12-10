# Changelog

## 9.0.0
**Cross-check, cashier desk, private finance and governed AI**
- Catalogue: 566 features in 38 modules (65 added, none removed). New modules: Cashier Desk and Daily Handover (CD), Owner Private Finance (PF), App Craft and Distribution (AP). New AI family R-11 to R-25 (copilot, safe query planner, action agent with human approval, role skills, voice, daily brief, collections assistant, letter writer, anomaly explainer, WhatsApp assistant, fallback ladder).
- Data Click IT Hub v7 cross-check: 43 mockup screens mapped to feature IDs and gaps closed (`docs/spec/DATA_CLICK_CROSSCHECK.md`). Professional-app pillars mapped in `docs/spec/APP_PILLARS_COVERAGE.md`.
- Database: `002_cashier_and_private_vault.sql` (cash days, expenses with approval, one handover slip per day, receipts with variance, owner draws, private vault schema) with RLS and 25 new tests (61 PostgreSQL checks in total).
- Server: new tested Go packages `handover` and `aiplan` (money-safe close maths, governed AI plan validator).
- Prototype: copilot, cashier desk, daily handover, owner finance (demo PIN 1234), setup readiness, report library and security screens; student directory and quick fee counter upgraded; shared in-page state links counter, cashier, handover and dashboard. The copilot is a scripted demo with no model.
- Docs: Cashier handover, Private finance and AI copilot architecture notes; core flow; 198 prompts (82 hand-written, 116 feature slices); icons 63 to 70.

## 8.0.0
**Audit and consolidation**
- Rebuilt the package from three parts into one clean tree; removed the old `reference/` copies and demo key material.
- One canonical trial state machine and one role set (6 platform, 19 tenant) used by SQL, Go, Dart, OpenAPI, docs and the prototype.
- Catalogue: 501 features in 35 modules. Ten plus-style IDs renumbered, 12 new features added after duplicate review (`docs/spec/V7_TO_V8_ID_MAP.json`). Each row now has release, persona, surface and an acceptance basis; module acceptance packs hold the concrete scenarios.

**Server and database**
- New tested packages: audit hash chain, double-entry ledger, sealed QR credentials (CC8), sync processor, HTTP middleware, server runner. Lease, trial and money rewritten and tested.
- SQL fixes and additions verified on PostgreSQL: RLS, append-only ledger, audit chain, trial and role invariants.

**Design**
- New logo kit (tile, mono, wordmark, three lockups including Urdu), 63 custom icons, token system with light and dark sets and a 32-check contrast gate.
- New responsive prototype: 14 screens, light and dark, English and Urdu RTL, checked at 1440, 820 and 390 px.

**ID cards**
- Schema 2: portrait and landscape, up to 6 custom fields, CC8 profile; A4 imposition with tests (15 passing).

**Prompts**
- The 57 KB monolith is replaced by 184 small prompts with dependencies, file lists, acceptance and stop conditions, plus a feature-to-prompt map.

**PDFs**
- Seven documents rebuilt through Chromium with page checks for blank, near-empty and clipped pages.

**Restored after review (second pass)**
- Full master specification, UI/UX blueprint and the module enhancement overlay (35 modules) carried into v8 with canonical names; they had been over-condensed in the first pass.
- ID card print assets rebuilt (calibration sheet, proofs, A4 8-up demo, preflight reports), Windows `scripts/bootstrap.ps1` and `verify.ps1`, `tools/validate_catalogue.py`, and a prototype detail view for each of the 35 modules.
- Verified row by row: all 489 previous features are present with descriptions and enhancements intact; nine names were shortened (listed in the ID map notes).

**Known limits**: see `docs/engineering/VERIFICATION.md`.
