# CON-02 · Super Admin: Tenant Admin invitation

**Phase:** Super Admin Console · **Depends on:** CON-01 · **Features:** SA-01, AB-01

## Goal
Create the first Tenant Admin by invitation, never by self sign-up.

## Read first
- `docs/architecture/ROLES_AND_PERMISSIONS.md`

## Files you may touch
- `server/internal/tenant/invite*.go`
- `apps/super_admin/lib/features/invites/**`

## Steps
1. Single-use, expiring invite token stored hashed.
2. Accepting binds a user to the tenant as tenant_admin.
3. Revoke and resend with audit.

## Acceptance
- [ ] Token cannot be reused
- [ ] Tenant roles cannot invite platform roles

## Tests to add
- Expiry, reuse and tampering tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
