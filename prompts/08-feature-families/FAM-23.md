# FAM-23 · AI copilot, governed planner and action agent

**Phase:** Feature families (R3 and later) · **Depends on:** DAT-02 · **Features:** R-11, R-12, R-13, R-14, R-25

## Goal
Answer from records in plain language and prepare actions, without model access to tables.

## Read first
- `docs/architecture/AI_COPILOT.md`
- `server/internal/aiplan`
- docs/spec/MODULE_ACCEPTANCE_PACKS.md (module R)
- design/prototype/index.html (#copilot)

## Files you may touch
- `server/internal/aigateway/**`
- `server/internal/semantic/**`
- `apps/campuscore/lib/features/copilot/**`

## Steps
1. Gateway with provider adapter interface, budget, redaction and kill switch.
2. Semantic layer over the metric dictionary using aiplan.Validate before any query.
3. Chat UI, plan card, approve or reject; MayExecute before any action; fallback ladder badge.

## Acceptance
- [ ] Out-of-scope question refused and audited
- [ ] Instruction inside a record cannot widen scope
- [ ] Agent never posts money, marks or roles
- [ ] Everything works with AI off

## Tests to add
- Extend aiplan injection corpus; permission matrix tests; golden question set

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
