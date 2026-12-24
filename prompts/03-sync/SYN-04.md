# SYN-04 · Conflict queue and Sync centre

**Phase:** Sync and offline · **Depends on:** SYN-03 · **Features:** W-03, OF-02

## Goal
Show every conflict as a plain review card.

## Read first
- design/prototype/index.html (#sync)

## Files you may touch
- `apps/campuscore/lib/features/sync/**`

## Steps
1. Screen with queued count, oldest age, last sync, lease state, outbox list.
2. Review card shows both versions and a clear choice; choice becomes a new operation.
3. Offline banner names what still works.

## Acceptance
- [ ] Choosing never edits history
- [ ] All states reachable in tests

## Tests to add
- Widget tests for each state

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
