# SYN-06 · Snapshot, backup and restore

**Phase:** Sync and offline · **Depends on:** DAT-03, SYN-03 · **Features:** DW-08, DW-15, S-04, W-04

## Goal
Create verified encrypted backups and restore to a new device.

## Read first
- `docs/engineering/VERIFICATION.md`

## Files you may touch
- `packages/sync_client/lib/src/backup/**`
- `server/internal/backup/**`

## Steps
1. Local nightly encrypted restore point with hash.
2. New-device bootstrap from snapshot plus pull.
3. Restore drill command that proves a backup restores.

## Acceptance
- [ ] Backup restores to identical row counts
- [ ] Tampered backup is refused

## Tests to add
- Round-trip and tamper tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
