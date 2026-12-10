# MON-07 · Cashier day close and one-click handover

**Phase:** Money · **Depends on:** MON-06 · **Features:** CD-01, CD-02, CD-03, CD-04, CD-05, CD-07, CD-08

## Goal
One tap closes the collector's day into exactly one slip; a different person receives it.

## Read first
- `docs/architecture/CASHIER_HANDOVER.md`
- `database/tenant/002_cashier_and_private_vault.sql`
- `server/internal/handover`
- design/prototype/index.html (#cashier, #handover)

## Files you may touch
- `server/internal/handover/store*.go`
- `server/internal/handover/http*.go`
- `apps/campuscore/lib/features/cashier/**`

## Steps
1. Persist cash days, expenses, decisions, slips and receipts through the existing migration; do not change its constraints.
2. Expose close, receive and expense commands with idempotency keys; permissions cash.close and cash.receive.
3. Build the collector desk and handover inbox from the prototype with all six states; Urdu strings; offline queue for expense and close.

## Acceptance
- [ ] Expected hand-over equals float plus cash minus counted expenses to the paisa
- [ ] Double tap or offline retry creates one slip
- [ ] Closer cannot receive; difference needs a reason
- [ ] Nothing can be added after close

## Tests to add
- Go and SQL integration tests; offline replay test for close

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
