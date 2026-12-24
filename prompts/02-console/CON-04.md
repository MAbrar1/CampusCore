# CON-04 · Trial control API and screen

**Phase:** Super Admin Console · **Depends on:** CON-01 · **Features:** TR-04, TR-05, TR-01

## Goal
Expose the trial state machine to Super Admin with reason and idempotency.

## Read first
- `docs/architecture/TRIAL_AND_LICENSING.md`
- `server/internal/trial`
- `contracts/openapi.yaml`
- design/prototype/index.html (#tenant)

## Files you may touch
- `server/internal/trial/store*.go`
- `server/internal/trial/http*.go`
- `apps/super_admin/lib/features/trial/**`

## Steps
1. Persist trial and events; every action needs actor, reason and idempotency key.
2. Implement PATCH /v1/platform/tenants/{id}/trial per OpenAPI.
3. Screen shows state, countdown, actions and audit trail as in the prototype.

## Acceptance
- [ ] Replaying a key returns the original result
- [ ] Invalid transition returns 409
- [ ] Dates use a clock interface

## Tests to add
- Reuse existing trial unit tests plus store tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
