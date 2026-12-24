# IDC-05 · Photo pipeline and Urdu text fitting

**Phase:** ID and credentials · **Depends on:** IDC-03 · **Features:** IC-08, IC-09

## Goal
Make photos and long Urdu names print cleanly.

## Read first
- `docs/design/DESIGN_SYSTEM.md`

## Files you may touch
- `packages/id_card_engine/src/fit*.js`
- `apps/campuscore/lib/features/idstudio/photo/**`

## Steps
1. Crop, face-centre and compress photos locally.
2. Fit text by shrinking to a floor, then wrapping, then warning.
3. Never truncate a name silently.

## Acceptance
- [ ] Long names wrap or warn
- [ ] Photos meet minimum dpi

## Tests to add
- Fit and photo tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
