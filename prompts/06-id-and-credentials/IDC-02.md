# IDC-02 · Credential issuance and revocation API

**Phase:** ID and credentials · **Depends on:** IDC-01 · **Features:** IC-04, IC-19, IC-23

## Goal
Issue, reissue and revoke student and staff credentials.

## Read first
- `server/internal/credential`
- `docs/architecture/ID_CREDENTIAL_PROFILE.md`

## Files you may touch
- `server/internal/credential/http*.go`
- `server/internal/credential/store*.go`

## Steps
1. Issue with state machine draft, issued, active, suspended, revoked, expired, replaced.
2. Reissue invalidates the previous reference.
3. Publish a revocation list with version for offline caches.

## Acceptance
- [ ] Revoked token fails after cache refresh
- [ ] Wrong tenant or audience fails

## Tests to add
- Use credential tests plus API tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
