# MON-02 · Fee structures and voucher generation

**Phase:** Money · **Depends on:** MON-01 · **Features:** C-01, C-02, C-03, C-07

## Goal
Generate monthly vouchers exactly, and only once.

## Read first
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module C)

## Files you may touch
- `server/internal/fees/**`

## Steps
1. Fee plan with heads, concessions, sibling rules, pro-rata.
2. Voucher run is idempotent per period and student.
3. All amounts are integer paisa; use the money package.

## Acceptance
- [ ] Totals equal plan to the paisa
- [ ] Rerun creates no duplicates

## Tests to add
- Golden tests for pro-rata and concessions

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
