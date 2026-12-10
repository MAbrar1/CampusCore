# Owner private finance (module PF)

Status: schema and row-level isolation **VERIFIED** (`database/tests/cashier_vault_tests.sql`). Client-side encryption, key recovery and the private assistant are specified here and in prompts; they are **not built**.

## Promise
Only the owner can read their personal money. Not the Tenant Admin, not Super Admin, not support, not another owner, not an export job.

## How it is enforced
1. **Separate schema.** `private_vault` is outside `school`. `cc_api_runtime` gets access; platform roles get none (tested: permission denied).
2. **User-keyed rows.** Row-level security matches `owner_user_id` to `app.user_id`. Tenant-admin and branch claims are irrelevant here (tested: a tenant admin who is another user reads 0 rows).
3. **Ciphertext only.** Records are encrypted on the owner's device with a key derived from a secret the owner holds, wrapped with a recovery code. The server stores ciphertext, nonce and key version. It cannot add up balances; reports are built on the device.
4. **No export path.** Tenant exports, support bundles, backups the school can restore and analytics never include `private_vault`. Support diagnostics contain row counts at most, and only if the owner opts in.
5. **Lock.** Biometric or PIN with auto-lock; five wrong PINs wait 15 minutes; remote wipe of the device key.
6. **Recovery.** Lose the key and the recovery code and the data is unreadable by design. The product says so before the vault is created.

## The only bridge: owner draws (PF-07)
`school.owner_draws` records a draw, loan to school or repayment: amount, purpose, **approver different from the owner**, and an opaque `vault_ref`. The school sees the amount and purpose only. The vault holds its own matching income row. Neither side can read the other's detail. A school expense is never paid from the vault without a draw record.

## Private assistant (PF-09)
On-device model where a signed pack exists; otherwise a provider the owner consented to, with the owner's decrypted rows sent only for that question. Not logged in the tenant AI ledger beyond a count. Not tax or investment advice. With AI off every screen works.

## Threats
| Threat | Control |
|---|---|
| Tenant admin or support queries the table | RLS by user id; no platform grants |
| DB dump leaks to the school | ciphertext only |
| Phone stolen | lock, auto-lock, remote key wipe |
| Owner forgets everything | recovery code; otherwise unreadable by design |
| Owner draw hides school losses | second approver; audit entry in school log; amounts above threshold need step-up |
