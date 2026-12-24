# DAT-04 · Authenticator and tenant context

**Phase:** Data and tenancy · **Depends on:** DAT-02 · **Features:** AB-10, S-01

## Goal
Turn a bearer token into a verified principal with tenant and branch.

## Read first
- `server/internal/httpx`
- `docs/architecture/ROLES_AND_PERMISSIONS.md`

## Files you may touch
- `server/internal/identity/**`
- `server/cmd/api/main.go`

## Steps
1. Define an Authenticator interface; implement OIDC JWT validation with key rotation.
2. Reject missing, expired and wrong-audience tokens.
3. Set tenant context on the database session for RLS.

## Acceptance
- [ ] Invalid tokens return 401 without detail
- [ ] Tenant context reaches the database

## Tests to add
- Table tests for token cases
- Integration test with RLS

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
