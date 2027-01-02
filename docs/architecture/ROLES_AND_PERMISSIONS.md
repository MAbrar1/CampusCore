# Roles and permissions

## Platform roles (6)

| Role | Purpose |
|---|---|
| super_admin | Creates tenants, branches and Tenant Admins; approves dual-control actions |
| platform_support | Scoped, time-limited support access with tenant grant |
| platform_billing | Plans, invoices, trial extensions, adjustments |
| platform_security | Keys, revocation, incident response |
| platform_auditor | Read-only audit and compliance |
| platform_release | Builds, rings, kill switch |

## Tenant system roles (19)

| Role | Scope | Main powers |
|---|---|---|
| tenant_admin | Tenant | Manage roles below it, policies, branding; cannot touch platform or exceed own permissions |
| branch_manager | Branch | Run one branch |
| principal, vice_principal | Branch | Academic and discipline authority, approvals |
| accountant | Branch | Ledger, vouchers, reconciliation, reports |
| fee_cashier | Branch | Collect fees, close the till |
| admissions_officer | Branch | Enquiries, applications, offers |
| registrar | Branch | Student records, transfers, certificates |
| hr_manager | Branch | Staff records, leave, payroll input |
| teacher | Assigned classes | Attendance, marks, diary |
| librarian | Branch | Catalogue, loans |
| transport_manager | Branch | Routes, vehicles, pickups |
| gate_officer | Branch | Gate scan, visitor, release |
| wellbeing_officer | Branch | Wellbeing cases, restricted notes |
| store_keeper | Branch | Stock, uniform, canteen |
| front_desk | Branch | Visitors, enquiries, lookups |
| guardian | Own children | View, consent, pay, request |
| student | Self | Supervised view |
| auditor | Tenant | Read-only audit and reports |

## Cash and owner-finance permissions (v9)

| Permission | Meaning | Default holders |
|---|---|---|
| `cash.close` | Open, count and close own till day and raise the handover slip | fee_cashier |
| `cash.approve_expense` | Approve or reject a cashier expense before it reduces the handover | accountant, principal |
| `cash.receive` | Acknowledge a handover slip and record counted cash and variance | principal, accountant (never the closer) |
| `cash.reopen` | Reopen a closed day with a reason and a second approver (high risk) | principal |
| `cash.history` | Read closed and disputed days with their variance and receipt approver, read-only | accountant, principal, auditor |
| `owner_draw.read`, `owner_draw.post` | See and post approved owner draws, the only bridge from school money to private finance. Private vault recovery/device routes are owner-only by verified user id; device header checks refuse wiped devices | tenant owner, accountant (approver differs from the owner) |
| `fees.voucher.read` | Read a stored fee voucher and its saved breakdown | accountant, fee_cashier, auditor |
| `fees.voucher.generate` | Build and save the monthly vouchers for a period | accountant |
| `fees.reversal.post` | Post a compensating reversal with a reason and, above the limit, a second approver | accountant |
| `fees.void.request` | Request a receipt void with a reason; a second person decides it | fee_cashier, accountant |
| `fees.defaulter.read` | Read the defaulter ageing and family-level follow-up view | branch_manager, principal, accountant, fee_cashier, auditor |
| `fees.defaulter.manage` | Record a reminder, call task or meeting and track a promise-to-pay; the ladder cannot skip a stage and wording must be dignity-safe | principal, accountant, fee_cashier |
| `ledger.post` | Post a balanced double-entry journal | accountant |
| `ledger.read` | Read one journal and an account balance | accountant, principal, auditor |

The private vault has no permission: it is readable only by its owner user. The server vault routes accept any authenticated tenant user and key rows only by verified user id; tenant-admin, branch or platform claims never widen access. The `/private-finance` shell route is only a UI guard (`owner_draw.read` for tenant admin); hiding or showing it is never authorization. Owner draw approval by the same person who created the request is refused server-side even when that user holds `owner_draw.post`.

