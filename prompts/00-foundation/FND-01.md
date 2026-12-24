# FND-01 · Verify the toolchain and repo health

**Phase:** Foundation · **Depends on:** none · **Features:** none (engineering)

## Goal
Prove the checkout builds and every existing gate runs, before any change.

## Read first
- `README.md`
- `Makefile`
- `docs/engineering/VERIFICATION.md`

## Files you may touch
- Makefile (read only)

## Steps
1. Run `make verify`. Record each target as pass, fail or not runnable.
2. If a toolchain is missing (Flutter, Go, Node, PostgreSQL), write it down; do not install silently.
3. Write `docs/engineering/TOOLCHAIN_REPORT.md` with versions and results.

## Acceptance
- [ ] Report lists every tool and version
- [ ] No source file changed

## Tests to add
- None; this prompt only reports

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
