# MON-03 · Offline fee counter

**Phase:** Money · **Depends on:** MON-02, SYN-01 · **Features:** C-04, C-06

## Goal
Collect, allocate and print a receipt with no internet.

## Read first
- design/prototype/index.html (#fees)

## Files you may touch
- `apps/campuscore/lib/features/fees/**`

## Steps
1. Search student, show dues, take amount and method.
2. Allocate across vouchers oldest first; partial and advance supported.
3. Write receipt as an append-only operation with an idempotency key.

## Acceptance
- [ ] Ten syncs create one receipt
- [ ] Screen has all states and works offline

## Tests to add
- Offline receipt test
- Allocation tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
