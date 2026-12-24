# FAM-03 · Academics diary exams and report cards

**Phase:** Feature families (R3 and later) · **Depends on:** DAY-05 · **Features:** E-01, E-03, E-04

## Goal
Deliver only the listed features, end to end, at their catalogue tier.

## Read first
- docs/spec/FEATURE_CATALOGUE.csv (rows listed)
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module E)
- `docs/design/UI_UX_BLUEPRINT.md`

## Files you may touch
- `server/internal/academics/**`
- `apps/campuscore/lib/features/academics/**`

## Steps
1. Read the module acceptance pack for module E and the catalogue rows for the listed features.
2. Server: tables with tenant and branch keys, RLS, permission checks, audit events. Reuse existing packages; do not create new infrastructure.
3. Totals, grades and ranks must be identical on desktop, mobile and PDF.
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