## Student record permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `students.read` | Read a student record, placement, guardians and identity review history | branch_manager, principal, vice_principal, registrar, admissions_officer, teacher, accountant, fee_cashier, front_desk, gate_officer, librarian, transport_manager, wellbeing_officer, store_keeper, hr_manager, auditor |
| `students.write` | Create or update a student, link a guardian, request an identity change and decide a review | branch_manager, principal, registrar, admissions_officer |

`tenant_admin` holds every tenant permission through `*`.

## Attendance permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `attendance.read` | Read the derived attendance register and the full event history | branch_manager, principal, vice_principal, teacher, registrar, gate_officer, auditor |
| `attendance.write` | Append an attendance mark event | branch_manager, principal, vice_principal, teacher |

## Teacher marks permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `marks.read` | Read the teacher today view and class marks sheets with revision history | branch_manager, principal, vice_principal, teacher |
| `marks.write` | Publish a new marks revision; earlier revisions stay immutable | branch_manager, principal, vice_principal, teacher |

## Staff permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `staff.read` | Read staff profiles, attendance, leave, balances and self-service requests without sensitive documents | hr_manager, auditor |
| `staff.write` | Maintain staff profiles, encrypted documents, attendance, leave decisions, contracts, self-service decisions and expiry alerts | hr_manager |

`tenant_admin` holds every tenant permission through `*`.

## Payroll permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `payroll.read` | Read salary setup, statutory rules, payroll runs, payslips and the tax advisory; open a watermarked payslip | hr_manager, accountant, principal, auditor |
| `payroll.write` | Maintain salary profiles and statutory rules, run or dry-run payroll, set payslip status and confirm payslips | hr_manager |
| `payroll.approve` | Approve and release a payroll run as the second person; approval and release require a person other than the preparer | principal, accountant |

`tenant_admin` holds every tenant permission through `*`.

## Gate permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `gate.scan` | Verify an ID credential at the gate, read the collector list and record a pickup decision | gate_officer |

`tenant_admin` holds every tenant permission through `*`.

## Notice permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `notices.read` | Read the monthly notification cost meter for the tenant | branch_manager, principal, vice_principal, front_desk, auditor |
| `notices.write` | Dispatch a notice on the channel ladder or reconcile a provider attempt | branch_manager, principal, vice_principal, front_desk |

`tenant_admin` holds every tenant permission through `*`.

## Admissions permissions

| Permission | What it allows | Roles |
|---|---|---|
| `admissions.read` | Read enquiries, stage history, scores, merit, families, quotes and packs | branch_manager, principal, vice_principal, admissions_officer, registrar, front_desk, auditor |
| `admissions.write` | Capture enquiries, change stages, add scores and configure packs | branch_manager, principal, admissions_officer, registrar, front_desk |

## Transport permissions

| Permission | What it allows | Roles |
|---|---|---|
| `transport.read` | Read routes, stops, vehicles, drivers, trips, scans, alerts and the parent live-location view | branch_manager, principal, transport_manager, auditor |
| `transport.write` | Create vehicles, drivers, routes and stops, including stop fee changes that start next period | transport_manager |
| `transport.track` | Open trips and record driver-phone GPS pings | transport_manager |
| `transport.scan` | Record boarding and drop-off scans and run the missing-scan check | transport_manager, gate_officer |
| `stores.read` | Read store items, stock, sales, pre-orders, menu, allergies, wallet and reorder suggestions | branch_manager, principal, store_keeper, fee_cashier, auditor |
| `stores.write` | Create suppliers, items, stock movements, menu entries, allergy declarations and resolve reorder suggestions | store_keeper |
| `stores.sell` | Record counter sales, pre-orders, canteen orders and collect reserved orders | branch_manager, principal, store_keeper, fee_cashier |
| `stores.wallet` | Top up, spend, refund and limit the canteen wallet | store_keeper, fee_cashier |
| `stores.override` | Approve a negative stock override on a counter sale with a reason | branch_manager, principal |
| `library.read` | Read the library catalogue, loans, fines, reminders, policy, visitor log, host notices and blocklist | branch_manager, principal, librarian, gate_officer, auditor |
| `library.write` | Add books, set the loan and fine policy, issue and return books and run the overdue check | librarian |
| `visitors.read` | Read visitor pre-registrations, QR pass codes, host notices and the blocklist | branch_manager, principal, librarian, gate_officer, auditor |
| `visitors.write` | Pre-register visitors, check visitors in and out and add blocklist entries | librarian, gate_officer |
| `safety.incidents.read` | Read the incident register with follow-ups | principal, branch_manager, wellbeing_officer, auditor |
| `safety.incidents.write` | Record incidents and append follow-up notes and minimal parent notices | wellbeing_officer |
| `safety.protection.read` | Read restricted child-protection cases, steps and evidence (access logged) | wellbeing_officer |
| `safety.protection.write` | Open protection cases with a named safeguarding lead and append report, contact, evidence or close steps | wellbeing_officer |
| `safety.counselling.read` | Read confidential counselling session notes (access logged) | wellbeing_officer |
| `safety.counselling.write` | Append confidential counselling session notes | wellbeing_officer |
| `safety.health.read` | Read consent-based health room records and consent events (access logged) | wellbeing_officer |
| `safety.health.write` | Record guardian consent, health visits, medication, reminders, emergency cards and outbreak flags | wellbeing_officer |

