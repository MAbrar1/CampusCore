# MON-08 · Quick collect counter and void approvals

**Phase:** Money · **Depends on:** MON-05 · **Features:** C-34, C-35

## Goal
Collect in under ten seconds from the keyboard; never delete a receipt, request and approve a void.

## Read first
- design/prototype/index.html (#fees)
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module C)

## Files you may touch
- `apps/campuscore/lib/features/fees/quick/**`
- `server/internal/fees/void*.go`

## Steps
1. Quick counter: search, suggested amount chips, method, tendered cash and change, split payment, print.
2. Void flow: request with reason, approver decision, reversal entry, full trail and report.
3. Policy flag restricts approval to Owner or Super Admin.

## Acceptance
- [ ] Counter flow measured under ten seconds in a usability test
- [ ] Void creates a mirrored entry, never an edit
- [ ] Many voids by one user raise a flag

## Tests to add
- Widget tests, ledger tests, keyboard-only test

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
