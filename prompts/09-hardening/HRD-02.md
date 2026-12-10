# HRD-02 · Backup and restore drill

**Phase:** Hardening and release · **Depends on:** SYN-06 · **Features:** W-04, S-04

## Goal
Prove disaster recovery works from nothing.

## Read first
- `docs/engineering/VERIFICATION.md`

## Files you may touch
- `docs/engineering/DR_RUNBOOK.md`
- `tests/dr/**`

## Steps
1. Restore the platform and one tenant to a clean environment.
2. Measure time and data loss.
3. Write the runbook from what actually happened.

## Acceptance
- [ ] Restore succeeds and numbers recorded

## Tests to add
- Scripted drill

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
