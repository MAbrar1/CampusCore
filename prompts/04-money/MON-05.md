# MON-05 · Reversals and corrections

**Phase:** Money · **Depends on:** MON-03 · **Features:** C-05

## Goal
Fix mistakes by mirrored entries with reason and approver.

## Read first
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module C)

## Files you may touch
- `server/internal/fees/reversal*.go`
- `apps/campuscore/lib/features/fees/reversal/**`

## Steps
1. Reversal mirrors the original entries.
2. Needs reason; amounts over a policy limit need a second approver.
3. Original stays visible with a link.

## Acceptance
- [ ] No edit or delete path exists
- [ ] Approver cannot be the cashier

## Tests to add
- Reversal and approval tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
