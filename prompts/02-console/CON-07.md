# CON-07 · Just-in-time support access

**Phase:** Super Admin Console · **Depends on:** CON-05 · **Features:** SA-08, SA-09, X-03

## Goal
Give support scoped, time-limited access only with a tenant grant.

## Read first
- `docs/architecture/THREAT_MODEL.md`

## Files you may touch
- `server/internal/support/**`

## Steps
1. Tenant admin grants scope and duration; support session expires automatically.
2. Every read is logged to a transparency log the tenant can see.
3. No grant, no access.

## Acceptance
- [ ] Expired grant denies at once
- [ ] Tenant sees every access

## Tests to add
- Expiry and scope tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
