# FND-05 · Continuous integration

**Phase:** Foundation · **Depends on:** FND-01 · **Features:** none (engineering)

## Goal
Run every gate on each change with pinned tool versions.

## Read first
- `Makefile`
- `.tool-versions`

## Files you may touch
- `.github/workflows/ci.yml`

## Steps
1. Create jobs: go, db (service PostgreSQL), design, idcard, flutter analyze and test.
2. Pin third-party actions by commit SHA.
3. Fail the build if generated files differ after regeneration.

## Acceptance
- [ ] All jobs green on a clean checkout
- [ ] Generated-file drift fails CI

## Tests to add
- Workflow dry run with act or a pushed branch

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
