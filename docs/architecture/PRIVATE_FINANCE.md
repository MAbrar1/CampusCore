# Owner private finance (module PF)

Status: **built** for PF-05..PF-12 and PF-14, with honest limits below; PF-13 stays `todo` because a household member cannot yet read or add shared data. Row-level isolation was already **VERIFIED** (`database/tests/cashier_vault_tests.sql`); the client vault, owner draw bridge, security store and private features are **VERIFIED** by Go and Flutter tests on memory/fake stores. PostgreSQL migrations `052`/`053` and the PostgreSQL ownerdraw integration suite are **STATIC** here (parsed/compiled, no PostgreSQL server in this VM) and run in CI.

## Promise
Only the owner can read their personal money. Not the Tenant Admin, not Super Admin, not support, not another owner, not an export job.

## How it is enforced
1. **Separate schema.** `private_vault` is outside `school`. `cc_api_runtime` gets access; platform roles get none (tested: permission denied).
2. **User-keyed rows.** Row-level security matches `owner_user_id` to `app.user_id`. Tenant-admin and branch claims are irrelevant here (tested: a tenant admin who is another user reads 0 rows). The HTTP vault routes take only the verified user id and reject platform or tenant-less tokens; no query parameter can widen the list.
3. **Ciphertext only and OS-bound key material.** Records are encrypted on the owner's device with a random 32-byte data key wrapped by a key derived from the owner's PIN (PBKDF2 + AES-GCM, `packages/private_vault`). The server stores ciphertext, nonce and key version. It cannot add up balances; reports are built on the device. The wrapped key bundle lives in the OS secure store through `flutter_secure_storage` (`OsPrivateVaultSecureStorage`), not in the ordinary vault JSON file. The local file holds only ciphertext records, pending operation ids, the device id and pending recovery envelope. Legacy bundles in the file are migrated to the OS store on restore.
4. **No export path.** Tenant exports, support bundles, backups the school can restore and analytics never include `private_vault`. Support diagnostics contain row counts at most, and only if the owner opts in.
5. **Lock.** PIN lock screen with no balance or entry shown while locked; auto-lock after inactivity; five wrong PINs wait 15 minutes.
6. **Recovery and rotation.** The data key bundle is wrapped with the recovery code into a sealed recovery envelope stored through `PUT/GET /v1/private-vault/recovery` in `private_vault.vault_recovery` (owner-only RLS). A new device fetches the envelope, opens it with the recovery code, decrypts the entries, registers itself and can set a new PIN by rewrapping the same data key. `rotateRecoveryCode` rewraps the data key with the new code, bumps the key version, replaces the envelope and updates the header; the old code stops working. Migration `051` removes legacy fixed-operation-id recovery rows so old codes cannot bypass rotation. Lose both the PIN and recovery code and the data is unreadable by design.
7. **Devices and remote wipe.** Every vault has a device id sent as `X-Vault-Device-Id` and registers through `POST /v1/private-vault/devices`; the owner lists devices and wipes one through `POST /v1/private-vault/devices/{deviceId}/wipe`. A wiped device is refused on every vault route with `403 device_wiped`; the client erases its local ciphertext and OS-stored keys when it sees that refusal or a wiped state in the device list. Old clients without the header keep working.
8. **Biometric unlock.** On devices where the OS supports biometrics, `enableBiometricUnlock` verifies the PIN and stores the data key in the OS secure store; `unlockWithBiometrics` requires the OS biometric prompt before reading that key and still checks the vault key check. Unavailable platforms report it and PIN/recovery still work. Disabling removes the stored key.

## The only bridge: owner draws (PF-07)
`school.owner_draws` records a draw, loan to school or repayment: amount, purpose, **approver different from the owner**, and an opaque `vault_ref`. `POST /v1/owner-draws/requests` stores a pending request in `school.owner_draw_requests` with only amount, direction, purpose and `vault_ref`; it appends the matching sealed vault record for the owner. A second person with `owner_draw.post` approves or rejects; the service refuses the owner's own approval and any second decision. Approval posts one balanced school journal (draw: debit `OWNER_DRAW`, credit `CASH`; loan: debit `CASH`, credit `OWNER_LOAN`; repayment: debit `OWNER_LOAN`, credit `CASH`), one `school.owner_draws` row, one `tenant_audit_events` row `owner_draw.posted`, and is idempotent by operation id. Rejection posts no journal. The school API exposes no ciphertext or private detail and the vault holds its own half.