## Consent, policy and legal permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `consent.read` | Read the consent registry, effective consent status and media deletion queue (consent records are append-only) | principal, branch_manager, wellbeing_officer, auditor |
| `consent.write` | Append consent decisions; a withdrawal is a new record and media withdrawal queues deletion | principal, branch_manager |
| `dsr.read` | Read the data-subject request desk with due dates, required exports and evidence (every read access logged) | principal, branch_manager, auditor |
| `dsr.write` | Log data-subject requests and append notes, exports, closure or rejection | principal, branch_manager |
| `policy.read` | Read the policy library, acknowledge required policies and see own unacknowledged list | principal, vice_principal, branch_manager, hr_manager, accountant, fee_cashier, admissions_officer, registrar, teacher, librarian, transport_manager, gate_officer, wellbeing_officer, store_keeper, front_desk, auditor |
| `policy.write` | Publish a new immutable policy version | principal, hr_manager |
| `legal.read` | Read legal pack templates with counsel review history | principal, branch_manager, auditor |
| `legal.write` | Create legal template drafts and append counsel review decisions | principal |

A policy acknowledgement is a personal, append-only record with a digest chained to the previous acknowledgement. Any edit to an earlier entry breaks the chain.

## Principal dashboard permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `principal.read` | Read dashboard metrics with freshness and definitions, the principal console, early-risk radar and anomaly alerts | principal, branch_manager, auditor |
| `principal.write` | Record metric snapshots, add console attention items, raise or resolve risks and detect or review anomaly alerts | principal |

## Public website and result lookup permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `public.read` | Read public site pages, admission leads, fee disclosure versions, results and verification credentials | principal, branch_manager, admissions_officer, front_desk, auditor |
| `public.write` | Publish or unpublish the public site and pages, publish approved fee disclosure versions, publish results, issue or revoke verification credentials | principal |

## AI gateway and safeguard permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `ai.read` | Read the AI governance console: status and fallback level, settings, providers, skills, draft review queue, quality stats, usage ledger without private finance detail and the budget meter | principal, branch_manager, vice_principal, teacher, accountant, auditor, registrar, admissions_officer, fee_cashier |
| `ai.use` | Run the AI gateway for an allowed skill; the output is always a draft in the review queue | principal, branch_manager, vice_principal, teacher, accountant, registrar, admissions_officer, fee_cashier |
| `ai.review` | Approve, edit or reject a draft in the AI review queue | principal, branch_manager, vice_principal |
| `ai.manage` | Change the kill switch, budget caps, redaction rules, providers and skill policies | principal |

