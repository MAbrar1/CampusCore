# DAY-02 · Bulk import wizard

**Phase:** School day · **Depends on:** DAY-01 · **Features:** B-05, Z-01

## Goal
Import 2,000 students with row-level errors and safe re-runs.

## Read first
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module B)

## Files you may touch
- `server/internal/imports/**`
- `apps/campuscore/lib/features/import/**`

## Steps
1. Map columns, validate, preview, commit in chunks.
2. Return failures with row numbers and reasons.
3. Re-run is idempotent via a natural key.

## Acceptance
- [ ] 5 bad rows do not block 1,995 good rows
- [ ] No duplicates on re-run

## Tests to add
- Fixture import test

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
