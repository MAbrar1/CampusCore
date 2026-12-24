# HRD-01 · Threat-model walkthrough

**Phase:** Hardening and release · **Depends on:** CON-07 · **Features:** AB-07, AB-05

## Goal
Test each row of the threat model with a real attempt, not a read-through.

## Read first
- `docs/architecture/THREAT_MODEL.md`

## Files you may touch
- `tests/security/**`
- `docs/architecture/THREAT_MODEL.md`

## Steps
1. For each threat write one automated abuse test.
2. Mark rows VERIFIED only when the test runs in CI.
3. List threats without a test.

## Acceptance
- [ ] Every VERIFIED row cites a test
- [ ] Gaps are listed, not hidden

## Tests to add
- Security test suite

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
