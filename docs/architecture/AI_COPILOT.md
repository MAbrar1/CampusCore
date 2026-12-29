# AI copilot architecture (module R)

Status: plan validator `server/internal/aiplan` **VERIFIED** (Go tests). Semantic planner slice 1 `server/internal/semantic` **VERIFIED** for plan validation and query building (Go unit tests); its PostgreSQL executor and SQL are **STATIC**, not run against a database. The prototype copilot is a **scripted demo** over sample data and uses no model. Provider adapters (reuse `server/internal/ai`), audit of refusals, chat thread storage, HTTP routes and the chat UI are prompts, not built.

## Principle
The model is a planner and writer, never a database user. It cannot see tables, run SQL, set scope, or perform money, marks or role changes.

## Layers
1. **Chat and command bar (R-11).** English, Urdu, Roman Urdu, Hindi. Voice later (R-15).
2. **AI gateway (R-01..R-03).** Provider-agnostic. Per-tenant switch, per-user and per-skill budget, redaction of child data, no training on prompts or outputs.
3. **Plan validator (R-12) = `aiplan`.** The model returns `Plan{metric, filters, limit}`. The server checks the metric dictionary (P-12), the caller's permission, branch and class scope, allowed filters, row cap, and rejects instruction-like values. Tenant and branch limits are injected by the server.
4. **Semantic layer.** Approved entities and metrics; read-only; row-level security still applies in the database.
5. **Action agent (R-13).** Prepares a plan card. `aiplan.MayExecute` refuses money posting, reversals, marks, roles, deletion, attendance changes, payroll and owner draws in the agent path, and requires the asker's own approval for anything else. Undo or compensating action where allowed.
6. **Answer card (R-02).** Sources, filters, confidence and "why this".
7. **Fallback ladder (R-25).** Cloud model, local model, search and filter helpers, plain screens. Below the confidence threshold the assistant abstains.

## What the user gets
Plain-language questions answered from records with citations; actions prepared for approval; daily brief; drafts of letters and reminders; anomaly explanations; student summary cards; reports built by asking. Private finance (PF-09) uses a separate, owner-only path.

## Evaluation
Per-tenant golden question set (R-10); regression run before enabling a model change; thumbs feedback; prompt-injection corpus in `aiplan` tests grows with every incident.

## Honest limits
Model quality, Urdu accuracy and latency are ASSUMED until measured with a real provider. Voice accuracy on classroom noise is ASSUMED.
