# FAM-25 · App craft and distribution

**Phase:** Feature families (R3 and later) · **Depends on:** DAY-03 · **Features:** AP-01, AP-02, AP-03, AP-04, AP-05, AP-06, AP-07, AP-08, AP-09, AP-10, AP-11

## Goal
Signed installers, clean uninstall, deep links, biometrics, performance budgets and store readiness.

## Read first
- `docs/spec/APP_PILLARS_COVERAGE.md`
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module AP)

## Files you may touch
- `infra/release/**`
- `apps/campuscore/lib/platform/**`
- `docs/engineering/PERF_BUDGET.md`

## Steps
1. Build pipeline that refuses unsigned artefacts; MSIX and notarised macOS outputs.
2. Uninstall, deep link, About, crash-report consent and settings profile.
3. Performance budgets enforced in CI on a 2 GB Android profile and an older PC.

## Acceptance
- [ ] Unsigned build fails the pipeline
- [ ] Uninstall leaves nothing when data removal is chosen
- [ ] Budget regressions fail the build

## Tests to add
- Pipeline dry run; install and uninstall test on clean VMs

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
