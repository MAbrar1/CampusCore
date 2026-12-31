# Trial, subscription, entitlement and lease

One canonical model. Server code (`server/internal/trial`, `lease`), SQL and the prototype use these names.

## Trial states

`invited, active, expiring, paused, grace, locked, revoked, converted, purge_scheduled, purged`

| From | To | Trigger | Who |
|---|---|---|---|
| invited | active | Tenant Admin accepts invite | system |
| active | expiring | 3 days before end | system |
| active, expiring | paused | pause with reason | Super Admin, platform_billing |
| paused | active | resume (remaining days kept) | same |
| expiring | grace | end date passes | system |
| grace | locked | grace ends | system |
| any live state | converted | subscription starts | billing |
| any live state | revoked | abuse or fraud, dual control | Super Admin |
| locked | purge_scheduled | retention period ends | system |
| purge_scheduled | purged | purge date, after final export offer | system |
| locked, purge_scheduled | active | restore | Super Admin |

Rules: trial length 10 to 15 days (default 14). Grace 0 to 7 days (default 3), read-only for protected writes. Every action carries actor, reason and an idempotency key and writes an audit event. Nothing is silently deleted: locked tenants keep export and invoice-settlement access, and purge is announced and reversible until its date.

## Separate entities

| Entity | Purpose |
|---|---|
| trial grant | Versioned policy with caps (branches, students, storage, seats, messages, modules) |
| subscription | Paid plan period and state |
| entitlement snapshot | What the tenant may use now, versioned and hashed |
| feature flag | Server-side switch per tenant or ring |
| device enrolment | A named device bound to a tenant and branch |
| lease | Signed, short-lived proof the device may work offline |

## Lease

Contains tenant, device, policy version, entitlement hash, issued-at, expires-at, revocation epoch and maximum offline age. The device verifies it with a pinned public key. Clock rollback, cloned database, stale policy, key expiry and device loss each have a defined degraded mode, and none creates a permanent offline licence. Revocation has bounded propagation, not instant reach to a machine that is offline.

## Tenant-readable trial state (About dialog)

`GET /v1/trial/state` returns the caller tenant's safe trial summary for the About dialog: `state`, `mode`, `endsAt`, `graceDays`, `daysLeft`, `version` and optional `startsAt`. It requires a tenant session (anonymous is 401, a platform-only token is 403 `tenant_required`) and returns 404 when no trial is provisioned. It never returns the platform audit `events` or another tenant's data. The Flutter About repository caches the last successful summary for offline display and clearly labels it as unavailable when it has never loaded.
