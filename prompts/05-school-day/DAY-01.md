# DAY-01 · Student 360 and families

**Phase:** School day · **Depends on:** DAT-02 · **Features:** B-01, B-02, B-03, B-04

## Goal
Store students, guardians and rights once.

## Read first
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module B)

## Files you may touch
- `server/internal/students/**`
- `apps/campuscore/lib/features/students/**`

## Steps
1. Student with legal, call and Urdu names; guardians with rights flags.
2. Class, section and roll number rules.
3. Identity changes go to review, never silent merge.

## Acceptance
- [ ] Legal name never overwritten
- [ ] Two-device edit raises a conflict

## Tests to add
- Identity conflict test

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