## Private assistant (PF-09)
Deterministic on-device rules answer spending, income, net worth, next bill, month change and safe-to-spend questions and cite the vault record ids used. No question leaves the device; no school AI log or server endpoint is called; only a local question count is kept. Tax and investment questions are refused with a disclaimer. It is not a language model and does not write a monthly narrative.

## Private features built
- **PF-05** budgets by category with monthly spending, over-limit and near-limit alerts and a suggested budget from the last three months.
- **PF-06** bills with due dates, due-soon flags, one-tap mark paid that posts the expense; bill photos are stored as encrypted vault notes (no camera/file picker UI is wired).
- **PF-07** owner draw bridge described above, plus a private-finance section to request draws, loans and repayments and refresh school-side lists; approvals appear only with `owner_draw.post`.
- **PF-08** loans with person, direction, part repayments (screen input per loan), dispute note and obligation; a sent statement snapshot is prepared and cannot be edited; it is not auto-shared through WhatsApp.
- **PF-10** savings and Hajj goals with progress and projected date; charity log with receipt numbers; zakat calculator using owner-entered nisab and rate, clearly labelled as not a ruling.
- **PF-11** cash-flow forecast from expected income and due bills with safe-to-spend today/week/month, runway days, shortfall warnings and a delayed-income what-if.
- **PF-12** monthly statement export as an encrypted, watermarked CSV envelope (Excel-compatible); the screen can save the envelope to the app export directory and read it back with the password; wrong password fails; the export log note stays encrypted inside the vault; vault notes and sharing rows never enter a school export. No PDF or Excel binary is generated.
- **PF-13** household sharing controls (invite, role change, remove, scopes, owner access log) are wired in the owner's screen, but a household member cannot yet read or add shared data on their own device. Phone verification is an owner confirmation, not an SMS OTP; scopes are vault metadata, not separate per-member encryption keys. The catalogue row is `todo` until member-side access exists.
- **PF-14** CSV and simple text-PDF statement import, amount/date matching, new rows added, ambiguous rows held for the owner, missing entries reported, imported file kept as an encrypted vault note. No OCR; scanned PDFs are not read.

## Private vault sync and offline
Entries, bills, photos and notes are sealed before they leave memory and queued locally with a pending sync count. When the device is online the queue pushes its header, registers the device, pushes the recovery envelope and queued sealed records to `/v1/private-vault/*`, merges server records and checks the device list for a remote wipe; unlock works offline from cached ciphertext. Vault creation and new-device recovery need no plaintext on the server; recovery on a brand-new device needs the server to fetch the sealed recovery envelope.

## Known limits (DAT-07 gaps and scope)
- Screen copy is English only; Urdu RTL was checked for layout direction, clipping and overflow in a temporary golden harness, not localized text. The app's Material localization delegates do not cover `ur` yet.
- Biometric unlock depends on OS support (`local_auth`); unsupported platforms (for example Linux desktops without a configured biometric backend) show it as unavailable and use PIN/recovery. Remote wipe is enforced by the server and applied by the client on the next sync/device refresh; an offline wiped device can open its cached vault locally until it reaches the server.
- PF-13 household member-side access is not built; only the owner's invite/role/remove controls and vault-local access log exist.
- UI controls for loan repayment, goal contribution, charity receipts, household role change/removal, export saving, recovery rotation, biometric setup and device wipe are covered by widget tests. The temporary golden harness (English/Urdu RTL, wide and 390 px, lock/create/dashboard/assistant/export/import/sharing/owner draw) was removed after review.
- PostgreSQL migration `052`/`053`, its SQL tests and PostgreSQL ownerdraw/security integration tests were not run locally (no PostgreSQL server); they parse/compile with `pglast`/`go test -tags integration` and run in CI.
- The school-side approver uses the API/private-finance list with `owner_draw.post`; no separate cashier review screen was built in this family.
- Bill photos have no camera/file-picker UI; assistant is deterministic rules; export is encrypted CSV, not PDF/Excel; WhatsApp statement sending is not automated.

## Threats
| Threat | Control |
|---|---|
| Tenant admin or support queries the table | RLS by user id; no platform grants; vault routes ignore admin claims |
| DB dump leaks to the school | ciphertext only |
| Phone stolen | lock, auto-lock, PIN back-off, OS keystore-bound bundle, biometric lock, remote device wipe (next online sync) |
| Owner forgets everything | recovery code; otherwise unreadable by design |
| Owner draw hides school losses | second approver; audit entry in school log; permissions checked per tenant/branch |
