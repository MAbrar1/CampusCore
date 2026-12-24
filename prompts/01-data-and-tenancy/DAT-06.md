# DAT-06 · Audit persistence

**Phase:** Data and tenancy · **Depends on:** DAT-01 · **Features:** S-02, SA-10

## Goal
Store the audit hash chain in PostgreSQL and verify on read.

## Read first
- `server/internal/audit`
- `database/platform/001_platform_core.sql`

## Files you may touch
- `server/internal/audit/store*.go`

## Steps
1. Add a store that appends with the previous hash inside one transaction.
2. Add a verify command that walks the chain and reports the first break.
3. Never log payloads.

## Acceptance
- [ ] Concurrent appends keep a single chain
- [ ] Tampering is detected

## Tests to add
- Integration test with parallel appends

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
