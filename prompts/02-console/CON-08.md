# CON-08 · Release and update center

**Phase:** Super Admin Console · **Depends on:** CON-01 · **Features:** SA-06, SA-05

## Goal
Stage releases by ring with a kill switch.

## Read first
- design/prototype/index.html (#release)

## Files you may touch
- `server/internal/release/**`
- `apps/super_admin/lib/features/releases/**`

## Steps
1. Release record with channel, ring, artefact hash and signature.
2. Rollout percent and instant halt.
3. Clients fetch only signed manifests.

## Acceptance
- [ ] Unsigned manifest rejected
- [ ] Halt stops new installs

## Tests to add
- Signature and ring tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
