# HRD-06 · Release candidate

**Phase:** Hardening and release · **Depends on:** HRD-01, HRD-02, HRD-03, HRD-04, HRD-05, FND-06 · **Features:** SA-06, Z-02

## Goal
Cut a signed release candidate and run the go-live checklist.

## Read first
- `docs/engineering/DEFINITION_OF_DONE.md`
- `docs/engineering/VERIFICATION.md`

## Files you may touch
- `docs/engineering/RELEASE_NOTES.md`

## Steps
1. Re-run every gate.
2. Update VERIFICATION.md with fresh labels.
3. Tag and sign; stage to the pilot ring only.

## Acceptance
- [ ] All gates green
- [ ] Known gaps listed in the notes

## Tests to add
- Full make verify

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
