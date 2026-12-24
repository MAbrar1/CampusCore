# CampusCore v9: Mandatory Feature Enhancement Overlay

## Purpose and authority

This overlay applies to every catalogue record, including every row of the 566-feature registry, without creating new IDs or duplicating workflows. The sole feature registry remains `FEATURE_CATALOGUE.csv`. This document defines cross-cutting acceptance constraints; module-level enhancements refine behavior, and each feature's own acceptance criterion remains independently testable.

A feature may mark an overlay item `NOT APPLICABLE` only with a reason in its implementation evidence. It may not silently omit a relevant control because its original description was brief.

## Universal acceptance overlay — applies to all relevant features

1. **Tenant and branch boundary:** Every persisted record and command has a trusted tenant context; branch-level records additionally have a branch context. The API and database enforce the boundary. Client-supplied tenant IDs are not authorization evidence.
2. **Role and entitlement:** Actions are deny-by-default, checked at object/action level, bounded by role, plan, branch scope, trial state and feature flags. UI hiding is not security.
3. **Offline and sync:** Every catalogue feature retains its assigned T1, T2 or T3 tier. Local writes and outbox operations are atomic; retries are idempotent; pending, stale, conflicted and server-confirmed states are distinct. T3 actions are never faked offline.
4. **Audit and traceability:** Material changes capture actor, tenant, branch, device, timestamp, reason where required, correlation ID and before/after references with PII minimization. Privileged changes are tamper-evident.
5. **Privacy and consent:** Data collection is purpose-limited, minimised and classified. Guardian/child consent and safeguarding rules apply where relevant; logs and analytics do not expose personal or credential data.
6. **Responsive and accessible UI:** Screen states cover loading, empty, error/retry, offline/queued, stale/conflict, permission and entitlement lock. Keyboard, assistive semantics, 200% text scaling, English/Urdu RTL and reduced motion are tested as applicable.
7. **Data correctness:** Money uses exact integer minor units or approved decimal semantics, immutable financial events and explicit reversals. Dates use UTC plus relevant IANA timezone. No business arithmetic lives in presentation code.
8. **Resilience:** Long-running tasks are resumable, provider calls have bounded timeouts and classified retries, and local/cloud backup or reprocessing behavior is specified for important data.
9. **Observability:** Critical workflows expose structured, privacy-filtered metrics/events for success, failure, latency, queue age and retries. Logs never become the only record of an operation.
10. **Verification:** Every feature acceptance criterion maps to automated tests or a documented manual test. Security boundaries, offline restart, duplicate retry and at least one permission-denied path are tested where relevant.

## Module-specific enhancement overlays

