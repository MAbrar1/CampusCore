# SYN-07 · Outage backfill mode

**Phase:** Sync and offline · **Depends on:** SYN-04 · **Features:** W-11

## Goal
After a long outage, replay safely and show what was entered late.

## Read first
- `docs/architecture/SYNC_PROTOCOL.md`

## Files you may touch
- `packages/sync_client/lib/src/backfill/**`

## Steps
1. Mark operations created during an outage with a late-entry flag.
2. Show late entries in reports without altering their real timestamps.
3. Rate-limit replay to protect the server.

## Acceptance
- [ ] Late flag survives sync
- [ ] Server stays within rate limit

## Tests to add
- Simulation test with 10k operations

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
