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
| `cash.reopen` | Reopen a closed day with a reason | principal |
| `owner_draw.read`, `owner_draw.post` | See and post approved owner draws, the only bridge from school money to private finance | tenant owner, accountant (approver differs from the owner) |

The private vault has no permission: it is readable only by its owner user.

## Rules

1. A role can only be granted by someone who holds every permission in it.
2. Plan entitlements cap permissions; a role cannot grant what the plan forbids.
3. Branch scope is the default; cross-branch scope is an explicit grant.
4. Tenant roles cannot contain platform permissions (enforced in schema and API).
5. Restricted classes (wellbeing, discipline, medical) need a purpose-bound permission, not just a role.
