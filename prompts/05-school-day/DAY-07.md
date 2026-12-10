# DAY-07 · Gate scan and release

**Phase:** School day · **Depends on:** DAY-01, IDC-01 · **Features:** D-01

## Goal
Verify an ID credential offline and control pickups.

## Read first
- `docs/architecture/ID_CREDENTIAL_PROFILE.md`

## Files you may touch
- `apps/campuscore/lib/features/gate/**`
- `server/internal/gate/**`

## Steps
1. Scan stores event with device time and cache age.
2. Approved collector list; unapproved person blocks release and escalates.
3. Show verified-fresh or stale warning.

## Acceptance
- [ ] Stale cache shows a warning
- [ ] Unapproved collector is blocked

## Tests to add
- Scan and pickup tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
