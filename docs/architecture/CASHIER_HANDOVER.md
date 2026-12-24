# Cashier day close and handover (module CD)

Status: database migrations `database/tenant/002` to `015`, the Go state machine `server/internal/handover`, the cash close service and routes in `server/internal/fees`, and the Flutter close screen, handover inbox, approval list and history are **VERIFIED** by tests. The device screens are at `/cash` with a handover inbox; they were tested as widgets, not in a desktop window. Photo capture opens the camera or the file picker; the picker itself was not opened on a device in this run.

## Flow
1. **Open.** Principal gives a float; the collector's `cash_days` row opens for one counter and date.
2. **Collect.** Cash receipts post to the fee ledger as usual (C-04, C-34). Non-cash receipts never enter the hand-over.
3. **Spend.** Petty expenses (CD-01) are append-only rows. Above the category cap (CD-02) an expense waits for a decision and is **not** counted until approved.
4. **Close (CD-04).** One tap creates exactly one slip: `total = float + cash received - counted expenses`. The desk shows that summary before the tap; when the expense list did not load, the summary marks the hand-over figure Incomplete. A close made offline waits in the close queue behind any queued expense, and the flush sends expenses before closes so the slip subtracts them. A second close for the same counter and day is not queued again. The database enforces the arithmetic and one slip per day. Retries return the same slip.
5. **Receive (CD-05).** A different authorised person counts the cash. Equal count: accepted, day `received`. Different count or dispute: a reason is required and the day becomes `disputed` with a variance case (CD-08).
6. **After close.** No receipt or expense can be added. Corrections are a reopen request with a reason and a second, different active user; the policy `DualControl` signal and the audit trigger both require it.
7. **Review.** A supervisor sees the branch's pending expenses and decides them away from the cashier's day. An auditor reads closed and disputed days with their variance and the receipt approver's display name; the history has no control that changes a day. Both screens open the stored expense photo, so the evidence is visible, not only named.
8. **Photo evidence.** A category with a photo rule needs a stored photo. The app uploads the image first and sends the returned file id; the database refuses the expense when no stored photo is named. `GET /v1/cash/expense-photos/{photoId}` serves the image to a cashier, approver or auditor, scoped to the branch.
9. **Second person.** The reopen dialog lists the active staff of the branch (`GET /v1/cash/approvers`) and sends the chosen id. The server and the audit trigger still refuse a missing, inactive or self approver.

## Invariants
- Money is integer minor units. Posted rows are append-only; the only mutable field is `cash_days.state`, moved by triggers.
- `closed_by <> received_by`. Enforced in the database and in Go.
- Idempotency keys on expenses, slips and receipts make offline retries safe.
- Permissions: `cash.close`, `cash.receive`, `cash.approve_expense`, `cash.reopen`, `cash.history`. `cash.receive` is a restrictive row policy; `cash.history` may read a receipt but never write one.
- A reopen needs `actor <> approved_by`, and the approver must be an active tenant user. Enforced in the database trigger and in Go.
- A photo-required expense names a row of `school.cash_expense_photos`; a made-up file id is refused by the foreign key and the store.
- A photo and its expense share one idempotency key (migration `014`), so an offline retry returns the stored photo and the stored expense instead of a second row.

## Offline
Counter works offline (T1). The slip is created locally with a device operation id and synced; the receiver sees it when the operation is accepted. If two devices claim the same counter day, the second becomes a review conflict (never last-write-wins).

An expense added without a connection keeps its photo bytes and the expense in `workspace_meta` under one idempotency key. When the connection returns, the queue uploads the photo with that key and then adds the expense with the same key; a photo already stored is not uploaded again. A refused expense stays queued with the server's sentence, and a queued close waits until no expense remains.

## Edge cases to test
Double tap on close; power cut after close; expense entered at 23:59 and synced next day; collector replaced mid-day (custody transfer through C-32); shortage across several days; receiver counts different currency denominations.
