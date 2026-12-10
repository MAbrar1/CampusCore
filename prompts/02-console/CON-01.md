# CON-01 · Super Admin: tenant directory

**Phase:** Super Admin Console · **Depends on:** DAT-05 · **Features:** SA-01, SA-07

## Goal
List, create and view tenants; only Super Admin may create.

## Read first
- design/prototype/index.html (#console)
- `docs/architecture/ROLES_AND_PERMISSIONS.md`

## Files you may touch
- `server/internal/tenant/**`
- `apps/super_admin/lib/features/tenants/**`

## Steps
1. API: list, create, get. Create requires super_admin and writes an audit event.
2. Screen matches the prototype Tenants view with filters.
3. Empty, loading, error and denied states.

## Acceptance
- [ ] Only super_admin can create
- [ ] Every create audited

## Tests to add
- API permission tests
- Widget tests for states

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
