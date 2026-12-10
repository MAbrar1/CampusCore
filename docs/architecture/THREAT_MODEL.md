# Threat model

STRIDE-style summary. Status column is STATIC unless a test is cited.

| Threat | Asset | Mitigation | Evidence |
|---|---|---|---|
| Cross-tenant read | Student and fee data | RLS plus composite tenant/branch keys; separate DB principals | VERIFIED in `database/tests` on PostgreSQL |
| Tenant Admin escalates to platform | Platform control | Separate platform schema; role-grant check; no API path | VERIFIED (SQL tests) |
| Forged or edited ledger | Money | Append-only, balanced entries, reversal only | VERIFIED (`ledger` tests, SQL triggers) |
| Audit tampering | Trust | Hash chain, strict sequence | VERIFIED (`audit` tests) |
| Replayed or duplicated sync | Money, attendance | Idempotency keys, sequence checks | VERIFIED (`syncproc` tests) |
| Stolen or cloned device | Local data | SQLCipher, key in OS store, lease binding, remote revocation | STATIC |
| QR copying or tampering | ID cards | Sealed claims, signed envelope, rotation, revocation freshness | VERIFIED (`credential` tests) |
| Clock rollback to extend trial | Licensing | Lease rollback detection, read-only on rollback | VERIFIED (`lease` tests) |
| PII in logs | Privacy | Middleware never logs bodies, queries or auth | VERIFIED (`httpx` tests) |
| Malicious release | All | Signed artefacts, rings, kill switch | STATIC (not built) |
| Insider support access | Tenant data | JIT, scoped, tenant grant, audit | STATIC |
| Child safety disclosure | Students | Minimal notification text, restricted classes, consent record | STATIC |

| Cashier skims or edits a handover | Branch cash | One slip per day, closer differs from receiver, variance needs a reason, append-only events | VERIFIED (database tests) |
| Platform or admin reads owner private finance | Private vault | Separate schema, ciphertext only, owner-only RLS, no platform grants | VERIFIED (database tests); client-side crypto STATIC |
| AI reads or changes data outside the asker's scope | All tenant data | Planner output validated, scope injected by server, money, marks, roles and deletes never executed by the agent | VERIFIED (Go tests); model integration not built |

Open risks: key custody (HSM or KMS) and the OIDC authenticator are not implemented; Flutter client behaviour is untested here.
