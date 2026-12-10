# Instructions for AI coding assistants

1. Work from `prompts/`. One prompt at a time; start with `prompts/00_OPERATING_RULES.md`.
2. `docs/spec/FEATURE_CATALOGUE.csv` is the only feature registry. Do not invent IDs or edit counts by hand; regenerate derived docs with `python3 tools/build_catalogue_docs.py`.
3. Generated files are never hand-edited: `design/tokens.css`, `packages/ui_kit/lib/src/tokens.g.dart`, `design/icons/sprite.svg`, `docs/spec/MODULE_CATALOGUE.md`, `docs/spec/MODULE_ACCEPTANCE_PACKS.md`, `docs/spec/FEATURE_SCREEN_TRACEABILITY.*`, `prompts/**`.
4. Non-negotiables: tenant identity is runtime data; only Super Admin manages tenants, branches and Tenant Admins; money is integer minor units with an append-only ledger; no last-write-wins for money, attendance, marks, roles, consent or identity; no PII in logs.
5. Canonical names: trial states and roles are in `docs/architecture/TRIAL_AND_LICENSING.md` and `ROLES_AND_PERMISSIONS.md`. Use them exactly.
6. Report results with VERIFIED, STATIC or ASSUMED. Never claim a test passed that you did not run.
7. If something is unclear or contradicts a document, stop and ask. Do not guess.
