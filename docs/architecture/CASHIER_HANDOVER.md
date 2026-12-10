# Cashier day close and handover (module CD)

Status: database migration `database/tenant/002_cashier_and_private_vault.sql` and Go state machine `server/internal/handover` are **VERIFIED** by tests in this package. Screens are a prototype (`#cashier`, `#handover`). Flutter UI is a prompt, not built.

## Flow
1. **Open.** Principal gives a float; the collector's `cash_days` row opens for one counter and date.
2. **Collect.** Cash receipts post to the fee ledger as usual (C-04, C-34). Non-cash receipts never enter the hand-over.
3. **Spend.** Petty expenses (CD-01) are append-only rows. Above the category cap (CD-02) an expense waits for a decision and is **not** counted until approved.
4. **Close (CD-04).** One tap creates exactly one slip: `total = float + cash received - counted expenses`. The database enforces the arithmetic and one slip per day. Retries return the same slip.
5. **Receive (CD-05).** A different authorised person counts the cash. Equal count: accepted, day `received`. Different count or dispute: a reason is required and the day becomes `disputed` with a variance case (CD-08).
6. **After close.** No receipt or expense can be added. Corrections are a reopen request with a reason.

## Invariants
- Money is integer minor units. Posted rows are append-only; the only mutable field is `cash_days.state`, moved by triggers.
- `closed_by <> received_by`. Enforced in the database and in Go.
- Idempotency keys on expenses, slips and receipts make offline retries safe.
- Permissions: `cash.close`, `cash.receive`, `cash.approve_expense`, `cash.reopen`. `cash.receive` is a restrictive row policy.

## Offline
Counter works offline (T1). The slip is created locally with a device operation id and synced; the receiver sees it when the operation is accepted. If two devices claim the same counter day, the second becomes a review conflict (never last-write-wins).

## Edge cases to test
Double tap on close; power cut after close; expense entered at 23:59 and synced next day; collector replaced mid-day (custody transfer through C-32); shortage across several days; receiver counts different currency denominations.
