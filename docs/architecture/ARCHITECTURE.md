# CampusCore v9 — Architecture Overview

## Context

Installed Flutter clients (desktop/parent/staff/student/console) connect through authenticated sync/API interfaces to a Go modular monolith. Branch Edge Node runs the same domain contracts in an Edge composition mode. The public website has a separate public-only interface and cannot access tenant operational tables directly.

```mermaid
flowchart TB
  subgraph Clients
    D[Flutter Desktop]
    P[Flutter Parent / Staff / Student]
    C[Separate Super Admin Console]
    E[Branch Edge Node]
  end
  subgraph Cloud
    A[Go Modular Monolith API]
    CP[(Platform Control DB)]
    TD[(Tenant Data DB + RLS)]
    O[Outbox / Inbox / Job Workers]
    OBJ[(Encrypted Object Storage)]
  end
  W[Public Website / Verification API]
  D <--> E
  P <--> E
  D <--> A
  P <--> A
  C <--> A
  E <--> A
  A --> CP
  A --> TD
  A <--> O
  A <--> OBJ
  W --> A
```

## Modules and dependencies

Modules are organized by domain: platform identity/tenancy, subscriptions/trials, tenant org/policy, identity & people, admissions, academics, attendance/safety, finance/ledger, HR/payroll, communications, transport/stock/library/hostel, ID/QR, audit/compliance, sync/Edge, cost/usage and analytics. Domain packages cannot import UI or adapter code. UI depends on use-case interfaces; use cases depend on domain and ports; adapters implement ports. Platform Control DB cannot be accessed using tenant service credentials.

## Runtime modes

- `cloud-api`: tenant and platform commands, database transactions, billing and integrations.
- `edge-node`: branch-scoped local API, local SQLite/PostgreSQL data store based on deployment profile, printer/biometric adapters and sync relay. Same contracts; a reduced permission snapshot.
- `desktop`: Flutter Windows local-first user client.
- `mobile`: Flutter Android/iOS role client.
- `super-admin-console`: separate signed target with platform OAuth audience and separate credential set.
- `public-web`: static content plus narrowly scoped public query endpoints.

## Security boundaries

Every request resolves a cryptographically authenticated principal, explicit tenant/branch context, permission, entitlement, device certificate and schema version. Server checks are authoritative. RLS and composite FKs enforce data scope. Local role data is signed policy snapshot, not a source of new grants. Edge cert binds branch. Support requires a JIT support grant or auditable break glass.

## Failure handling

- Cloud unavailable: T1 local writes; T2 queues; T3 unavailable/intent only.
- Edge unavailable: each device retains T1 local operation, but multi-PC shared state is unavailable until Edge/cloud returns.
- Tenant DB unavailable: fail closed for cloud writes; local T1 writes continue only under valid offline policy.
- Provider unavailable: provider operation remains pending/failed with idempotency and reconciliation, not success.
- License stale/expired: apply signed lease policy; retain access to export and critical safety/legal workflows, disallow prohibited writes.
- Update verification fails: stop update, retain previous signed version and alert.

## Observability

Metrics: local commit latency, outbox depth/age, inbox apply lag, duplicate ratio, conflict cases, Edge health/cert age, device lease age, tenant sync completeness, database query latency, invoice variance, backup last verified restore, print preflight failure. Never use student name/ID/phone as metric label.

## Scaling triggers

Split a module into service only when deployment ownership, load isolation, data residency or measured throughput demands it. Before splitting, preserve the same domain/API and event contracts. Do not add Kafka, Redis or microservices speculatively. The primary scale bottleneck likely becomes sync fan-in, tenant reporting aggregates, attachment transfer and provider rate limits; mitigate with partitioning, async reporting and object transfer before service decomposition.
