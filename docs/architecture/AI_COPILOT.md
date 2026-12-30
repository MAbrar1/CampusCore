# AI copilot architecture (module R)

Status: plan validator `server/internal/aiplan`, semantic layer `server/internal/semantic`, governed copilot gateway `server/internal/aigateway` and the Flutter `/copilot` screen (FAM-23: R-11, R-12, R-13, R-14, R-25) are **VERIFIED** by Go unit/HTTP tests and Flutter widget tests. The semantic queries are **STATIC** for PostgreSQL (unit tested against the in-memory store; migration 049 and its SQL test are parsed but not yet run on a live PostgreSQL here). The copilot answers use deterministic local rules, SQL and search helpers; no real model adapter was called. The prototype copilot remains a scripted demo over sample data.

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

## What is built (FAM-23)
- **Gateway (`internal/aigateway`).** Six routes: overview, ask, thread view, plan decision, plan undo and skill upsert. Tenant and branch scope come from the verified principal and the request branch; `ai.read`, `ai.use` and `ai.manage` stay the permissions. Kill switch, budget meter and provider fallback level are read from the FAM-17 AI service through `Governance`, so there is one source of truth.
- **Semantic layer (`internal/semantic`).** Metric dictionary (`fee_dues`, `attendance_summary`, `student_profile`, `admissions_pipeline`), deterministic question interpreter for English, Urdu, Roman Urdu and Hindi, and read-only queries. Every plan passes `aiplan.Validate` before any query; tenant, branch and class limits are injected by the server after validation; the query plan shown to the user hides personal filters. The PostgreSQL store sets the RLS context and repeats the tenant/branch/class limits in SQL.
- **Action agent.** Only `send_reminders` can be prepared. `aiplan.MayExecute` refuses money posting, marks, roles, deletion and other forbidden kinds. A plan card lists affected records and a count; nothing is queued until the asker approves it. Rejecting leaves no events; approving appends `queued` action events (no message is sent); undo appends `cancelled` events. Plans are immutable except one-way status moves and every decision is audited with the approver.
- **Skills library.** Six built-in role skills (owner morning review, principal attendance check, accountant defaulter follow-up, registrar admission pipeline, teacher class summary, cashier day-end check) plus tenant-defined skills. A custom skill must name allowed metrics and cannot declare forbidden actions; disabling or removing a role takes effect at once. Changing a skill needs `ai.manage`.
- **Fallback ladder and screen.** `/copilot` shows a fallback badge (`cloud`, `local`, `search`, `plain`), kill switch and budget state, read-only mode, saved threads, answer cards with query plan, sources, confidence and "why", plan approve/reject/undo cards, and a skill manager. With AI off or offline the screen keeps the saved snapshot and chat and never fakes an answer.
- **Migration.** `database/tenant/049_copilot.sql` adds the state, threads, append-only messages, immutable plans, append-only action events, audit and operation tables with RLS and runtime grants; `database/tests/copilot_tests.sql` checks them.

## Honest limits
Model quality, Urdu accuracy and latency are ASSUMED until measured with a real provider. Voice accuracy on classroom noise is ASSUMED. The PostgreSQL migration and stores are **STATIC** here (no PostgreSQL server in this environment). Only four metrics have semantic queries; exams, staff, stock and cash questions are refused as out of scope and audited. Some roles (registrar, admissions officer, cashier) have no `ai.read`/`ai.use` permission by default, so their built-in skills are listed but not usable until a role or permission change is made.
