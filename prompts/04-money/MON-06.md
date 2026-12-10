# MON-06 · Daily closing and cashier handover

**Phase:** Money · **Depends on:** MON-03 · **Features:** C-08, C-32

## Goal
Close the till with expected, counted and variance.

## Read first
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module C)

## Files you may touch
- `server/internal/fees/close*.go`
- `apps/campuscore/lib/features/fees/close/**`

## Steps
1. Expected cash equals receipts in cash for the shift.
2. Variance needs a reason before closing.
3. Handover record signed by both cashiers.

## Acceptance
- [ ] Cannot close with unexplained variance
- [ ] Closed day rejects back-dated receipts

## Tests to add
- Close and handover tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
