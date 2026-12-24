# BRD-02 · Brand binding to receipts, ID cards and app

**Phase:** Branding · **Depends on:** BRD-01, MON-04, IDC-03 · **Features:** T-02, IC-02

## Goal
Apply the active brand everywhere at runtime.

## Read first
- `docs/design/BRAND_GUIDELINES.md`

## Files you may touch
- `packages/ui_kit/lib/src/brand/**`

## Steps
1. Theme loader reads the active brand version.
2. Receipts and ID templates read the same version.
3. Cache the brand for offline use.

## Acceptance
- [ ] No literal school name in code or assets
- [ ] Offline start shows the cached brand

## Tests to add
- Search test for hard-coded names

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
