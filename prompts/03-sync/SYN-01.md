# SYN-01 · Outbox writer

**Phase:** Sync and offline · **Depends on:** DAT-03 · **Features:** OF-02, DW-09

## Goal
Every local write also records an idempotent operation in the same transaction.

## Read first
- `docs/architecture/SYNC_PROTOCOL.md`
- `contracts/sync-operation.schema.json`

## Files you may touch
- `packages/sync_client/lib/src/outbox/**`

## Steps
1. Wrap writes so entity change and outbox row commit together.
2. Operation carries id, entity, base revision, payload hash and class (mergeable, append-only, review).
3. Assign class from the entity registry; unknown entity fails closed.

## Acceptance
- [ ] Crash between write and outbox cannot happen
- [ ] Unknown entity is rejected

## Tests to add
- Transaction atomicity test

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
