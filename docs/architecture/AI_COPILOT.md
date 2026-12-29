# AI copilot architecture (module R)

Status: plan validator `server/internal/aiplan` **VERIFIED** (Go tests). Semantic planner `server/internal/semantic` and copilot routes in `server/internal/ai` (**VERIFIED** in Go unit/HTTP tests with a fake executor; PostgreSQL executor, SQL, audit insert and thread storage are STATIC locally and covered by integration tests in CI). `POST /v1/ai/copilot/ask` maps plain-language English, Roman Urdu and Urdu questions to approved metrics with local rules, validates the plan with `aiplan.Validate`, applies server branch scope, scrubs question text before storage and audits answers and refusals. Chat threads are stored in `school.ai_threads` and append-only `school.ai_messages` (migration 049) and read through `GET /v1/ai/threads` and `GET /v1/ai/threads/{threadId}`. The Flutter `/copilot` screen shows threads, the question box, the plan card, result rows and the fallback badge, and stays read-only without `ai.use`. The prototype copilot remains a scripted demo and uses no model. Provider adapters (reuse `server/internal/ai` gateway), action agent (R-13), skills library (R-14), P-12 metric dictionary governance and model quality evaluation are prompts, not built.

## Principle
The model is a planner and writer, never a database user. It cannot see tables, run SQL, set scope, or perform money, marks or role changes.

## Layers
1. **Chat and command bar (R-11).** English, Urdu, Roman Urdu, Hindi. Voice later (R-15). Slice 3 adds the `/copilot` screen and saved threads. A screen-wide command bar and Hindi model answers are not built.
2. **AI gateway (R-01..R-03).** Provider-agnostic. Per-tenant switch, per-user and per-skill budget, redaction of child data, no training on prompts or outputs.
3. **Plan validator (R-12) = `aiplan`.** The model returns `Plan{metric, filters, limit}`. The server checks the metric dictionary (P-12), the caller's permission, branch and class scope, allowed filters, row cap, and rejects instruction-like values. Tenant and branch limits are injected by the server.
4. **Semantic layer.** Approved entities and metrics; read-only; row-level security still applies in the database. `POST /v1/ai/semantic/query` takes a proposed plan `{branchId, metric, filters, limit}`, checks it with `aiplan.Validate` and the server branch scope, runs one read-only query and appends `ai.semantic.query` or `ai.semantic.refused` to `school.ai_audit`. `POST /v1/ai/copilot/ask` adds the deterministic local-rules parser `semantic.ParseQuestion`, which matches students, attendance or fee totals and optional class/date filters, refuses instruction-like text and unmatched questions, scrubs question text before storage, saves the turn in the thread and audits `ai.copilot.answer` or `ai.copilot.refused`. The audit detail carries only a reason code or metric name, never the question or filter values. Both routes stop when the school kill switch is on.
5. **Action agent (R-13).** Not built in this slice. `aiplan.MayExecute` refuses money posting, reversals, marks, roles, deletion, attendance changes, payroll and owner draws in the agent path, and requires the asker's own approval for anything else. Undo or compensating action where allowed.
6. **Answer card (R-02).** Sources, filters, confidence and "why this".
7. **Fallback ladder (R-25).** Cloud model, local model, search and filter helpers, plain screens. Below the confidence threshold the assistant abstains.

## What the user gets
Plain-language questions answered from records with citations; actions prepared for approval; daily brief; drafts of letters and reminders; anomaly explanations; student summary cards; reports built by asking. Private finance (PF-09) uses a separate, owner-only path.

## Evaluation
Per-tenant golden question set (R-10); regression run before enabling a model change; thumbs feedback; prompt-injection corpus in `aiplan` tests grows with every incident.

## Honest limits
Model quality, Urdu accuracy and latency are ASSUMED until measured with a real provider. Voice accuracy on classroom noise is ASSUMED.
