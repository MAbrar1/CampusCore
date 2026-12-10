# CampusCore v9 — Data Model & Persistence Contract

## 1. Storage boundaries

Three independent persistence domains are required:

1. **Platform control plane**: Super Admin accounts, tenant/Admin lifecycle, plans, trial grants, entitlements, feature flags, platform devices, support grants, releases, billing and platform audit. Credentials are distinct from tenant service credentials.
2. **Tenant operational data**: school identity, branches, roles, students, guardians, staff, attendance, academics, finance, ID templates, messages, consent, tenant audit and tenant billing showback. Every row has tenant scope, and where relevant branch scope.
3. **Local device workspace**: encrypted SQLite/Drift replica, device operation log, outbox/inbox, sync cursor, local keys handles, cached snapshots, file manifest, local leases and conflict review. Device ID is not tenant ID.

## 2. Conventions

- Primary IDs: UUIDv7 where time ordering helps and all clients can generate safely; opaque public tokens use random high-entropy IDs. Never expose sequential student IDs as public credential IDs.
- Money: integer minor units plus ISO currency; no floating point. Exchange rates store high-precision decimal + effective timestamp/source.
- Time: UTC `timestamptz` for event instants; keep IANA timezone for school/branch schedules and local civil dates. Date-only values remain DATE.
- Version: monotonically increasing entity version or event sequence; do not use a timestamp as concurrency control.
- Delete: soft-deactivate identities and master data when referenced; immutable ledgers/audit/consent events use tombstones or retention rules, not destructive cascade.
- JSON: use only for bounded evolving settings or encrypted envelope metadata; high-selectivity query attributes are typed columns.
- All writes have actor, tenant, request/operation id and trace context; PII never enters metrics labels.

## 3. Platform control-plane entities

| Entity | Key fields | Invariants |
|---|---|---|
| `platform_admin` | `id`, login identifier, auth subject, state, MFA state, created/updated | only platform provisioning creates this role; state change audited |
| `tenant` | `id`, status, display ref, region, created_at, data_key_ref | tenant key scope distinct; tenant status affects policy snapshot |
| `tenant_admin_membership` | `tenant_id`, `user_id`, scope, status | tenant Admin cannot invite/role-grant another tenant Admin |
| `branch_assignment` | `tenant_id`, `branch_id`, assigned_by, status | only Super Admin creates assignment; composite tenant key |
| `plan` | `id`, version, limits, price, currency, lifecycle | immutable plan version once applied to billing cycle |
| `subscription` | tenant, plan version, period, state, payment reference | distinct from trial grant; state machine |
| `trial_grant` | tenant, start/end, default/override limits, status, reason, actor | 10–15 days, pause/extension reasoned and audited |
| `entitlement_snapshot` | tenant, version, plan/trial refs, feature policy hash, generated_at | signed/versioned; monotonically increments |
| `feature_flag_assignment` | tenant, feature_key, value, effective_at, expires_at | platform-owned, audited, no cross-tenant read |
| `device_enrollment` | tenant, branch scope, device public key, certificate, revoked_at | device-bound and independently revocable |
| `offline_lease` | tenant/device, issued_at, expires_at, policy version, revocation epoch, signature | short-lived, verifiable offline; revocation freshness shown |
| `platform_audit_event` | actor, target, action, reason, previous hash, event hash | append-only and tamper evident |
| `support_grant` | tenant, scope, purpose, approved_by, expiry, access key ref | JIT, least privilege, consent or documented break-glass |
| `provider_cost_line` | provider, invoice ref, usage metric, quantity, amount, currency, period | actual/estimated/unallocated distinctly represented |

## 4. Tenant operational entities

