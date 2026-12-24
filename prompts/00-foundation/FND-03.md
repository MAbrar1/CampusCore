# FND-03 · Localisation shell with Urdu right-to-left

**Phase:** Foundation · **Depends on:** FND-02 · **Features:** AA-06, S-07

## Goal
Ship EN and UR strings and mirrored layout from the first screen.

## Read first
- `packages/l10n/lib/l10n/app_en.arb`
- `packages/l10n/lib/l10n/app_ur.arb`
- `docs/design/UI_UX_BLUEPRINT.md`

## Files you may touch
- `packages/l10n/**`
- `apps/*/lib/app.dart`

## Steps
1. Generate AppLocalizations.
2. Set supportedLocales en and ur; Directionality follows locale.
3. Use Noto Nastaliq for Urdu text with line height 2.0.
4. Add a CI check that every key in app_en.arb exists in app_ur.arb.

## Acceptance
- [ ] Switching to Urdu mirrors layout
- [ ] No missing Urdu keys
- [ ] No hard-coded user-facing string in app.dart

## Tests to add
- Golden or widget test for ur locale
- Key parity test

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
