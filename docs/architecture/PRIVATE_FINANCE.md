# Owner private finance (module PF)

Status: **built** for PF-05..PF-14 with honest limits below. Row-level isolation was already **VERIFIED** (`database/tests/cashier_vault_tests.sql`); the client vault, owner draw bridge and private features are **VERIFIED** by Go and Flutter tests on memory/fake stores. The PostgreSQL ownerdraw path and migration `050` are **STATIC** only here (parsed with `pglast`, no PostgreSQL server in this VM).

## Promise
Only the owner can read their personal money. Not the Tenant Admin, not Super Admin, not support, not another owner, not an export job.

## How it is enforced
1. **Separate schema.** `private_vault` is outside `school`. `cc_api_runtime` gets access; platform roles get none (tested: permission denied).
2. **User-keyed rows.** Row-level security matches `owner_user_id` to `app.user_id`. Tenant-admin and branch claims are irrelevant here (tested: a tenant admin who is another user reads 0 rows). The HTTP vault routes take only the verified user id and reject platform or tenant-less tokens; no query parameter can widen the list.
3. **Ciphertext only.** Records are encrypted on the owner's device with a random 32-byte data key wrapped by a key derived from the owner's PIN (PBKDF2 + AES-GCM, `packages/private_vault`). The server stores ciphertext, nonce and key version. It cannot add up balances; reports are built on the device. The local vault file holds only the wrapped key bundle, ciphertext records and pending operation ids.
4. **No export path.** Tenant exports, support bundles, backups the school can restore and analytics never include `private_vault`. Support diagnostics contain row counts at most, and only if the owner opts in.
5. **Lock.** PIN lock screen with no balance or entry shown while locked; auto-lock after inactivity; five wrong PINs wait 15 minutes.
6. **Recovery.** The data key bundle is wrapped with the recovery code and stored as one sealed vault record (opaque `note` ciphertext). A new device fetches that record, opens it with the recovery code, decrypts the entries and can set a new PIN by rewrapping the same data key. Lose the key and the recovery code and the data is unreadable by design. The product says so before the vault is created.

## The only bridge: owner draws (PF-07)
`school.owner_draws` records a draw, loan to school or repayment: amount, purpose, **approver different from the owner**, and an opaque `vault_ref`. `POST /v1/owner-draws/requests` stores a pending request in `school.owner_draw_requests` with only amount, direction, purpose and `vault_ref`; it appends the matching sealed vault record for the owner. A second person with `owner_draw.post` approves or rejects; the service refuses the owner's own approval and any second decision. Approval posts one balanced school journal (draw: debit `OWNER_DRAW`, credit `CASH`; loan: debit `CASH`, credit `OWNER_LOAN`; repayment: debit `OWNER_LOAN`, credit `CASH`), one `school.owner_draws` row, one `tenant_audit_events` row `owner_draw.posted`, and is idempotent by operation id. Rejection posts no journal. The school API exposes no ciphertext or private detail and the vault holds its own half.

## Private assistant (PF-09)
Deterministic on-device rules answer spending, income, net worth, next bill, month change and safe-to-spend questions and cite the vault record ids used. No question leaves the device; no school AI log or server endpoint is called; only a local question count is kept. Tax and investment questions are refused with a disclaimer. It is not a language model and does not write a monthly narrative.

## Private features built
- **PF-05** budgets by category with monthly spending, over-limit and near-limit alerts and a suggested budget from the last three months.
- **PF-06** bills with due dates, due-soon flags, one-tap mark paid that posts the expense; bill photos are stored as encrypted vault notes (no camera/file picker UI is wired).
- **PF-07** owner draw bridge described above, plus a private-finance section to request draws, loans and repayments and refresh school-side lists; approvals appear only with `owner_draw.post`.
- **PF-08** loans with person, direction, part repayments, dispute note and obligation; a sent statement snapshot cannot be edited and later repayments do not change it.
- **PF-10** savings and Hajj goals with progress and projected date; charity log with receipt numbers; zakat calculator using owner-entered nisab and rate, clearly labelled as not a ruling.
- **PF-11** cash-flow forecast from expected income and due bills with safe-to-spend today/week/month, runway days, shortfall warnings and a delayed-income what-if.
- **PF-12** monthly statement export as an encrypted, watermarked CSV file (Excel-compatible); wrong password fails; the export log note stays encrypted inside the vault; vault notes and sharing rows never enter a school export. No PDF or Excel binary is generated.
- **PF-13** household sharing with view/contribute roles, chosen accounts and categories, owner-confirmed phone verification check and access log limited to the owner's vault. Phone verification is an owner confirmation, not an SMS OTP; scopes are vault metadata, not separate per-member encryption keys.
- **PF-14** CSV and simple text-PDF statement import, amount/date matching, new rows added, ambiguous rows held for the owner, missing entries reported, imported file kept as an encrypted vault note. No OCR; scanned PDFs are not read.

## Private vault sync and offline
Entries, bills, photos and notes are sealed before they leave memory and queued locally with a pending sync count. When the device is online the queue pushes to `/v1/private-vault/records` and merges server records; unlock works offline from cached ciphertext. Vault creation and new-device recovery need no plaintext on the server; recovery on a brand-new device needs the server to fetch the sealed recovery record.

## Known limits (DAT-07 gaps and scope)
- No biometric unlock, OS keychain/keystore binding or remote device-key wipe; the wrapped bundle sits in the app data file and the screen auto-locks.
- Changing the recovery code is not implemented; PIN changes rewrap the data key.
- UI was verified by a widget test only (lock, unlock, auto-lock); it was not visually reviewed in a native window or browser. Reloading the private-finance screen after records change calls `engine` directly; most other feature controls are wired in the screen but only the repository/engine paths are covered by tests.
- PostgreSQL migration `050`, its SQL test and PostgreSQL ownerdraw integration tests were not run here (no PostgreSQL server); they parse with `pglast`.
- The school-side approver uses the API/private-finance list with `owner_draw.post`; no separate cashier review screen was built in this family.

## Threats
| Threat | Control |
|---|---|
| Tenant admin or support queries the table | RLS by user id; no platform grants; vault routes ignore admin claims |
| DB dump leaks to the school | ciphertext only |
| Phone stolen | lock, auto-lock, PIN back-off; remote key wipe not built |
| Owner forgets everything | recovery code; otherwise unreadable by design |
| Owner draw hides school losses | second approver; audit entry in school log; permissions checked per tenant/branch |
