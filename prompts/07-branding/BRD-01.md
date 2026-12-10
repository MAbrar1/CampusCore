# BRD-01 · Brand version and contrast gate

**Phase:** Branding · **Depends on:** CON-01 · **Features:** T-02, T-03, AA-02

## Goal
Publish a school brand only if it is readable.

## Read first
- `design/tokens.json`
- `docs/design/TOKENS_CONTRAST.md`
- design/prototype/index.html (#branding)

## Files you may touch
- `server/internal/brand/**`
- `apps/campuscore/lib/features/branding/**`

## Steps
1. Brand version: Latin and Urdu name, logo, primary colour.
2. Server runs the same contrast checks as build_tokens.py before publishing.
3. Rollback to an earlier version.

## Acceptance
- [ ] Low-contrast colour is refused with the ratio shown
- [ ] Platform chrome never changes

## Tests to add
- Contrast tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