| Domain | Entities | Key integrity constraints |
|---|---|---|
| Identity/branding | `school_identity`, `tenant_brand_version`, `branch_brand_override`, `public_profile` | mandatory tenant identity before issue/publish; branch override within entitlement |
| Org/authorization | `branch`, `branch_membership`, `role`, `permission`, `role_permission`, `membership_permission` | composite `(tenant_id, branch_id)`; deny by default |
| People | `student`, `guardian`, `guardian_student`, `staff`, `student_document`, `staff_document` | identity fields scoped; guardian custody/consent separate, attributable history |
| Admissions | `enquiry`, `application`, `admission_decision`, `waitlist_entry` | idempotent applicant submission; status transitions validated |
| Academic | `academic_year`, `term`, `class_group`, `subject`, `enrolment`, `timetable`, `assessment`, `mark_revision`, `result_publish` | revisioned marks and published result; cross-branch transfer controlled |
| Attendance/safety | `attendance_event`, `attendance_correction`, `gate_event`, `visitor`, `incident`, `safeguarding_case` | immutable event/correction relation; stronger access policies |
| Finance | `fee_plan`, `fee_assignment`, `invoice`, `payment_attempt`, `receipt`, `ledger_account`, `ledger_entry`, `journal`, `reconciliation_run` | integer minor unit, append-only posted ledger, compensating reversal, uniqueness on external refs |
| HR/payroll | `employment`, `leave_request`, `staff_attendance`, `pay_run`, `pay_component`, `payslip` | approval and pay-run snapshot; no cross-tenant staff reads |
| Communication | `message`, `message_recipient`, `delivery_attempt`, `consent_record`, `template_version` | outbound idempotency; channel/provider outcomes explicit |
| ID card | `card_template`, `card_template_version`, `card_batch`, `card_issue`, `credential_status`, `print_job`, `print_calibration` | template approval/version pinned; QR never stores plaintext PII |
| Operations | `inventory_item`, `stock_movement`, `vehicle`, `route`, `library_item`, `library_loan`, `hostel_room`, `resident` | movement/event ledger; state machine for assignment/loan |
| Governance | `tenant_audit_event`, `retention_policy`, `data_export_job`, `backup_manifest`, `restore_job`, `compliance_evidence` | append-only audit; legal hold respected |
| Cost | `usage_meter_event`, `cost_allocation`, `budget`, `invoice_reconciliation` | idempotent meter event; allocation method/version retained |

## 5. Local workspace entities

`local_entity_version`, `local_operation`, `outbox_operation`, `inbox_operation`, `sync_cursor`, `conflict_case`, `device_policy_snapshot`, `offline_lease_cache`, `attachment_manifest`, `local_backup_manifest`, `workspace_migration`, `print_job_local`, `model_pack_manifest`. All are encrypted at rest through SQLCipher or protected attachment encryption. Local schema migrations are versioned and run before data access; failed migration creates a verified recovery snapshot before attempting rollback.

## 6. Tenant isolation

All tenant tables contain `tenant_id NOT NULL`. Branch-scoped tables contain `branch_id NOT NULL` and a composite foreign key to `branch(tenant_id,id)`. Add RLS policies to both `USING` and `WITH CHECK` using a transaction-scoped authenticated tenant/branch principal. API connections use a restricted role; migration role is separate. Admin reports use scoped views/projections. Security tests attempt missing tenant context, forged tenant IDs, branch substitution, alternate joins, bulk exports and background job context leaks.

## 7. Index strategy

Design indexes from measured access paths. Minimum expected patterns:
- `(tenant_id, branch_id, created_at DESC)` for branch activity/audit.
- `(tenant_id, branch_id, status, term_id)` for enrollment/attendance lists.
- Unique `(tenant_id, idempotency_key)` for operation, payment and provider delivery dedupe.
- Unique `(tenant_id, external_provider, provider_event_id)` for webhook inbox.
- `(tenant_id, student_id, occurred_at DESC)` for attendance history.
- `(tenant_id, branch_id, due_date, status)` for fee collection dashboards.
- Partial index for open `conflict_case` and pending outbox operations.
- `(tenant_id, period_start, provider, status)` for usage and cost reconciliation.
- GIN only for bounded JSON/search where query plans prove benefit; avoid generic indexes on every JSON key.

## 8. Migration and restore policy

Use expand → backfill → dual-read/write if required → verify invariants → contract. Never edit migration files already applied in a shared environment; add a forward migration. For destructive transformations, back up, rehearse on a copy, checksum, compare row and financial invariants, run rollback rehearsal, record downtime, and require owner approval. Tenant-level and branch-level restores are isolated; restoring one branch cannot rewind another branch's events. Platform restore is a separately guarded process. Quarterly restore drills include evidence signed by operator and reviewer.

## 9. Status

This is the target data model, not a claim that all listed tables have been migrated. See `database/platform`, `database/tenant` and `database/local` for the starter migrations actually present; reconcile additions in implementation stages and do not run a destructive reset against a real school database.
