# FAM-20 · Multi-branch operations

**Phase:** Feature families (R3 and later) · **Depends on:** CON-03, MON-01 · **Features:** MB-01, MB-03, MB-05, MB-07

## Goal
Deliver only the listed features, end to end, at their catalogue tier.

## Read first
- docs/spec/FEATURE_CATALOGUE.csv (rows listed)
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module MB)
- design/prototype/index.html (#tenant)

## Files you may touch
- `server/internal/multi-branch/**`
- `apps/campuscore/lib/features/multi-branch/**`

## Steps
1. Read the module acceptance pack for module MB and the catalogue rows for the listed features.
2. Server: tables with tenant and branch keys, RLS, permission checks, audit events. Reuse existing packages; do not create new infrastructure.
3. Client: list, detail and form screens using the pattern in the UI blueprint; all six states; English and Urdu strings.
4. Mark offline behaviour per the catalogue tier; sensitive classes use append-only or review conflict handling.

## Acceptance
- [ ] Every listed feature meets docs/engineering/DEFINITION_OF_DONE.md
- [ ] Module MB acceptance scenarios pass

## Tests to add
- Tests for each acceptance scenario that applies
- RLS and permission tests
- Offline replay test for T1 features

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
