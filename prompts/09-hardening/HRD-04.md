# HRD-04 · Accessibility audit

**Phase:** Hardening and release · **Depends on:** FND-04 · **Features:** AA-05

## Goal
Check every shipped screen against WCAG 2.2 AA.

## Read first
- `docs/design/DESIGN_SYSTEM.md`

## Files you may touch
- `docs/engineering/A11Y_REPORT.md`

## Steps
1. Keyboard path, focus order, labels, 200 percent text, RTL order, contrast.
2. Fix failures; list what remains with severity.

## Acceptance
- [ ] No open critical issues

## Tests to add
- Automated checks plus a manual checklist

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
