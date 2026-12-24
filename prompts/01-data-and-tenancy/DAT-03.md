# DAT-03 · Local encrypted workspace database

**Phase:** Data and tenancy · **Depends on:** FND-01 · **Features:** OF-01, DW-02, DW-03

## Goal
Create the per-device SQLCipher database and its migrations.

## Read first
- `database/local/001_device_workspace.sql`
- `docs/architecture/DATA_MODEL.md`

## Files you may touch
- `packages/sync_client/lib/src/db/**`

## Steps
1. Add Drift database with SQLCipher; key from OS secure storage, generated at first run.
2. Refuse to open without the key; never fall back to plaintext.
3. Create the workspace folder layout from the spec.

## Acceptance
- [ ] Database file is not readable without the key
- [ ] Workspace layout matches the spec

## Tests to add
- Open with wrong key fails
- Migration upgrade test

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
