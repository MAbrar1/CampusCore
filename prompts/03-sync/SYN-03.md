# SYN-03 · Pull and cursors

**Phase:** Sync and offline · **Depends on:** SYN-02 · **Features:** OF-02

## Goal
Deliver changes since a cursor, scoped by tenant, branch and entitlement.

## Read first
- `docs/architecture/SYNC_PROTOCOL.md`

## Files you may touch
- `server/internal/sync/pull*.go`
- `packages/sync_client/lib/src/pull/**`

## Steps
1. Monotonic commit index per tenant.
2. Page with a bounded size; client stores the cursor transactionally.
3. Never send rows outside the principal's branch scope.

## Acceptance
- [ ] Resuming after a crash repeats no change
- [ ] Out-of-scope rows never returned

## Tests to add
- Cursor and scope tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