| Module | Enhancement applied to the existing requirements |
|---|---|
| A — Admissions and Enquiries | Add deduplication with explainable match review, source attribution, resumable document capture, offline reception queue and consent-aware guardian linking. Never auto-merge uncertain identities. |
| B — Student and Family Records | Enforce canonical identity and family relationships, duplicate-safe merges, guardian/custody visibility, field-level disclosure, retention and export history. |
| C — Fees, Accounts and Cash | Preserve the immutable ledger, exact money arithmetic, payment-proof review, reversals instead of edits, cashier shift reconciliation, idempotent receipts and dual approval for exceptional journals. |
| D — Attendance, Gate and Safety | Preserve local event timestamps and server receipt time, distinguish late/synced/verified events, add QR/biometric adapter provenance, gate exception review and safeguarding escalation. |
| E — Academics and Exams | Add controlled assessment publication, moderation trail, grade revision reasons, exam paper custody, release approvals and offline-safe draft marks. |
| F — Quran, Hifz and Islamic Studies | Add private mastery progression, teacher moderation, family visibility preferences and careful data minimisation; never expose individual progress in public analytics. |
| G — Communication | Route SMS/WhatsApp/email/push through provider adapters, consent and template policy, idempotent dispatch, delivery receipts, quiet hours and cost caps. |
| H — Parent App | Bind guardian access to approved relationships, support low-data operation and Urdu RTL, minimise child data on shared devices and separate request from confirmed action. |
| I — Teacher App | Provide offline timetable/roster/attendance/marks drafts, local recovery, role-limited class scope and clear publication state. |
| J — Staff and HR | Add verified document expiry, least-privilege HR access, change history, branch assignment and separation of employment record from payroll execution. |
| K — Payroll | Use locked payroll runs, maker-checker approval, immutable payslip versions, exact deductions and reconciliation to accounting postings. |
| L — Transport | Add route/vehicle/driver assignment history, guardian-safe location visibility, location retention limits and offline pickup/drop confirmation. |
| M — Stores, Uniform and Canteen | Add barcode/lot/expiry tracking where relevant, stock reservation, negative-stock guardrails, count reconciliation and purchase/issue audit. |
| N — Library, Safety and Wellbeing | Separate borrowing from confidential safeguarding/wellbeing records, require elevated access and reason, and maintain carefully scoped retention. |
| O — Compliance and Governance | Version policies, evidence approvals, retention schedules, subject export/deletion workflows and tamper-evident governance history. |
| P — Owner, Principal and Analytics | Attach metric definitions, data freshness, filter scope and lineage to reports; prevent cross-tenant leakage and disclosure of small sensitive cohorts. |
| Q — Public Website and Growth | Publish only approved public fields; use opaque, expiring verification tokens; rate-limit lookup and prevent enumeration of students or receipts. |
| R — AI Assistants | Keep models optional, local/cloud policy visible, retrieval tenant-scoped, prompt inputs untrusted, output reviewed for consequential actions and model packs signed/versioned. |
| S — Platform Services | Add health checks, staged releases, version gates, safe feature flags, rate limits, signed configuration and rollback. |
| T — Customisation Studio | Validate tenant theme contrast and logo constraints, version drafts, preview across apps/RTL and publish only with authorized approval. |
| U — Graduation, Alumni and Lifecycle | Model lifecycle transitions with effective dates, immutable history, consent and retention, branch transfer approvals and reversible correction workflow. |
| V — Student App | Enforce age-appropriate access, guardian policy, minimal data, screen privacy, safe notification content and offline learning behavior. |
| W — Offline and Continuity | Make Edge Node health, peer/LAN continuity, queue recovery, anti-entropy, branch and tenant restore scope visible and testable. |
| X — Integrity and Trust | Add signed evidence manifests, tamper checks, replay prevention, audit verification, export provenance and corruption quarantine/recovery. |
| Y — Hostel and Boarding | Apply resident safety roles, restricted visitor/medical details, emergency contact workflow and auditable movement events. |
| Z — Migration and Onboarding | Provide dry-run import, mapping preview, rejected-row report, deterministic deduplication, row-level provenance and rollback checkpoints. |
| AA — Experience and Design System | Use one semantic token source, accessible shared components, responsive density, Urdu typography and visual regression checks. |
| AB — Security and Privacy Engineering | Apply device trust, passkey/MFA policy, least-privilege sessions, RLS tests, data export/deletion controls and security-event alerting. |
| SA — Super Admin Console | Isolate platform privileges from tenant apps, require step-up/dual control for dangerous actions, log every tenant-impacting operation and provide scoped break-glass with expiry. |
| CU — Cost and Usage Center | Separate estimates from provider actuals, publish allocation math and currency FX, reconcile invoices and hide platform margin from tenant admins. |
| MB — Multi-Branch Management | Make branch limits entitlement-driven, scope every user/device and financial record, support consolidated reports without cross-tenant mixing and preserve transfer history. |
| OF — Offline Platform Layer | Define signed offline leases, revocation age, replay safety, local policy snapshots, device enrollment and deterministic recovery after power loss. |
| IC — ID Card Studio | Bind layout fields to tenant identity and verified subject data, use opaque AEAD QR credentials, exact CR80 print geometry, 18mm QR zone, 3mm bleed/safe and batch preflight. |
| DW — Desktop Workspace | Provision a clean per-device workspace, encrypt local data, move paths atomically, bootstrap a second PC through authenticated snapshot/delta and recover interrupted sync. |
| TR — Free Trial Control | Enforce 10–15-day grants, default 14 days, auditable pause/extend/revoke, configurable grace and feature lock behavior without destructive data deletion. |
| CD — Cashier Desk and Daily Handover | One handover slip per cashier per day, expenses approved before they count, closer and receiver must differ, variance needs a reason, every step is an append-only event, offline-safe counter with idempotent receipts. |
| PF — Owner Private Finance | Keep the vault in a separate schema with ciphertext only and owner-only access; no platform or tenant-admin read; school money enters only through approved owner draws; AI answers run on the owner device or with explicit per-session consent and never leave an audit trail of contents. |
| AP — App Craft and Distribution | Signed installers and store builds, update channels with rollback, clean uninstall, opt-in crash reporting, log export with redaction, accessible onboarding and an honest About and licence screen. |

## Completion rule

A feature is not “enhanced” merely because this overlay was read. Its implementation plan must show which overlays apply, its acceptance tests must prove them, and the registry status must remain `todo` until evidence is recorded. This document prevents cross-cutting standards from being re-entered as dozens of duplicate feature rows.
