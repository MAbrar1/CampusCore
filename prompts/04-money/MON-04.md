# MON-04 · Receipt printing

**Phase:** Money · **Depends on:** MON-03 · **Features:** S-06, T-02

## Goal
Print a branded, numbered receipt on A4, A5 and thermal.

## Read first
- `docs/design/BRAND_GUIDELINES.md`

## Files you may touch
- `apps/campuscore/lib/features/fees/print/**`

## Steps
1. Use tenant identity at runtime; no hard-coded school.
2. Receipt number is per branch and gap-free per device block.
3. Urdu and English layouts.

## Acceptance
- [ ] Receipt shows tenant name and logo
- [ ] Numbers never repeat across devices

## Tests to add
- Golden print tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
