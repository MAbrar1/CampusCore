# DAT-05 · Permission engine

**Phase:** Data and tenancy · **Depends on:** DAT-04 · **Features:** T-05, AB-13

## Goal
Decide allow or deny from principal, action, resource, entitlement and state.

## Read first
- `docs/architecture/ROLES_AND_PERMISSIONS.md`
- `database/tenant/001_tenant_core.sql`

## Files you may touch
- `server/internal/policy/**`

## Steps
1. Implement `Decide(principal, action, resource, entitlements, state)` returning allow, deny and reason.
2. Enforce: cannot grant a permission you do not hold; plan caps permissions; tenant roles never carry platform permissions.
3. Add dual-control marker for high-risk actions.

## Acceptance
- [ ] Property test: no tenant role set yields a platform permission
- [ ] Denials carry a reason code

## Tests to add
- Table and property tests; go test -race

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
