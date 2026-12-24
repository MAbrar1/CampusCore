# DAY-03 · Attendance register

**Phase:** School day · **Depends on:** DAY-01, SYN-01 · **Features:** D-01, D-02

## Goal
Mark a class in seconds, offline, with events not overwrites.

## Read first
- design/prototype/index.html (#attendance)
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module D)

## Files you may touch
- `server/internal/attendance/**`
- `apps/campuscore/lib/features/attendance/**`

## Steps
1. Attendance is an append-only event; the register is a derived view.
2. Two teachers marking one period both stay as events; latest authorised result wins in the view.
3. Absence alert goes out once per student per day.

## Acceptance
- [ ] No silent overwrite
- [ ] Alert not repeated on retry

## Tests to add
- Two-device test
- Alert dedupe test

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
