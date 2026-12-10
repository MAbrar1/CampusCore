# SYN-05 · Campus Edge Node LAN sync

**Phase:** Sync and offline · **Depends on:** SYN-03 · **Features:** OF-05, W-02

## Goal
Let devices sync through the branch node when the internet is down.

## Read first
- `docs/architecture/SYNC_PROTOCOL.md`
- `server/cmd/edge/main.go`

## Files you may touch
- `server/internal/edge/**`

## Steps
1. Edge accepts pushes, stores them durably, and relays to the cloud when possible.
2. Edge never invents authority: it forwards operations unchanged and signs receipts with its own key.
3. Degraded-mode ladder: cloud, edge, peer, local only.

## Acceptance
- [ ] Operation applied once whether it arrives via edge or cloud
- [ ] Edge restart loses nothing

## Tests to add
- Failure-injection tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
