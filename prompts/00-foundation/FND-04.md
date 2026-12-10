# FND-04 · Role-aware app shell and routing

**Phase:** Foundation · **Depends on:** FND-02, FND-03 · **Features:** AA-03, AA-04, T-05

## Goal
Provide the sidebar, drawer and route guard that every screen plugs into.

## Read first
- `docs/design/UI_UX_BLUEPRINT.md`
- `docs/architecture/ROLES_AND_PERMISSIONS.md`
- `design/prototype/index.html`

## Files you may touch
- `apps/campuscore/lib/shell/**`
- `apps/campuscore/test/**`

## Steps
1. Build a ShellScaffold with 264 px sidebar at 1024 px and wider, drawer below 900 px.
2. Add GoRouter with a guard that takes a set of permissions and shows a denied screen naming the needed role.
3. Show the sync status chip in the header (stub provider).

## Acceptance
- [ ] Layout matches the prototype at 1440, 820 and 390 px
- [ ] Unauthorised route shows denied state, not blank

## Tests to add
- Responsive widget tests at three widths
- Guard test for allowed and denied

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
