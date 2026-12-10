# BRD-03 · Bundle and license fonts

**Phase:** Branding · **Depends on:** FND-03 · **Features:** AA-06

## Goal
Ship Inter and Urdu fonts legally and measure size.

## Read first
- `docs/design/DESIGN_SYSTEM.md`

## Files you may touch
- `assets/fonts/**`
- `packages/ui_kit/pubspec.yaml`
- `docs/engineering/FONT_LICENSES.md`

## Steps
1. Add Inter and Noto Nastaliq Urdu with their licences.
2. Subset where licence allows; record sizes.
3. Register in pubspec.

## Acceptance
- [ ] Licences recorded
- [ ] Urdu renders without box glyphs

## Tests to add
- Golden test with Urdu sample

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