The copilot routes (`/v1/copilot*`, FAM-23) reuse these permissions without adding a new one: reading the overview, saved threads and skill list needs `ai.read`; asking, approving or rejecting a plan and undoing an executed plan need `ai.use` (and the asker must be the plan owner); managing the skills library needs `ai.manage`. Every answer and action still applies the asker's own data permissions, branch scope and class scope. `tenant_admin` keeps its existing wildcard access. Registrar, admissions officer and fee cashier carry `ai.read` and `ai.use` because they own built-in copilot skills; guardian has neither and cannot open `/copilot` until a permission is granted.

## Lifecycle, graduation and retention permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `lifecycle.read` | Read the lifecycle state of people, graduation runs, certificates, alumni, donation receipts, retention rules and purge requests | principal, branch_manager, vice_principal, registrar, accountant, auditor |
| `lifecycle.write` | Register people, apply legal state transitions and undos, run and undo a graduation, issue certificates, record alumni donations, set retention rules, schedule purges and execute an approved purge | principal, branch_manager, registrar |
| `lifecycle.purge.approve` | Approve a scheduled retention purge; the approver must be a different person from the requester | principal |

## Cost and usage center permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `platform.cost.read` | Read platform cost targets, monthly statements, shared-cost allocations, budgets and alerts | super_admin through `*`; delegated platform operators only by explicit grant. Tenant roles never carry it. |
| `platform.cost.manage` | Record in-app meter events, shared-cost pools, active-student counts and budgets with a reason | super_admin through `*`; delegated platform operators only by explicit grant. Tenant roles never carry it. |

Cost rows live in the platform schema, where the tenant runtime role has no schema access. Tenant admins never see another tenant's spend or platform margin.

## Crash reporting policy permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `platform.crash_policy.read` | Read a tenant's crash-reporting policy | super_admin through `*`; delegated platform operators only by explicit grant. Tenant roles never carry it. |
| `platform.crash_policy.manage` | Change a tenant's crash-reporting policy; the change appends a `tenant.crash_policy.update` audit event | super_admin through `*`; delegated platform operators only by explicit grant. Tenant roles never carry it. |

Crash policy rows live in `platform.crash_report_policies`, where the tenant runtime role has no schema access.

## Multi-branch operations permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `multibranch.read` | Read the group dashboard and branch comparison, transfers, inter-branch ledger and consolidated books, and group fee structures | tenant_admin through `*`; principal, branch_manager, accountant, auditor |
| `multibranch.write` | Record branch figures, request student transfers and inter-branch entries, create and publish group fee structures and add branch overrides | tenant_admin through `*`; principal, accountant |
| `multibranch.approve` | Approve a pending student transfer or inter-branch entry as a second, different person, and reverse an approved transfer inside its window | tenant_admin through `*`; principal, accountant |

Multi-branch routes need a group-scoped token: a token limited to a branch list is refused with `branch_scope`, unless it is a tenant admin (`*` permission) or carries the wildcard branch.

### Branch Manager delegation matrix (MB-08)

The matrix marks each setting area (`branding`, `staff`, `fees`, `admissions`, `academics`, `attendance`, `communication`, `transport`, `hostel`, `policies`) as Admin-only or delegable to Branch Managers. Every area starts Admin-only. The group owner reads it through `GET /v1/multi-branch`; changing a row uses `POST /v1/multi-branch/delegation-matrix` and needs `multibranch.write` plus group scope. Super Admin uses platform-only routes to read the matrix and lock or unlock a row; a locked row refuses tenant changes with `delegation_locked` until Super Admin unlocks it. Every change appends an audit event with actor, area and reason.

| Permission | Meaning | Default holders |
|---|---|---|
| `platform.multibranch.read` | Read one tenant's Branch Manager delegation matrix from the Super Admin console | super_admin through `*`; delegated platform operators only by explicit grant. Tenant roles never carry it. |
| `platform.multibranch.manage` | Lock or unlock a delegation matrix row with a reason; the change appends a `delegation_locked` or `delegation_unlocked` audit event | super_admin through `*`; delegated platform operators only by explicit grant. Tenant roles never carry it. |

