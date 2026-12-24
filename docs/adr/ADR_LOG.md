# Architecture decision log

Append decisions; do not silently rewrite. Format: context, decision, consequence.

| ID | Decision | Consequence |
|---|---|---|
| ADR-001 | Installed clients; website is public-only | Native storage, printing and devices are first class; no browser operational portal |
| ADR-002 | Local-first SQLite and an explicit outbox; Edge Node for LAN continuity | Sync semantics and recovery tests are product features |
| ADR-003 | Separate platform and tenant security domains | Tenant roles cannot hold platform powers; support access is explicit and audited |
| ADR-004 | One feature registry (the catalogue CSV) | Docs and prompts derive from it |
| ADR-005 | QR credentials are sealed and signed (CC8), never signed plaintext | Key lifecycle and revocation are separate work |
| ADR-006 | Money is integer minor units in an append-only double-entry ledger | Corrections are reversals |
| ADR-007 | Trial is a grant, separate from subscription, entitlement, device and lease | Five entities, one canonical state machine |
| ADR-008 (v8) | Canonical state and role names are fixed in `docs/architecture` | Any new name needs an ADR |
| ADR-009 (v8) | Prompts are small, generated from data, and each names its own stop conditions | Large phases are not allowed; split instead |
| ADR-010 (v8) | Valkey and MinIO are optional in local compose; the offline path never depends on them | Broker only when load proves a need |
| ADR-011 (v8) | The v8 brand redesign supersedes ADR-007 of the previous baseline (preserve the original emblem). New vector mark, wordmark and lockups are the platform brand | Old emblem files are not shipped; the brand kit is generated and gated |
| ADR-012 (v8) | The 501-feature catalogue preserves all 489 previous feature IDs; ten plus-style IDs were renumbered and 12 features added | `V7_TO_V8_ID_MAP.json` records the change |
