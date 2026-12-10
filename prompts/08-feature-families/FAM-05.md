# FAM-05 · Exam operations and integrity

**Phase:** Feature families (R3 and later) · **Depends on:** FAM-03 · **Features:** E-10, E-11, E-14, E-15, E-31, X-05, X-06

## Goal
Deliver only the listed features, end to end, at their catalogue tier.

## Read first
- docs/spec/FEATURE_CATALOGUE.csv (rows listed)
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module E)
- `docs/design/UI_UX_BLUEPRINT.md`

## Files you may touch
- `server/internal/exam/**`
- `apps/campuscore/lib/features/exam/**`

## Steps
1. Read the module acceptance pack for module E and the catalogue rows for the listed features.
2. Server: tables with tenant and branch keys, RLS, permission checks, audit events. Reuse existing packages; do not create new infrastructure.
3. Paper vault access is logged and time-boxed.
4. Client: list, detail and form screens using the pattern in the UI blueprint; all six states; English and Urdu strings.
5. Mark offline behaviour per the catalogue tier; sensitive classes use append-only or review conflict handling.

## Acceptance
- [ ] Every listed feature meets docs/engineering/DEFINITION_OF_DONE.md
- [ ] Module E acceptance scenarios pass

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
