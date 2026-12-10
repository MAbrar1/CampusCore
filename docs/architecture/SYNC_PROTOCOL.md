# CampusCore v9 — Offline Sync & Multi-PC Replication Protocol

## 1. Guarantees and non-guarantees

Guarantees: local T1 commit + outbox are one transaction; server effects are idempotent; delivery may be repeated; accepted operations receive durable acknowledgements; clients expose queued/conflict/rejected states; snapshots and attachment manifests are checksum-verified; no money/attendance/marks/roles/consent/identity writes use blind last-write-wins.

Non-guarantees: an offline client cannot learn an instant cloud revocation; a T3 provider call cannot be completed without network; a device's full database file must not be copied live to another machine; a restored snapshot is not considered complete until delta replay and file verification finish.

## 2. Operation envelope

```json
{
  "operation_id":"uuid-v7",
  "idempotency_key":"opaque-random-key",
  "tenant_id":"uuid-v7",
  "branch_id":"uuid-v7-or-null",
  "device_id":"uuid-v7",
  "actor_id":"uuid-v7",
  "entity":{"type":"attendance_event","id":"uuid-v7"},
  "action":"create",
  "schema_version":7,
  "base_version":12,
  "device_sequence":918,
  "hlc":{"physical_ms":1796021100000,"logical":2},
  "created_at_device":"2026-11-30T09:00:00+05:00",
  "payload_hash":"sha256:...",
  "payload_ciphertext":"base64url...",
  "policy_snapshot_hash":"sha256:...",
  "causation_id":null,
  "signature":"device-signature"
}
```

This is a contract illustration, not a valid signed operation. The authenticated transport also binds the device certificate, server-issued request nonce and current lease. The server validates schema, actor membership, tenant and branch state, entitlement, sequence, idempotency key, payload hash, device signature and policy version before applying any effect.

## 3. Write lifecycle

1. UI calls a domain use case with explicit actor/tenant/branch context.
2. Local transaction validates business rules using last signed policy snapshot, writes domain projection and immutable local operation/outbox together.
3. UI confirms `Saved locally` only after the local DB transaction commits; show `Queued` until ACK.
4. Scheduler sends bounded batches over TLS. Retry with jitter for retryable network/provider failures only; use same idempotency key on retry.
5. Cloud stores operation inbox receipt, deduplicates by operation/idempotency key, validates and commits authoritative effects transactionally.
6. Server responds `accepted`, `duplicate`, `conflict`, `rejected`, `needs_approval` or `retryable`, with accepted version and stream cursor.
7. Client applies accepted ACK and inbound server operations transactionally; advance cursor only after apply.
8. Permanent rejection enters a visible failure queue; no silent drop. User receives a correction or support action.

## 4. Snapshot and second-PC bootstrap

PC-2 authenticates and is enrolled as its own device. The cloud issues branch-scoped signed policy/lease and snapshot manifest. The app downloads encrypted chunks to a staging workspace, verifies SHA-256/AEAD tags and schema versions, applies to a new local database, replays deltas from snapshot cursor, verifies attachment manifest completeness, switches workspace pointer atomically and only then labels the workspace `Ready`. If resume occurs after disconnect, already verified chunks are reused. PC-1 and PC-2 never share an unlocked key file or copy a live SQLite database.

## 5. Edge Node routing

Clients discover Edge Node by a tenant-provisioned device certificate and local DNS/mDNS hint; never trust a name-only host. TLS mutual authentication binds device/tenant/branch. If cloud is up, clients may sync direct to cloud or through Edge based on policy. If WAN is down, Edge accepts only permitted branch operations and retains append-only stream until cloud acknowledgement. When Edge is unavailable, each device remains locally operational for T1 but cannot guarantee multi-PC shared state.

## 6. Conflict resolution matrix

| Entity class | Merge rule | Human review |
|---|---|---|
| Ledger, receipt, payment | immutable posting event, unique key, reversal entry | any inconsistent duplicate/reconciliation |
| Attendance | append event, dedupe by operation/event identity, correction event | disputed identity/time or policy breach |
| Marks | draft revisions and authorized publish | conflicting revisions or already published result |
| Student/guardian identity | field-level policy; identity/custody fields are review-only | sensitive field collision always |
| Roles/licences | server policy version; monotonic signed state | role/entitlement mismatch blocks writes |
| Inventory | stock movement ledger, not quantity overwrite | concurrent adjustments or negative stock |
| Timetable/settings/brand | config version and scoped publisher | overlapping writes or invalid contrast/policy |
| Consent/safeguarding | append-only attributable events | all conflicting corrections |
| Attachments | immutable hash-addressed blob, per-object manifest | same semantic record with competing file |
| Deletion | tombstone and retention; legal hold honored | protected record deletion requests |

No default LWW for sensitive domain classes. Non-sensitive presentation preferences may use device-local last-selected preference until explicit tenant publish.

## 7. Queue states and user language

`local_saved` → `queued` → `sending` → `accepted` → `applied`; alternate terminal/holding states: `conflict`, `needs_approval`, `rejected`, `retryable`, `cancelled_before_send`. Never say “synced” if only uploaded but not applied. Queue age and retry count are visible to Admin and diagnostics.

## 8. Offline lease and policy freshness

Signed lease binds device, tenant, branch scope, policy hash, issue/expiry, revocation epoch and max offline duration. App checks system clock drift against monotonic clock observed at last contact. Significant rollback suspends privileged T2 writes and requests online revalidation; T1 local work follows documented policy. Revocation list age is displayed. No client should claim that a disconnected device can instantly know a remote revocation. Leases are renewed online before expiry.

## 9. Local workspace relocation

Quiesce writers → checkpoint WAL → create filesystem snapshot → copy encrypted DB/attachments/oplog → verify hashes and SQL integrity → open destination read-only to verify schema and tenant marker → atomically change active path pointer → reopen read-write → confirm new location and keep previous copy until cleanup consent. On failure, switch back and report. Network shares, removable media and sync folders require separate threat/locking qualification and are not default eligible paths.

## 10. Backups and recovery

Backups include encrypted database snapshot, WAL checkpoint, attachment manifest, schema version, tenant/branch/device scope, key reference, timestamp and integrity hash. Restore stages into a separate workspace, verifies keys and checksums, replays operations after backup cursor, reconciles financial invariants, then swaps. Cloud, Edge, tenant, branch and device restore points are separate. Quarterly restore drill must record RPO/RTO and reviewer sign-off.

## 11. Tests required before production

- Replay duplicate operation 10 times; one business effect and identical ACK.
- Drop connection mid-batch; resume without missing or double effect.
- Kill process after local DB commit but before enqueue dispatch; outbox survives.
- Kill process after server commit before ACK; replay deduplicates.
- Deliver out-of-order sequence; client pauses apply and requests missing range.
- PC-2 bootstrap with interrupted snapshot, corrupt chunk, stale policy and missing attachment.
- Simultaneous fee payments, attendance and marks conflicts; ensure defined policy.
- Edge WAN disconnect/reconnect, Edge replacement, local backup restore and cloud replay.
- License expiry/revocation freshness/clock rollback and device loss.
- Tenant/branch forgery across all API and background job surfaces.
