# IDC-01 · Key custody interface

**Phase:** ID and credentials · **Depends on:** DAT-04 · **Features:** IC-19, IC-23

## Goal
Isolate credential keys behind an interface with rotation.

## Read first
- `docs/architecture/ID_CREDENTIAL_PROFILE.md`
- `server/internal/credential`

## Files you may touch
- `server/internal/keys/**`

## Steps
1. KeyProvider with file-based dev implementation and KMS adapter stub.
2. Active and retired key ids; rotation without breaking old tokens until expiry.
3. Never log key material.

## Acceptance
- [ ] Old key still opens until expiry
- [ ] Key bytes never appear in logs

## Tests to add
- Rotation tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
