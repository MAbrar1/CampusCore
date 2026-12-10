# DAT-07 · Private finance vault

**Phase:** Data and tenancy · **Depends on:** DAT-02 · **Features:** PF-01, PF-02, PF-03, PF-04

## Goal
Owner-only encrypted space for personal money with no school or platform access.

## Read first
- `docs/architecture/PRIVATE_FINANCE.md`
- `database/tenant/002_cashier_and_private_vault.sql`
- `database/tests/cashier_vault_tests.sql`

## Files you may touch
- `packages/private_vault/**`
- `apps/campuscore/lib/features/private_finance/**`
- `server/internal/vault/**`

## Steps
1. Client-side encryption with a user secret and recovery code; store only ciphertext, nonce and key version.
2. Lock screen with biometric or PIN, auto-lock, wrong-PIN back-off.
3. Accounts, income and expense entry offline with sync of ciphertext; no server-side totals.

## Acceptance
- [ ] Tenant admin and Super Admin cannot read any vault row
- [ ] Support bundle and tenant export contain no vault data
- [ ] Without key and recovery code data stays unreadable

## Tests to add
- Existing SQL tests plus export and support-bundle exclusion tests; crypto round-trip tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
