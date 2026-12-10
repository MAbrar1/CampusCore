# SYN-02 · Push endpoint and inbox

**Phase:** Sync and offline · **Depends on:** SYN-01, DAT-04 · **Features:** OF-02

## Goal
Accept batches idempotently with per-operation results.

## Read first
- `server/internal/syncproc`
- `contracts/openapi.yaml`

## Files you may touch
- `server/internal/sync/http*.go`
- `server/internal/sync/store*.go`

## Steps
1. Implement POST /v1/sync/push per OpenAPI over the syncproc core.
2. Persist inbox rows keyed by operation id.
3. Return ACCEPTED, DUPLICATE, REJECTED, CONFLICT or RETRY with a signed receipt.

## Acceptance
- [ ] Same batch twice yields DUPLICATE with one effect
- [ ] Sequence gap returns RETRY

## Tests to add
- Replay and gap tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
