# DAY-06 · Notices and notification ladder

**Phase:** School day · **Depends on:** DAY-04 · **Features:** G-01, G-02, G-03

## Goal
Reach guardians cheaply and in order of cost.

## Read first
- `docs/architecture/THREAT_MODEL.md`

## Files you may touch
- `server/internal/notify/**`

## Steps
1. In-app first, then push, then WhatsApp share, then SMS, each with a cost cap.
2. Message text is minimal; no sensitive detail in the lock screen.
3. Provider adapter interface with idempotency and reconciliation.

## Acceptance
- [ ] Cost cap stops sending
- [ ] No student detail in push text

## Tests to add
- Ladder and cap tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
