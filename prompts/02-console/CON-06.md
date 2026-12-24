# CON-06 · Device enrolment and lease issuance

**Phase:** Super Admin Console · **Depends on:** CON-05 · **Features:** OF-04, DW-06, TR-07

## Goal
Issue and renew signed leases for enrolled devices.

## Read first
- `server/internal/lease`
- `docs/architecture/TRIAL_AND_LICENSING.md`

## Files you may touch
- `server/internal/device/**`

## Steps
1. Enrol device with tenant and branch binding.
2. Issue lease with policy version, entitlement hash, epoch and max offline age.
3. Revoke by raising the epoch; client rejects older leases.

## Acceptance
- [ ] Cloned lease for another device is rejected
- [ ] Rollback of device clock degrades to read-only

## Tests to add
- Use lease package tests plus API tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
