# FND-02 · Wire design tokens into the Flutter theme

**Phase:** Foundation · **Depends on:** FND-01 · **Features:** AA-01, AA-02

## Goal
Make ui_kit the only place colour, space and type come from.

## Read first
- `design/tokens.json`
- `packages/ui_kit/lib/src/tokens.g.dart`
- `docs/design/DESIGN_SYSTEM.md`

## Files you may touch
- `packages/ui_kit/lib/src/theme.dart`
- `packages/ui_kit/test/*`

## Steps
1. Confirm theme.dart reads only tokens.g.dart.
2. Add light and dark ThemeData with text scale, 44 px minimum tap targets and focus ring from tokens.
3. Add a lint-style test that fails if a literal `Color(0x` appears outside tokens.g.dart.

## Acceptance
- [ ] Light and dark themes build
- [ ] Contrast of primary on surface is at least 4.5:1 in both
- [ ] No literal colours outside generated file

## Tests to add
- Widget test for both themes
- Token-literal guard test

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
