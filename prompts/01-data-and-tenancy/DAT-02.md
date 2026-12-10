# DAT-02 · Tenant schema with row-level security

**Phase:** Data and tenancy · **Depends on:** DAT-01 · **Features:** S-01, MB-02

## Goal
Prove one tenant can never read another's rows, even with a bug in app code.

## Read first
- `database/tenant/001_tenant_core.sql`
- `docs/architecture/DATA_MODEL.md`

## Files you may touch
- `database/tenant/**`
- `database/tests/tenant_platform_tests.sql`

## Steps
1. Every table has tenant_id and, where branch scoped, branch_id in a composite key.
2. Enable and force RLS; the app role has no BYPASSRLS.
3. Add tests that set tenant A and try to read, update and insert for tenant B.

## Acceptance
- [ ] Cross-tenant read, update and insert all fail
- [ ] Tests run against real PostgreSQL

## Tests to add
- SQL tests for each new table

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
