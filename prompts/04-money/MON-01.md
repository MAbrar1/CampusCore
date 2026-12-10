# MON-01 · Ledger store in PostgreSQL

**Phase:** Money · **Depends on:** DAT-02 · **Features:** C-05

## Goal
Persist the double-entry ledger with database-enforced immutability.

## Read first
- `server/internal/ledger`
- `database/tenant/001_tenant_core.sql`

## Files you may touch
- `server/internal/ledger/pgstore*.go`

## Steps
1. Post balanced entries in one transaction with an idempotency key.
2. Triggers reject UPDATE and DELETE on ledger tables.
3. Balance query by account and date.

## Acceptance
- [ ] Unbalanced entry fails in SQL and Go
- [ ] Duplicate key returns the first result

## Tests to add
- SQL and Go integration tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
