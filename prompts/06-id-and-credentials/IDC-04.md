# IDC-04 · Batch print and imposition

**Phase:** ID and credentials · **Depends on:** IDC-03 · **Features:** IC-07, IC-06, IC-10, IC-05

## Goal
Print a class of cards on A4 or a PVC printer.

## Read first
- `packages/id_card_engine/src/imposition.js`

## Files you may touch
- `apps/campuscore/lib/features/idstudio/print/**`

## Steps
1. Use impose() for layout with crop marks.
2. Duplex alignment test page.
3. Preflight report before printing.

## Acceptance
- [ ] Cards never overlap or leave the printable area
- [ ] Back side aligns with front

## Tests to add
- Imposition tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
