# IDC-03 · ID Studio designer

**Phase:** ID and credentials · **Depends on:** IDC-02 · **Features:** IC-01, IC-02, IC-03, IC-20, IC-24

## Goal
Let a school design cards visually within safe geometry.

## Read first
- design/prototype/index.html (#idstudio)
- `packages/id_card_engine`

## Files you may touch
- `apps/campuscore/lib/features/idstudio/**`

## Steps
1. Canvas with trim, bleed and safe zone; landscape and portrait.
2. Bind fields; add up to 6 custom fields; QR bound to the opaque credential only.
3. Undo and redo history; save as a versioned template.

## Acceptance
- [ ] Preflight blocks unsafe templates
- [ ] Template validates against the schema

## Tests to add
- Use id_card_engine tests plus widget tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
