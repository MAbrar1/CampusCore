# AI copilot architecture (module R)

Status: plan validator `server/internal/aiplan` **VERIFIED** (Go tests). Semantic planner `server/internal/semantic` **VERIFIED** for plan validation, query building, the `POST /v1/ai/semantic/query` route and refusal audit (Go unit and HTTP tests with a fake executor); its PostgreSQL executor, generated SQL and audit insert are **STATIC**, not run against a database in this VM. An integration test for all three metrics, RLS scope, cross-tenant isolation and the audit append is registered in `server/scripts/integration.sh`. The prototype copilot is a **scripted demo** over sample data and uses no model. Provider adapters (reuse `server/internal/ai`), chat thread storage, plain-language plan creation and the chat UI are prompts, not built.

## Principle
The model is a planner and writer, never a database user. It cannot see tables, run SQL, set scope, or perform money, marks or role changes.

## Layers
1. **Chat and command bar (R-11).** English, Urdu, Roman Urdu, Hindi. Voice later (R-15).
2. **AI gateway (R-01..R-03).** Provider-agnostic. Per-tenant switch, per-user and per-skill budget, redaction of child data, no training on prompts or outputs.
3. **Plan validator (R-12) = `aiplan`.** The model returns `Plan{metric, filters, limit}`. The server checks the metric dictionary (P-12), the caller's permission, branch and class scope, allowed filters, row cap, and rejects instruction-like values. Tenant and branch limits are injected by the server.
4. **Semantic layer.** Approved entities and metrics; read-only; row-level security still applies in the database. `POST /v1/ai/semantic/query` takes a proposed plan `{branchId, metric, filters, limit}`, checks it with `aiplan.Validate` and the server branch scope, runs one read-only query and appends `ai.semantic.query` or `ai.semantic.refused` to `school.ai_audit`. The audit detail carries only a reason code or metric name, never the question or filter values. The route works with the local rules gateway and stops when the school kill switch is on. It does not turn a free-text question into a plan yet; the model adapter will propose the plan.
5. **Action agent (R-13).** Prepares a plan card. `aiplan.MayExecute` refuses money posting, reversals, marks, roles, deletion, attendance changes, payroll and owner draws in the agent path, and requires the asker's own approval for anything else. Undo or compensating action where allowed.
6. **Answer card (R-02).** Sources, filters, confidence and "why this".
7. **Fallback ladder (R-25).** Cloud model, local model, search and filter helpers, plain screens. Below the confidence threshold the assistant abstains.

## What the user gets
Plain-language questions answered from records with citations; actions prepared for approval; daily brief; drafts of letters and reminders; anomaly explanations; student summary cards; reports built by asking. Private finance (PF-09) uses a separate, owner-only path.

## Evaluation
Per-tenant golden question set (R-10); regression run before enabling a model change; thumbs feedback; prompt-injection corpus in `aiplan` tests grows with every incident.

## Honest limits
Model quality, Urdu accuracy and latency are ASSUMED until measured with a real provider. Voice accuracy on classroom noise is ASSUMED.
