# FAM-24 · Owner private finance features

**Phase:** Feature families (R3 and later) · **Depends on:** DAT-07 · **Features:** PF-05, PF-06, PF-07, PF-08, PF-09, PF-10, PF-11, PF-12, PF-13, PF-14

## Goal
Budgets, bills, owner draws, loans, goals, forecast, statements and the private assistant.

## Read first
- `docs/architecture/PRIVATE_FINANCE.md`
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module PF)
- design/prototype/index.html (#finance)

## Files you may touch
- `apps/campuscore/lib/features/private_finance/**`
- `server/internal/ownerdraw/**`

## Steps
1. Owner draw posts one school ledger entry and one vault entry with a second approver.
2. Private assistant runs on-device or consented provider and logs only a count.
3. Statements and exports stay inside the vault and are password protected.

## Acceptance
- [ ] School side exposes no private detail
- [ ] Assistant answers cite the owner's entries
- [ ] Exports never include vault data

## Tests to add
- Owner draw integration test; privacy leak tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