## Offline platform permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `offline.read` | Read the offline tier registry and the latest self-test report, and list confirmed OCR records | tenant_admin through `*`; principal, branch_manager, auditor |
| `offline.write` | Save human-confirmed register/CNIC OCR fields and self-test reports | tenant_admin through `*`; principal, branch_manager |

Offline platform routes need a published plan snapshot with `offline_platform: true` and the plan permissions must allow the action; a missing snapshot, disabled feature or plan denial returns 403. Branch routes also check the token branch scope and that the branch belongs to the tenant.

## Hostel and boarding permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `hostel.read` | Read hostel rooms, residents, roll calls, guardian alerts, leave and visitor passes and movement logs | tenant_admin through `*`; principal, branch_manager, vice_principal, gate_officer, auditor, guardian |
| `hostel.write` | Create and update rooms, allocate or transfer residents, record roll calls, request passes and record leave exits, returns and visitor check-in/out | tenant_admin through `*`; principal, branch_manager, vice_principal |
| `hostel.approve` | Record guardian approval for a leave-out pass as a person other than the requester | tenant_admin through `*`; principal, branch_manager, guardian |

The guardian role holds `hostel.read` and `hostel.approve` only, so a guardian can open the hostel screen, see the pending leave pass and approve it in the app without any write permission.

The catalogue names Warden as the primary role for module Y. CampusCore has no separate tenant `warden` role; branch managers and principals hold the warden duties, and the guardian role holds read and approval permissions only.

## Go-live readiness and parallel run permissions

| Permission | Meaning | Default holders |
|---|---|---|
| `golive.read` | Read readiness gates, the T-19 setup readiness meter, owner sign-off and rollback plan, cut-over status, parallel-run days and variances | tenant_admin through `*`; principal, branch_manager, registrar, accountant, auditor |
| `golive.write` | Mark a readiness gate green or pending, and record parallel-run days | tenant_admin through `*`; principal, branch_manager, registrar |
| `golive.approve` | Waive a readiness gate with a reason, record owner sign-off and rollback plan, record go-live cut-over, and explain an open variance | tenant_admin through `*`; principal, branch_manager |

Go-live cut-over is refused with `gates_incomplete` until every gate is green or waived with a reason, the setup readiness meter is complete, owner sign-off is recorded and the rollback plan is present. The go-live route is branch-scoped and stays blocked while a setup step is open.

## Setup readiness permissions

The T-19 readiness meter uses the tenant settings permissions. Reading the meter needs `settings.read`; changing a step (done, skipped or open again) or saving the setup configuration (numbering patterns, late-fee rule and receipt header) needs `settings.write`. The route is branch-scoped.

| Permission | Meaning | Default holders |
|---|---|---|
| `settings.read` | Read tenant branding, the T-19 guided setup readiness meter and its saved configuration | tenant_admin through `*`; branch_manager |
| `settings.write` | Publish or roll back tenant branding, mark setup steps done, skipped or open again, and save the numbering patterns, late-fee rule and receipt header | tenant_admin through `*` |

## Desktop workspace permissions

The DW-04 first-sync route (`GET /v1/desktop-workspace/first-sync`) is branch-scoped. It needs `sync.read`, a branch inside the token branch list, and a published tenant entitlement snapshot whose permissions include `sync.read` and whose features include `desktop_workspace: true`. Reading the plan and changes writes no state and no audit event. Relocating a workspace and removing cold media are local desktop actions guarded by `settings.write` in the app shell.

| Permission | Meaning | Default holders |
|---|---|---|
| `sync.read` | Read the prioritized first-sync plan and accepted changes for one branch inside the token scope | tenant_admin through `*`; principal, branch_manager, vice_principal, accountant, auditor, front_desk |

## Rules

1. A role can only be granted by someone who holds every permission in it.
2. Plan entitlements cap permissions; a role cannot grant what the plan forbids.
3. Branch scope is the default; cross-branch scope is an explicit grant.
4. Tenant roles cannot contain platform permissions (enforced in schema and API).
5. Restricted classes (wellbeing, discipline, medical) need a purpose-bound permission, not just a role.
