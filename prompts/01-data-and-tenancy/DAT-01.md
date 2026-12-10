# DAT-01 · Apply and verify the platform schema

**Phase:** Data and tenancy · **Depends on:** FND-01 · **Features:** S-01, SA-01

## Goal
Make the platform control-plane schema reproducible from an empty database.

## Read first
- `database/platform/001_platform_core.sql`
- `database/tests/run.sh`

## Files you may touch
- `database/platform/**`
- `database/tests/**`

## Steps
1. Create a migration runner that applies files in order and records checksums.
2. Run on an empty PostgreSQL and on a database already migrated; both must succeed.
3. Add a rollback note for each migration.

## Acceptance
- [ ] Idempotent second run
- [ ] Checksum mismatch aborts

## Tests to add
- Run `database/tests/run.sh`

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
