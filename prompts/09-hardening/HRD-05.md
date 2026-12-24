# HRD-05 · Performance and low-end devices

**Phase:** Hardening and release · **Depends on:** DAY-03 · **Features:** AA-07

## Goal
Keep the app fast on a 4 GB Windows PC and a low-end phone.

## Read first
- `docs/spec/PRODUCT_SPEC.md`

## Files you may touch
- `tests/perf/**`
- `docs/engineering/PERF_BUDGET.md`

## Steps
1. Set budgets: cold start, student search, register open, receipt time.
2. Measure on the reference devices and record.
3. Fix the worst three.

## Acceptance
- [ ] Budgets met or an owner and date recorded

## Tests to add
- Benchmark scripts

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
