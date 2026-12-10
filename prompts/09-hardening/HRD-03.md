# HRD-03 · Observability and PII filter

**Phase:** Hardening and release · **Depends on:** DAT-04 · **Features:** S-22, AB-02

## Goal
Make production visible without leaking children's data.

## Read first
- `server/internal/httpx`

## Files you may touch
- `server/internal/obs/**`

## Steps
1. Structured logs, traces and metrics with a field allow-list.
2. Fail tests if PII-like fields appear in log output.
3. Dashboards for sync lag, queue age, lease expiries.

## Acceptance
- [ ] PII test passes
- [ ] Allow-list enforced

## Tests to add
- Log scrubbing tests

## Stop and report if
- A file in *Read first* is missing or contradicts this prompt.
- You need to touch a file outside the list, or more than about 12 files.
- A dependency prompt's output is not present or its tests fail.
- You cannot run the tests. Say so; do not guess.

Apply `prompts/00_OPERATING_RULES.md`.
