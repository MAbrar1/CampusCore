# CON-05 · Plans and entitlements

**Phase:** Super Admin Console · **Depends on:** CON-04 · **Features:** SA-03, SA-22, TR-03

## Goal
Version entitlement snapshots and enforce caps on the server.

## Read first
- `docs/architecture/TRIAL_AND_LICENSING.md`

## Files you may touch
- `server/internal/entitlement/**`

## Steps
1. Plan and trial grant both produce an entitlement snapshot with a hash.
2. Cap checks (students, branches, devices) run in the same transaction as the write.
3. Simulation endpoint shows the effect of a change without saving.

## Acceptance
- [ ] Over-cap write is refused with the cap named
- [ ] Snapshot hash changes when limits change

## Tests to add
- Cap boundary tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
