# Development record — the one file to read first

**This is the single running record of what has been built, what is proven and what is
next.** Read this file before doing any analysis; only dig into the specification when a
task needs it. Update this file at the end of every work session.

It is **not** a feature registry. The only feature registry is
`docs/spec/FEATURE_CATALOGUE.csv` (566 rows, 38 modules). Derived documents are
regenerated, never hand-edited: `python tools/build_catalogue_docs.py`.

---

## 1. Where the project stands (2026-12-10)

| Layer | State | Evidence label |
|---|---|---|
| Specification (38 modules, 566 features) | complete, validated | VERIFIED (`tools/validate_catalogue.py`) |
| Build prompt library (198 prompts) | complete, all features mapped | VERIFIED (`tools/build_prompts.py`) |
| Design tokens, 116 icons, contrast gate | generated, 32 contrast checks pass; icon contact sheet; generators have stale-output checks | VERIFIED |
| Brand kit generator | blocked: `uharfbuzz` missing, `pip` broken on this machine | NOT RUN |
| Go server packages | code vets clean; **tests cannot execute here** (OS policy) | vet VERIFIED, tests BLOCKED |
| PostgreSQL platform + tenant + vault schemas | **62 invariant checks pass** on PostgreSQL 18.7, including cross-tenant read/update/delete and RLS | **VERIFIED** |
| Migration runner with checksums (DAT-01) | idempotent re-run, checksum mismatch aborts | **VERIFIED** |
| Node ID card engine | 24 tests pass | VERIFIED |
| `packages/ui_kit` theme + components | analysing clean, 17 tests pass | **VERIFIED** |
| `packages/l10n` EN/UR + parity gates | 2 tests pass | **VERIFIED** |
| `apps/campuscore` shell, routing, localisation | analysing clean, 16 tests pass | **VERIFIED** |
| `apps/super_admin` console shell | analysing clean, 1 test passes | **VERIFIED** |
| Windows packaging skeleton (FND-06) | scripts written and PS-parsed; runner added; **installer not built (ISCC missing)**; **Windows build blocked (incomplete SDK)** | STATIC / BLOCKED |
| CI workflow (FND-05) | 6 jobs, all actions pinned to 40-char SHAs, YAML parses | STATIC — not executed on GitHub from here |
| Interactive HTML prototype | rebuilds clean, 59 screens | VERIFIED |

36 Flutter tests and 62 database checks pass. Nothing in `apps/` renders a school module
yet: those routes show an honest "built by a later prompt" state, never fake data.

## 2. Environment facts (this machine)

* Go 1.27.4 (matches pin). The system `flutter` is **3.47.7 / Dart 3.13.5**, but the
  repository pin **Flutter 3.50.0 / Dart 3.14.0** is staged project-locally at
  `.fvm/flutter_sdk` (a git worktree of the `3.50.0` tag, `.fvm/` is gitignored). Run
  tests with `.fvm/flutter_sdk/bin/flutter test`; the older system SDK crashes the Dart
  front-end when it compiles the `sqlite3` 3.9 build hook. No dependency is pinned down.
* **Smart App Control is ON on this PC** (`VerifiedAndReputablePolicyState=1`). It blocks
  the unsigned SQLCipher DLL that `package:sqlite3` downloads, and it also blocks Go test
  binaries. The code is correct, but the encrypted workspace cannot load on this PC. The
  SQLCipher proof runs on Linux in Docker (`make sqlcipher-probe`).
* Node 22.22.3, npm 10.9.8, Python 3.14.7 (only as `python`; `python3` is a broken Store
  alias and `pip` crashes), no local `psql`, no C compiler.
* **Docker Desktop is now running** with the repository's `infra/compose.yaml` service
  `campuscore-local-postgres-1` (PostgreSQL 18.7) on `127.0.0.1:54329`. Stop it with
  `docker compose -f infra/compose.yaml down` when it is not needed.
* **Windows Application Control policy blocks newly compiled binaries**, so `go test`
  cannot run here at all. Go code can be vetted and compiled.
* Full detail: `docs/engineering/TOOLCHAIN_REPORT.md`.

## 3. Rules that must not be relaxed

1. One prompt at a time, in `prompts/INDEX.md` order.
2. Tenant identity is runtime data — no school name, logo, colour or phone in code, tests
   or fixtures (fake sample data must be obviously fake).
3. Money is integer minor units in an append-only ledger; no last-write-wins for money,
   attendance, marks, roles, consent or identity.
4. Only Super Admin creates tenants, branches and Tenant Admins.
5. No PII in logs. Server checks permission, tenant and branch on every command.
6. Generated files are never hand-edited: tokens, `tokens.g.dart`, icon sprite, catalogue
   docs, prompts, `packages/l10n/lib/gen/**` (`flutter gen-l10n`), and
   `packages/sync_client/lib/src/db/workspace_schema_sql.dart`
   (`python tools/build_workspace_schema.py` from `database/local/001_device_workspace.sql`).
7. Report VERIFIED / STATIC / ASSUMED. Never claim a test that was not run.

## 4. How to verify on this machine

```bash
# Registry and design gates
python tools/validate_catalogue.py
python tools/build_tokens.py
python tools/build_icons.py
(cd packages/id_card_engine && npm test)

# Database: 62 checks + migration-runner acceptance
docker compose -f infra/compose.yaml up -d postgres
docker cp database campuscore-local-postgres-1:/db
docker exec -e PGUSER=campuscore -e PGDATABASE=postgres \
  campuscore-local-postgres-1 bash /db/tests/run.sh
python database/tests/local_tests.py        # 6 SQLite workspace checks

# Flutter
(cd packages/ui_kit && flutter pub get && flutter analyze && flutter test)
(cd packages/l10n && flutter gen-l10n && flutter test)
(cd apps/campuscore && flutter pub get && flutter analyze && flutter test)
(cd apps/super_admin && flutter pub get && flutter analyze && flutter test)

# Go tests on this workstation (Application Control blocks native test binaries). The
# repository is mounted too: the identity tests read docs/architecture/ROLES_AND_PERMISSIONS.md.
docker run --rm -v "$(cd server && pwd -W):/src" -v "$(pwd):/repo" -w /src \
  -e CAMPUSCORE_REPO_ROOT=/repo golang:1.27 go test ./... -race

# Live PostgreSQL store tests (throw-away database, real migration runner):
bash server/scripts/integration.sh
```

The container has no Python, so `run.sh` prints `SKIP local SQLite checks`; run those on
the host as shown. After editing an ARB file, run `flutter gen-l10n` before analysing.

Not runnable here: `make go` (OS policy), `make design` brand step (`uharfbuzz`/pip).

## 5. Build order and status

| Prompt | Scope | Status |
|---|---|---|
| FND-01 | Verify toolchain and repo health | **done** |
| FND-02 | Design tokens → Flutter theme (AA-01, AA-02) | **done** |
| FND-03 | Localisation shell, Urdu RTL (AA-06, S-07) | **done** |
| FND-04 | Role-aware app shell and routing (AA-03, AA-04, T-05) | **done** |
| FND-05 | Continuous integration | **done** — `.github/workflows/ci.yml` (STATIC here) |
| FND-06 | Windows packaging skeleton | **done (partial)** — `infra/windows/**` + runner; installer build blocked by missing Inno Setup; app build blocked by incomplete Windows SDK |
| DAT-01 | Apply and verify the platform schema (S-01, SA-01) | **done** |
| DAT-02 | Tenant schema with row-level security (S-01, MB-02) | **done** |
| DAT-03 | Local encrypted workspace database (OF-01, DW-02, DW-03) | **done (partial)** — `packages/sync_client/lib/src/db/**`: workspace folder layout (7 folders), OS secure key store + in-memory store, SQLCipher-key-gated database with canonical schema and migration; encryption effectiveness BLOCKED (only plain SQLite native lib available) |
| DAT-04 | Authenticator and tenant context (AB-10, S-01) | **done** — `server/internal/identity/**` + `cmd/api/main.go`: OIDC JWT (RS256/ES256) with JWKS cache and key rotation, claim validation (iss/aud/exp/nbf/tenant), tenant scope + DB session setter interface and middleware; wired to env in api. `go vet` + `go build` pass; tests BLOCKED by OS policy |
| DAT-05 | Permission engine (T-05, AB-13) | **done** — `server/internal/policy/**`: `Decide` with reason codes, plan caps, tenant/platform separation, branch scope, state guards, dual-control marker, `CanGrant`, `CapByPlan`. `go vet` + `go build` pass; tests BLOCKED by OS policy |
| DAT-06 | Audit persistence (S-02, SA-10) | **done** — `server/internal/audit/store.go`: `PostgresStore` appending with previous hash inside one transaction (DB trigger seals under advisory lock), `List`, `Verify` walking the chain. `go vet` + `go build` pass; integration tests BLOCKED by OS policy |
| DAT-07 | Private finance vault (PF-01..04) | **partial** — `packages/private_vault` (PBKDF2 + AES-256-GCM client crypto, key check, entry model; 4 round-trip tests PASS) + `server/internal/vault` (ciphertext-only store with RLS by owner; `go vet`+`build` pass). Flutter lock screen and offline sync UI NOT built |
| CON-01 | Super Admin tenant directory (SA-01, SA-07) | **done** — `server/internal/tenant` (list/get/create, permission-gated, audit on create; `go vet`+`build` pass) + `apps/super_admin/lib/features/tenants` (loading/empty/error/denied states + create; analyze clean) |
| CON-02 | Tenant Admin invitation (SA-01, AB-01) | **done** — `server/internal/tenant/invite*.go`: `InviteService` + `InviteStore` (Postgres and in-memory), SHA-256 token hash only, single-use redemption, clamped TTL (15 min–14 days, default 72 h), revoke/resend with audit, platform-role and non-platform-caller guards; migration `platform/002_tenant_admin_invites.sql`; `apps/super_admin/lib/features/invites/**` screen. **Verified:** 14 Go tests and the full server suite (including `-race`) in a Linux container, 71 PostgreSQL checks, 6 console widget tests |
| CON-03 | Branch provisioning (SA-02, MB-02, MB-09) | **done** — `server/internal/branch/**`: platform-only provision/retire, quota from `platform.tenant_entitlements` enforced inside the create transaction, tenant request → platform decision flow with audit; migration `platform/003_branch_provisioning.sql`; `apps/super_admin/lib/features/branches/**` screen. Verified by Go tests (container), 75 database checks and 5 console widget tests |
| CON-02/03 API | Console HTTP routes (tenants, invites, branches, requests) | **done** — `server/internal/consoleapi/**` + wiring in `cmd/api`: platform scope checked per handler, invite token delivered by email only, 502 on provider failure; `contracts/openapi.yaml` lists 18 paths |
| CON-02 mail | Invitation delivery | **done** — `server/internal/mail/**`: provider-agnostic HTTP sender (Resend-compatible) and a log-only fallback that never logs the recipient |
| CON-04 | Trial control (TR-01, TR-04, TR-05) | **done** — `server/internal/trial/store*.go` persists state, policy and one event per action with a per-tenant advisory lock; `http.go` serves GET/PATCH `/v1/platform/tenants/{id}/trial`; repeated key returns the original outcome (`Idempotent-Replayed`), invalid transition is 409, all dates come from an injected clock. `apps/super_admin/lib/features/trial/**` shows state, countdown, allowed actions and the audit trail. Migration `platform/004` adds `purge_scheduled_at` so a retention wait survives a restart |
| DAT-05 wiring | Permission engine on verified tokens | **partial** — tokens carry `permissions`; when a token has none, the canonical role table expands the verified roles (`identity.TenantRolePermissions`) so a Tenant Admin is not locked out, and `super_admin` receives `*`. Console and trial routes decide with `policy.Decide` and fail closed on an unmapped route. Remaining tenant actions attach as their features land |
| Testing | PostgreSQL integration suite | **done** — `server/scripts/integration.sh` creates a throw-away database, applies the real migration runner and runs `-tags integration` tests for the tenant, invite, branch, trial, entitlement and device stores plus the console contract smoke test |
| CON-05 | Plans and entitlements (SA-03, SA-22, TR-03) | **done** — `server/internal/entitlement/**`: a plan (or trial grant) becomes a versioned snapshot whose SHA-256 hash covers plan, limits, features and permissions; publishing signs it with HMAC-SHA256 (`CAMPUSCORE_ENTITLEMENT_SIGNING_KEY`, 503 when unset), assigns the version under a per-tenant advisory lock and mirrors the limits into `platform.tenant_entitlements` in the same transaction. `EnsureCapTx` checks a cap inside the caller's transaction under the same lock. GET/PUT/simulate routes; simulation writes nothing. Console permissions `platform.entitlement.read/simulate/publish` |
| Console app | Tenant directory and detail shell | **done** — `apps/super_admin/lib/core/console_api.dart` implements the invite, branch, trial and tenant repositories over `dart:io` (no new dependency) with typed error mapping; `TenantsScreen` lists and creates tenants; `TenantDetailScreen` embeds the three feature screens as tabs. `main.dart` reads `CAMPUSCORE_API_URL` / `CAMPUSCORE_ACCESS_TOKEN` via `--dart-define`; without a URL the console stays on its neutral bootstrap screen |
| CON-06 | Device enrolment and lease issuance (OF-04, DW-06, TR-07) | **done** — `server/internal/device/**`: platform-only enrolment with a branch binding, SHA-256 fingerprint uniqueness, ed25519-signed offline leases carrying tenant, device, branch scope, entitlement version and policy hash, trial end, revocation epoch and server time anchor; revocation flips the device and raises `platform.revocation_epochs` in one transaction, so every earlier lease is refused. Migration `platform/006` adds the branch column and a trigger that keeps a device on its own tenant's branch. Routes `platform.device.read/enrol/lease/revoke`; leases need `CAMPUSCORE_LEASE_SIGNING_KEY` (503 otherwise) |
| CON-07 | Just-in-time support access (SA-08, SA-09, X-03) | **done** — `server/internal/support/**`: tenant Admin grants a named platform support operator a scoped, 15..480 minute session; only the tenant's current Admin may grant or revoke; every access is written to the platform audit chain and the Admin reads it back as an immutable transparency log; expired or revoked grants deny at once with no grace; a missing or failed audit denies the access. Store in `platform.support_sessions`; no new migration. Routes `support.grant/read/revoke` plus `platform.support.access` |
| CON-08 | Release and update center (SA-06, SA-05) | **done** — `server/internal/release/**`: signed releases by component and channel, ed25519 signature verification on publish and serve, per-tenant rollout percent with 0% halt, instant kill with fallback to the previous release, manifest endpoint for clients. Console: `apps/super_admin/lib/features/releases/**` list and halt UI wired into `ConsoleApi`. Routes `platform.release.publish/read/kill/rollout` plus `GET /v1/releases/manifest` |
| Trial → entitlement | A trial start publishes its own snapshot | **done** — `entitlement.Service.PublishForTrial` implements `trial.EntitlementPublisher`; `trial.Service.Change` calls it after a committed `start`/`restore` and logs a failure without undoing the trial. The console therefore reads a trial's limits and features from a real signed snapshot |
| Console smoke | The app's calls against the real API | **done** — `server/internal/consoleapi/smoke_integration_test.go` drives the real handlers against a migrated database in the app's order (tenant → invite → accept → branch → request → approve → plan → trial → replay) and asserts the exact JSON field names `console_api.dart` parses, plus the audit chain and its actor |
| SYN-01 | Outbox writer (OF-02, DW-09) | **done** — `packages/sync_client/lib/src/outbox/**`: `OutboxWriter` opens `BEGIN IMMEDIATE` and commits the entity upsert, device-sequence increment, hybrid-clock stamp and outbox row together, so no crash can leave half a write; base-revision mismatch, an unknown entity type and an `update` on an append-only class are refused before or inside the transaction. The class comes from `EntityRegistry.standard`, which mirrors the nine server types in `syncproc.Policy` (5 append-only, 4 review). Payload hashing is canonical JSON + SHA-256 with no new dependency. Tests in `test/outbox_writer_test.dart` (fake transactional session); executed here through a throw-away pure-Dart harness because the Flutter native-asset hook is broken on this workstation |
| SYN-02 | Push endpoint and inbox (OF-02) | **done** — `server/internal/sync/**`: `POST /v1/sync/push` validates the envelope, enforces tenant, branch, actor and active-device scope, hashes the payload and answers known operations from a durable inbox row. New operations run through `syncproc` with state rebuilt from the inbox, so a restart does not reset device sequences or entity revisions. ACCEPTED, DUPLICATE, REJECTED, CONFLICT, NEEDS_APPROVAL and RETRY are returned per operation, each with an HMAC-signed deterministic receipt. Migration `tenant/003` adds `school.sync_inbox` (RLS, branch scope, append-only, one row per operation id). Without `CAMPUSCORE_RECEIPT_SIGNING_KEY` the route returns 503, never an unsigned receipt. **Limit:** the endpoint checks tenant, branch, device and actor, but it does not apply domain effects or an entity-level permission yet; those arrive with each domain handler, which must write the projection inside the same inbox transaction |
| SYN-03 | Pull and cursors (OF-02) | **done** — `POST /v1/sync/pull` returns accepted changes in commit order, one bounded page at a time. A cursor ahead of the stream is 409 `stale_cursor`; a requested branch outside the token list is 403; a token with no branch list is tenant-wide. Migration `tenant/004` adds the accepted payload to the inbox, because a hash proves integrity, not content. The client `PullApplier` applies a page and writes `sync_cursors` in one `BEGIN IMMEDIATE` transaction; a crash leaves both at the old cursor, replay skips changes whose revision is not newer, and an out-of-order or mismatched page is refused before any SQL |
| SYN-04 | Conflict queue and Sync centre (W-03, OF-02) | **done** — `apps/campuscore/lib/features/sync/**`: the Sync centre shows queued count, oldest age, last sync, conflict count, device lease, the outbox and the review cards. Each conflict card shows the local and cloud versions with revisions and two labelled choices; neither button edits the old record, both call `resolveWithNewOperation`, which appends a new operation. An offline banner names attendance, fee collection, gate scans and marks as still working locally; a read-only lease banner names the limit. States: loading, error with retry, denied, empty, ready, offline, read-only lease, conflict, resolved and failed choice; all are covered by widget tests. **Limit:** the shell wires `UnwiredSyncCentreRepository`, so the screen is connected to the real workspace tables by `LocalSyncStore` (below) |
| SYN-04 storage | Sync centre reads the real outbox and conflict queue | **done** — `packages/sync_client/lib/src/sync_centre/local_sync_centre.dart`: `LocalSyncStore` reads `outbox` and `conflict_queue`, counts queued work, oldest age and last accepted sync, and resolves a conflict inside one transaction. `OutboxWriter.write` gained `inTransaction` so the new operation and the `conflict_queue` status commit together; the old operation row and payload are never written. The app maps it through `LocalSyncCentreRepository`; `main.dart` opens the workspace from `CAMPUSCORE_WORKSPACE_ROOT` + `CAMPUSCORE_ACTOR_ID` and otherwise shows the honest error state. **Limit:** connectivity and lease state still come from defaults until the transport and lease monitors are wired |
| SYN-05 | Campus Edge Node LAN sync (OF-05, W-02) | **done** — `server/internal/edge/**`: an append-only, fsynced journal stores every accepted operation before the response; a restart replays it, and only a torn final line is discarded. Operations are forwarded unchanged by the relay loop or `POST /v1/edge/relay`; a WAN failure leaves them queued and durable, and the cloud dedupes replays by operation id. The node signs its own deterministic receipts (`edge1` prefix) and never claims cloud acceptance. The ladder is `cloud → edge → peer → local`; HTTP forwarder and status routes included. **Limit:** devices are not yet authenticated with mTLS at the edge; the node must stay on the branch LAN until certificates land |
| SYN-07 | Outage backfill mode (W-11) | **done** — `packages/sync_client/lib/src/backfill/**`: `withBackfill` adds a reserved `backfill` object (source, original time, entry time, person, reason) to the normal operation payload, so it is hashed, stored and replayed unchanged; `LateEntryReport` reads outbox rows and lists late entries by their **real** original time with the entry time kept separate; `ReplayRateLimiter.plan` splits any number of operations into fixed-window batches and proves 10k operations stay at or below 60 per minute (167 batches, 166 minutes) without sleeping. A future original time, a missing reason or person, an unknown source and a duplicate flag are refused. **Limit:** the screen that shows late entries and the server-side rate limiter need their own prompts |
| SYN-06 | Snapshot, backup and restore (DW-08, DW-15, S-04, W-04) | **done** — `packages/sync_client/lib/src/backup/**`: `LocalBackupService` checkpoints the WAL, seals the database with AES-256-GCM under the workspace key (header authenticated as additional data), flushes and renames the restore point, and registers size and checksum in `local_backup_manifest`; `verify` restores into a scratch file, runs `integrity_check` and compares every table count; `restore` stages, verifies and swaps, refusing to overwrite a live workspace without an explicit replace and a safety snapshot; `prune` applies retention. `RestoreDrill` proves one backup restores and appends a scope-free JSON line to a drill log with RTO/RPO samples. `NewDeviceBootstrap` refuses before enrolment, checks tenant and branch scope, restores, then resumes `PullApplier` from the snapshot cursor. Server: `server/internal/backup/**` seals a tenant restore point with HMAC-SHA256 over format, manifest and payload, refuses a changed payload, count, signature or tenant, and compares target counts after restore |

| MON-01 | Ledger store in PostgreSQL (C-05) | **done** — `server/internal/ledger/pgstore.go`: `PostgresStore.Post` validates with the existing `Validate`, then writes the journal and all lines in one transaction under `ON CONFLICT (tenant_id, idempotency_key) DO NOTHING`; a retry returns the journal stored first, unchanged. The deferred `journal_balanced` trigger refuses an unbalanced entry at commit, so the database enforces balance even when the Go check is bypassed. `Balance` sums debit minus credit for one account in one branch up to an as-of time and reads the sum as decimal text, so an int64 overflow is reported, not wrapped. Each transaction is scoped to one tenant and one branch, `app.tenant_admin` is never set, and the statements filter on tenant and branch as well as RLS. The append-only triggers refuse UPDATE and DELETE. **Limit:** the store has no HTTP route yet; the command surface belongs to a later money prompt |
| MON-02 | Fee structures and voucher generation (C-01, C-02, C-03, C-07) | **done** — `server/internal/fees/fees.go` is a pure calculator: a versioned monthly `Plan` holds heads (optionally class-scoped), a sibling rule, approved concession rules with percent or fixed amounts and an optional cap, and a total discount cap. `Generate` builds one voucher per student per period; every amount is `money.Money` (integer paisa), a part month is charged by active days with half-up rounding, and discounts apply in a fixed order (sibling first, then plan order) without taking the total below zero. The voucher carries `Key` = tenant/branch/period/student. `pgstore.go` writes each voucher as one append-only `fee_ledger_entries` charge under the table's unique `(tenant_id, idempotency_key)` index; a new process that reruns the same period gets `Created: 0` and the first stored row back, unchanged. A zero-total voucher is not a charge and is counted, not written. Migration `tenant/005` adds `school.fee_voucher_lines` (RLS, branch scope, append-only) so each saved voucher keeps its heads and discounts; the charge's unique key is unchanged. `Get` reads a stored voucher from those lines, not from the plan. A charge saved before 005 has no lines: it is marked `DetailsMissing`, and `Reprint` returns `ErrDetailsMissing` instead of a blank receipt. `Save` now refuses a voucher with no heads. **Limit:** there is no HTTP route yet, and `school.fee_plans` is simpler than this model |
| MON-03 | Offline fee counter (C-04, C-06) | **done** — `apps/campuscore/lib/features/fees/**`: search a student, see open charges oldest first, take an amount and method, and save a receipt as one `finance_ledger` append-only operation. `allocateFees` applies money oldest first in integer paisa, supports a partial payment, refuses an excess unless the counter accepts an advance, and keeps the rest as an advance. The receipt idempotency key is the operation id; a repeated tap, retry or sync returns the saved receipt from `local_entities` instead of writing a second operation. The screen has loading, ready, empty, error with retry, denied, form-error and saved-receipt states, and needs no network. It is routed at `/fees`: `campusCoreRouter` injects a `FeeCounterRepository`, and without one the route shows its error state. The search row stacks below 480 px, and a 360 px shell test opens the counter in English and Urdu. Students and open charges come from `WorkspaceFeeCounterLookup`, which reads the synced `student` and `fee_voucher` rows in `local_entities` (projection contract in the file). **Limit:** the strings are English-only, and the projection has no server-side push of student or voucher rows yet |
| MON-04 | Receipt printing (S-06, T-02) | **done** — `apps/campuscore/lib/features/fees/print/**`: `ReceiptDocument` takes the tenant identity at runtime (name, Urdu name, branch, address, phone, PNG logo) and holds no school data. `ReceiptPrintPreview` renders A4, A5 and 80 mm thermal paper in English or Urdu, with the tenant name and logo, the receipt number, the lines, the total, the advance, and a small "Powered by CampusCore" line. Each page sits in a `RepaintBoundary`, so `ReceiptPrintService` captures it and `buildReceiptPdf` writes a real PDF 1.4 page with the image stream (alpha becomes an `SMask`). `SystemReceiptSpooler` sends the file with the Windows print verb through PowerShell, or with `lp` on macOS and Linux. `ReceiptNumberBlock` gives each device a branch-scoped block; the allocator issues numbers in order, refuses an exhausted block, and saves the advanced block before printing. Three goldens and 19 print tests pass. The counter now has a print path: `ReceiptPrintDialog` previews the page with a paper and language choice and either prints it or adds it to `ReceiptPrintQueue`; `PrintQueueScreen` lists waiting, printed and failed jobs with print-again and remove, and `WorkspaceReceiptPrintQueue` stores the captured PNG in the new `receipt_print_job` table. Numbers come from the signed `receipt_blocks` row through `WorkspaceReceiptNumberIssuer`; without a block, printing stops with an honest message. **Limit:** the PDF page is one image, not selectable text, because the project has no bundled Urdu font; the spooler is tested with a fake runner, not on a physical printer; the tenant letterhead reads `workspace_meta` keys that the setup flow does not write yet, so the print action stays hidden on a workspace without a tenant name. **Review (2026-12-13):** the letterhead is now written by the setup screen through `TenantIdentityStore`, so the print action appears after a save without a restart; the dialog's two print actions share one error path; a retried print of the same receipt reuses its number instead of spending a second one; an exhausted number block is skipped in favour of an older open one; and a failed queue write can no longer hide the printer reason |
| MON-05 | Reversals and corrections (C-05) | **done** — `server/internal/fees/reversal.go` plans the mirror: a negative compensating entry that points at the original through `ReversesEntryID`, so nothing is edited or deleted. It refuses an empty reason, a zero or unknown original, a reversal of a reversal, and an amount above the branch policy limit without a second approver; the approver may not be the cashier. `reversal_store.go` adds `ReversalService` and the Postgres write: the original is read inside the tenant and branch, the new row is appended under `reversal/<original key>`, and a replay under the same key returns the stored reversal with `Created: false` instead of a second row. `http.go` serves `POST /v1/fees/vouchers`, `GET /v1/fees/vouchers`, `GET /v1/fees/vouchers/{branchId}/{period}/{studentId}` and `POST /v1/fees/reversals`; the tenant comes from the token, the branch from the token's branch list, and the approval limit from `CAMPUSCORE_REVERSAL_APPROVAL_LIMIT_MINOR`, never from the body. A replay returns `Idempotent-Replayed: true`. A missing reversal service answers 503. The fee counter now offers "Reverse this receipt": it appends one negative `finance_ledger` operation under `fee_reversal_<receipt key>` with a reason, never edits the receipt, and returns the saved reversal on a repeat. Verified: 15 route/policy unit tests, 2 PostgreSQL integration tests (`TestPostgresReversalMirrorsAndReplays`, `TestPostgresReversalApprovalLimit`), and 8 app tests pass. Step 3 is closed by the reversal history: `fees/reversal/reversal_history.dart` pairs each compensating entry with its original receipt from `local_entities`, and the screen opens the unchanged original in a dialog. The counter refuses an approver who is the cashier before any queue write, and the server keeps the authoritative limit. Both acceptance items hold: no edit or delete path exists for a receipt or ledger entry (the tenant triggers reject one), and the approver cannot be the cashier |
| MON-06 | Daily closing and cashier handover (C-08, C-32) | **done** — the server opens a day (`POST /v1/cash/days`), links each cash payment to it (migration `009`), sums the shift's cash, and stores the slip and the receipt (`POST /v1/cash/handovers`, `.../receive`). `close.go` decides one close: `total = opening + cash in − approved expenses`, variance `= counted − total`, a non-zero variance needs a reason, the receiver cannot be the cashier who closes, and an `accepted` outcome cannot hide a difference. Only the day's collector may close it. Expected cash is the ledger's cash for the day, never the device's figure; a client figure is compared, not trusted. `tenant/007` refuses a back-dated receipt on a closed day (branch date), `tenant/010` adds the `cash.reopen` correction path and branch-timezone dates, `tenant/011` persists a verified second-principal approver and the expense caps, and `tenant/012` makes the approver check independent of branch RLS and fixes the expense-cap function; `tenant/013` stores expense photo evidence, enforces reopen dual control on the audit event and opens a read-only history for `cash.history`. **Built on the device:** the close screen at `/cash` shows the ledger cash and unlinked cash, records drawer expenses with categories, caps, photo rule and a second-person approval, closes with a one-time verification code, offers a reopen with a reason, and checks a printed slip code; an offline queue keeps one key per close. The collector's inbox lists slips, takes the count and the printed code, and requires a reason for a difference. A photo-requiring category takes a photo from the camera or the file picker, uploads it, and sends the returned file id; the server still refuses a missing photo. A reopen names a second person, which the policy `DualControl` signal requires and the audit trigger repeats. A supervisor screen lists the branch's pending expenses and decides them away from the cashier's day. A read-only history lists closed and disputed days with their variance and receipt approver for an auditor. Shell permissions gate the reopen, count, approval and history controls, and the cash route builds one `CashPermissions` value from the real wire codes. **Verified:** 14 widget tests including 360 px and 1440 px, Go unit tests, and the PostgreSQL integration suite with 18 migrations, including a reopen refused when the actor approves it |
| MON-07 | Cashier day close and one-click handover (CD-01..CD-05, CD-07, CD-08) | **done** — the commands MON-07 asks for are the ones MON-06 built, in `server/internal/fees`: `POST /v1/cash/handovers` (close), `.../receive`, `.../expenses` and `.../decision`, each with an idempotency key and the `cash.close` or `cash.receive` permission. The collector desk is `apps/campuscore/lib/features/cash/cash_close_screen.dart` and the inbox is `handover_inbox_screen.dart`, because MON-06 put them under `features/cash/`. MON-07 added what the prototype showed and the desk lacked: amount chips (50, 100, 150, 300, 500), and a close summary (`float + ledger cash − counted expenses = to hand over`) before the one-tap close. **Follow-up fix:** a queued offline expense no longer blocks the close; pressing close queues the close behind the expense, the flush sends queued expenses before queued closes, and a close waits if an expense still waits. When the expense list fails to load the summary marks the hand-over **Incomplete** instead of showing a figure as if there were no expenses. A second close for the same counter and date is not queued twice. All four acceptance items hold: the total matches to the paisa; two quick taps send one key so the server keeps one slip; the closer cannot receive and a difference needs a reason; a late expense is refused with `ErrDayNotOpen`. **Verified:** Go tests, PostgreSQL integration (`TestPostgresCloseSumsTheShiftCashAndReplays` now also refuses a late expense) and **25 widget tests** pass. The screens were not opened in a desktop window |
| MON-08 | Quick collect counter and void approvals (C-34, C-35) | **done** — `apps/campuscore/lib/features/fees/quick/**`: the quick counter searches or scans, offers exact amount chips (oldest instalment, full balance, tuition only, part payment), takes the method or a split across cash and a wallet, shows cash tendered and change, collects through the offline outbox, prints when a printer bundle exists, and keeps recent receipts with reprint and a live tally by method. Keyboard: F focuses search, Enter searches and picks the only student, Enter on the page collects, Tab walks the chips and fields; the Enter path can be typed holding no mouse. An optional void request opens from a saved receipt. The void flow has a request with a reason, a second person's approve/reject, a mirrored reversal entry and never an edit, a full trail, per-user counts, reason chart, anomaly flag for many approved voids by one user, CSV export, and an Owner-only approval policy. `server/internal/fees/void*.go`: `VoidService` implements the three steps against any ledger; approval calls `PlanReversal` and `InsertReversal` so the original row stays unchanged; the owner-only flag and the anomaly threshold are server policy (`CAMPUSCORE_VOID_OWNER_APPROVAL_ONLY`); `AuditVoidStore` keeps the request and decision as append-only `tenant_audit_events` rows, so no new table is needed; routes are `POST /v1/fees/voids/requests`, `POST /v1/fees/voids/decisions` and `GET /v1/fees/voids` (request trail plus report). **Verified:** Go void policy/route tests and PostgreSQL integration (`TestPostgresVoidRequestsAppendReversalAndAuditTrail`; `integration.sh` exit 0), `flutter test test/fees/quick_collect_test.dart` **12 pass**, and the whole app suite is **177 pass, 0 fail**. **HTTP wiring:** the workspace opens `HttpFeeVoidRepository` with the device bearer token and branch when a token and server address exist; the real actor id (`CAMPUSCORE_ACTOR_ID`) and app roles reach the quick and void screens through the shell; the trail reply carries the server policy (`ownerApprovalOnly`, `flagThreshold`, `windowDays`) so the client guard mirrors the server; without a configured void repository the void actions stay hidden. The OpenAPI contract now lists 53 paths and 26 schemas, including the three void routes. **Review:** removed the redundant `requestVoid` idempotency key parameter and the unused local fallback class, removed the inconsistent receipt-reference override so HTTP rows always show the receipt key, fixed a misplaced doc comment, made the report carry `ownerApprovalOnly`, and showed a specific waiting reason for owner-only or self-approval cases. **Limit:** the prompt's usability acceptance item (counter flow measured under ten seconds in a real usability test) is still open; no desktop screen was opened |
| MON-01 route | Ledger HTTP surface | **done** — `server/internal/ledger/http.go`: `POST /v1/ledger/journals`, `GET /v1/ledger/journals/{journalId}` and `GET /v1/ledger/balance`. The tenant comes from the token and the branch from the token's branch list; permissions are `ledger.post` and `ledger.read`. An unbalanced journal is 409, an unknown account 400, an overflow 422 and an unordered/unknown reversal 409; the routes are mounted only when a database URL is set. The fee and ledger permission defaults are documented in `ROLES_AND_PERMISSIONS.md` and expanded by `identity.TenantRolePermissions` (accountant, fee_cashier, principal, auditor) |

| DAY-01 | Student 360 and families (B-01..B-04) | **done** — migration `tenant/016` adds the Urdu name, placement, guardian rights and identity-review table with RLS and immutable decisions; `server/internal/students` has the service, memory store, PostgreSQL store and seven HTTP routes mounted from `cmd/api`; `apps/campuscore` has `HttpStudentRepository`, the `/students` directory and `/students/:studentId` Student 360 route. Student 360 hides write and decision controls for read-only roles, and the decision route refuses a review that does not belong to the student in the path. Verified by Go tests, PostgreSQL integration run (21 migrations at the time), and the Flutter suite; no desktop screen was opened |

| FAM-20 | Multi-branch operations (MB-01, MB-03, MB-05, MB-07) | **done** — migration `tenant/043_multi_branch.sql` adds `school.multi_branch_state` (tenant-scoped RLS, optimistic version); `server/internal/multi-branch` provides the group dashboard with stale branches marked and excluded from live totals, student transfers with two approvals, paired ledger entries, moved student history and a reversal window, inter-branch ledger with netted balances and consolidated eliminations, and group fee structures with locked heads and effective-dated branch overrides. Routes `/v1/multi-branch` require `multibranch.read`, `multibranch.write` or `multibranch.approve` and group scope; `apps/campuscore` adds `/multi-branch` with all six states, offline T2 queue and English/Urdu strings. Verified by Go unit/HTTP tests, Flutter widget tests and catalogue validators; PostgreSQL checks recorded in `VERIFICATION.md` |

## 6. Decisions taken

| Date | Decision | Reason |
|---|---|---|
| 2026-12-10 | **Temporary:** Dart floor `>=3.13.0` in the six pubspecs | Only Flutter 3.47.7/Dart 3.13.5 exists here and 3.50 could not be downloaded. **Restore `>=3.14.0` when Flutter 3.50 is installed.** |
| 2026-12-10 | Migration runner in bash + `psql`, not a Postgres driver | No Python driver is installable here (`pip` broken) and the Go path cannot run tests; `psql` exists in the runtime image and in CI |
| 2026-12-10 | Migrations are immutable; a changed file aborts with exit 2 | History that can be edited silently is not an audit trail. Fix forward, document rollback in `database/platform/MIGRATIONS.md` |
| 2026-12-10 | `run.sh` selects its Python interpreter (`PYTHON`) and prints a visible SKIP | Windows' `python3` is a stub; a silent skip would hide missing coverage |
| 2026-12-10 | Status colours live in a `CampusCoreSemantic` theme extension | Hardcoded light hex values broke dark mode and bypassed the contrast gate |
| 2026-12-10 | Shell permission codes are provisional (`dashboard.read` style) | DAT-05 owns the real engine; the convention matches documented codes such as `cash.close` |
| 2026-12-10 | Module routes render an honest "built later" empty state | No simulated school data in a client project |
| 2026-12-11 | `server/go.mod` `go` directive raised 1.22 → 1.26.0 | `go mod tidy` requires it for the pinned x/crypto and x/text; without it the module refuses to build on the pinned Go 1.27.4 |
| 2026-12-11 | Go suites are executed in a `golang:1.27` container on this workstation | Windows Application Control blocks every freshly compiled binary, including test executables; the container is the only local way to see tests actually pass |
| 2026-12-11 | Money literals are strict: no surrounding space, no leading `+` | A ledger that silently trims input hides the difference between what a cashier typed and what was posted |
| 2026-12-11 | Anonymous request = 401, authenticated without tenant = 403 | Aligns `httpx` with HTTP semantics; both denial paths are now covered by the same test |
| 2026-12-11 | `platform/002_tenant_admin_invites.sql` is owned by CON-02 | The invite table is the invitation feature's own schema, added through the checksum runner with a rollback row in `MIGRATIONS.md` |
| 2026-12-11 | Platform tokens carry a platform role claim and may omit `tenant_id` | The Super Admin console is not inside a school; every tenant token still requires a tenant claim, and a missing one is rejected exactly as before |
| 2026-12-11 | Branch quota comes from `platform.tenant_entitlements` (`branches`/`branch_quota`, `{"limit": n}`) | One source of truth with billing; an absent or malformed value falls back to one branch, never to unlimited |
| 2026-12-11 | Console routes mount only when `CAMPUSCORE_DATABASE_URL` (or `DATABASE_URL`) **and** `CAMPUSCORE_INVITE_ACCEPT_URL` are set | No half-wired API: without a database the routes are absent, and without an accept URL an invitation could not be redeemed |
| 2026-12-11 | Email uses a generic HTTP sender (Resend-compatible `/emails` shape) with no vendor SDK | Keeps the Go module dependency-free; a relay or another provider with the same shape is a config change |
| 2026-12-12 | A duplicate ledger idempotency key returns the first stored journal, not an error | A retried cashier command must be safe to repeat; the database keeps one row and the caller gets the same id and time |
| 2026-12-12 | Fee vouchers persist as `fee_ledger_entries` charges, not in `invoices` | The fee ledger is already append-only, money-correct and has a unique `(tenant_id, idempotency_key)` index; invoices have no period or student uniqueness |
| 2026-12-12 | The fee calculator is pure; only the database decides duplicates | Two idempotency layers drift apart; the unique index is the one that survives a restart and a second process |
| 2026-12-12 | The ledger store scopes each transaction to one tenant and one branch and never sets `app.tenant_admin` | The branch policy must filter every row; a store that can claim admin hides scope bugs, so tenant and branch are also written into the SQL predicates |
| 2026-12-11 | Authorization reads the token's `permissions` claim, not role names | `super_admin` is expanded to `*` at verification time; a platform role without the route's permission is denied. A route missing from the map fails closed so a new handler cannot ship unguarded |
| 2026-12-11 | The trial's allowed-action list is advisory | `Actions(state)` only hides impossible buttons; the state machine in `trial.go` still validates every transition, and the screen never decides |
| 2026-12-11 | `end` is stored as `lock` and `cancel_purge` as `restore` in `platform.trial_events` | The table's check constraint predates the API vocabulary; the exact transition is preserved in `before_json`/`after_json`, which the replay path returns |
| 2026-12-11 | Entitlement snapshots are HMAC-signed; no unsigned snapshot is ever stored | `platform.entitlement_snapshots` requires a key id and signature. Without `CAMPUSCORE_ENTITLEMENT_SIGNING_KEY` publishing returns 503 while reading and simulation keep working — the API never pretends a plan was applied |
| 2026-12-11 | A role expands into permissions only when the token lists none | The identity provider may send an explicit set (a scoped grant); otherwise the canonical role table fills it, so roles do not need to enumerate permissions and cannot exceed the table |
| 2026-12-11 | Cap 0 means "none granted", never unlimited | A typo in a plan cannot silently become an unlimited plan; the cap check names the resource and the limit |
| 2026-12-11 | The console talks to the API through `ConsoleTransport`, not `http` | `dart:io` needs no new dependency and a fake transport covers the mapping; screens keep depending only on repository interfaces |
| 2026-12-11 | Actor subjects are resolved to `platform.platform_users.id` inside the writing statement | `assigned_by`, `decided_by`, `created_by_platform_user_id` and the trial event actor all reference that table; a subject that is not an active operator is refused rather than failing on a foreign key |
| 2026-12-11 | A device row carries its branch, and a trigger keeps branch and tenant aligned | The foreign key alone would let a device point at another tenant's branch; lease branch scope is only trustworthy if the binding is enforced in the database |
| 2026-12-11 | Lease signing is ed25519 behind `CAMPUSCORE_LEASE_SIGNING_KEY`; no key means 503 | Enrolment and reads keep working without it, but the API never issues an unsigned lease |
| 2026-12-11 | The lease carries a server time anchor and zero grace days | Rollback detection needs a trusted instant; grace belongs to the trial policy, not to every lease, so a device cannot stretch its offline window |
| 2026-12-11 | The trial publishes its snapshot through an interface implemented by `entitlement` | Keeps `trial` free of an entitlement dependency, and a signing outage cannot roll back a committed state change |
| 2026-12-11 | The console contract is proven by a PostgreSQL smoke test, not mocks | Only the real stores and handlers catch the subject-to-operator-id and JSON-shape mismatches the Dart client would hit |
| 2026-12-11 | `tenants.created_by_platform_user_id` and `audit_events.actor_platform_user_id` resolve the token subject by subquery | Same rule as the other actor columns: the token carries the identity provider's subject, the column needs the operator row, and an unknown subject leaves it NULL instead of failing the write |

## 7. Files created or changed in this session

**FND-01..04** — see the previous log entry below for the full list (records, ui_kit theme
and components, l10n generation and gates, app shell, routing, permissions, sync chip).

**FND-05, DAT-01, DAT-02**

* `.github/workflows/ci.yml` (new) — jobs: design, catalogue, idcard, go (race), database
  with a PostgreSQL 18.7 service, flutter (3.50.0 pin). Every third-party action pinned by
  commit SHA; generated-file drift fails the build.
* `database/platform/migrate.sh` (new) — checksum-recording migration runner.
* `database/platform/MIGRATIONS.md` (new) — immutability rule, rollback notes per
  migration.
* `database/tests/migration_tests.sh` (new) — idempotency and checksum-abort acceptance.
* `database/tests/run.sh` — migrations now go through the runner; added migration tests;
  selectable Python interpreter with a visible skip.
* `database/tests/tenant_platform_tests.sql` — three cross-tenant checks (read, update,
  delete) for DAT-02.
* `.gitignore` — `.cache/`.

**FND-06**

* `infra/windows/campuscore.iss` (new) — Inno Setup script: app + optional Edge Node
  service task, desktop icon, post-install launch; no certificate, no tenant identity.
* `infra/windows/build.ps1` (new) — Flutter Windows release, Go Edge Node, ISCC compile;
  reports `RESULT: UNSIGNED BUILD, NO INSTALLER (ISCC missing)` when ISCC is absent.
* `infra/windows/install-edge-node.ps1` (new) — idempotent service register/update/
  status/uninstall with administrator check and failure recovery.
* `infra/windows/README.md` (new) — verified vs not, open qualification items.
* `apps/campuscore/windows/**` (new, deviation) — standard Flutter Windows runner scaffold

**DAT-03**

* `packages/sync_client/lib/src/db/workspace_paths.dart` — DW-02 folder layout (data, media,
  backups, exports, id-cards, logs, updates) with `ensureLayout`/`isComplete`.
* `packages/sync_client/lib/src/db/secure_key_store.dart` — `SecureKeyStore` contract plus
  `OsSecureKeyStore` (flutter_secure_storage) and `InMemoryKeyStore` (tests).
* `packages/sync_client/lib/src/db/workspace_schema_sql.dart` — embedded copy of
  `database/local/001_device_workspace.sql`.
* `packages/sync_client/lib/src/db/workspace_database.dart` — key-gated open, schema run on
  first open, `canOpen`, `isSqlCipherAvailable`.
* `packages/sync_client/test/{workspace_paths,secure_key_store,workspace_database}_test.dart`.
* `packages/sync_client/pubspec.yaml` — added sqlite3, flutter_secure_storage, path.

**DAT-04**

* `server/internal/identity/identity.go` — `OIDCAuthenticator` implementing `httpx.Authenticator`, bearer extraction, claim validation, tenant/branch extraction.
* `server/internal/identity/jwt.go` — JWT parse + RS256/ES256 verification (stdlib crypto).
* `server/internal/identity/jwks.go` — JWKS fetch, cache with TTL, key rotation on unknown kid, static source for tests.
* `server/internal/identity/tenant_context.go` — `TenantScope`, `TenantContextSetter`, `TenantMiddleware` for RLS.
* `server/internal/identity/identity_test.go` — table tests for token cases + scope.
* `server/cmd/api/main.go` — authenticator wired from `CAMPUSCORE_OIDC_ISSUER`/`_AUDIENCE`.

**DAT-05**

* `server/internal/policy/policy.go` — `Decide`, `CanGrant`, `CapByPlan`, high-risk set, feature gating.
* `server/internal/policy/policy_test.go` — table + property tests.

**DAT-06**

* `server/internal/audit/store.go` — `Store` interface, `PostgresStore` (pgx stdlib), append/list/verify.
* `server/go.mod` / `go.sum` — added pgx v3 + transitive deps.

**DAT-07 (partial)**

* `packages/private_vault/pubspec.yaml` — pure Dart package, `cryptography` dep.
* `packages/private_vault/lib/src/vault_crypto.dart` — PBKDF2 (100k iters) + AES-256-GCM, key check, salt.
* `packages/private_vault/lib/src/vault_entry.dart` — typed entry model + JSON envelope.
* `packages/private_vault/test/roundtrip_test.dart` — 4 tests PASS.
* `server/internal/vault/vault.go` — ciphertext-only store, RLS via app.user_id.

**CON-01**

* `server/internal/tenant/tenant.go` — `Tenant`, `Store`, `PostgresStore`, `Service` with permission gate + audit.
* `apps/super_admin/lib/features/tenants/tenant_repository.dart` — repository contract.
* `apps/super_admin/lib/features/tenants/tenants_screen.dart` — screen with states.
  generated with `flutter create --platforms=windows` then copied in; `main.cpp` window
  title set to "CampusCore" and default size 1440x900 (large breakpoint). This is outside
  FND-06's file list but required for any desktop build to exist.

**SYN-05**

* `server/internal/edge/store.go` — append-only journal, durable accept, replay, pending queue, durable cloud ack.
* `server/internal/edge/edge.go` — push service, relay, degraded-mode ladder, edge receipts.
* `server/internal/edge/forwarder.go` — HTTP forwarder to the cloud push route.
* `server/internal/edge/http.go` — `/v1/edge/push`, `/v1/edge/relay`, `/v1/edge/status`.
* `server/internal/edge/edge_test.go` — durability across restart, relay failure injection, applied-once via edge or cloud, ladder, torn journal line, routes.
* `server/cmd/edge/main.go` — deviation: mounts the routes, store path and relay loop; reports the ladder in `/v1/meta`.

**SYN-04**

* `apps/campuscore/lib/features/sync/sync_centre_models.dart` — snapshot, outbox entry, conflict, resolution, repository contract, denied exception and the honest unwired repository.
* `apps/campuscore/lib/features/sync/sync_centre_screen.dart` — screen, KPI cards, conflict cards, outbox, banners and all states.
* `apps/campuscore/test/sync_centre_test.dart` — 10 widget tests covering every state and both conflict choices.
* `apps/campuscore/lib/shell/routing.dart`, `apps/campuscore/lib/shell/permissions.dart` — deviation: `/sync` route, destination and `sync.read` permission.
* `packages/l10n/lib/l10n/app_en.arb`, `app_ur.arb` — deviation: 38 sync strings in both locales, generated through `flutter gen-l10n`.

**SYN-03**

* `server/internal/sync/pull.go` — pull route and service, scope and cursor rules.
* `server/internal/sync/pull_test.go` — paging, scope, rejected rows, stale cursor, validation.
* `server/internal/sync/store.go`, `store_postgres.go` — pull query, max commit, payload on the record.
* `server/internal/sync/store_integration_test.go` — real payload, branch filter, max commit.
* `database/tenant/004_sync_payload.sql` — `payload_json` on the inbox.
* `packages/sync_client/lib/src/pull/pull_client.dart`, `pull.dart` — transport contract, page parser, transactional cursor applier.
* `packages/sync_client/lib/campuscore_sync_client.dart` — exports pull.
* `packages/sync_client/test/pull_applier_test.dart`, `test/support/fake_sql_session.dart` — cursor support and failure hook.
* `contracts/openapi.yaml` — pull request/response schemas.

**SYN-02**

* `server/internal/sync/store.go` — record, `Store` contract, in-memory transactional store.
* `server/internal/sync/store_postgres.go` — inbox persistence with tenant context, per-tenant advisory lock, recall, and state rebuilt from accepted rows.
* `server/internal/sync/http.go` — `POST /v1/sync/push`, validation, scope checks, conflict outcome, HMAC receipts, 503 without a key.
* `server/internal/sync/http_test.go`, `store_integration_test.go` (integration tag).
* `server/internal/syncproc/syncproc.go` — `State`, `Key`, `NewFromState`; test in `syncproc_test.go`.
* `server/cmd/api/main.go` — mounts the route from `CAMPUSCORE_DATABASE_URL` and `CAMPUSCORE_RECEIPT_SIGNING_KEY`.
* `database/tenant/003_sync_inbox.sql`, `database/tests/sync_inbox_tests.sql`, `database/tests/run.sh`.
* `contracts/openapi.yaml` — `deviceSequence` and `NEEDS_APPROVAL`.
* `server/scripts/integration.sh`, `.env.example`, `database/platform/MIGRATIONS.md`.

**SYN-01 and the token/workspace repairs**

* `tools/build_tokens.py` — `_dart_ident` keeps an existing camelCase tail.
* `packages/ui_kit/lib/src/tokens.g.dart` — regenerated (`CcLayout.sidebarCollapsed`, `contentMax`, `touchMin`, `touchPreferred`); `design/tokens.css` unchanged.
* `packages/sync_client/lib/src/db/workspace_database.dart` — fixed the `select` return type.
* `packages/sync_client/lib/src/outbox/sync_class.dart`, `canonical_json.dart`, `outbox_writer.dart`, `outbox.dart` (new).
* `packages/sync_client/lib/campuscore_sync_client.dart` — exports the outbox library.
* `packages/sync_client/test/outbox_writer_test.dart`, `test/canonical_json_test.dart`, `test/support/fake_sql_session.dart` (new).

**CON-06, trial publishing, console smoke**

* `database/platform/006_device_branch_binding.sql` — device `branch_id`, tenant/branch
  index and a trigger that refuses a branch from another tenant.
* `server/internal/device/device.go` — `Service.Enrol/IssueLease/Revoke`, the `Store`
  contract and `LeaseRecord`.
* `server/internal/device/store_memory.go`, `store_postgres.go` — in-memory store for tests;
  Postgres enrolment with a unique fingerprint, revocation and epoch in one transaction,
  and lease append under a per-device advisory lock.
* `server/internal/device/http.go` — `platform.device.read/enrol/lease/revoke` routes.
* `server/internal/device/device_test.go` — 5 tests: enrolment rules, lease binding and
  clone/tenant/clock checks, revocation epoch, missing snapshot or key, route flow.
* `server/internal/device/device_integration_test.go` — enrolment, durable lease, clone
  refusal, revocation against a real database.
* `server/internal/entitlement/trial.go` — `PublishForTrial` adapter.
* `server/internal/trial/store.go` — `EntitlementPublisher` hook after a committed
  `start`/`restore`; failures are logged only. Two new tests.
* `server/internal/consoleapi/smoke_integration_test.go` — the console's call sequence
  against real handlers, stores and schema; asserts the JSON the Dart client parses, the
  trial-published snapshot and the audit chain.
* `server/cmd/api/main.go` — device routes, lease key decoding, trial→entitlement wiring.
* `server/internal/tenant/tenant.go`, `server/internal/audit/store.go` — `created_by` and
  the audit actor resolve the token subject to the operator row.
* `server/scripts/integration.sh` — device and console smoke suites. `.env.example` — lease
  key settings. `contracts/openapi.yaml` — 4 device paths, `Device`/`DeviceLease` schemas,
  trial `mode`/`actions`/`events`.

## 8. Open blockers

1. Application Control policy blocks Go test binaries → run `go test -race` in CI (FND-05
   now provides it) or add a build-cache exclusion.
2. ~~No Flutter 3.50 SDK~~ Resolved 2026-12-12: Flutter 3.50.0 / Dart 3.14.0 is staged
   at `.fvm/flutter_sdk`. The Dart floor stays `>=3.13.0` so the system SDK can still open
   the packages; tests that need native assets must use the pinned SDK.
3. `uharfbuzz` / `numpy` missing and `pip` broken → repair pip, then brand and PDF gates.
4. `go test -race` needs cgo → install a C toolchain locally.
5. **Inno Setup 6 is now installed** (winget, 6.7.3) at
   `%LOCALAPPDATA%\Programs\Inno Setup 6\ISCC.exe`; `build.ps1` finds it via the new candidate
   path. ISCC compiles a probe installer successfully (`Successful compile`). The real
   installer still cannot be produced because the Flutter Windows build is blocked (item 6).
6. **Windows SDK 10.0.28000.0 on this workstation is missing the Universal CRT headers** (`corecrt.h`, `winapifamily.h`, `stdlib.h`) → `flutter build windows` fails with C1083. Complete SDK versions present (10.0.26100.0 etc.) but the VS generator defaults to the broken "latest". A complete SDK install or a repaired Windows SDK is needed before the desktop build can be verified; CI on a clean image is the reliable path. `windows/CMakeLists.txt` keeps the generated scaffold untouched.

## 9. Session log

### 2026-12-16 (BRD-01 review, persistence and BRD-02 runtime brand)

**BRD-01 review and wiring.** Tightened the contrast gate to the two pairs used
by `tools/build_tokens.py` (`text.brand on bg.surface` and `text.inverse on
bg.brand`, 4.5:1), added a test that reads `design/tokens.json` to catch drift,
and made rollback record its actor. Added `server/internal/brand/postgres_store.go`
with append-only versions and activations under tenant context and an advisory
lock, migration `tenant/023_brand_versions.sql` with RLS and no update/delete/
truncate, and an integration test for restart, rollback actor and tenant
isolation. Mounted the routes in `cmd/api/main.go`, added `./internal/brand` to
`server/scripts/integration.sh` (with the repo mounted so the token test runs),
and documented all four routes and five schemas in `contracts/openapi.yaml`
(**74 paths, 68 schemas**). Store validation errors no longer turn into 503,
length limits count Unicode code points, and request bodies use
`http.MaxBytesReader`. The app now routes `/settings` to the brand studio behind
`settings.write`, and `WorkspaceServices` builds `HttpBrandingRepository`.

**BRD-02 runtime brand.** Added `packages/ui_kit/lib/src/brand/`:
`tenant_brand.dart` (model, cache contract, memory cache, loader and binding
resolver) and `brand_theme.dart` (shared contrast math, theme scheme with
platform fallback, and `TenantBrandScope`). Added
`WorkspaceTenantBrandCache` over `workspace_meta`, `WorkspaceBrandingRepository`
(updates cache and notifier after publish/rollback), and bootstrap wiring that
seeds `tenantBrand` from the cache before the first frame. The shell title,
theme, receipts (name, footer, rule colour) and ID Studio canvas/bindings read
the active version. Removed the literal example school names from setup, and
added a production search test plus ID template binding test. No online logo
image loading was added; the brand logo stays a reference string in this scope.

**Verified.** `go vet ./internal/brand ./cmd/api` pass; `go test ./internal/brand`
passes; `server/scripts/integration.sh` exits 0 with **28 migrations** and
`TestPostgresBrandSurvivesRestartAndRollback` plus the token test pass; the four
PostgreSQL check files pass **115 checks, 0 failures**; `flutter test` in `ui_kit`
(brand, token guard, theme) **24 pass**; targeted app tests (branding, idstudio,
shell, receipt print) **42 pass**; targeted analyze reports only info-level
`material.dart` notices. No desktop screen was opened or visually reviewed. Full
Flutter suite was not rerun. Next prompt after BRD-02: not started.

### 2026-12-16 (BRD-01 brand version and contrast gate)

**Brand versions and contrast gate.** Added only the BRD-01 paths plus tests:
- `server/internal/brand/`: `contrast.go` (WCAG sRGB luminance, ratio, 4.5:1
  text threshold as in `tools/build_tokens.py`, platform chrome constants),
  `brand.go` (version model, validation, publish/list/active/rollback service),
  `memory_store.go` (per-tenant append-only versions with active pointer),
  `http.go` (tenant-scoped `/v1/brand/active`, `/v1/brand/versions`,
  `/v1/brand/rollback` with `settings.read`/`settings.write`; contrast refusal
  returns 422 `brand_contrast_failed` with ratio and report).
- `apps/campuscore/lib/features/branding/`: `branding_models.dart`,
  `branding_contrast.dart` (Dart mirror of the WCAG gate using platform tokens),
  `branding_repository.dart` (interface, honest unavailable source, HTTPS
  repository) and `branding_screen.dart` (studio form, contrast note with ratio,
  live preview, publish, version list, rollback). Only the preview card uses the
  tenant colour; platform chrome keeps the app theme.
- Tests: `server/internal/brand/brand_test.go`, `http_test.go`,
  `apps/campuscore/test/branding/branding_contrast_test.dart`,
  `branding_screen_test.dart`.

**Verified.** `go test ./... -count=1` and `go vet ./internal/brand` pass in
`golang:1.27`; `flutter test test/branding`: **8 pass**; targeted analyze has
only info-level `material.dart` notices. Brand routes are not mounted in
`cmd/api`, OpenAPI is not updated, and the store is in-memory because BRD-01
allows only the brand and branding folders. No desktop screen was opened or
visually reviewed. Next prompt: BRD-02.

### 2026-12-16 (IDC-05 photo pipeline and text fitting)

**Text fit and photo pipeline.** Added only the IDC-05 paths:
- `packages/id_card_engine/src/fit.js`: deterministic `fitText` shrinks a single
  line to a floor (default 5 pt), then wraps at the floor, then returns overflow
  warnings. It never truncates and never adds an ellipsis; every word stays in
  `lines`. It reports LTR/RTL/mixed text and first-strong base direction, uses
  2.0 line height for Urdu/Nastaliq and 1.2 for Latin, and estimates width with a
  fixed width table (diacritics zero-width).
- `apps/campuscore/lib/features/idstudio/photo/photo_pipeline.dart`:
  face-centred aspect crop clamped inside the source, 300 dpi window resolution
  check that blocks low-resolution photos and never upscales, brightness/blur
  checks on sampled RGBA pixels, and a guardian-consent block.
- `apps/campuscore/lib/features/idstudio/photo/photo_processor.dart`: decodes a
  local photo with `dart:ui`, crops and face-centres it, downscales to the 300 dpi
  photo window (or keeps the source crop when too small), and re-encodes PNG.
- Tests: `packages/id_card_engine/test/fit.test.js` (9 tests) and
  `apps/campuscore/test/idstudio/photo/photo_pipeline_test.dart` (11 tests).

**Verified.** `cd packages/id_card_engine && node --test`: **24 pass**;
`flutter test test/idstudio/photo/photo_pipeline_test.dart`: **11 pass**;
targeted `flutter analyze lib/features/idstudio/photo test/idstudio/photo` clean.
Face bounds come from the capture guide or face detector; no camera screen or
face detector library was added because IDC-05 allows only the listed files.
No desktop screen was opened. Next prompt: BRD-01.

### 2026-12-16 (IDC-04 batch print and imposition)

**Print module.** Added `apps/campuscore/lib/features/idstudio/print/**`
only:
- `imposition.dart`: Dart port of `packages/id_card_engine/src/imposition.js`
  for A4/Letter with 2x4 landscape CR80 packing, exact bleed/trim coordinates,
  crop marks around each card, overlap-safe validation, and a single-card PVC
  printer layout (`imposePvc`) with no sheet crop marks.
- `duplex.dart`: long-edge and short-edge back-sheet mirroring,
  `imposeDuplex`, and numbered `buildDuplexAlignmentTestPage` sheets where
  every back slot aligns with its front slot.
- `print_preflight.dart`: runs template preflight, printable-area checks,
  trim/bleed containment, pairwise overlap checks, crop-mark bounds and duplex
  alignment before printing; reports block printing through `valid`/`canPrint`.
- `print_sheet_preview.dart`: draws sheet cards, trim/bleed boxes and crop marks
  and provides a front/back duplex preview widget.

**Verified.** `flutter test test/idstudio/print/imposition_test.dart`:
**14 pass** (A4/Letter/PVC imposition, zero/invalid inputs, no overlap, crop
marks, long/short duplex mirroring, alignment test page, preflight refusal,
sheet preview). Targeted analyze has only info-level `material.dart` notices.
No printer service is wired because IDC-04 allows only the `print/` folder.
No desktop screen was opened. Next prompt: IDC-05.

### 2026-12-16 (IDC-03 ID Studio designer)

**ID Studio module.** Added `apps/campuscore/lib/features/idstudio/**` only:
`idstudio_models.dart` (schema-2 template model, starter student/staff
landscape/portrait layouts), `idstudio_preflight.dart` (local JSON-schema
validator for `contracts/id-card-template.schema.json` plus the same geometry,
QR privacy and custom-field rules as `packages/id_card_engine`),
`idstudio_store.dart` (append-only versioned in-memory store and undo/redo
history), `idstudio_canvas.dart` (bleed/trim/safe guides, field samples,
opaque QR preview, guide legend) and `idstudio_screen.dart` (visual editor,
front/back faces, orientation, subject, binding inspector, custom fields max 6,
locking, snapping, keyboard nudging, preflight panel and save).

QR is locked to `credential.opaque`; plaintext bindings fail preflight and
schema checks. Unsafe geometry fails preflight and save is refused. Saving
increments the template version while undo/redo history remains and moves to
the saved version. Starter templates and all `packages/id_card_engine` JSON
templates validate against the Dart schema and preflight.

**Verified.** `cd packages/id_card_engine && node --test`: **15 pass**;
`flutter test test/idstudio/idstudio_test.dart`: **9 pass**; targeted analyze
has only info-level `material.dart` and `DropdownButtonFormField.value`
deprecation notices. The module is not wired to the shell/router and uses the
in-memory store because IDC-03 allows only the idstudio feature folder. No
desktop screen was opened. Next prompt: IDC-04.

### 2026-12-16 (DAY-07 gate, OpenAPI, append-only collector history and IDC-02)

**DAY-07 gate completion.** Gate scan, pickup and collector routes were already
in `server/internal/gate`; the review fixed the missing real-app wiring
(`WorkspaceServices.gateRepository` and `main.dart` now pass `HttpGateRepository`),
added the three routes and six schemas to `contracts/openapi.yaml` (with
`gate.scan`, branch scope and response codes), and merged the duplicate
`/v1/cash/days` path so both GET and POST parse (71 paths, 63 schemas).
Migration `tenant/022_gate_collector_history.sql` changes
`school.gate_collector_approvals` to append-only history: `event_id` is the row
key, `approval_seq` orders decisions, `recorded_at` replaces `updated_at`, an
update/delete trigger and SELECT/INSERT-only grants protect rows. `MemoryStore`
and `PostgresStore` append decisions and derive the latest approval per
collector; tests check both the current list and preserved earlier decisions.

**IDC-02 credential API (package only).** Added `server/internal/credential/store.go`
and `http.go` with an append-only credential state machine (`draft -> issued ->
active/suspended/revoked/expired`, `replaced` on reissue), issue, transition,
revoke and reissue routes, a versioned branch-scoped revocation list, and
`credentials.read`/`credentials.write` permission checks (`gate.scan` may read
the revocation list). Reissue increments the credential version, gives the new
version a fresh opaque reference and puts the old reference in the revocation
list so a refreshed offline cache refuses the old token. Staff claims carry a
dedicated `StaffID`. The store is in-memory only and the routes are not mounted
in `cmd/api` because the IDC-02 prompt allows only credential `http*.go` and
`store*.go` files.

**Verified.** Full Go suite `go test ./... -count=1` and `go vet ./...` pass in a
`golang:1.27` container; `server/scripts/integration.sh` exits 0 with **27
migrations** and `TestPostgresGateSurvivesRestart` passes; `database/tests/run.sh`
passes **106 PostgreSQL checks** including gate collector history append-only
refusals and **27 migrations**; `flutter test test/gate/gate_scan_screen_test.dart`
passes **6 tests**; targeted analyze has only info-level `material.dart` notices.
The full Windows Flutter suite has 15 pre-existing native-asset/golden failures
(SQLCipher and receipt goldens target Linux); no desktop screen was opened.

### 2026-12-16 (IDC-01 key provider, notify PostgreSQL store and provider adapters)

**IDC-01 keys.** Added `server/internal/keys/**`: `KeyProvider` interface,
file-backed development provider with active/retired key ids, rotation that
keeps the old key open until expiry, atomic 0600 persistence, redacted
`String`/`GoString` and log-safe `KeyInfo`, plus fail-closed `KMSStub`. Tests
prove an old key opens a token until expiry and still opens after a provider
restart, and key material never appears in log output, metadata or file
parse errors. DAY-07's IDC-01 dependency is now present.

**Notify persistence and adapters.** `Service` now depends on a `Store`
interface. Added `PostgresStore` and migration `tenant/020_notices.sql`
(`school.notice_dispatches`, `school.notice_attempts`) with tenant/branch RLS,
no-delete guards and immutable attempt identity/month, so idempotent
retries, monthly cost caps, reconciliation status and actual cost survive a
server restart. Added `HTTPProvider` for push/WhatsApp/SMS (idempotency key
header, bearer API key, reconcile URL template, PII-safe errors) and
`InAppProvider`. `cmd/api` now uses the PostgreSQL store when `DATABASE_URL`
is set and configures paid HTTP providers from
`CAMPUSCORE_NOTIFY_<CHANNEL>_{ENDPOINT,RECONCILE_URL,API_KEY}`.

**Verified.** Full Go suite and `go vet ./...` pass; `keys` and `notify`
tests pass including HTTP adapter, in-app and no-leak tests;
`server/scripts/integration.sh` applies 25 migrations and
`TestPostgresNotifySurvivesRestart` passes; database suite passes **103
PostgreSQL checks** and all 25 migrations apply through the checksum runner.

### 2026-12-16 (DAY-06 review, HTTP routes and mount; DAY-07 blocked)

**Notify review fixes.** Dispatch and reconciliation now share a per-tenant
lock, so two concurrent notices cannot pass the same monthly cost cap check.
A fully failed dispatch is not stored, so a retry with the same operation id
can try again while provider idempotency keys prevent duplicate sends.
Reconcile checks branch ownership, ignores a stale status that moves
backwards, and never repeats raw provider error text that may hold recipient
detail. Provider calls receive only the contact field their channel needs:
push gets the device token, WhatsApp and SMS get the phone, and in-app gets
neither. Caps and costs are copied for ladder channels only; negative cost
updates are refused.

**Notify HTTP and mount.** Added `server/internal/notify/http.go` with
`POST /v1/notices`, `GET /v1/notices/meter` and `POST /v1/notices/reconcile`.
Dispatch and reconcile need `notices.write`; the meter needs `notices.read`.
Every route takes the tenant from the token and checks branch scope. The new
permissions are in `identity.TenantRolePermissions` and
`docs/architecture/ROLES_AND_PERMISSIONS.md` (principal, vice_principal,
branch_manager, front_desk; auditor reads the meter). `cmd/api/main.go` mounts
the routes through `buildNotifyAPI` with an in-memory store, environment caps
and costs, and no provider adapters yet. `contracts/openapi.yaml` has the three
paths and five schemas (68 paths, 57 schemas).

**Verified.** `go test -count=1 ./internal/notify`: **10 tests pass** (8 unit
and 2 HTTP); `go test -count=1 ./...` passes; `go vet ./...` passes; OpenAPI
YAML parses. No database or Flutter changes this turn.

**Next prompt blocked.** DAY-07 (gate scan and release) depends on IDC-01
(`server/internal/keys/**`), which is not present. Per the operating rules it
was not started and IDC-01 was not implemented out of order.

### 2026-12-16 (DAY-05 review fixes and DAY-06 notification ladder)

**DAY-05 review fixes.** `PostgresStore.SubmitMarks` now takes a transaction
advisory lock on tenant and operation id, so two concurrent retries cannot
insert the same operation across assessments. A repeated operation id returns
the stored revision only when the assessment, revision, actor, reason and
marks match; changed marks or reason return 409 `operation_conflict`. The
memory store applies the same rule. Redundant revision ordering code was
removed. The teacher marks screen now takes `canWrite` from `marks.write`; the
shell passes it, a reader sees read-only marks with no input or publish
button, and the OpenAPI conflict description matches the payload rule. Added
one Flutter test for the read-only marks view.

**DAY-06 notification ladder (server package only).** Added
`server/internal/notify/notify.go`, `memory_store.go` and `notify_test.go`.
The service tries in-app, push, WhatsApp share and SMS in that order. Each
channel has a monthly cost cap in integer minor units; hitting a cap stops the
ladder before the capped channel is called and before any costlier channel.
The monthly meter reports cap, spend and remaining balance per channel and
resets by month. Push uses fixed lock-screen text with no student detail;
WhatsApp and SMS use single-line minimal text capped at 160 runes. A
`Provider` adapter interface supplies `Send` with a stable idempotency key and
`Reconcile`; operation retries return the stored result and changed payloads
conflict. Reconcile updates status and actual cost, adjusting the meter.

**Verified.** `go test -count=1 ./...` passes (notify package: 7 tests);
`go vet ./...` passes; `server/scripts/integration.sh` exits 0 with **24
migrations** and `TestPostgresTeacherTodayAndMarksRevisions` passes with the
new payload-conflict check; Flutter full suite **222 pass, 0 fail**; targeted
`flutter analyze` reports only info-level `material.dart` notices; OpenAPI
parses with 65 paths and 52 schemas. DAY-06 has no HTTP routes or server
mount yet because the prompt allows only `server/internal/notify/**`. No
desktop screen was opened.

### 2026-12-16 (Student 360 review fixes, PostgreSQL rerun and DAY-05 completion)

**Student 360 own-pending review.** A requester who is also the reviewer now sees
only the waiting-for-another-person message on their own pending review; the
no-action notice is hidden. `test/students/student_360_test.dart` now has **9
tests passing**.

**Fresh-eyes review fixes.** `PostgresStore.ListReviews` validates the student
UUID before querying, so a malformed id returns `ErrNotFound` (404) instead of a
SQLSTATE 22P02 error (500). `AddGuardian` maps SQLSTATE 22P02 to `ErrNotFound`.
The HTTP handler maps plain `ErrConflict` to 409 `identity_conflict`.
`TestPostgresStudentIdentityReviewAndConflict` now covers invalid-UUID student
reads, invalid-UUID review lists and a wrong-student decision route.

**PostgreSQL verification.** With Docker Desktop running, reran
`server/scripts/integration.sh` and `database/tests/run.sh` inside the PostgreSQL
container. Integration exited 0 with **24 migrations** (5 platform + 19
tenant); `TestPostgresStudentIdentityReviewAndConflict` and
`TestPostgresTeacherTodayAndMarksRevisions` passed under the runtime role. The
database suite passed **103 PostgreSQL checks** and migration checks with 24
migrations (local SQLite checks skipped because the container has no
`python3`).

**DAY-05 server and wiring.** Added `server/internal/teacher` with
`GET /v1/teacher/today`, `GET /v1/teacher/marks` and `POST /v1/teacher/marks`,
guarded by new `marks.read` and `marks.write` permissions. Marks are stored in
the append-only `school.mark_revisions` table as whole marks in `marks_x100`;
migration `tenant/019_teacher_marks.sql` adds a nullable `operation_id` with a
unique index for idempotent retries. Submitting requires the next revision
number, a reason after revision 1, locks the assessment row, and returns 409
`revision_conflict` or `operation_conflict` on stale or reused requests. The
routes are mounted in `cmd/api/main.go` and the package is in
`server/scripts/integration.sh`.

**App shell.** Added `HttpTeacherDataSource`, built `TeacherRepository` in
`workspace_sync_bootstrap.dart`, added `/teacher` and its nav destination
(guarded by `marks.read`, English/Urdu labels generated), and handled an empty
`startsAt` in `TeacherTodayScreen`. `contracts/openapi.yaml` documents the new
routes and 7 teacher schemas (65 paths, 52 schemas; YAML parsed).

**Verified.** `go vet ./...` passes; `go test -count=1 ./...` passes; Flutter
full suite **221 pass, 0 fail** (including `/teacher` shell route and HTTP
teacher source tests); `flutter analyze lib test` reports only info-level
`material.dart` deprecation notices. No desktop screen was opened; the teacher
UI is verified at widget/route level only.

### 2026-12-15 (DAY-04 wiring/server/cache and DAY-05 teacher module)

**Parent server and wiring.** Added `server/internal/parent` with
`POST /v1/parent/activate` and `GET /v1/parent/home`. Activation hashes the
single-use code and PIN, consumes the row and stores a SHA-256 hash of the
opaque session token. Home validates `X-Parent-Session`, checks the guardian
and child link, sums outstanding fees from `fee_ledger_entries`, derives this
month's attendance from latest `attendance_events` per session, and returns an
honest low-data estimate. Migration 018 adds `parent_activation_codes` and
`parent_sessions`; both hold only hashes, so lookup needs no tenant context.
Mounted the API in `cmd/api/main.go` and added the package to
`server/scripts/integration.sh`.

**App shell and cache.** Added `HttpParentDataSource`, `WorkspaceParentCacheStore`
and `UnavailableParentDataSource`. `/parent` is a shell route and navigation
destination guarded by new `parent.read` (guardian and tenant admin), with
`navParent` labels generated in English and Urdu. The workspace bootstrap builds
the parent repository with the local workspace database cache even before
device enrolment when an API base is configured. Cached homes are stored per
guardian and child in `workspace_meta` and survive a database close and reopen.

**Verified (parent follow-up).** `go vet ./...` passes;
`go test ./internal/parent ./cmd/api -race -count=1` passes;
`TestPostgresParentActivationHomeAndRestart` passes against PostgreSQL with all
23 migrations; database suite `run.sh` passes **103 PostgreSQL checks** with
**23 migrations**; Flutter full suite **216 pass, 0 fail** (parent route guard,
denied state, local HTTP source token/JSON test, workspace restart test).

**DAY-05 teacher module.** Added `teacher_models.dart`, `teacher_repository.dart`,
`teacher_today_screen.dart` and `teacher_marks_screen.dart` under
`apps/campuscore/lib/features/teacher`. Today view shows next class, tasks,
classes and marks tabs. Marks entry validates 0..max, publishes revision 1, and
any change after publish asks for a mandatory reason and appends revision N+1
without changing old revisions. Each publish is queued in the teacher outbox
before the server call; a failed sync keeps the entry across repository
recreation and sends queued revisions in order later.

**Verified (DAY-05).** `flutter test test/teacher`: **3 pass** (today view opens
marks, revision test with mandatory reason, offline sync without loss); full
Flutter suite **216 pass, 0 fail**.

**DAY-05 scope note.** The DAY-05 prompt allows only
`apps/campuscore/lib/features/teacher/**`. The test file lives in
`apps/campuscore/test/teacher/`. To open the teacher screen from the real shell
and sync marks to a real server, files outside that list are required:
`shell/routing.dart`, `app.dart`, `main.dart`, `workspace_sync_bootstrap.dart`,
plus a server marks package, migration and OpenAPI routes. Those were not
touched. The teacher module is complete as a self-contained feature with an
injectable data source, but it is not wired into the shell and has no real
server marks endpoint yet.

### 2026-12-15 (DAY-03 review follow-up and DAY-04 parent module)

**DAY-03 review follow-up.** Added `GET /v1/attendance/roster` with
`AttendanceRoster`/`AttendanceRosterStudent`: the PostgreSQL store reads active
`school.enrolments` for the class group on the date, ordered by roll number and
legal name, under tenant and branch RLS. `HttpAttendanceRepository.loadRoster`
and `AttendanceRegisterScreen` now load the roster from the server; the
`/attendance` route no longer takes `studentIds` from the query string. The
attendance mark, register and roster routes and 8 schemas are in
`contracts/openapi.yaml` (parsed: **63 paths, 45 schemas**).
`database/tests/tenant_platform_tests.sql` added UPDATE, DELETE and TRUNCATE
checks for `school.attendance_events` under `cc_api_runtime`. The attendance
PostgreSQL integration test now looks up register rows by student id instead of
index, because a register sorts rows by student id; the old check could fail
with a different random UUID order.

**Verified (DAY-03 follow-up).** `go vet ./...` and `go test ./... -race -count=1`
pass; `server/scripts/integration.sh` exits 0 with **22 migrations** and the
attendance PostgreSQL test passes; `database/tests/run.sh` passes **103
PostgreSQL checks** (SQLite section skipped because the container has no
`python3`); Flutter full suite **209 pass, 0 fail**.

**DAY-04.** Added `apps/campuscore/lib/features/parent`: models, scoped
`ParentRepository` over an injectable `ParentDataSource` and cache store,
English/Urdu strings, and `ParentAppScreen`. The screen covers guardian
activation (school code, single-use activation code and PIN), child switcher,
shared-phone profile switcher and add-profile flow, home with fee due, pay
intent dialog with a copyable Payment ID, attendance summary and notice, fees
and attendance tabs, offline cached view with its age, low-data mode note with
an approximate data size, and Urdu right-to-left rendering. The repository
refuses an unowned child id and a source reply for another guardian or child.

**Verified (DAY-04).** `flutter test test/parent/parent_app_test.dart`: **5
pass** (scope refusal, single-use activation/PIN, offline cache age and
low-data note and pay dialog, activation/child switch/shared profiles, Urdu
RTL). Full app suite **209 pass, 0 fail**; targeted analyze has only info-level
`material.dart` deprecation notices. Not wired into `shell/routing.dart` and no
server parent data source was added because the DAY-04 prompt allows only
`apps/campuscore/lib/features/parent/**`; tests live in
`apps/campuscore/test/parent/`. No desktop screen was opened. DAY-03 is complete;
DAY-04's parent feature module is complete at this level; DAY-05 is next and
was not started.

### 2026-12-15 (DAY-03 attendance, wiring and review)

**Server.** `server/internal/attendance` is wired into `cmd/api`
(`buildAttendanceAPI` mounts `POST /v1/attendance/events` and
`GET /v1/attendance/register`), and `./internal/attendance` is in
`server/scripts/integration.sh`. `attendance.read` and `attendance.write` are in
`identity.TenantRolePermissions`, `ROLES_AND_PERMISSIONS.md` and the shell permission
map. Migration `tenant/017_attendance_events_append_only.sql` adds update/delete and
truncate guards on `school.attendance_events` and revokes UPDATE and DELETE from
`cc_api_runtime`. Review fixes: mark validation runs in a fixed order; an absent retry
claims the alert again so a failed claim can heal, while an already-claimed day still
returns false; a repeated roll call no longer resets the session state; the PostgreSQL
store validates IDs, status, source and date before writing and maps common SQLSTATE
values to attendance errors.

**App.** `HttpAttendanceRepository` is built by `WorkspaceServices` when a device token
and server address exist, passed through `CampusCoreApp` and `campusCoreRouter`, and
used by `AttendanceRegisterScreen` at `/attendance`. Roles without `attendance.write`
see mark controls disabled. The screen takes an initial session id to load an existing
register and refuses to mark when the class group id is missing. The route reads class,
date, session and roster from query values because the server has no roster endpoint
yet; no offline queue was added.

**Verified.** `go vet ./...` and `go test ./... -race -count=1` pass in `golang:1.27`;
`server/scripts/integration.sh` exits 0 against PostgreSQL 18.7 with **22 migrations**
and `TestPostgresAttendanceTwoDeviceRegisterRetryAndAlertOnce` passes under the runtime
role (two-device marks, latest-result register, idempotent retry after restart, one
alert per student per day, operation-reuse conflict, append-only refusal); full Flutter
suite on 3.50.0 in WSL Ubuntu: **202 pass, 0 fail** (6 new attendance widget tests in
`test/attendance/attendance_register_screen_test.dart`). No desktop screen was opened.

### 2026-12-15 (DAY-02 completion and import review)

**DAY-02 server.** `server/internal/imports` is wired into `cmd/api`
(`buildImportsAPI` mounts `POST /v1/imports/students/preview` and `/commit`). Fresh
review fixes: the mapper now accepts only known target fields (the earlier check
allowed any normalized string and only failed on the missing required field), names
and academic year have length limits, the HTTP decoder rejects trailing JSON, the
PostgreSQL store validates tenant and branch as UUIDs before casting (returning
`ErrScope` / 400 instead of a SQL error), and the roll-number conflict is matched on
the `students_roll_unique` constraint instead of any message containing `roll`.
`./internal/imports` is in `server/scripts/integration.sh`.

**DAY-02 app.** `HttpStudentImportRepository` is built by `WorkspaceServices` when a
device token and server address exist, passed through `CampusCoreApp` and
`campusCoreRouter`, and used by `ImportWizardScreen` at `/students/import` (guarded by
`students.write`). The directory has a Bulk import action for writers. The wizard now
clears columns and the report when the CSV changes, refuses two columns mapped to the
same field, and shows the nothing-new / no-duplicates note even when bad rows are
listed. The HTTP client keeps the server's error code (for example `branch_scope`)
when it is present.

**Verified.** `go vet ./...` and `go test ./... -race -count=1` pass in `golang:1.27`;
`server/scripts/integration.sh` exits 0 against PostgreSQL 18.7 with **21 migrations**
and the imports tests pass (`TestImportTwoThousandRowsWithFiveBadAndIdempotentRerun`,
`TestValidationLimitsAndScope`, `TestImportHTTPPreviewCommitIdempotencyAndPermissions`,
`TestPostgresImportIsIdempotentUnderRuntimeRole`); full Flutter suite on 3.50.0 in WSL
Ubuntu: **196 pass, 0 fail** (7 new import tests in `test/import/import_wizard_test.dart`);
targeted `flutter analyze` has no errors or warnings (info-only `material.dart`
deprecation notices). No desktop screen was opened.

**MON-08.** The human quick-counter timing trial from
`docs/engineering/MON08_QUICK_COUNTER_TIMING_PROTOCOL.md` was **not** run: this
session has no access to at least 5 human cashiers/accountants. No human times or
pass/fail result are recorded. The acceptance item stays **OPEN**; the automated
416 ms widget check remains a regression guard only.

### 2026-12-15 (DAY-01 completion, fresh review, MON-08 timing check)

**DAY-01.** Migration `tenant/016_student_identity_and_reviews.sql` adds `urdu_name`,
`academic_year`, `class_label`, `section_label` and `roll_number` to `school.students`
with a unique roll index; guardian rights on `school.student_guardians`; and
`school.student_identity_reviews` with RLS, one pending review per student, immutable
decisions and no deletes. The migration also fixes the `guardians` branch policy found
by the PostgreSQL integration test: a new guardian had no student link yet, so the old
`WITH CHECK` refused the row before the link could be inserted. The guardian row is
now tenant-scoped on insert, while the link still needs a student in the caller's branch.

**Server and app.** `server/internal/students/pg_store.go` implements the store; approval
updates the student and review in one transaction with the revision check. Seven
routes are mounted from `cmd/api` (create/list/read student, add guardian, list/request/
decide identity changes) with `students.read` / `students.write`, branch scope and
conflict/self-review mappings. The app adds `HttpStudentRepository`, a `/students`
directory and `/students/:studentId` Student 360 route through the workspace services.
Review fixes: the identity request needs a reason; the void request uses the new
`fees.void.request` permission (fee cashier and accountant) while approval keeps
`fees.reversal.post`; the void smoke test now uses a real `fee_cashier` requester and
an `accountant` non-owner; `contracts/openapi.yaml` lists the seven student routes and
their schemas.

**MON-08 timing check.** `test/fees/quick_collect_timing_test.dart` drives the real
quick counter with keyboard events only (F, type name, Enter pick, Enter collect) and
uses a `Stopwatch` to assert under 10,000 ms. **Measured:** `QUICK_COUNTER_TIMING_MS=416`
in the full suite (372 ms in the focused run), with the receipt shown. This is an
automated keyboard-only widget timing check, **not** a human participant usability
trial; no desktop screen was opened.

**Verified:** PostgreSQL 18.7 `integration.sh` exits 0 with **21 migrations applied**;
`TestPostgresStudentIdentityReviewAndConflict`, `TestPostgresVoidRequestsAppendReversalAndAuditTrail`
and `TestSmokeQuickCollectAndVoidAgainstRealAPIAndPostgres` pass; full Go suite
`go test ./... -race` and `go vet ./...` pass; full Flutter suite **188 pass, 0 fail**;
`flutter analyze` has no errors or warnings. **Not checked:** a human usability timing
session, a live desktop screen, and `database/tests/run.sh` after the migration 016
policy change (its idempotency/checksum path is exercised by the integration runner's
21 fresh migrations, but the SQL invariant script was not rerun).

### 2026-12-16 (codebase audit and DAY-01 fixes)

**Audit findings fixed.** Student 360 was guarded only by `students.read`, so a
read-only role could see the request and decision buttons even though the server
would refuse them. The screen now takes `canWrite` from `students.write`, hides all
write and decision controls without it, and refuses to show decision buttons when
the actor id is empty. A conflict banner now offers a refresh action, and load errors
show the repository message instead of a generic connection line.

**Server fixes.** `POST /v1/students/{studentId}/identity-changes/decision` now proves
the review belongs to the student in the path; a mismatch returns 404 instead of
deciding another learner's review. The PostgreSQL store maps an invalid student UUID
on read and review-list queries to `ErrNotFound` instead of a 500. The memory store
now refuses a duplicate admission number in the same branch, matching the database
unique constraint. `contracts/openapi.yaml` states the student-path ownership rule.

**Verified:** full Go suite `go test -count=1 ./...` passes; `go vet ./...` passes;
`go test ./internal/students` passes including the new wrong-student decision route
test; Flutter full suite **218 pass, 0 fail** (`test/students/student_360_test.dart`
**8 pass**, including read-only and empty-actor controls); `flutter analyze lib test`
reports only info-level `material.dart` deprecation notices. **Not checked:** the
PostgreSQL integration script and database invariant script were not rerun because
Docker Desktop is not running on this host. **Remaining work:** DAY-05's teacher
feature module is not wired to the shell or a real marks API; DAY-06 and later
prompts are not started; MON-08 human timing remains open.

### 2026-12-15 (database invariants and MON-08 human timing protocol)

**Database.** Added a negative RLS test in `database/tests/tenant_platform_tests.sql`:
a branch-scoped runtime user can create a new guardian before its link exists, but
linking that guardian to a student in another branch fails; linking to a student in
the caller's branch succeeds. The cashier vault fixture was also updated for the
second-principal rule (active closer/receiver users and `approver_user_id`) so the
variance checks again test the real rule instead of failing on the approver check.
**Verified:** `database/tests/run.sh` in PostgreSQL 18.7 after migration 016 exits 0
with **99 PostgreSQL checks passed**, 21 migrations applied, the migration-runner
idempotency/checksum checks passed, and the new cross-branch guardian link check
passed. The script skipped its SQLite section because the container had no `python3`;
`python database/tests/local_tests.py` was run separately on the host and passed
**6 checks**. The temporary container was removed after the run.

**MON-08 protocol.** Added `docs/engineering/MON08_QUICK_COUNTER_TIMING_PROTOCOL.md`
so the automated **416 ms** widget result is not mistaken for the real usability trial.
The human accepted task remains **OPEN** until at least 5 cashiers/accountants run the
keyboard-only flow and the pass rule is met.

The human timing acceptance item stays open; the protocol file is the required next step.

### 2026-12-15 (session roles, real API smoke test, DAY-01 start)

**Session roles.** The app shell no longer defaults every production user to Tenant
Admin. `lib/shell/session_identity.dart` reads the bearer token claims (`sub`, `roles`)
for UI only; unknown and platform roles are ignored, and an unreadable or missing token
yields no roles so the shell fails closed. `WorkspaceServices.roles` carries the decoded
roles into `CampusCoreApp` and `campusCoreRouter`, and the actor id falls back to the
token subject when `CAMPUSCORE_ACTOR_ID` is empty. The Owner-only void approval guard
now follows the signed-in user's roles; an accountant sees the refusal hint and no
approve button.

**MON-08 smoke test.** `server/internal/sync/void_smoke_integration_test.go`
(`TestSmokeQuickCollectAndVoidAgainstRealAPIAndPostgres`, build tag `integration`)
drives the real HTTP handlers, PostgreSQL stores, and `identity.TenantPermissionsFor`
role expansion: three payment pushes, a void request, a non-owner approval refused with
403 `approver_role`, an owner approval, the original ledger row unchanged, a mirrored
reversal row, and the trail report with flag threshold 3 and `ownerApprovalOnly=true`.
**Verified:** `bash server/scripts/integration.sh` exits 0 with 20 migrations and this
test passes; `go test -count=1 ./...` passes; `flutter test` **184 pass, 0 fail**;
`flutter analyze lib test` reports 36 info-level `material.dart` deprecation notices
(including the 2 new files) and no warnings or errors. MON-08's usability-timing
acceptance item (quick counter under ten seconds in a real usability test) remains
open and was not measured.

**DAY-01 (partial, blocked by allowed files).** Built within the DAY-01 file list:
`server/internal/students/**` has the `Student` model with legal, call and Urdu names,
class/section/roll rules, guardian rights with `CanApproveChange`, a review service
where an identity change is requested and approved by a second person, a stale revision
from a second device raises `ConflictError`, the legal name is never overwritten by a
display rule or call/Urdu change, and a `MemoryStore`. `apps/campuscore/lib/features/students/**`
has the models, repository contract and `Student360Screen` with the display-rule preview,
name rows, placement, guardian rights flags, review list, approve/reject controls and a
conflict banner. **Verified:** `go test ./internal/students` **4 pass**;
`flutter test test/students/student_360_test.dart` **3 pass** (display rule keeps the
legal name, guardian flags, two-device conflict banner adds no review). **Not done:**
PostgreSQL persistence and API route wiring for DAY-01 need schema changes
(`school.students` has no Urdu-name column and there is no identity-review table) and
shared files (a migration, `server/cmd/api`, shell routing) outside the DAY-01 allowed
list, so the screen is not routed yet. No desktop screen was opened.

### 2026-12-15 (MON-07 fix and MON-08) — offline close with queued expenses, honest summary, quick counter and void trail

**Why.** The MON-07 close guard blocked a cashier from closing offline while an
expense waited. The fix lets the cashier close: the close is queued behind the
expense, and the flush sends queued expenses before queued closes, so the slip
subtracts them. When the expense list fails to load, the summary now says
**Incomplete** instead of showing a to-hand-over figure as if there were no
expenses. A second close for the same counter and day is not queued twice, and a
flush that leaves an expense waiting does not flush the close ahead of it.

**Review of the desk change.** The close queue helper removes duplicated add/reset
code; the queued-close state disables a second close; a flush that sends a close
reads the day again so the reopen control appears; the summary comment and the
reason dialog comment were swapped and are fixed; the amount chips and summary
logic stay small. The chatty queued-expense sentence now says the close waits in
the list.

**MON-08.** Quick collect: chips for instalment, full balance, tuition and part
payment; split payment (cash + wallet) stored on the receipt as tender lines;
tendered cash and change; recent receipts with reprint and a tally by method;
keyboard F, Tab and Enter. Void requests: request with reason, second-person
decision, mirrored reversal via the existing `PlanReversal`/`InsertReversal`
path, append-only audit trail, per-user counts, reason chart, anomaly flag and
Owner-only approval policy. Server routes are mounted from `fees.Server`.

**HTTP wiring:** `HttpFeeVoidRepository` now carries the device bearer token and
branch for request, decision and trail. The workspace opens it when a token and
server address exist; the real actor id (`CAMPUSCORE_ACTOR_ID`) and app roles
reach the quick and void screens through the shell. The trail reply carries the
server policy (`ownerApprovalOnly`, `flagThreshold`, `windowDays`) so the client
guard mirrors the server. Without a configured void repository the quick screen
hides void actions. `contracts/openapi.yaml` lists the three void routes and the
void schemas (53 paths, 26 schemas).

**Verified:** `go test ./internal/fees` and `go fmt ./internal/fees` pass (including
the list policy field); PostgreSQL 18.7 `integration.sh` exit 0 was run earlier
for MON-08, including `TestPostgresVoidRequestsAppendReversalAndAuditTrail` with
20 migrations, and was not rerun after the JSON policy field change (no SQL
changed); the whole `apps/campuscore` suite **179 pass, 0 fail**; `flutter test
test/fees/quick_collect_test.dart` **14 pass**, including a real loopback HTTP
server test and the shell actor/policy wiring test; `contracts/openapi.yaml`
parses with 53 paths and 26 schemas; `flutter analyze` has no errors or warnings
(only the existing 34 `material.dart` deprecation infos). Review fixes: removed a
redundant request parameter and dead class, fixed the misplaced doc comment,
made the report own `ownerApprovalOnly`, aligned reason checks with the server,
and gave specific approval hints. The quick screen was not measured in a live
usability test, so that MON-08 acceptance item stays open and DAY-01 was not
started. No screen was opened on a desktop.

### 2026-12-15 (MON-07) — the collector desk summary, amount chips, and one slip on a double tap

**Why.** Prompt order is the phase order in `prompts/INDEX.md`: the Money phase is
MON-01 to MON-08, so MON-07 follows MON-06. `RUN_ORDER.txt` is only a dependency
sort and pushes MON-07 later, which is why the last report named DAY-01 by mistake.

* **Gap check.** MON-07's server steps (persist days, expenses, slips and receipts;
expose close, receive and expense commands with idempotency keys) are the routes
MON-06 built in `server/internal/fees`. The two screens live in `features/cash/`,
not `features/cashier/`. The remaining gaps were on the collector desk.
* **Desk.** The expense form has the prototype's amount chips (50, 100, 150, 300,
500). The close card shows the summary the prototype asks for: opening float, ledger
cash, `-` counted expenses and the to-hand-over figure. The server still computes
the slip and remains the authority.
* **Close guard.** A queued offline expense blocks the close with a sentence, so a
slip can never leave out an expense that has not reached the server.
* **Tests.** Two quick taps on close send one key; the chips fill the amount and the
summary shows the figure; the PostgreSQL close test now proves a late expense is
refused with `ErrDayNotOpen`.
* **Verified:** `go test ./internal/fees ./internal/handover` pass;
`flutter test test/cash/cash_close_test.dart` **23 pass**; `flutter analyze` has no
errors or warnings; `integration.sh` exit 0 on PostgreSQL 18.7. The screens were not
opened in a desktop window.

### 2026-12-15 (review) — the approver's name, a bounded offline queue, less dead code

**Why.** The history screen showed a shortened user id, the offline queue could grow
without bound, and a reopen with no approver opened a dialog that could never be sent.

* **Approver name.** `CashDayHistory` carries `ApproverName`; the history route returns
  `approverName` beside `approverId` and the screen shows the name. The approver may hold
  no role in the branch, so the branch policy on `school.tenant_users` hid the row: the
  name comes from `school.cash_approver_name(tenant, user)`, a `SECURITY DEFINER`
  function in migration `015` that returns one display name and nothing else.
* **Bounded queue.** One photo may take 1 MiB and all queued photos 8 MiB. A larger photo
  is refused before anything is stored, with a sentence on the screen; the flush frees the
  base64 once the server holds the photo. A damaged entry is kept with a message instead
  of escaping the flush.
* **Simpler.** A reopen with no active approver now says so and opens no dialog. The
  duplicate "View photo" string is gone, as is the unused empty-queue string.
* **Verified:** `go test ./internal/fees ./internal/sync` and `go vet` pass;
  `flutter test test/cash/cash_close_test.dart` **21 pass**; `flutter analyze` has no
  errors or warnings; `integration.sh` applies migrations `001`–`015` and the fees package
  passes on PostgreSQL 18.7. The screens were not opened in a desktop window.

### 2026-12-15 — verified cash reads, a usable second person, visible photos, offline expenses

**Why.** The pending-expense and cash-history reads were only tested as widgets, the
reopen dialog asked a supervisor to type a user id, the approval and history screens
only said that a photo existed, and an expense added offline lost its photo.

* **Route and PostgreSQL tests.** `TestPendingExpensesRouteNeedsApprovalPermission`
  proves `cash.close` is refused and `cash.approve_expense` gets the counter and
  business date. `TestHistoryRouteNeedsCashHistoryAndNeverWrites` proves `cash.close`
  is refused, `cash.history` reads the variance and approver, and the same principal
  cannot receive, decide, close or reopen. `TestPostgresPendingExpensesAndHistoryReads`
  proves the pending list excludes approved and other-branch rows, an open day is not
  history, a closed day returns its slip, totals, variance, outcome and persisted
  approver, and an auditor with only `cash.history` reads one receipt while the same
  transaction's insert is refused by the row policy.
* **Second person.** `GET /v1/cash/approvers` lists the active users with an active
  branch role for `cash.reopen`; the reopen dialog is a dropdown of those names. With
  no active staff it says so and sends nothing. The server and the audit trigger remain
  the authority.
* **Visible evidence.** `GET /v1/cash/expense-photos/{photoId}` serves the stored image
  to `cash.close`, `cash.approve_expense` or `cash.history`, scoped to the branch. The
  approval and history screens open it in a dialog; the history also lists the day's
  expenses, which the expense-list route now serves to `cash.history`.
* **Offline expenses.** `CashExpenseQueue` keeps the photo bytes (base64) and the
  expense under one key in `workspace_meta`. The flush uploads the photo with that key,
  stores the returned id, then adds the expense with the same key; a stored photo is not
  uploaded again. Migration `014` adds the photo's unique `(tenant_id, idempotency_key)`.
* **Verified:** `go test ./internal/fees ./internal/sync` and `go vet` pass;
  `flutter test test/cash/cash_close_test.dart` **19 pass**; `flutter analyze` has no
  errors or warnings (only the existing `material.dart` deprecation infos);
  `integration.sh` applies migrations `001`–`014` and the fees package passes on
  PostgreSQL 18.7. The screens were not opened in a desktop window.

### 2026-12-14 (review) — close controls, second principal, expenses, and three integration defects

**Why.** The close screen still lacked the two controls the last entry named as open,
the receipt recorded only the token subject, and the single `expensesMinor` number
bypassed the `cash_expenses` tables. A deep review also found a permission spelling
that would refuse the documented approver, and the first full integration run found
three real defects.

* **Reopen and code check on the device.** The close screen offers a reopen with a
reason whenever the day is closed or disputed, even in a later session: the close
now re-reads the day, so its state and ledger cash match the slip. The printed code
can be checked against the stored hash, and both answers are shown. The inbox sends
the printed code with the count.
* **Second principal.** Migration `011` adds `approver_user_id` to the receipt with a
foreign key to `school.tenant_users`; a trigger proves the user is active, is the
verified receiver and is not the closer. The receipt view returns the approver.
* **Expenses.** The close form records a category and an amount. The server reads the
cap and the photo rule from `expense_categories`, marks an above-cap row for approval,
refuses a decision by the person who entered it, blocks a close while a decision is
pending, and subtracts only approved expenses. The single number is no longer sent.
* **Permission mismatch.** The route required `cash.expense.approve`, but the identity
role table and `ROLES_AND_PERMISSIONS.md` grant `cash.approve_expense`, so a principal
or accountant would have been refused. The route and the screen now use the documented
code. The shell also gained `cash.close`, `cash.receive`, `cash.reopen` and
`cash.approve_expense` and passes those codes to the screen, so a cashier no longer sees
controls the server would refuse.
* **Strings.** 38 English and Urdu strings for the new controls; the ARB parity gate
passes. The 360 px run found a 168 px overflow in the closed expense dropdown; the
field now expands and uses a short selected label.
* **Integration defects, fixed with migration `012` and a store change.** (1) The
approver trigger ran as the API role, and the restrictive `tenant_users` branch policy
hid a user with no branch role, so a valid receipt was refused; the function is now
`SECURITY DEFINER`. (2) The expense-cap function named a variable `active`, which
collided with the column and failed every insert; it is renamed. (3) `DecideExpense`
used `FOR UPDATE` on the append-only `cash_expenses` table, which needs an UPDATE grant
the runtime role must not hold; the unique key now settles a race. The service also
checks the closer before the printed code, so the refusal names the real reason.
* **Checks.** `go test ./... -race` green in the `golang:1.27` container.
`server/scripts/integration.sh` exit 0: **17 migrations**, 270 passes, including the
close/replay, reopen/code and expense-cap tests under `cc_api_runtime`. `flutter test`:
**151 pass**. `flutter analyze`: no errors or warnings (28 info notes, all the existing
`material.dart` deprecation). The screens were not opened in a desktop window.

### 2026-12-14 (late night) — close review, reopen, branch timezone, code check

**Why.** A wrong close had no legal correction path, dates followed UTC instead of
the branch, and a printed code could not be checked after the slip was lost. The new
cash code also had a screen-to-screen import cycle and no narrow-window proof.

* **Simplified.** `cash_text.dart` now holds the amount parser, minor-unit text,
the two error sentences and the short-id helper. Both screens import it, so the
`cash_close_screen` ↔ `handover_inbox_screen` cycle is gone.
* **Layout proof and a real fix.** Widget tests render the close screen and the
inbox at 360 px and 1440 px. They found a 70 px overflow in the queue heading row
at 360 px; that row now stacks the heading and the send button below 400 px.
* **Reopen.** `POST /v1/cash/days/{cashDayId}/reopen` needs `cash.reopen`, a key
and a reason of four characters or more. The store locks the day, allows only
`closed` or `disputed`, appends a `cash.reopen` event to the append-only
`school.tenant_audit_events` chain, and sets the day back to `open`. A retry with
the same key returns the day without a second event. Migration `010` drops the old
one-slip-per-day key; the handover trigger still allows one slip per open cycle.
The superseded slip is hidden from the inbox and the receipt guard refuses it.
* **Branch timezone.** `BranchTimezone` reads `school.branches.timezone_id`. Open
and close pass "today" in that zone, `CashTotal` groups payments by the branch
date, the sync applier links a payment to the day open on the branch date, and
migration `010` replaces the closed-day guard with the same rule. `dateOnly` now
uses the time's own calendar, not UTC. Go embeds `time/tzdata` for Windows.
* **Code check.** `POST /v1/cash/handovers/verify-code` needs `cash.receive` and
answers `{valid: true|false}` by comparing the printed code with the stored
SHA-256 hash. It never returns the code.
* **Checks.** `go vet` clean. Go unit tests green. `server/scripts/integration.sh`
green with 15 migrations, including the reopen/code test, the closed-day refusal
with SQLSTATE CC001, and the Karachi-date test. `flutter test test/cash/cash_close_test.dart`: **7 pass**. The contract now
has **43 paths**.
* **Still open.** No reopen or code-check control on the device screen; the
branch timezone is used on the server, and the device sends its local date. A
persisted second-principal approver and expense capture remain.

### 2026-12-14 (night) — the open command; close review

**Why.** A close needs a cash day. Nothing created one, so the routes could not work
in a real deployment. The review also found a wrong receipt error.

* **Open command.** `POST /v1/cash/days` needs `cash.close` and creates the day for
  one counter and business date. The caller becomes the collector. The unique key on
  `(tenant_id, branch_id, counter_code, business_date)` makes the insert safe: the
  same collector's retry returns the stored day with 200, and another collector gets
  409 `cash_day_owned`. A payment links to that day at apply time, so the close now
  works end to end.
* **One owner.** `CloseService.Close` refuses a cashier who does not own the day
  (`ErrNotCollector`, 403). The integration close runs as the collector.
* **Receipt error fix.** `InsertHandoverReceipt` reported every check violation as
  "already received". Now `23505` is `ErrAlreadyHanded`, and `23514` or the trigger's
  `P0001` is `ErrReceiptInvalid` (409 `receipt_rejected`). A receipt that breaks a
  rule no longer says it was already received.
* **Smaller review fixes.** A currency in the close body that differs from the day is
  refused. The cashier id must be a UUID before it reaches a uuid column. The
  future-date rule allows one day of slack, because the server clock is UTC and the
  device date is local; an early-morning open in PKT is no longer "the future".
* **Checks.** Go unit tests and `vet` green. `server/scripts/integration.sh` green,
  including `TestPostgresOpenDayThenClose` (open, retry, another cashier, a linked
  payment, close at 750000) and the existing close tests. The contract now has
  **40 paths**.
* **Still open.** No close screen and no offline close queue. No route reopens a day.
  Business dates use UTC until a branch timezone is stored.

### 2026-12-14 (night) — runtime-role proof, close screen, handover inbox

**Why.** The close store was tested as the database owner, so row-level security
was not proven. MON-06 also needed its two screens and an offline close path.

* **RLS proven end to end.** `testsupport.RuntimeURL` adds
  `options=-c role=cc_api_runtime` to the test URL; a new test reads `current_user`,
  sees zero rows without tenant context, sees only its branch under context, and has
  a cross-branch insert refused. The open, close and unlinked-cash tests now run under
  that role. The integration run exits 0.
* **Reads the screens need.** `GET /v1/cash/days/{id}` returns the day plus the
  ledger's cash and unlinked cash, for the collector only. `GET /v1/cash/handovers`
  lists slips with no receipt for a `cash.receive` holder; the store carries the
  token's permissions so the receipt policy decides what is visible.
* **Cashier close screen** at `/cash`: open the counter, see the ledger cash, close
  and show the verification code once. A close that cannot reach the server is kept
  with its idempotency key in `workspace_meta` and sent later.
* **Collector handover inbox**: list slips, enter the count, require a reason for a
  difference, choose accept or dispute, and show the variance.
* **Strings** are in English and Urdu; `flutter gen-l10n` regenerated the delegate.
* **Checks.** Go unit tests and `vet` green. `server/scripts/integration.sh` green
  including the new RLS test. App: `flutter analyze` no errors, full suite
  **145 pass, 0 fail**. The contract now has **41 paths**. One print test failed in
  an earlier parallel run and passed on its own and in the next full run, so it is
  flaky, not a regression.
* **Still open.** No reopen route. Business dates are UTC until a branch timezone is
  stored. The screens were not viewed in a running desktop window.

### 2026-12-14 (evening) — shift link, close store, close routes

**Why.** MON-06 needed the link the previous entry named as missing: expected cash
for one shift, not for every counter in a branch on a date. Then the store and the
routes that use it.

* **Shift link.** Migration `009` adds `cash_day_id` to
  `school.fee_ledger_entries`. A composite foreign key
  `(tenant_id, branch_id, cash_day_id)` keeps the day in the same tenant and branch,
  and a check keeps the link on `payment` rows only. The sync applier sets it to the
  cash day that is open for the payment's UTC date. A payment taken before a day
  opens stays unlinked and is reported, never guessed.
* **Rules split.** `fees/close.go` now has `PlanSlip` (the cashier's side: float,
  shift cash, expenses, total) and `PlanReceipt` (the second person's count,
  variance, reason, outcome). The earlier combined planner mixed the two commands
  the schema keeps apart.
* **Store.** `fees/close_store.go` reads the cash day, sums the cash linked to it in
  one statement, and writes the slip and the receipt idempotently. The slip number
  is `HS-<date>-<counter>-<random>`. The verification code is 8 printable
  characters; only its SHA-256 hash is stored, and the code is returned once.
  A retry after the day closed returns the stored slip (the service checks the
  close key before it refuses a closed day).
* **Service and routes.** `POST /v1/cash/handovers` closes `cash.close`; a client
  cash figure that differs from the ledger is refused, and unlinked cash stops the
  close. `POST /v1/cash/handovers/{handoverId}/receive` receives with
  `cash.receive`. Both use the token's tenant and branch, an idempotency key, and
  the existing database triggers for the arithmetic and the two-person rule.
* **Checks.** Database suite **97 checks, 14 migrations**; Go unit tests and `vet`
  green; `server/scripts/integration.sh` green, including the shift-link assertion,
  two close store tests and six route tests. The contract records both routes.
* **Still open.** No route opens a cash day, so a real deployment cannot create the
  row a close needs. The device sends no counter and has no close screen or offline
  close queue. The business date is UTC until a branch timezone is used.

### 2026-12-14 (later) — reversal strings, 007 proven, payment foundation

**Why.** Four items were open after the MON-06 start: the reversal history screen
hardcoded English, migration `007` was untested, the new code had not been
reviewed, and the server still could not record how a payment was made or write
an accepted payment into the ledger.

* **Localisation.** The reversal history screen now reads every string from the
  ARB files: title, subtitle, empty state, error state, retry, approved-by,
  original-receipt link, dialog title, missing-original note, advance kept,
  unchanged note and Close. EN and UR are both filled, `flutter gen-l10n`
  regenerated `packages/l10n/lib/gen/**`, and a test pumps the screen in Urdu.
* **Migration 007 proven.** `database/tests/closed_day_tests.sql` checks a day
  with no close, an open day and a closed day, plus a reversal on the closed day
  and a second branch. The runner now reports **95 PostgreSQL checks across 13
  migrations**.
* **Review fixes.**
  - `007` refused a reversal posted on a closed day, which contradicted its own
    rule that a reversal is the correction path. A reversal now always posts, and
    the refusal uses SQLSTATE `CC001` so the server can name it without reading
    the message text.
  - The approver guard failed open: an unset `CAMPUSCORE_REVERSAL_APPROVAL_LIMIT_MINOR`
    skipped the second approver for every amount. It now fails closed, and `api`
    logs a warning at start.
  - `PlanClose` skipped the future-date check when the caller forgot `Today`, and
    reported a wrong outcome under the missing-reason error. `Today` is now
    required and a mismatch has its own `ErrCloseOutcome`.
  - Removed `UnavailableReversalHistory`, which nothing used.
* **MON-06 foundation on the server.** Migration `008` adds `payment_method` to
  `school.fee_ledger_entries` with the five device methods and a `NOT VALID`
  check that every new payment row carries one. `fees/payment.go` plans one
  payment row from an operation. `syncapi.PaymentLedger` runs inside the same
  transaction as the inbox row: an accepted payment is written to the ledger once
  with its method, and a payment for a closed day rolls the whole batch back and
  answers 409 `closed_day` instead of retrying forever or dropping the money.
* **Verified.** App suite **140 pass, 0 fail**; `go test ./...` and `go vet ./...`
  green; `server/scripts/integration.sh` green on PostgreSQL 18.7, including the
  two new ledger tests; database suite **95 checks, 13 migrations**.
* **Still open.** The close store and route, the close screen, and the server-side
  reversal operation (see the next section).

### 2026-12-14 — MON-05 closed, MON-06 started

**MON-05 check.** All three steps and both acceptance items hold. A receipt or
ledger entry has no edit or delete path: the app writes append-only operations and
the tenant triggers reject an update or delete. The approver cannot be the cashier:
`PlanReversal` enforces it and the counter now refuses it before a queue write.
The missing piece was step 3, a link from the reversal to the original receipt.
That is now `fees/reversal/reversal_history.dart` and its screen, opened from the
counter's "Reversals" action; it reads the compensating entry and the original
receipt from `local_entities` and shows the original unchanged.

**MON-06 started.** `fees/close.go` decides one close: expected total, variance,
a reason for any difference, two distinct people, and no hidden variance under an
`accepted` outcome. `database/tenant/007_closed_day_guard.sql` makes a closed cash
day refuse a back-dated receipt at the database. Six policy tests pass and the
migration applied in the integration run.

**Deliberately not built yet:** the close store, the HTTP routes and the close
screen. Expected cash needs the shift's cash receipts, and the server ledger has no
payment-method column; the sync path also does not yet write accepted payment
operations into `school.fee_ledger_entries`. Building a close route before those
two records exist would let the server store a figure it cannot check. The next
step is the ledger domain handler plus a method column, then the close store and
screen.

**Verified:** app suite **139 pass, 0 fail** on Flutter 3.50.0 in WSL Ubuntu;
`go test ./... -race` green in `golang:1.27`; `integration.sh` passed on PostgreSQL
18.7 with all tenant migrations including `007`.

### 2026-12-13 (final night) — print-time check, print audit, student projection

**Why.** The three items left open by the previous session. Two are done in full;
the third stops where money correctness does.

* `workspace_receipt_number.dart` — checks the stored block with the pinned ed25519
  key before it advances `next_number`, so a block changed on disk cannot print.
  `receipt_block_client.dart` treats an old 32-byte HMAC block, or a block with no
  pinned key, as absent and asks the server again.
* `print_audit.dart`, `print_audit_screen.dart` — read-only audit over
  `receipt_number_issue` and `receipt_print_job`, opened from the counter. It lists a
  spent number, and each queued, printed or failed page with paper, language,
  attempts and the failure reason. English and Urdu strings.
* `GET /v1/sync/projection/students` — paged active students under tenant RLS with a
  `(updatedAt, id)` cursor and the same branch and device rules as pull.
  `StudentProjectionApplier` writes a page into `local_entities` as `student`; the app
  pulls it after the window opens when a device token is set, and a failed pull leaves
  the last projection in place.
* **Deliberate stop: voucher rows are not projected.** The counter needs
  `outstandingMinor`; the server has charge rows but no payment-allocation record, so a
  number it computed could overstate a due. A wrong amount is worse than a missing
  row. The next step is a `school.fee_payment_allocations` row written when a payment
  is accepted, then the voucher page over it.
* **Verified:** app suite 134 pass on Flutter 3.50.0 in WSL Ubuntu (was 124), sync_client
  54 pass 1 skip, l10n 2 pass, `go test ./... -race` green in `golang:1.27`,
  `contracts/openapi.yaml` parses (37 paths, 21 schemas).

### 2026-12-13 (late night) — verifiable receipt blocks, reversal action, late entries

**Why.** The recorded next steps were the device-side signature check, the reversal
button and the late-entry screen. All three are now built and run.

* `server/internal/receiptblock` — an ed25519 signer next to the HMAC one, an
  `Algorithm()` on each signer, and `GET /v1/sync/receipt-blocks/public-key`.
  `POST /v1/sync/receipt-blocks` now says how the block is signed and includes the
  public key, so a device verifies at intake. `cmd/api` prefers
  `CAMPUSCORE_RECEIPT_BLOCK_ED25519_KEY` and warns when only the HMAC key is set.
* `apps/campuscore/.../receipt_block_client.dart` — verifies the ed25519 signature over
  `ccb1|tenant|branch|device|first|last|keyId` (the same bytes `receiptblock.Payload`
  builds), refuses an HMAC block it cannot verify, and pins the key id and public key in
  `workspace_meta`. `cryptography` is now a direct app dependency.
* Fee counter — "Reverse this receipt" opens a reason dialog, appends one negative
  `finance_ledger` operation and shows the reversal; the receipt stays on record.
* `/late-entries` — a new screen and repository over the outbox, listing backfill
  evidence by real original time with the entry time kept separate; EN/UR strings.
* **Verified:** app suite **124 pass** on Flutter 3.50.0 in WSL Ubuntu (was 113), sync_client
  **50 pass, 1 skip**, l10n **2 pass**, `go test ./... -race` green in `golang:1.27`,
  `contracts/openapi.yaml` parses (36 paths, 19 schemas). Not done: a print audit screen,
  re-checking a stored block at print time, and the server push of student/voucher rows.

### 2026-12-13 (later night) — MON-05 server completion and ledger routes

**Why.** The reversal policy was proved but unusable: nothing wrote the mirror entry
and no route served it. The ledger store had the same gap. Both were the recorded next
step, so this session adds the write path, the HTTP surface and their tests.

* `server/internal/fees/reversal_store.go` — `ReversalStore`, `ReversalService`,
  `PostgresStore.FindEntry` and `PostgresStore.InsertReversal`. The insert is append-only
  under the table's unique key; a replay returns the stored row with `Created: false`; a
  key reused for another original is `ErrReversalConflict`. The approval limit is service
  policy, not client input.
* `server/internal/fees/http.go` — generate/list/get voucher routes and the reversal
  route. Tenant from the token, branch from the token's branch list, platform tokens
  refused, minor units only. A stored voucher keeps `detailsMissing` honest.
* `server/internal/ledger/http.go` — post, read and balance routes with `ledger.post` and
  `ledger.read`, and SQLSTATE-free error mapping to 400/403/409/422.
* `server/cmd/api/main.go` — both route sets mount when a database URL is set.
* `server/internal/identity/roles.go` + `docs/architecture/ROLES_AND_PERMISSIONS.md` —
  the six new permission codes and their default holders, so a verified role expands to
  them without a token listing them.
* `contracts/openapi.yaml` — 7 new paths and 5 new schemas (35 paths, 18 schemas, parsed
  with PyYAML). `.env.example` documents the reversal approval limit.
* **Verified:** `bash server/scripts/integration.sh` against PostgreSQL 18.7 applies every
  migration through the checksum runner and passes the whole set, including the 2 new
  reversal integration tests; `go test ./... -race` in the `golang:1.27` container passes
  every package; `go vet ./...` and `go build ./...` are clean on the host. The counter
  screen still has no reversal action.

### 2026-12-13 (night) — device enrolment and a block on a real workspace

**Why.** A signed block was useless on a real workspace: nothing wrote the
`device_identity` row, so the app had no device id to ask with. Enrolment cannot be
self-service — only a platform operator may enrol a device (`server/internal/device`) — so
the smallest honest path is to import what the console already returns.

* `apps/campuscore/lib/setup/device_enrolment.dart` — `DeviceEnrolment` reads the console
  device body (`id`, `tenantId`, `branchId`, `kind`, `fingerprint`, `registeredAt`) plus the
  server address (`apiBase`), and refuses a missing UUID, branch, kind, 64-hex fingerprint
  or non-http address. `DeviceEnrolmentStore` writes `device_identity` **last**, after
  `workspace_meta` keys `device.branch_id` and `device.api_base`, so an interrupted
  enrolment leaves no identity that cannot ask for numbers; a second enrolment is refused
  so a workspace never moves tenant, branch or device silently. `DeviceEnrolmentService`
  enrols, then asks for a block and reports either the saved range or a plain reason.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart` — an unenrolled
  workspace now opens its database and returns the enrolment service with null sync and
  fee repositories, instead of failing with "workspace not open". An enrolled workspace
  reads the branch and server address from its own record (the compile-time
  `CAMPUSCORE_BRANCH_ID` / `CAMPUSCORE_API_BASE` still win), builds the repositories, and
  asks for a block at start-up when the branch has none. The start-up refusal is kept and
  shown by setup, not swallowed.
* `apps/campuscore/lib/setup/tenant_identity_setup_screen.dart` — new "Enrol this device"
  card (paste the console record), and a "This device" card that shows the enrolled branch,
  the saved receipt range or the server's reason, with a "Get receipt numbers" retry. The
  school identity form appears only after enrolment.
* `apps/campuscore/lib/main.dart` — after a successful enrolment the app reopens the
  workspace and runs again, so the sync centre, fee counter and print actions are built
  from the new identity, and the start-up block request runs.
* `apps/campuscore/pubspec.yaml` — `sqlite3` as a dev dependency only, so a test can apply
  the shipped schema to a real in-memory database.
* Tests: `test/setup/device_enrolment_test.dart` (6 cases: parse, four refusals, the
  identity and block write, second-enrolment refusal, offline refusal) and
  `test/setup/device_enrolment_sqlite_test.dart` (real SQLite: `device_identity` row,
  branch and address, `receipt_blocks` row with a 32-byte signature, range read back).
  Shared fakes live in `test/support/fake_device_workspace.dart`.
* `test/setup/tenant_identity_setup_test.dart` (5 widget cases): paste a record and enrol,
  then check the device card shows the branch and `Receipt numbers 1–1000 are saved`; a
  refused block shows the server's sentence and the retry stores the block; both cards are
  checked at 360 px and must not overflow. The first 360 px run found a real defect: the
  device card's title row overflowed by 53 px because a fixed `Row` could not fit the
  status pill. It is now a `Wrap`, so the pill drops to the next line at a narrow width or
  a large text scale.

**Verified.** Full `apps/campuscore` suite in WSL Ubuntu on Flutter 3.50.0: **113 pass,
0 fail** (was 101 before this session). `flutter analyze` reports only the info-level
`material.dart` deprecation notices; no warnings or errors. The SQLite test runs the real
schema, so the enrolment and block SQL are exercised by an engine, not a double. The setup
screen's enrolment and device cards were rendered at 360 px in the widget test, not viewed
on a real display.

**Still open.** No device-side signature check (the HMAC key is server-only); the app
cannot be run on this Windows host (Smart App Control), so no one has seen the setup cards
or a printed page from an enrolled device; no physical printer. An enrolled workspace that
starts offline keeps the honest "no receipt number block" message until a block arrives.

### 2026-12-13 (late) — goldens on Linux, signed receipt blocks from the server

**Goldens.** The three receipt goldens were regenerated on the Linux test host with
`--update-goldens`, because CI renders them there. The full `apps/campuscore` suite is now
**101 pass, 0 fail** in WSL Ubuntu on Flutter 3.50.0 (Windows goldens are no longer the
baseline; Windows still cannot run the test binary).

**Signed blocks.** Printing on a real workspace needed a block of receipt numbers the server
issues and signs, and the table had nowhere to keep a signature.

* `database/tenant/006_receipt_block_signature.sql` — adds `signature_key_id`, `signature`
  (32 bytes, checked), `issued_at` and a device index to `school.receipt_blocks`, and grants
  `cc_api_runtime` `USAGE` on `platform` and `SELECT` on `platform.devices` so the issuer can
  check the device. The table was empty, so `NOT NULL` is safe; the migration says so.
* `server/internal/receiptblock/block.go` — `Service.Issue` checks the device (enrolled,
  active, same tenant), takes `MAX(last_number)+1` for the branch and signs
  `ccb1|tenant|branch|device|first|last|keyid` with HMAC-SHA256. A lost range race is retried
  three times; the database exclusion constraint is what keeps ranges disjoint.
* `server/internal/receiptblock/store_postgres.go` — device lookup and block insert under the
  tenant/branch claims, with SQLSTATE mapping (23503/22P02 → device, 23P01/23505 → overlap).
* `server/internal/receiptblock/http.go` — `POST /v1/sync/receipt-blocks` returns the block,
  400/403/404/409 for the refusal cases and 503 when no key is set.
* `server/cmd/api/main.go` — mounts the route from `CAMPUSCORE_DATABASE_URL` and
  `CAMPUSCORE_RECEIPT_BLOCK_SIGNING_KEY` (+ `_KEY_ID`), a separate key from the push receipt.
* `contracts/openapi.yaml` — the route and the `ReceiptBlock` schema.
* `apps/campuscore/lib/features/fees/print/receipt_block_client.dart` — `ReceiptBlockBootstrap`
  asks for one block when the branch has none and stores it exactly as issued. It refuses a
  short signature, a backwards range, or a block for another tenant, branch or device.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart` — calls it at startup when
  `CAMPUSCORE_API_BASE` is set (optional `CAMPUSCORE_DEVICE_TOKEN`), best effort: an offline
  start keeps the honest "no receipt number block" message.
* Tests: `server/internal/receiptblock/block_test.go` (7 service and route cases),
  `store_postgres_integration_test.go` (real database), `apps/campuscore/test/print/receipt_block_client_test.dart`
  (6 cases). `server/scripts/integration.sh` now includes the package.

**Verified.** DB suite `database/tests/run.sh`: 87 checks, **11 migrations**.
`go test ./internal/receiptblock` passes; the integration test passes against PostgreSQL 18.7
(numbers continue 1..100, 101..200, 201..210 after a restart, a 3-byte signature is refused).
A runtime-role probe (`SET LOCAL ROLE cc_api_runtime`) read one device row and inserted a
block under RLS. The Dart client's 6 tests pass inside the 101-test app suite.

**Still open for end-to-end printing on a real workspace:** nothing writes the
`device_identity` row, so a workspace has no device id to ask a block for; the number issuer
verifies the signature's presence only (no device-side HMAC check yet); Postgres had to be
started for these checks and stays up.

### 2026-12-13 (evening) — tests run on Linux, four fixes
- The Windows test binaries stay blocked by Smart App Control (state 1, code-integrity
  policy enforced). A Flutter 3.50.0 SDK was installed inside WSL Ubuntu and the suites ran
  there: `apps/campuscore` **92 pass, 3 fail**, `packages/sync_client` **50 pass, 1 skipped**,
  `go test ./internal/fees` passes. The three failures are golden pixel diffs only
  (0.60%, 0.79%, 2.26%): the goldens were generated on Windows, so a font-rasterisation
  difference is the cause, not a layout change. Two helpers in WSL make this repeatable:
  `~/bin/cc-flutter <dir> test ...` and `~/bin/cc-go <dir> test ...` (the SDK needs a
  `unzip` shim because the distro has no unzip).
- Fixed from the failures: `PrintQueueScreen._refresh` passed a `Future` to `setState`
  (an assertion in debug builds); the queue screen now loads and prunes in a block body.
  The print-now and add-to-queue tests now pump a frame inside `runAsync`, because the page
  capture needs a frame and the file write needs the real event loop.
- Fixed a real splitter bug: `_splitStatements` in `workspace_database.dart` ignored `--`
  comments, so a semicolon in a comment cut the next statement in half. Comments are now
  skipped for the statement break, and the new schema comment covers it.
- Fixed the fee-lookup test double: it returned tombstoned rows because it ignored the
  `tombstone = 0` predicate the real SQL carries. The product query was always correct.
- Added since the review: one number per saved receipt in `receipt_number_issue` (a reprint
  after a restart reuses it), a guarded block update (`WHERE next_number = ?`) plus a read
  back, printed-job retention (30 days), and a "no open charges" state for a fully paid
  student instead of a failing collect button.

### 2026-12-13 (later) — print reachability, review, MON-05 policy
- The print button stays hidden because nothing wrote the tenant letterhead. The setup
  screen is now a real form: `TenantIdentityStore` upserts the six `tenant.*` keys in
  `workspace_meta`, writing the school name last so an interrupted save leaves no partial
  letterhead. `main.dart` holds a `ValueNotifier<FeeCounterPrinting?>` and rebuilds it after
  a save, so `/fees` gains the print action without a restart; a workspace with a saved
  identity now starts at `/home` instead of the setup screen. The setup screen no longer
  dead-ends: after a save it opens the app.
- Review of the new fee and print code removed or fixed: `WorkspaceTenantIdentity` moved
  out of the print queue file into `setup/tenant_identity_store.dart` (an unused
  `tenantId` parameter is gone); `WorkspaceServices` lost the never-read `printQueue`
  field and builds printing from a closure; `ReceiptPrintDialog` prints and queues through
  one `_run` helper instead of two copied try/catch blocks; the number issuer skips an
  exhausted block instead of reporting the branch as used up; a second print attempt for
  the same saved receipt reuses its number; a failure to record a queue error no longer
  leaves the row stuck busy.
- MON-05: `server/internal/fees/reversal.go` adds the reversal policy (mirror, reason,
  policy limit, second approver who is not the cashier, `reversal/<key>` idempotency,
  reversal of a reversal refused) with `reversal_test.go`. The store write, HTTP route and
  counter screen need files outside MON-05's list, so they are not built.
- Verified here: `flutter analyze` in `apps/campuscore` is info-only (**17** `material.dart`
  deprecations, no warnings or errors); `go build ./internal/fees` and `gofmt -l` pass.
  **Not run:** the new Dart and Go tests, because Smart App Control blocks
  `flutter_tester.exe` and Go test binaries, and Docker Desktop is not running for the
  container fallback.

### 2026-12-12 — SYN-06 backup/restore and a real test stack

- Test setup fixed at the cause. The `dependency_overrides` that forced `sqlite3` 2.9.4 and
  `path_provider_foundation` 2.4.1 are gone; the app now resolves `sqlite3` **3.9.3** and
  `path_provider_foundation` **2.6.0** (`objective_c` 9.6.4), with no override. The crash
  was the Dart 3.13
  front-end compiling the `sqlite3` 3.9 build hook, not the packages. Flutter 3.50.0
  (Dart 3.14.0), already the `.fvmrc` and CI pin, is staged at `.fvm/flutter_sdk`; with it
  every `flutter test` in `sync_client` and `apps/campuscore` runs, native hooks included.
- SYN-06 client: checkpoint, AES-256-GCM seal under the workspace key with the manifest as
  authenticated data, flushed atomic write, manifest row, verify by restoring to a scratch
  file with `integrity_check` and per-table counts, staged restore with a safety snapshot,
  retention, restore drill with a JSONL log, and a new-device bootstrap that checks device
  approval and tenant/branch scope before it restores and resumes the pull cursor.
- SYN-06 server: `server/internal/backup` signs format, manifest and payload with
  HMAC-SHA256, refuses any changed byte or row count, refuses another tenant, and proves
  identical counts after a target restore.
- Live workspace encryption is real now. The app selects `source: sqlcipher` in the
  `sqlite3` build hook; the opener applies `PRAGMA key` first, refuses a plain SQLite
  library instead of falling back, and runs `PRAGMA integrity_check` on every start. A
  Linux Docker probe on the real opener reports SQLCipher 4.21.0, refuses a wrong key,
finds no plaintext marker in the file, and shows raw SQLite cannot read the schema.
  **Local limit:** Smart App Control blocks the unsigned SQLCipher DLL on this PC.
- SYN-07 backfill: a reserved `backfill` payload object carries source, original time,
  entry time, person and reason; it survives a pull into the local projection; the report
  keeps the real time and lists late entries separately; the replay planner proves 10k
  operations stay at or below 60 per minute.
- Design generators: 116 icons with duplicate-path and stale-output gates; the token
  generator now emits the full type scale, motion timings and easing points, border and
  icon sizes, breakpoints and a new radius/elevation step; the theme reads those tokens
  instead of hard-coded sizes. Both generators support `--check` for CI drift. The icon
  generator also renders `design/icons/contact-sheet.html` (44 px and 22 px) for visual
  review; the bed and gauge shapes were corrected after that review.
- The SQLCipher probe now proves the whole encrypted path: it creates a backup from the
  live encrypted workspace, verifies it, refuses a wrong backup key, refuses a tampered
  file byte-for-byte, restores into a new folder and reads the marker row from the
  restored SQLCipher database. `PROBE OK` reports every step.
- Shared key helpers: `workspace_key.dart` now owns the length check, the hex form and
  the `PRAGMA key` statement. The opener, backup crypto, restore drill, new-device
  bootstrap and backup service call them, so the four previous copies are gone.
- MON-01: the ledger has a PostgreSQL store. Posting is one transaction with an
  idempotency key, a retry returns the first journal, the database trigger refuses an
  unbalanced entry, and UPDATE/DELETE are refused. The store never sets
  `app.tenant_admin`; `Get` and `Balance` now take a branch and filter on it in SQL, with
  RLS as the second layer. Six integration tests pass against a migrated PostgreSQL 18.7
  database, including branch isolation and a raw SQL insert that fails at commit.
- The standard integration runner now owns one package list and includes
  `./internal/ledger`. It also accepts `CAMPUSCORE_TEST_DATABASE_URL` to run against an
  existing migrated database, which is how the new CI `integration` job runs it. The job
  uses a PostgreSQL 18.7 service and the real migration runner.
- MON-02: the fee engine builds monthly vouchers from a versioned plan. Heads can be
  class-scoped; sibling and approved concessions are applied in a fixed order with caps;
  part months are pro-rated by active days with half-up rounding in paisa. The calculator
  is now pure: the in-memory `Generator` and its second idempotency layer are gone. The
  new `fees.PostgresStore` writes each voucher as one append-only charge in
  `school.fee_ledger_entries`, whose unique `(tenant_id, idempotency_key)` index keeps
  tenant/branch/period/student unique. A new process that reruns the period gets
  `Created: 0` and the first stored row; changing the plan does not change the stored
  amount. Migration `tenant/005` adds `school.fee_voucher_lines`, so a stored voucher
  keeps its heads and discounts and `Get` reprints it without the plan version. Seven
  integration tests cover restart, plan change, zero vouchers, scope, bad keys, unknown
  students, the append-only trigger and the stored breakdown.
- MON-03: the offline fee counter lives in `apps/campuscore/lib/features/fees/**`. It
  searches students, lists dues oldest first, allocates a partial or advance payment in
  paisa, and writes the receipt as one `finance_ledger` operation with the receipt key as
  its operation id. The local entity guard makes ten taps or syncs one receipt. It is now
  routed at `/fees` through an injected `FeeCounterRepository`; the search row stacks under
  480 px, and a 360 px shell test opens it in English and Urdu. Two new Dart tests cover
  that narrow route.
- MON-04: `apps/campuscore/lib/features/fees/print/**` renders a tenant-led receipt on A4,
  A5 and 80 mm thermal paper in English and Urdu, and allocates receipt numbers from a
  branch-scoped device block that is saved before printing. The rendered page is captured
  and written as a real PDF 1.4 file, then sent to the OS print spooler (`lp`, or the
  Windows print verb through PowerShell). Three goldens and 19 print tests pass. The sample
  PDF opened in `pypdf` as 1 page, A4 MediaBox, 1 image.
- Fee lookup and print queue (2026-12-13): `WorkspaceFeeCounterLookup` reads the synced
  `student` and `fee_voucher` rows from `local_entities`, filters by tenant and branch in
  SQL, skips tombstones, non-positive vouchers, unknown students and unreadable payloads,
  and searches by name or admission number. The counter's print path is real: a saved
  receipt issues a number from `receipt_blocks`, opens `ReceiptPrintDialog` (paper and
  language choice, preview, print now or add to queue), and `PrintQueueScreen` prints,
  retries or removes a stored job. The new local table `receipt_print_job` keeps the
  captured PNG, paper, language, state, attempts and last error; it is added to
  `database/local/001_device_workspace.sql` and copied into the Dart constant by the new
  `tools/build_workspace_schema.py`. `workspace_sync_bootstrap.dart` now returns a
  `WorkspaceServices` bundle (Sync centre, fee counter, queue, optional printing), and
  `main.dart` injects all of it. Verification is **STATIC**: `flutter analyze` is
  info-only (17 deprecation notices), and the new tests could not run because Smart App
  Control now blocks `flutter_tester.exe` on this PC (`Permission denied`),
  and the 3.47.7 system SDK cannot compile the pinned package set.
- Legacy vouchers: a charge saved before migration 005 has a total but no detail rows.
  `Get` marks it `DetailsMissing`, `Reprint` refuses it with `ErrDetailsMissing`, `List`
  reports the flag, and `Save` refuses any new voucher without heads. One integration
  test covers all four paths.
- Stores: the ledger and fee stores read the PostgreSQL SQLSTATE instead of matching
  message text. Foreign-key and invalid-uuid failures map to `ErrAccount`/`ErrStudent`,
  check failures to `ErrLine`/`ErrVoucher`, and the ledger's deferred balance trigger to
  `ErrUnbalanced`. A new ledger test proves both account failure paths.
- Review: the ledger's branch filter is now in the SQL predicate as well as RLS, and the
  fee store never sets `app.tenant_admin` either. Known weakness: the small
  `setTenantContext` helper is duplicated in `ledger` and `fees` because MON-02's file
  list does not allow a shared package; both copies set only tenant and branch.
- Also fixed: `workspace_paths_test` compared a Windows path with `data/`, so it failed on
  this machine; it now normalises the separator.
- Verified: `flutter analyze` is info-only; `flutter test` in `sync_client` **50 pass, 1
  skipped**; `apps/campuscore` **64 pass** (3 goldens and 10 PDF/print tests included);
  `ui_kit` **18 pass**; `bash server/scripts/integration.sh` exits 0 with **7 ledger** and
  **8 fees** tests;
  `go vet ./...` clean in `golang:1.27`. The SQLCipher probe still passes on Linux:
  `PROBE OK` (cipher 4.21.0).

### 2026-12-11 (last) — SYN-05 edge node and SYN-04 real storage

- Edge: `server/internal/edge` accepts pushes into a fsynced append-only journal before it
  answers, forwards the operations unchanged, and signs its own deterministic receipts.
  A WAN failure leaves work queued; the run loop retries. Cloud dedupe by operation id
  means an operation relayed twice, or through both paths, has one effect. A restart
  replays the journal; a torn final line from a crash is the only line discarded.
- Ladder: `cloud → edge → peer → local`; peer is reported unavailable until peer sync
  lands, and local is always available.
- Sync centre storage: `LocalSyncStore` reads the real `outbox` and `conflict_queue`, and
  a choice appends a new operation plus marks the conflict resolved in one transaction.
  `OutboxWriter.write(inTransaction: true)` shares that transaction, so a crash cannot
  leave one without the other. Tests prove the old operation row is unchanged.
- Urdu visual defect: button labels used the Latin font because button themes were built
  before `forLocale` swapped the text theme. `forLocale` now swaps the button label style
  too. Narrow (480) and wide (1280) renders in English and Urdu were checked.
- Local test environment (superseded on 2026-12-12): `path_provider_foundation` was
  pinned to 2.4.1 and `sqlite3` to 2.9.4 in `apps/campuscore`. Both overrides are removed;
  the real `sqlite3` 3.9.3 runs under the pinned Flutter 3.50.0.
- Verified: `go test ./internal/edge -race` passes in `golang:1.27`; `flutter analyze`
  clean; `flutter test` in `apps/campuscore` **31 pass**; ui_kit **17 pass**.

### 2026-12-11 (earlier) — SYN-04 conflict queue and Sync centre

- Screen: `SyncCentreScreen` shows queued count, oldest age, last sync, conflict count and
  lease state, then the review cards and the outbox. All ages are relative to an injectable
  clock, so tests do not depend on the wall clock.
- Conflict: each card shows this device's version and the cloud version with their
  revisions. "Keep this device's version" and "Keep the cloud version" both call
  `resolveWithNewOperation`; nothing writes to the old record. A failed choice keeps the
  card visible and says so.
- Offline: the banner names attendance, fee collection, gate scans and marks as still
  working on the device and queued for the connection's return. A read-only or expired
  lease adds its own notice.
- States: loading, error with retry, denied, empty, ready, offline, read-only, conflict,
  resolved and failed. The shell uses `UnwiredSyncCentreRepository`, which reports zero
  queued changes rather than inventing a queue.
- Verified: `flutter analyze` clean; `flutter test` in `apps/campuscore` **26 pass**
  (10 new in `sync_centre_test.dart`); `flutter test` in `packages/l10n` **2 pass**.

### 2026-12-11 (earlier) — SYN-03 pull and cursors

- Server: `POST /v1/sync/pull` validates tenant, device, cursor and limit, refuses a cursor
  beyond the stream with 409 and a branch outside the token with 403, and returns at most
  `limit` accepted changes in commit order. `hasMore` comes from one extra row, not a
  count. A token with no branch list is tenant-wide; a list cannot be widened.
- Payload: migration `tenant/004` adds `payload_json` to `school.sync_inbox` with a default,
  so existing evidence rows stay valid and the append-only trigger is not fired.
- Client: `PullApplier` applies a page and writes the cursor in one transaction. A crash
  before commit leaves both behind; the retry reuses revisions to skip what already
  landed. Out-of-order pages, a cursor that does not match the last change, and a change
  from another branch are refused before any SQL.
- Verified: sync route tests and the real-Postgres inbox/pull test pass with `-race`;
  integration suite green; database suite **87 checks** with **9 migrations**; OpenAPI
  parses (28 paths); the pull applier passes 8 checks through a JIT harness; `flutter
  analyze` clean on `sync_client`.

### 2026-12-11 (earlier) — SYN-02 push endpoint and durable inbox

- Push: `POST /v1/sync/push` now exists. It checks the principal is tenant-scoped, the
  tenant matches, the branch is inside the token's branch list, the device is enrolled and
  active, the actor is the token subject, the schema version is supported and the payload
  hash matches the payload. An append-only entity refuses `update`.
- Inbox: migration `tenant/003` adds `school.sync_inbox` with RLS, branch scope, an
  append-only trigger, one row per operation id and a unique accepted device sequence.
  Committing a batch takes a per-tenant advisory lock.
- Restart safety: `syncproc` can now be rebuilt from durable state (`State`,
  `NewFromState`). Device sequences, entity revisions and the commit index are derived
  from accepted inbox rows, so a restart does not accept a gap or replay an old version.
- Receipts: HMAC-SHA256 over a fixed claim set (tenant, operation, disposition, revision,
  commit index, payload hash), so a replay returns the same receipt for the same outcome.
  No `CAMPUSCORE_RECEIPT_SIGNING_KEY` means 503.
- Verified: full Go suite `-race` green in `golang:1.27`; integration suite green on a
  throw-away database, including the real inbox replay and resume test; database suite
  **87 checks** with **8 migrations**; OpenAPI parses with 28 paths; `go vet` clean.

### 2026-12-11 (earlier) — SYN-01 outbox writer, token and workspace repairs

- Two real breakages were found and fixed at the cause. `tools/build_tokens.py`
  lowercased the whole first word of a token key, so `CcLayout` came out as
  `sidebarcollapsed`/`contentmax`/`touchmin`/`touchpreferred` and `theme.dart` no longer
  compiled; every `flutter test` in `ui_kit` failed at load. The generator now keeps an
  existing camelCase tail, `tokens.g.dart` is regenerated and ui_kit's 17 tests pass.
- `packages/sync_client/lib/src/db/workspace_database.dart` had an invalid return type
  (`List>`); it did not compile at all. Now `List<Map<String, Object?>>`.
- SYN-01: the outbox writer commits the local entity change, the device sequence and the
  outbox operation in one `BEGIN IMMEDIATE` transaction; any failure rolls all of them
  back. Unknown entity types fail closed before any SQL, a stale `baseRevision` is a
  `StaleRevisionException`, and append-only entities refuse `update`. The class comes
  from a registry that mirrors the server's `syncproc.Policy`; payload hashes use
  canonical JSON and an in-package SHA-256.
- Verified: sync_client, ui_kit, campuscore and super_admin `flutter analyze` clean;
  ui_kit 17 tests and l10n 2 tests pass; the outbox 9-check harness passes on the JIT.
  `flutter test` in `sync_client` is still blocked by the native-asset hook
  (`objective_c` fails to compile against `dart:typed_data` on this SDK), so the repo
  test files run in CI, not here.

### 2026-12-11 (earlier) — CON-07 support access, device console screen and heartbeat

- CON-07: `server/internal/support/**` (grant, revoke, check, transparency, HTTP) with unit and real-Postgres tests; wired in `cmd/api`.
- Device console screen: `apps/super_admin/lib/features/devices/**`, new Devices tab in tenant detail, `DeviceRepository` in `console_api.dart`.
- Device heartbeat: `Service.Heartbeat`, `Store.Touch`, route `platform.device.heartbeat`, unit + integration tests.
- Verification: full `go test ./... -race` green; device + support integration tests green; Flutter 28 tests + analyze clean.

### 2026-12-11 (last) — CON-06 device leases, trial snapshots and the console smoke test
* Devices: enrolment is a platform action and binds a school device to a branch; the
  fingerprint (SHA-256 of the public key) is unique, so one physical device cannot be
  enrolled twice under two tenants. The console device is the only branch-free kind.
* Leases: an ed25519-signed compact token carries tenant, device, branch scope, entitlement
  version and policy hash, trial end, revocation epoch, max offline hours and a server time
  anchor. `lease.Check` keeps the existing semantics: a cloned lease locks, a rolled-back
  clock degrades to read-only, a stale epoch locks.
* Revocation: the device row and `platform.revocation_epochs` change in one transaction, so
  a lease issued before the commit is below the new epoch; re-revoking does not raise it.
* Migration `platform/006` adds the branch binding and a trigger rejecting a branch from
  another tenant. `MIGRATIONS.md` records its rollback.
* Trial → entitlement: starting (or restoring) a trial publishes a snapshot with
  `planCode = trial` and the trial's limits; a signing failure is logged and never undoes
  the trial. The console therefore reads trial limits from a signed snapshot.
* Console smoke: the exact call order of `console_api.dart` runs against the real handlers
  and a migrated database. It found two real defects: tenant creation wrote the token
  subject into `created_by_platform_user_id` (FK), and audit events had the same problem
  and were being dropped with a warning — both now resolve the operator row inside the
  statement, and the test asserts the audit chain has an attributed actor.
* A flaky `credential` test was fixed at the cause: it tampered with the trailing base64
  characters of a signature, which only carry padding bits, so the decoded signature was
  sometimes still valid. It now flips a leading character and passes 20 consecutive runs.
* Verified: Go suite green incl. `-race` in the container (device, trial, entitlement,
  consoleapi); 6 integration suites pass, including the console smoke test, on a
  throw-away database; database suite **76 checks** with **7 migrations**; `flutter analyze`
  clean and 28 console tests pass; `tools/validate_catalogue.py` OK (566 features); OpenAPI
  parses with 23 paths.

### 2026-12-11 (later still) — CON-05, role seeding and the wired console
* Entitlements: a plan and a trial grant produce the same kind of versioned snapshot. The
  hash covers only the policy, so a re-publish with identical limits keeps the hash while
  the version advances. Publishing writes the snapshot and the limit rows in one
  transaction; the branch quota reads the same rows.
* Caps: `EnsureCap` refuses with the cap, limit and current count; `EnsureCapTx` performs
  the check inside the caller's transaction under the publish lock, so a plan change
  cannot land between the check and the write. Zero is a cap, never unlimited.
* Signing: HMAC-SHA256 behind a `Signer` interface; the key id is stored with the
  snapshot. No key configured → 503 on publish, reads and simulation unaffected.
* Roles: `identity.TenantRolePermissions` expands verified tenant roles when the token has
  no `permissions` claim. A test parses `ROLES_AND_PERMISSIONS.md` and fails if a
  documented role is missing, an invented role appears, or the documented cash defaults
  are not held.
* Console: the app now has a tenant directory and a detail screen with the invitation,
  branch and trial features as tabs, backed by a `dart:io` client with typed error
  mapping and `--dart-define` configuration.
* Verified: Go suite green incl. `-race` (identity doc tests run with the repository
  mounted); entitlement route and unit tests; 4 integration suites on a throw-away
  database; `flutter analyze` clean and 28 console tests pass.

### 2026-12-11 (later still) — CON-04, permissions on tokens, live Postgres tests
* Trial persistence: `trial.Store` with a Postgres and an in-memory implementation. A
  per-tenant advisory lock plus a version check means two operators cannot both act on a
  stale trial; `Commit` writes the state change and exactly one event or nothing.
* Replay is checked before the state machine runs, so retrying `start` after the trial
  moved on returns the original outcome (version, dates, state) instead of a 409.
* HTTP: GET/PATCH routes mount from `trial.Mount` on the same mux as the console API,
  with the shared policy engine and 409 for an invalid transition. Migration
  `platform/004` adds `purge_scheduled_at`, so the retention wait is not reset by a
  restart.
* Permissions: `identity` reads the `permissions` claim and expands a verified
  `super_admin` to `*`; `httpx.Principal` carries it; `consoleapi` and `trial` decide with
  `policy.Decide`, and the tenant branch request no longer relies on the admin claim.
* Live database tests found three real defects that unit tests could not: invite
  `created_by_platform_user_id`, branch `assigned_by` and request `decided_by` were
  written with the token subject instead of the platform user id (foreign key), and
  `branch_requests.state` was never inserted. All are fixed at the cause.
* Verified: Go suite green incl. `-race` in the container; trial route tests cover 401,
  403 by permission, 409, replay header and strict body validation; 17 console widget
  tests pass and `flutter analyze` is clean; database suite **76 checks** with
  **6 migrations**; integration suite green against a throw-away database.

### 2026-12-11 (later) — CON-02 API, CON-03 and invitation email
* CON-03: `branch` package with platform-only provision and retire, a tenant request →
  platform decision flow, and a quota enforced inside the same transaction as the insert
  (`pg_advisory_xact_lock` per tenant), so two approvals cannot both take the last slot.
  Retirement archives (`status = retired`); nothing is deleted. Migration `platform/003`
  adds the branch name and timezone the console needs, with length and blank checks.
* Console API: `consoleapi` mounts tenant directory, invite create/list/resend/revoke and
  accept, branches and branch requests. Every handler re-reads the principal from the
  middleware context and checks platform scope; unknown JSON fields are rejected; the
  invite token is never returned by the API, only mailed.
* Identity: tokens may omit `tenant_id` only when they carry a platform role
  (`super_admin`/`platform*`); `httpx.Principal` now carries `Roles` and `Platform`.
* Email: `mail` package sends through a provider-agnostic HTTP endpoint (Resend shape) and
  falls back to a log-only sender that never logs the recipient. A provider failure returns
  502 `delivery_failed`; the invite stays valid for resend.
* OpenAPI: 18 paths now describe the implemented console routes.
* Verified: Go suite green in the `golang:1.27` container (branch, mail and consoleapi
  tests included; `go vet` clean); Flutter `analyze` clean and 11 console widget tests
  pass; database suite **75 checks** with **5 migrations** applied.

### 2026-12-11 — CON-02 (Tenant Admin invitation)
* Invitation is now the only creation path for a Tenant Admin. `InviteService` mints a
  32-byte token, returns it once for delivery and stores only its SHA-256 hash; expiry is
  derived from `expires_at`, never stored as a mutable status column.
* Single use is enforced in the store, not the caller: the Postgres path locks the invite
  row (`FOR UPDATE`), marks it accepted and inserts `platform.tenant_admins` in one
  transaction, so a replay finds it consumed. The in-memory store enforces the same rules.
* Resend revokes the previous invite first (one live invite per address per tenant, also a
  partial unique index) and re-issues with the original terms; both steps are audited.
* Guards: only a platform principal may invite, revoke, resend or list; the invited role
  must be `tenant_admin`, and `super_admin`/`platform*` codes are rejected by name and by
  prefix (case and whitespace insensitive).
* Audit carries identifiers only — invite id, tenant id, action, reason. The token and the
  invitee address never enter the audit chain or a log line.
* Migration `platform/002_tenant_admin_invites.sql` adds immutable terms, an
  accepted-is-final check, a delete guard (revoke instead) and grants.
* Console: `InvitesScreen` with loading/empty/error/denied/ready states, invitation dialog
  with local validation, resend and confirmed revoke, expiry label from a fixed clock.
* Verified: `go vet ./...` clean; `go test ./...` and `go test ./... -race` pass in a
  `golang:1.27` container (14 new invite tests); 71 PostgreSQL checks pass and all four
  migrations apply through the checksum runner; `flutter analyze` clean; 6 console widget
  tests pass.
* **The suite was red and the module did not build** before this work: `server/go.mod`
  needed `go 1.26.0` (what `go mod tidy` computes for the pinned x/* deps), and
  `internal/credential` imported `fmt` without using it. Once those were fixed, three real
  failures surfaced: `money` accepted `+5` and space-padded literals; `httpx` returned 401
  where a tenant-less authenticated principal should be 403 (both paths now asserted); and
  the `syncproc` idempotency test compared two different payload hashes, so it was really
  asserting that a mismatch is a duplicate. All three are repaired at the cause.
* Workaround for the machine's Application Control policy (any compiled binary is killed),
  used above and worth keeping:
  `docker run --rm -v "$(cd server && pwd -W):/src" -w /src golang:1.27 go test ./... -race`.

### 2026-12-10 (later still) — FND-06 (partial)
* Wrote the Windows packaging skeleton (`infra/windows/**`): Inno Setup script, a
  build orchestrator that fails loudly on a missing prerequisite, and an idempotent Edge
  Node service installer. Both PowerShell scripts pass the PowerShell parser (`PARSE OK`).
* Secret scan of the scripts found no committed certificate, password, thumbprint or key.
* Generated the standard Flutter Windows runner (`apps/campuscore/windows/**`) because the
  app had none: `flutter create --platforms=windows` then copied only the `windows/` folder
  so no `lib/` or `pubspec.yaml` was overwritten. Window title set to "CampusCore".
* **Could not produce the unsigned installer:** Inno Setup 6 is not installed, so
  `build.ps1` stops with `RESULT: UNSIGNED BUILD, NO INSTALLER (ISCC missing)`.
* **Could not verify the desktop build:** the workstation's "latest" Windows SDK
  (10.0.28000.0) is missing the Universal CRT headers (`corecrt.h`, `winapifamily.h`,
  `stdlib.h`), so `flutter build windows --release` fails with C1083 regardless of the SDK
  pin attempted. Complete SDK versions exist on disk (10.0.26100.0) but the Visual Studio
  generator defaults to the broken one. No code change can repair a missing SDK; CI on a
  clean image, or installing the Windows SDK, is the fix.
* `run.sh` / Flutter tests / database checks were not touched this session.

### 2026-12-10 (later) — FND-05, DAT-01, DAT-02
* Started Docker Desktop and the repository's PostgreSQL 18.7 compose service, then drove
  the database suite through the container (the host has no `psql`).
* **62 PostgreSQL checks pass** — tenant isolation, branch scope, append-only ledger,
  double-entry balance, role ceilings, trial length limits, audit hash chain, cashier
  close/receive separation, owner vault isolation. 6 SQLite workspace checks pass on the
  host.
* DAT-01: added the checksum migration runner, migration policy with per-migration rollback
  notes, and acceptance tests proving an idempotent second run and a hard abort on a
  changed migration (`RESULT: MIGRATIONS OK`).
* DAT-02: added explicit cross-tenant read/update/delete checks; all three are blocked.
* FND-05: added the CI pipeline with pinned action SHAs, PostgreSQL service, Go race tests,
  generated-drift gates and the Flutter matrix; validated the YAML parses and that no
  action is unpinned. It cannot be executed from this workstation.
* Note: `run.sh` now needs an interpreter chosen via `PYTHON`; inside the container it
  prints a visible SKIP for the SQLite checks.

### 2026-12-10 — Foundation FND-01 to FND-04
* FND-01: recorded every gate and blocker in `TOOLCHAIN_REPORT.md`.
* Repaired the Flutter SDK cache (`flutter precache -f --universal`); the analyzer crash
  was stale cache state, not a corrupted `sky_engine`.
* FND-02: theme rebuilt on tokens only, semantic `ThemeExtension`, literal-colour guard.
* FND-03: EN/UR generation, RTL verified, Nastaliq at line height 2.0, parity gates.
* FND-04: 264 px sidebar / 76 px rail / drawer, GoRouter permission guard, denied state
  naming the required role, header sync chip with four states.
* Verified: `flutter analyze` clean in both apps; 36 tests pass (17 ui_kit, 2 l10n, 16
  campuscore, 1 super_admin).

### 2026-12-20 — FAM-07 staff, FAM-08 workload (J-04, J-05, J-08)
* FAM-07 staff and HR is implemented in `server/internal/staff` and
  `apps/campuscore/lib/features/staff` with migration `database/tenant/030_staff.sql`,
  encrypted documents, attendance, leave, leave balances, substitution queue entries,
  self-service requests and one-time contract expiry alerts. The fresh-database
  PostgreSQL integration test `TestPostgresStaffPersistenceEncryptionAlertsAndRLS` passes.
  `hr_manager` now lands on an allowed route via `defaultRouteForRoles`, and permission
  denial messages name every granting role.
* FAM-08 workload, substitution and duty roster is implemented in
  `server/internal/workload` and `apps/campuscore/lib/features/workload` with migration
  `database/tenant/031_workload.sql`. It covers teacher load and policy warnings, timetable
  slots, substitution suggestion by free period and subject with fairness and alerts,
  duty assignment with fairness, duty swap requests/approval, operation replay, audit and
  branch RLS. The T1 outbox stores pending operations in `workspace_meta`.
* Verified: `go test ./internal/workload ./internal/academics ./cmd/api` pass; fresh DB
  migrated with 36 migrations and `TestPostgresWorkloadPersistenceAndRLS` passes; l10n
  tests 2 pass; `flutter test test/workload/workload_test.dart` 5 pass and
  `test/shell_test.dart` 19 pass; OpenAPI contract test passes.
* Not verified: visual review of the workload screen, full Flutter suite, and the
  `server/scripts/integration.sh` wrapper.

### 2026-12-21 — FAM-07/FAM-08 reruns and FAM-09 payroll core (K-01 to K-04)
* Re-ran staff and workload Flutter/Go tests and the fresh-database staff test; fixed
  workload Urdu RTL and offline pending/sync visibility, and staff pending count on
  offline open. Added widget tests for partial sync failure, conflict handling, offline
  recovery and retry-while-offline. The full `server/scripts/integration.sh` run now
  passes on a fresh database (37 migrations, 391 cases, 28 packages, exit 0) and the
  full Flutter suites pass (campuscore 397, l10n 2, ui_kit 26, super_admin 28,
  sync_client 54 with 1 skip).
* FAM-09 payroll core is implemented in `server/internal/payroll` and
  `apps/campuscore/lib/features/payroll` with migration
  `database/tenant/032_payroll.sql`: append-only salary profiles and statutory rule
  versions, payroll runs with exact integer-paisa calculation, dry run and what-if
  previews, second-person approval with second factor, release with cash-payout
  acknowledgement and month lock, payslip status/confirmation and watermarked
  English/Urdu payslip opening with an access log, tax advisory, idempotent outbox
  replay and branch RLS. `payroll.read`, `payroll.write` and `payroll.approve` were
  added to the role table, server and shell, with `/payroll` nav and guard. Catalogue
  rows K-01 to K-04 are marked done and generated catalogue docs refreshed.
* Follow-up (same day): the payroll review fixed approve/write permission gating,
  removed premature off-cycle fields, bounded money/slab/component/second-factor
  inputs, hid the payroll status-reason field for read-only users, and made payroll
  run/payslip cards full width. Urdu component themes in `ui_kit` now carry the Urdu
  font, fixing missing input-label glyphs. Added `database/tests/payroll_tests.sql`;
  `database/tests/run.sh` on a fresh PostgreSQL passed 163 checks with 37 migrations
  applied, including `032_payroll.sql`, exit 0 (local SQLite checks skipped: no
  `python3` in the container). Built the Linux debug app with a mock API and isolated
  keyring and visually checked workload, staff and payroll in English and Urdu RTL,
  read-only, payroll offline-pending/sync and conflict, and workload offline/conflict.
  Temporary build/test artifacts were removed. Next in `RUN_ORDER.txt` is FAM-10
  (transport routes and boarding), which is not started.

### 2026-12-21 — setup error readability, staff visual check and FAM-10 transport (L-01 to L-03)
* Setup receipt-block errors now show a readable sentence: `receiptBlockErrorDetail`
  reads problem JSON detail/message/error and rejects raw JSON/HTML, and the
  enrolment catch-all returns a plain sentence. Setup tests 12 pass.
* Reran the full campuscore Flutter suite (410 pass) and a fresh
  `server/scripts/integration.sh` run (38 migrations, 397 cases, 29 packages,
  exit 0). Visually checked the staff screen offline-pending and conflict states in
  a temporary Linux harness with the real screen and bundled fonts under Xvfb
  software rendering: pending shows the queued-offline banner and enabled Sync;
  conflict shows the error banner, conflict banner and disabled Sync. Temporary
  harness/build files were removed.
* FAM-10 transport is implemented in `server/internal/transport` and
  `apps/campuscore/lib/features/transport` with migration
  `database/tenant/033_transport.sql`: routes with stops/capacity/cost/vehicle and
  driver assignment/geofence/privacy window/stop fees, guardian notifications and
  next-period fee changes, consented home pins with an optimiser suggestion,
  battery-aware GPS sampling, privacy-window hiding, stale marking and geofence
  alerts, idempotent boarding scans with parent notifications and deduped missing-scan
  alerts, and an offline outbox for T1 route/stop/boarding changes (live GPS is
  online-only). Added `transport.read/write/track/scan` permissions, `/transport`
  shell nav and guard, English/Urdu `navTransport`, `/v1/transport*` OpenAPI paths and
  schemas, and `database/tests/transport_tests.sql` (run as `out7`).
  `database/tests/run.sh` passed 181 postgres checks with 38 migrations; Go tests for
  transport, identity, academics (including OpenAPI contract) and cmd/api pass,
  as do the transport Flutter tests (8) and shell tests (25). Catalogue rows L-01 to
  L-03 are marked done and generated docs refreshed. Not viewed: the transport
  screen in a desktop window. Next in `RUN_ORDER.txt` is FAM-11.
| FAM-11 stores, uniform and canteen (M-01, M-02, M-05, M-06) — 2026-12-22 | Server, migration, OpenAPI, Flutter client and shell wiring complete. Go unit/HTTP and OpenAPI contract tests pass; Flutter stores and shell tests pass (38). PostgreSQL SQL and integration tests were not run: Docker was unavailable. Catalogue rows marked done. |
| FAM-11 review, DB and visual check — 2026-12-22 | VERIFIED: Docker SQL tests (199 checks) and integration (423 cases, 30 packages) pass; Go and Flutter tests pass; Linux visual check done for English, Urdu RTL, read-only, offline-pending and conflict; overflow and override-permission fixes applied; temp artifacts removed. |
| FAM-12 library and visitor management (N-01, N-02) — 2026-12-22 | Server (`server/internal/library`), migration `035_library.sql`, OpenAPI paths/schemas and contract cases, Flutter library client/screen and shell route `/library` wired with `library.read/write` and `visitors.read/write`. Catalogue rows N-01 and N-02 marked done and generated docs refreshed. SQL tests (217 checks), integration (31 packages, library Postgres test), Go tests and Flutter tests (43) pass. Library screen not viewed in a desktop window. |
| FAM-12 library screen visual check — 2026-12-22 | VERIFIED: English, Urdu RTL, read-only, offline-pending and conflict states viewed in a temporary Linux window; temporary files removed. |
| FAM-13 safety and wellbeing (N-03, N-04, N-05, N-06) — 2026-12-22 | Server (`server/internal/safety`), migration `036_safety.sql`, RLS tests, OpenAPI paths/schemas and contract cases, Flutter safety client/screen and `/safety` route wired with the eight safety permissions. Catalogue rows N-03 to N-06 marked done and generated docs refreshed. SQL tests (235 checks), integration (32 packages, safety Postgres test), Go tests and Flutter tests (47) pass. Safety screen later viewed in a temporary Linux window in English, Urdu RTL, read-only, offline-pending and conflict states. |
| FAM-13 safety review and screen visual check — 2026-12-22 | VERIFIED: fresh review removed unused helpers in `server/internal/safety`, made the safety route guard accept any safety read permission (so a custom role with only health or protection read can enter), and made the safety outbox drop an existing queued change when the server refuses it with a non-offline rule error instead of retrying it forever. Visual check in English, Urdu RTL, read-only, offline-pending (`Sync (1)`, pending banner, offline error) and conflict (`consent_required` error and conflict banner) done in a temporary Linux window; temp harness, screenshots and logs removed. |
| FAM-14 consent and governance (O-04, O-05, O-06, O-08) — 2026-12-22 | Server (`server/internal/consent`), migration `037_consent.sql`, RLS tests, OpenAPI paths/schemas, identity role defaults and permission docs, Flutter consent client/screen/outbox (`workspace_meta` `consent.outbox`) and `/consent` route wired with the eight consent, DSR, policy and legal permissions. Catalogue rows O-04 to O-08 marked done and generated docs refreshed. SQL tests (252 checks), integration (33 packages, consent Postgres test), Go tests and Flutter tests (64) pass. Consent screen not viewed in a desktop window. |
| FAM-14 consent screen visual check — 2026-12-23 | VERIFIED: English, Urdu RTL (Nastaliq font loaded into the temporary harness only), read-only, offline-pending (`Sync (1)`, pending and offline banners) and conflict (`already_acknowledged`) states viewed in a temporary Linux window. Fixed the read-only banner condition so a viewer with `policy.read` (auditor) sees it; no write forms or Mark deleted are shown. Flutter consent and shell tests pass (58); temp harness, screenshots and logs removed. |
| FAM-15 principal review and screen visual check — 2026-12-23 | VERIFIED: fresh review simplified the principal server (`freshOperation` replaces `replay`; shared `authorize` replaces a local helper) and Flutter client (switch expression and `_pathFor` in `execute`, removed dead body and unused cached-at getter, removed repeated "Last refresh" line in expanded metric details). Go vet and tests pass; Flutter public, principal and shell tests pass (75). Visual check in a temporary Linux window: English, Urdu RTL (Nastaliq font loaded into the harness only), read-only, offline cached snapshot and all-stale states; no overflow or exceptions in logs; temp harness, screenshots and logs removed. |
| FAM-16 public website and result lookup (Q-01, Q-02, Q-03, Q-04) — 2026-12-23 | Server (`server/internal/public`), migration `039_public.sql`, RLS tests (`database/tests/public_tests.sql`, run as `out13`), OpenAPI management paths and anonymous `/v1/website/...` paths and `Public*` schemas, Flutter public client/screen (`/public` route, online-only) and shell wiring with `public.read`/`public.write` and `navPublic` in English and Urdu. Catalogue rows Q-01 to Q-04 marked done and generated docs refreshed. SQL tests (286 checks, 17 public), integration (44 migrations, `TestPostgresPublicPersistenceReplayTokensAndRLS`), Go vet/tests and Flutter tests (75) pass. Public screen not viewed in a desktop window. |
| FAM-16 public website review and screen visual check — 2026-12-23 | VERIFIED: fresh review removed unused client code (unused string-list parser, unused transient and permission-denied getters, command path map made private, single-child title Row removed). Visual check in a temporary Linux window: English, Urdu RTL (Nastaliq font loaded into the harness only), read-only, offline no-snapshot error and cached not-live snapshot (stale); no overflow or exceptions in logs; temp harness, screenshots and logs removed. |
| FAM-17 AI gateway safeguards (R-01, R-02, R-03) — 2026-12-23 | Server (`server/internal/ai`), migration `040_ai.sql`, RLS tests (`database/tests/ai_tests.sql`, run as `out14`), OpenAPI paths and `Ai*` schemas, Flutter AI client/screen (`/ai`, online-only calls and reviews) and shell wiring with `ai.read`/`ai.use`/`ai.review`/`ai.manage` and `navAi` in English and Urdu. Catalogue rows R-01 to R-03 marked done and generated docs refreshed. SQL tests (303 checks, 17 AI), integration (45 migrations, `TestPostgresAIPersistenceReplayBudgetAndRLS`), Go vet/tests and Flutter tests (78) pass. AI screen not viewed in a desktop window. |

### 2026-12-23 — FAM-15 principal and owner dashboards (P-01, P-03, P-06, P-07)
* FAM-15 is implemented in `server/internal/principal` and
  `apps/campuscore/lib/features/principal` with migration
  `database/tenant/038_principal.sql`. It covers dashboard metric snapshots with
  definition, source tables, refresh time and derived freshness (stale after 30
  minutes), the derived school health score, principal console attention items,
  the early-risk radar with explainable scores, resolution events and the owner
  ten-call list (top 10 flagged open risks), and anomaly alerts raised only when
  the observed figure is above its baseline by at least the threshold, with a
  plain explanation, ranked by deviation and acknowledged or dismissed by
  append-only reviews. Each command is idempotent by operation id.
* Added `principal.read` (principal, branch_manager, auditor) and
  `principal.write` (principal) to `roles.go`, `ROLES_AND_PERMISSIONS.md` and the
  shell guard, plus `/principal` nav with English and Urdu `navPrincipal`.
  OpenAPI paths and `Principal*` schemas were added. Client outbox lives in
  `workspace_meta` under `principal.outbox`; the last good overview is kept in
  memory and shown as a cached, not-live snapshot when offline.
* Verified: Docker SQL tests exit 0 — 43 migrations, 269 PostgreSQL checks
  including 17 principal checks; `bash server/scripts/integration.sh` exit 0 —
  34 packages including `TestPostgresPrincipalPersistenceReplayAndRLS` (0.47s);
  Go vet and tests for principal, identity, consent, academics and cmd/api pass;
  Flutter principal, shell and consent tests pass (70); `flutter gen-l10n` exit
  0. Catalogue rows P-01, P-03, P-06 and P-07 are marked done and generated
  catalogue docs refreshed. Not verified: the principal dashboard screen was not
  viewed in a desktop window.

### 2026-12-23 — FAM-15 fresh review and principal screen visual check

* Fresh review found no correctness, permission or privacy defect; it removed
  unneeded code: `freshOperation` replaces `replay` (unused result id) in the
  principal server, the overview handler uses the shared `authorize` helper,
  the Flutter repository `execute` uses a switch expression and `_pathFor` with
  the dead initial body and unused cached-at getter removed, and the expanded
  metric details no longer repeat "Last refresh". Go vet/tests and Flutter
  public, principal and shell tests pass (75).
* Visual check: the real `PrincipalScreen` was built in a temporary Linux
  harness (fonts and fixtures only in the harness) and viewed under Xvfb in
  English, Urdu RTL, read-only, offline (saved snapshot banner) and stale
  (4 figures stale, every metric "Stale – not live"). No overflow or exception
  in the logs. Temporary harness, screenshots, build output and logs removed.

### 2026-12-23 — FAM-16 public website and result lookup (Q-01, Q-02, Q-03, Q-04)

* Server package `server/internal/public`, migration
  `database/tenant/039_public.sql` and RLS tests `database/tests/public_tests.sql`
  (run as `out13` in `run.sh`). `school.public_state` keeps one branch document
  with optimistic version and idempotent operations. Management API
  `/v1/public...` needs `public.read` or `public.write`; the anonymous website
  API is mounted under `/v1/website/` with no auth.
* Public rules: site publish/unpublish (published state served with a 300-second
  cache window); pages draft, published, superseded or unpublished; admission
  draft autosave with a hashed token (24 hours) and submit spam guard (honeypot
  and minimum fill time, same receipt for flagged submissions) with up to five
  document metadata rows (10 MiB, hex checksum); fee disclosures in integer
  minor units with a required approval reference that supersede the previous
  published version; results store only a SHA-256 hash of the date of birth and
  use opaque hashed lookup tokens (10-minute expiry, rate limit 20 per minute,
  same not-found answer for wrong date of birth or unknown roll, old tokens
  invalid after supersede); credentials verify through an opaque hashed expiring
  token and revoke once, with a minimal invalid answer after revoke.
* Added `public.read` (principal, branch_manager, admissions_officer, front_desk,
  auditor) and `public.write` (principal) to identity roles and permission docs,
  OpenAPI paths and `Public*` schemas, Flutter public client/screen at `/public`
  (online-only, cached overview when offline, retry reuses the operation id),
  shell guard and `navPublic` in English and Urdu. Catalogue rows Q-01 to Q-04
  marked done and generated docs refreshed.
* Verified: Docker SQL tests exit 0 — 44 migrations, 286 PostgreSQL checks
  including 17 public checks; `bash server/scripts/integration.sh` exit 0 —
  44 migrations including `TestPostgresPublicPersistenceReplayTokensAndRLS`;
  Go vet and tests for public, principal, identity and cmd/api pass; Flutter
  public, principal and shell tests pass (75); `flutter gen-l10n` exit 0. Not
  verified: the public website screen was not viewed in a desktop window.

### 2026-12-23 — FAM-16 fresh review and public website visual check

* Fresh review removed unneeded client code: an unused string-list parser in
  `public_models.dart`, unused transient and permission-denied getters in
  `public_repository.dart`, the exported command path map is now private, and
  the single-child title Row in the screen is a plain Text. Go tests and
  Flutter public, ai and shell tests pass (78).
* Visual check: the real `PublicScreen` was built in a temporary Linux harness
  and viewed under Xvfb in English, Urdu RTL (Nastaliq font loaded into the
  harness only), read-only, offline (no saved snapshot: error and Retry) and
  stale (saved snapshot banner: not live; publishing needs a connection). No
  overflow or exception in the logs; mixed Latin dates reorder visually under
  RTL. Temporary harness, screenshots, build output and logs removed.

### 2026-12-23 — FAM-17 AI gateway safeguards (R-01, R-02, R-03)

* Server package `server/internal/ai`, migration `database/tenant/040_ai.sql`
  and RLS tests `database/tests/ai_tests.sql` (run as `out14` in `run.sh`).
  `school.ai_state` keeps one branch AI governance document with RLS,
  optimistic version and idempotent operations.
* Gateway rules: a call is allowed only when the caller role is in the skill
  policy, the kill switch is off and the provider is enabled. Names, CNIC,
  phone and email are scrubbed to typed placeholders before the adapter call;
  uploaded document text stays out of the instruction prompt and
  instruction-like text is flagged as data. Every output is a pending draft in
  the review queue with its sources, confidence, plan, redaction counts and
  `trainingUsed: false`; approve (with optional edit) or reject records the
  reviewer, and a second review returns `already_reviewed`. Finance-scope
  skills are always private.
* Usage ledger: every call appends tokens and cost in minor units; hard
  monthly, per-skill and per-user caps refuse a call that would cross the cap
  (`budget_exceeded`, `skill_budget_exceeded`, `user_budget_exceeded`);
  private finance usage is shown as call count and cost only. Providers are
  records and skills point at a provider, so swapping a provider or adding a
  registered adapter needs no gateway code change. Status reports the fallback
  level (`off`, `local`, `cloud`, `none`).
* Added `ai.read` (principal, branch_manager, vice_principal, auditor),
  `ai.use` (plus teacher, accountant), `ai.review` (principal,
  branch_manager, vice_principal) and `ai.manage` (principal) to identity
  roles and permission docs, OpenAPI `/v1/ai*` paths and `Ai*` schemas, Flutter
  AI client and screen at `/ai` (online-only calls and reviews, cached snapshot
  and offline fallback badge when offline), shell guard and `navAi` in English
  and Urdu. Catalogue rows R-01 to R-03 marked done and generated docs
  refreshed.
* Verified: Docker SQL tests exit 0 — 45 migrations, 303 PostgreSQL checks
  including 17 AI checks; `bash server/scripts/integration.sh` exit 0 —
  45 migrations including `TestPostgresAIPersistenceReplayBudgetAndRLS`; Go vet
  and tests for ai, identity, academics and cmd/api pass; Flutter ai, public
  and shell tests pass (78); `flutter gen-l10n` exit 0. Not verified: the AI
  screen was not viewed in a desktop window.

### 2026-12-25 — FAM-17 fresh review, simplification and AI screen visual check

* Fresh review fixed and simplified the AI gateway:
  - Server: a shared `prepare` helper replaces the repeated store, actor,
    scope and operation-id preamble in the five write paths; the duplicate
    `UsageEntryView` is gone (overview entries reuse `UsageEntry`); unused
    provider and skill `updatedAt`/`updatedBy` fields are gone from the Go
    models and OpenAPI; queue and skill approval rates share one helper; a
    prompt with instruction-like text is now flagged even when no document is
    attached.
  - Permissions and wiring: `ai.read` is added to teacher and accountant in
    the identity role table, the shell permission map and
    `ROLES_AND_PERMISSIONS.md`, so the console the shell already shows them no
    longer answers 403. The `/ai` route uses the single `ai.read` guard, the
    unused `canRead` parameter is gone from `AiScreen`, and a teacher shell
    test was added.
  - Screen: the fallback sentence is localised from the fallback code instead
    of echoing the server's English message inside Urdu text.
* Visual check: the real app shell at `/ai` was rendered through the Flutter
  test renderer at 1440x1300 in English and Urdu RTL for full, read-only,
  offline cached-snapshot and kill-switch states. The fallback banner, RTL
  mirroring, read-only and offline banners, kill-switch notice and switch
  state are visible; no overflow or exception. The Linux desktop window was
  not built because this VM has no clang, CMake, ninja or GTK 3 libraries and
  no root or display. Temporary harness and screenshots removed.
* Design note: `school.ai_state` is a fine fit for the small branch settings
  document, but the append-only usage ledger and growing draft queue should
  not stay inside one rewritten JSON row before FAM-23 adds chat threads.
* Verified: `gofmt`, `go vet` for ai/identity/cmd-api and
  `go test -count=1 ./internal/ai ./internal/identity` pass; `flutter analyze`
  and Flutter ai + shell tests (66) pass; catalogue and crosscheck scripts
  pass. Not run: SQL and PostgreSQL integration tests (no Docker or Postgres).

### 2026-12-25 — AI storage split and catalogue reconciliation

* AI storage split (FAM-17, prepares FAM-23 chat threads): migration
  `database/tenant/041_ai_ledger_tables.sql` adds `school.ai_drafts`,
  `school.ai_usage`, `school.ai_operations` and `school.ai_audit`, copies any
  existing rows out of the `school.ai_state` JSON document, strips that document
  to `settings`, `providers` and `skills`, and adds tenant/branch RLS, grants
  (drafts SELECT/INSERT/UPDATE; usage, operations and audit SELECT/INSERT only),
  append-only triggers and a reviewed-draft guard. `school.ai_state` keeps an
  optimistic version for configuration edits only. `server/internal/ai` now
  separates config saves from ledger writes: an invoke is validated and
  re-checked inside one transaction under the per-branch advisory lock, with
  operation replay and budget caps enforced there; a review is one conditional
  `pending` update; the memory and Postgres stores implement the same contract.
  Tests updated (`ai_test.go`, `pg_store_integration_test.go`, SQL
  `ai_tests.sql`, now 52 `expect_*` checks up from 19) and rollback row added to
  `MIGRATIONS.md`.
* Catalogue reconciliation: rows for completed families FAM-01 to FAM-06 that
  still read `todo` are now `done` — A-01..A-05, A-06..A-08, A-11, E-01, E-03,
  E-04, E-05, E-07, E-08, E-10, E-11, E-14, E-15, E-31, X-05, X-06, F-01,
  F-02, F-03 and F-05 (26 rows). FAM-01/FAM-02 have VERIFICATION/STATUS
  evidence; FAM-03 to FAM-06 had server, migration, app and test code without a
  catalogue update, so their Go unit/HTTP tests (academics, timetable, exam,
  quran) and Flutter tests (110 across ai, shell, academics, timetable, exam,
  quran) were rerun and pass. Done rows: 64 of 566. Derived catalogue docs were
  regenerated by `tools/build_catalogue_docs.py` (status is not rendered in
  them, so no textual diff) and both validators pass (`566 features, 38
  modules, OK`; crosscheck `missing ids []`, 43 screens, 20 pillars, ok).
* Verified: `gofmt`, `go vet ./internal/ai ./internal/identity ./cmd/api`,
  `go test -count=1 ./internal/ai ./internal/identity`, integration-tag compile
  for `./internal/ai`, `go test -count=1 ./internal/academics
  ./internal/timetable ./internal/exam ./internal/quran`, `flutter analyze`,
  Flutter ai/shell/academics/timetable/exam/quran tests (110 pass), catalogue
  build and validators. Not run: `database/tests/run.sh`, PostgreSQL
  integration tests and `server/scripts/integration.sh` (no Docker, psql or
  PostgreSQL in this VM), so migration 041 and the new SQL checks are STATIC
  only.


### 2026-12-25 — Earlier-family catalogue reconciliation

* Catalogue reconciliation for the completed earlier prompt families FND, DAT,
  CON, SYN, MON, DAY, IDC and BRD. Rows listed by their completed, recorded
  prompts that still read `todo` are now `done` (98 rows: AA-01..AA-04, AA-06,
  S-07, S-01, S-02, S-04, S-06, SA-01..SA-03, SA-05..SA-10, SA-22, MB-02,
  MB-09, OF-01, OF-02, OF-04, OF-05, DW-02, DW-03, DW-06, DW-08, DW-09,
  DW-15, AB-01, AB-10, AB-13, TR-01, TR-03..TR-05, TR-07, X-03, W-02..W-04,
  W-11, C-01..C-08, C-32, C-34, C-35, CD-01..CD-05, CD-07, CD-08, T-02, T-03,
  T-05, B-01..B-05, Z-01, D-01, D-02, H-01..H-03, H-05, I-01, I-02, E-02,
  G-01..G-03, IC-01..IC-10, IC-19, IC-20, IC-23, IC-24). Evidence is the
  recorded PROGRESS/VERIFICATION entries for those prompts: FND-02..04 theme,
  localisation and shell; DAT-01..06 platform, tenant RLS, local workspace,
  OIDC identity, permission engine and audit chain; CON-01..08 console,
  trial, entitlements, devices, support and release centre; SYN-01..07 sync,
  edge node, backup and backfill; MON-01..08 ledger, fees, receipts, reversals,
  close, quick collect and voids; DAY-01..07 students, import, attendance,
  parent app, teacher app, notices and gate; IDC-01..05 key provider,
  credential API, ID studio, print and photo modules; BRD-01..03 brand,
  runtime binding and fonts. FND-06 (Windows packaging) and DAT-07 (private
  vault) remain partial, so DW-01 and PF-01..PF-04 stay `todo`; SA-06 is done
  from the completed CON-08 release centre. Done rows: 162 of 566.
* Derived catalogue docs regenerated with `tools/build_catalogue_docs.py`
  (status is not rendered, so no textual diff) and both validators pass:
  `validate_catalogue.py` — `566 features, 38 modules, OK`; `validate_crosscheck.py`
  — `missing ids []`, `43 screens; 20 pillars; ok`.

### 2026-12-25 — FAM-18 graduation, alumni and lifecycle (U-01, U-02, U-08)

* Server package `server/internal/lifecycle` implements the per-branch
  lifecycle document: nine states (active, graduating, passed_out, grace,
  deactivated, archived, verification_only, withdrawn, transferred) with an
  append-only history and a legal transition map, configurable grace and undo
  windows (defaults 30 and 7 days), operation replay and optimistic versioning.
  The graduation wizard saves a hashed dry run, refuses a stale dry run, blocks
  clearance dues or holds unless a second person approves the override, bans
  login access, ends parent access, retires the identifier, records the undo
  window and creates alumni invites. Certificates get branch-unique
  `CERT-%06d` serials, a SHA-256 token hash (raw token shown once), a
  `campuscore://verify/certificate/...` QR payload, an anonymous minimal verify
  route, and a duplicate needs a different approver and carries the
  `DUPLICATE` watermark. Alumni donations post through `server/internal/ledger`
  (debit 1000 Cash, credit 4100 Alumni donations) with a receipt number and
  idempotency key; `feeTotalsExcluded` is true and fee ledger entries are
  never written. Retention rules per data class schedule purges that need an
  export offer, a different approver with `lifecycle.purge.approve`, run only
  when due, and record purged count and a proof hash in the audit trail.
* Migration `database/tenant/042_lifecycle.sql` adds `school.lifecycle_state`
  with tenant/branch RLS and SELECT/INSERT/UPDATE grants for
  `cc_api_runtime` (no delete); `database/tests/lifecycle_tests.sql` checks
  RLS, version validation and delete denial and is wired into `run.sh`;
  `MIGRATIONS.md` has the rollback row. Routes are mounted in `cmd/api`
  (`lifecycle.read`, `lifecycle.write`, `lifecycle.purge.approve` added to
  `identity/roles.go` and `ROLES_AND_PERMISSIONS.md`); the anonymous verify
  route is mounted outside the authenticated mux. OpenAPI paths added.
* Flutter `apps/campuscore/lib/features/lifecycle/` adds models, an HTTP data
  source, a `workspace_meta` outbox store (`lifecycle.outbox`), repository and
  screen on `/lifecycle` with `navLifecycle` in English and Urdu. The screen
  covers loading, empty, error with retry, permission denied, offline saved
  snapshot, read-only, conflict and queued banners, plus forms for windows,
  people transitions and undo, graduation preview/commit/undo, certificates,
  alumni donations, retention rules and purge schedule/approve/execute. Every
  T1 change is queued with a stable operation id and replayed in order; a
  retry reuses that id and a rule conflict removes only the failing entry.
* Catalogue rows U-01, U-02 and U-08 marked done; derived docs regenerated with
  `tools/build_catalogue_docs.py` and validators pass (done rows 165 of 566).
* Verified: `gofmt`, `go vet ./internal/lifecycle ./internal/identity ./cmd/api`,
  `go test -count=1 ./internal/lifecycle ./internal/identity ./cmd/api
  ./internal/timetable ./internal/academics ./internal/ai`, integration-tag
  compile for `./internal/lifecycle ./internal/ai`, `flutter analyze` on the
  lifecycle feature and wiring, Flutter `test/lifecycle` (15 pass) and
  `test/shell_test.dart` (67 pass), catalogue build and validators. Not run:
  `database/tests/run.sh`, `server/scripts/integration.sh` and PostgreSQL
  integration tests (no Docker, psql or PostgreSQL in this VM), so migration
  042, `lifecycle_tests.sql` and `pg_store_integration_test.go` are STATIC
  only; the lifecycle screen was not viewed in a desktop window.

### 2026-12-26 — U-10 certificate register, revocation and localized lifecycle values

* Lifecycle screen now maps known server codes to localized English and Urdu
  labels (kind, person state and history states, graduation run status,
  certificate type and status, alumni status, purge status and data class,
  including bonafide, fee_clearance and transfer certificate types). Unknown
  codes stay visible, isolated left to right. Certificate register gap and
  duplicate warnings are localized.
* Server package `server/internal/lifecycle` now issues leaving, character,
  graduation, bonafide, fee-clearance and transfer certificates. Character,
  bonafide and fee-clearance certificates can be issued to active people;
  fee-clearance and transfer require zero dues and no clearance hold. The new
  `POST /v1/lifecycle/certificates/{serial}/revoke` route needs
  `lifecycle.write`, a reason and an operation id, keeps the register row,
  records `lifecycle.certificate.revoke` in the audit trail and replays
  idempotently. Public verification of a revoked certificate answers
  `valid:false, status:"revoked"` with no person identity. The overview exposes
  `certificateSerialGaps` and `certificateDuplicateSerials`, so purge-created
  gaps and duplicate serials are visible; OpenAPI documents the new route, type
  values and revoked verify status. No migration was needed; lifecycle state
  remains in the 042 JSON document.
* Flutter repository adds the revoke command with the `{serial}` path, and
  the screen adds a reason field, a revoke button on non-revoked rows and the
  localized register warnings. Revocation queues offline in the existing T1
  outbox and replays with the same operation id.
* Catalogue row U-10 marked done (166 of 566); `build_catalogue_docs.py` ran and
  `validate_catalogue.py` returned `566 features, 38 modules, OK`;
  `validate_crosscheck.py` returned `missing ids []`, `43 screens; 20 pillars;
  ok`.
* Verified: `gofmt`, `go vet ./internal/lifecycle`, `go test -count=1
  ./internal/lifecycle ./internal/academics`, integration-tag compile for
  `./internal/lifecycle`, `flutter gen-l10n`, `flutter analyze` on l10n and the
  lifecycle feature, l10n parity tests (2 pass), Flutter `test/lifecycle`
  (19 pass), golden tests (14 pass, English and Urdu, regenerated and the Urdu
  conflict image visually checked), and `test/shell_test.dart` (58 pass). Not
  run: `database/tests/run.sh`, PostgreSQL integration and
  `server/scripts/integration.sh` because this VM has no Docker, psql or
  PostgreSQL; SQL and PostgreSQL behaviour is STATIC. Not viewed: the lifecycle
  screen in a Linux desktop window.

### 2026-12-26 — FAM-19 cost and usage center (CU-01, CU-02, CU-05)

* Server package `server/internal/cost` adds the platform cost center. Migration
  `database/platform/007_cost_usage.sql` creates tenant/branch-keyed
  `cost_meter_events`, `cost_shared_pools`, `cost_budgets`, `cost_alerts` and
  `cost_active_student_counts` with a branch-belongs-to-tenant trigger and
  append-only update/delete/truncate triggers. The platform schema remains
  isolated from the tenant runtime role, so tenant admins never see another
  tenant's spend or platform margin. `database/tests/cost_tests.sql` checks
  grants, tenant denial, branch/tenant mismatch, unique budget scope,
  idempotency and update/delete refusal, plus append-only trigger refusal for
  the table owner; it is wired into `database/tests/run.sh`.
* CU-01: `GET /v1/platform/cost/statement` sums metered events into lines with
  actual/estimated labels, totals, active-student count and cost per active
  student. A zero-cost pool with no matching usage appears as an unallocated
  line, and estimated values carry an explicit estimate note. Active-student
  counts are recorded per tenant or branch/month with an audit reason.
* CU-02: in-app meter events (`POST /v1/platform/cost/meter-events`) carry
  provider, metric, quantity, unit, unit rate, currency/FX metadata, invoice
  reference, reconciliation status, classification and allocation method.
  Meter and pool writes are idempotent by operation id. Shared pools
  (`POST /v1/platform/cost/shared-pools`) allocate by usage share with
  largest-remainder rounding; the remainder stays visible as unallocated cost.
* CU-05: budgets (`POST /v1/platform/cost/budgets`) support tenant and branch
  scope, soft warning, hard cap, auto-throttle channel list and optimistic
  versioning. Saves and meter/pool writes create soft/hard alerts, list views
  expose the live spent meter, alert level and throttled channels, and
  `AllowChannel` refuses a throttled costly channel while over the hard cap.
  Budget changes require a reason and write `platform.cost.budget.set` to the
  platform audit chain; meter, pool and active-count changes are audited too.
* Console client `apps/super_admin/lib/features/cost/` is wired as the sixth
  tab of Tenant 360 (catalogue surface is Super Admin Console, so the Console
  path allowed by the slice prompt is used). It has loading, empty, error,
  offline (T3, no queue), permission-denied and budget-conflict states, forms
  for meter events, shared pools, active counts and budgets, localized
  line-by-line explanations, actual/estimated pills, live budget meter and
  English/Urdu strings with RTL support.
* Permissions `platform.cost.read` and `platform.cost.manage` are documented
  in `ROLES_AND_PERMISSIONS.md`; six cost paths and their schemas are in
  `contracts/openapi.yaml`; `database/platform/MIGRATIONS.md` records the
  rollback path. Catalogue rows CU-01, CU-02 and CU-05 are marked done
  (169 of 566); `build_catalogue_docs.py`, `validate_catalogue.py`
  (`566 features, 38 modules, OK`) and `validate_crosscheck.py`
  (`missing ids []`, `43 screens; 20 pillars; ok`) pass.
* Review pass: shared scope validation and one statement usage map in the
  server, removed an unused store branch filter and dead validation,
  simplified the active-student count upsert and mapped a budget insert race
  to a conflict. The Console screen uses one reload helper, passes success
  text directly and falls back to localized offline/denied text when the API
  sends no detail; state screens hide a duplicate message when it matches the
  title. OpenAPI records the invoice reference length limit.
* Overlay controls: the universal permission, audit, localized, state,
  migration and catalogue controls apply. The CU module overlay applies:
  estimates are labelled separately from actuals, allocation math and
  unallocated amounts are visible, and platform schema isolation hides
  margin from tenant admins.
* Verified: `gofmt`, `go vet ./internal/cost ./cmd/api`, `go test -count=1
  ./internal/cost ./internal/identity ./cmd/api ./internal/academics` and the
  integration-tag compile for `./internal/cost ./cmd/api` pass; cost unit/HTTP
  tests cover statements, estimates, shared allocation, unallocated remainder,
  budgets, alerts, auto-throttle, validation, replay and permission/tenant
  denial. A real PostgreSQL 16.4 instance was started from temporary binaries
  in `/tmp` because this VM has no PostgreSQL, psql or Docker:
  `database/tests/run.sh` applied 48 migrations and passed 380 PostgreSQL
  checks, including the cost grants, tenant isolation, branch mismatch,
  idempotency and append-only trigger checks, migration idempotence and
  checksum mismatch. After applying the migrations to a service database,
  `CAMPUSCORE_TEST_DATABASE_URL=... go test -tags integration -count=1 -v
  ./internal/cost` passed with the new Postgres store test: statement totals,
  shared allocation, unallocated line, budget version/replay/conflict,
  throttle, active-count upsert, tenant runtime denial and append-only
  refusal. `./internal/cost` is in `server/scripts/integration.sh` so CI runs
  the same test. Flutter: `flutter gen-l10n`, l10n analyze/parity (2 pass),
  `flutter analyze` on the super_admin app, and `flutter test` on
  `test/cost_screen_test.dart` (7 pass, including Urdu offline/denied fallback),
  shell, app and console API tests (19 total) pass. The local database was
  PostgreSQL 16.4; CI uses 18.7 and is the version check for the pipeline.
  Visual review used temporary golden renders (removed after review) in
  English and Urdu for ready, empty, offline, denied and conflict states; the
  review found and fixed the duplicated offline/denied message. Not viewed in
  a native Linux window: this VM has no Linux runner and lacks clang, CMake,
  ninja and GTK 3 development libraries.
| FAM-21 | Hostel basics (Y-01, Y-02, Y-03) | **done** — migration `tenant/044_hostel.sql` adds `school.hostel_state` (tenant and branch RLS, optimistic version, runtime grants, rollback row in `MIGRATIONS.md`); `server/internal/hostel` provides rooms with wardens and capacity, resident allocation/transfer with append-only history, one roll-call entry per resident and session with queued guardian alerts for absence, leave-out passes with guardian approval (self-approval refused), checkout/return with late-return flag, visitor passes with a six-digit OTP stored as a SHA-256 hash and shown once, auditable movements/audit events and idempotent operation replay. Routes `/v1/hostel*` check `hostel.read`, `hostel.write` or `hostel.approve`, tenant identity and branch scope; guardian holds read and approve only. `apps/campuscore` adds `/hostel` with list/detail/form sections, loading, ready, empty, error, denied, read-only, offline saved snapshot and conflict states, T1 outbox with same-operation-id replay in `workspace_meta`, and English/Urdu strings. Verified by Go unit/HTTP/integration tests, database RLS tests, catalogue validators and Flutter widget tests |
| FAM-22 | Go-live readiness and parallel run (Z-02, Z-03; Z-01 already done) | **done** — migration `tenant/046_go_live.sql` adds `school.go_live_state` (tenant and branch RLS, optimistic version, runtime grants, rollback row in `MIGRATIONS.md`); `server/internal/go-live` provides gates for data, training, hardware, backups and approvals that must be green with evidence or waived with a reason, readiness read from the T-19 guided setup readiness meter (`/v1/setup/readiness`), owner sign-off with rollback plan, cut-over blocked with `gates_incomplete` until all blockers clear, one parallel-run day per date with register/system values and `system - register` difference, an open variance per difference, one-way resolution with an explanation, audit events, actor-aware idempotent operation replay and optimistic version retry. Routes `/v1/go-live*` check `golive.read`, `golive.write` or `golive.approve`, tenant identity and branch scope. `apps/campuscore` adds `/go-live` with list/detail/form sections, loading, ready, empty, error, denied, read-only, offline saved snapshot and conflict states, T1 outbox with same-operation-id replay in `workspace_meta`, and English/Urdu strings. Verified by Go unit/HTTP/integration tests, database RLS tests, catalogue validators and Flutter widget tests |


### 2026-12-26 — FAM-20/FAM-21 review, real PostgreSQL 16.16 and hostel visual check
* Re-ran `database/tests/run.sh` on a real PostgreSQL 16.16 instance from temporary Ubuntu packages, using unmodified migrations and the real `pgcrypto` and `btree_gist` extensions: exit 0, 51 migrations, 414 PostgreSQL checks PASS. Fresh `migrate.sh` applies 51 migrations, and `server/scripts/integration.sh` with a migrated database passes all listed packages (including `internal/multi-branch` and `internal/hostel`).
* Multi-branch review: migration `tenant/045_tenant_branch_entitlement.sql` adds a tenant-scoped runtime entitlement reader; branch IDs are checked against the tenant's branches, non-admin tokens without a branch list are refused group scope, branch limits from the entitlement are enforced, and operation replay is actor-aware. `multibranch_test.go`, `pg_store_integration_test.go`, `multi_branch_tests.sql` and the Flutter repository cover the new paths.
* FAM-21 fresh review: actor-aware operation replay, extra leave/transfer/roll-call validation, no-branch-list refusal, sanitized responses omit `codeHash`, unused room timestamps and model fields/helpers removed, and queued-operation error handling tightened in the Flutter screen and repository.
* `/hostel` visual review: temporary golden harness rendered English and Urdu RTL for ready, empty, error, read-only, offline and conflict states. The Urdu date range and mixed detail lines could reorder when isolated separately; grouped each mixed detail string in one LTR isolate, re-rendered and checked all, then removed the temporary harness and images.
* Phase status: Feature families phase is not complete. FAM-22 (Go-live readiness and parallel run) is next in `prompts/RUN_ORDER.txt`; Z-01 is already done, Z-02 and Z-03 are todo. FAM-22 was not started because its prompt allows only `server/internal/go-live/**` and `apps/campuscore/lib/features/go-live/**`, while the work needs a migration, permissions, API wiring, OpenAPI, l10n, shell route, tests and catalogue/docs changes (more than 12 files); per `prompts/00_OPERATING_RULES.md` it needs a split before editing.
* Local CI-equivalent checks: `ui_kit` 26 tests, l10n parity 2, `campuscore` 593, `super_admin` 35 pass; ID card `npm test` passes; SQLCipher probe passes; design tokens (32 contrast checks) and icons (116) regenerate cleanly. Brand generator not run locally because `uharfbuzz`, `fontTools`, `Pillow` and `playwright` are not installed; no brand source changed.

### 2026-12-27 — FAM-22 go-live readiness and parallel run
* Go: `gofmt` clean for `internal/go-live` and `cmd/api/main.go`, `go vet ./...` and `go test -race -count=1 ./...` pass in `server`. `go test -tags integration` via `server/scripts/integration.sh` with a migrated PostgreSQL 16.16 database passes every listed package, including `TestPostgresGoLivePersistenceReplayRLSAndVarianceReview` (gates, waiver without/with reason, green without evidence, readiness, sign-off, cut-over blocked and accepted, parallel-day duplicate refusal, auto-open variances, one-way resolution, actor-aware operation replay, changed-payload conflict, optimistic stale-version conflict, tenant/branch isolation, RLS hidden rows and delete refusal under `cc_api_runtime`).
* Database: `database/tests/run.sh` on a real PostgreSQL 16.16 instance from temporary Ubuntu packages, unmodified migrations, real `pgcrypto` and `btree_gist`: exit 0, 52 migrations, 432 PostgreSQL checks PASS, including 18 go-live checks in `go_live_tests.sql`; `migrate.sh` applies 52 migrations to a fresh database. The SQL test harness only fails when a `FAIL` line is printed, so a psql error that prints no PASS/FAIL line can pass silently; fixed two such data-modifying CTE errors in the go-live test while running it.
* Flutter: `flutter pub get` (online; offline cache lacked `material_ui`/`cupertino_ui`), `flutter gen-l10n`, `flutter analyze` on `packages/l10n` and `apps/campuscore` with no issues; `packages/l10n` tests 2 pass (key parity and no English placeholders in Urdu); `flutter test test/go-live/go_live_test.dart test/shell_test.dart` 87 pass (20 go-live plus 67 shell tests, including `/go-live` nav, role guard, branch_manager forms and auditor read-only). OpenAPI `/v1/go-live*` paths and `GoLive*` schemas resolve through the academics contract test. Catalogue rows Z-02 and Z-03 are done; `validate_catalogue.py` (`566 features, 38 modules, OK`), `build_catalogue_docs.py`, `validate_crosscheck.py` and `build_prompts.py` pass.
* Scope note: the FAM-22 prompt permits only `server/internal/go-live/**` and `apps/campuscore/lib/features/go-live/**`; the user explicitly asked to implement the prompt and run the checks, so integration files were also changed (migration 046, SQL test and `run.sh`, OpenAPI, identity permissions and docs, `cmd/api/main.go`, `integration.sh`, l10n ARBs and generated files, app/shell/bootstrap wiring, shell test, catalogue status and docs).
* Not done: `/go-live` was not viewed in the UI (no golden harness or native desktop window); the full `apps/campuscore` Flutter suite was not rerun; no external OpenAPI validator was run.
* Observed gaps not fixed: module Z acceptance scenario 1 (mapping suggestions, merged-cell spreadsheet with mixed Urdu/English names, undo bundle) is not fully met by the existing `imports`/import wizard, which accepts CSV paste, exact/default column mapping, dry run and idempotent re-run; `database/tests/run.sh` can miss psql errors that print no PASS/FAIL line; existing `server/internal/payroll` and `server/internal/public` files are not `gofmt`-clean; the "Where the project stands" summary at the top of this file is stale (it still says Go tests cannot execute and 36 Flutter tests).
* Next in `prompts/RUN_ORDER.txt`: FAM-23.

### 2026-12-27 — go-live visual review, database runner errors, Z-01 imports and full Flutter suite
* `/go-live` review: a temporary Linux golden harness rendered English and Urdu RTL for loading, ready, empty, error, read-only, offline and conflict states. The review fixed wrong LTR forcing on human prose (machine values stay isolated), showed the cutover note and hid the gate form from read-only roles; the wide and 390 px narrow layouts had no overflow. The harness and its goldens were then removed.
* Go-live simplification: one optimistic `Service.update` attempt (no retry loop), removed the Postgres advisory lock and store-level `ensureState`, and removed the client clock, `queuedAt` and extra command result data while keeping the tests passing.
* Database: `database/tests/run.sh` now fails when psql exits non-zero or prints an `ERROR`, `FATAL` or `PANIC` line even without a PASS/FAIL line. A probe file whose SQL error left psql at exit 0 made the runner fail (`FAIL zz_error_probe.sql: psql reported an error`, exit 1). Rerun on local PostgreSQL 16.16: exit 0, **53 migrations, 456 PostgreSQL checks PASS**. The stricter runner exposed pre-existing silent failures: fixed data-modifying statements in `tenant_platform_tests.sql` and `closed_day_tests.sql` (top-level CTEs instead of invalid `FROM (UPDATE/DELETE ...)` subqueries), a duplicate fee ledger id and a numeric cast in `closed_day_tests.sql`; added `import_bundle_tests.sql`; updated `rls_grants_tests.sql` for the `students` DELETE grant under the restrictive undo policy and append-only `import_undo_bundle_students` grants.
* Imports and import wizard (Z-01): added an XLSX reader using Go standard-library zip/XML (shared and inline strings, merged cells, title-banner skip, unique headers), English/Urdu header mapping suggestions, `/v1/imports/students/analyze` and `/undo`, migration `tenant/047_import_undo_bundles.sql` with RLS and a restrictive `school.students` DELETE policy gated by `app.import_undo_bundle`, and updated OpenAPI. The Flutter wizard loads a CSV or spreadsheet path, shows suggestions and the merged-cell count, keeps the dry-run preview, commits with an undo bundle, undoes only that bundle and remains idempotent on re-run (after an undo, re-import creates a new bundle).
* Checks: `gofmt` clean for changed Go; `go vet ./...` and `go test -race -count=1 ./...` pass in `server`; `go test -tags integration` passes for `imports`, `go-live`, `students`, `ledger`, `gate`, `tenant`, `branch` and `entitlement` against `cc_it_real` with 53 migrations. `flutter analyze` is clean; import wizard tests **9 pass**; the full `apps/campuscore` `flutter test` suite **618 pass, 0 fail**.
* Limits: no native Linux desktop window; English-theme golden renders lack Urdu glyph shapes because the theme has no Urdu font fallback (not changed); UI screenshot harness removed as requested.


### 2026-12-28 — branch integration, T-19 setup readiness review and go-live queue fix
* Branch integration: merged `origin/main` (`ae72f5d`, hostel and multi-branch fixes) and `origin/freebuff/b56a6f296d77af4c056b66dd` (`de3b02b`, T-19 setup readiness and go-live queue fixes) into the worktree. Kept our go-live/imports/DB runner/`047_import_undo_bundles.sql` work where remote had superseded variants; took the T-19 setup readiness package, migration `tenant/048_setup_readiness.sql` and the hostel/multi-branch fixes. All conflict markers are removed; OpenAPI, ARB/localizations, roles, migration notes and tests are consistent.
* T-19 setup readiness review — **KEEP, adjusted and simplified**. It is worth its complexity because the Z-02 catalogue requires go-live gates to read the T-19 readiness meter; a manual count in go-live was a second source of truth. Removed the duplicate manual go-live readiness state and API: `RecordReadiness`, `ReadinessInput`, `/v1/go-live/readiness`, the `GoLiveReadiness` model/schema and the go-live readiness form and localizations. Go-live now reads the setup meter through `setup.Reader` and stays blocked with `setup_readiness_incomplete:<step>`; `/go-live` shows the T-19 meter read-only. Server setup changes are a single optimistic attempt (no retry loop), the Postgres store has no advisory lock, unused `ErrNotFound` is removed, and `setup.StepLabel` gives plain-language blocker names. Permissions stay `settings.read`/`settings.write` for setup (`branch_manager` gains `settings.read` per the role doc) and `golive.read`/`golive.write`/`golive.approve` for go-live.
* Go-live queue review — **ADJUST, keep the fix**. Reused operation ids with a different kind or payload are refused with `operation_conflict`; a retry of the same change with a fresh id reuses the queued entry instead of adding a duplicate; one shared drain runs entries in order, keeps later entries after a network failure or refusal, and removes an entry refused by a rule. Screens generate a fresh operation id per attempt (no cached `_ops` map), so consecutive offline saves of different changes queue separately and a retry cannot collide. The remote `stopOp` early-return is gone.
* Checks: Go `go vet ./...`, `go test -count=1 ./...` pass; `go test -tags integration` passes for `internal/go-live`, `internal/customisation_studio`, `internal/imports`, `internal/hostel` and `internal/multi-branch` on PostgreSQL 16.16 (`cc_it_real`, 54 migrations). `database/tests/run.sh` exits 0 with **54 migrations and 473 PostgreSQL checks PASS**, including 17 setup readiness checks. Flutter `gen-l10n`, full `flutter analyze` clean, l10n parity 2 pass, targeted `/go-live` and `/setup-readiness` tests 32 pass; full `apps/campuscore` suite: **631 pass, 0 fail**. Catalogue validators pass (`566 features, 38 modules, OK`; crosscheck `43 screens; 20 pillars; ok`).
* Visual review: a temporary Linux golden harness rendered `/setup-readiness` and `/go-live` in English and Urdu RTL for loading, ready, empty, error, read-only, offline and conflict states at 1440 px and 390 px widths (56 goldens). It fixed a clipped label on the prefilled date field (removed `isDense` from the go-live field), a dangling blank "Next best step:" on an empty go-live overview (now shows the setup empty text), and a long mixed-language rollback plan that wrapped badly in Urdu (rollback plan label and value are separate lines, with the value in one auto-direction isolate; removed the unused `goLiveRollbackLine` l10n key). No overflow or clipping exceptions remained after the fixes. The harness and goldens were removed.
* Limits: no native desktop window; the T-19 numbering designer, late-fee rules and live receipt preview remain todo (T-19 stays todo in the catalogue). No commit or push.

### 2026-12-28 — T-19 numbering designer, late-fee rules and live receipt-header preview
* T-19 is complete. The setup readiness state now also stores `config` in the existing `school.setup_readiness_state` JSONB document (migration `tenant/048_setup_readiness.sql`; no new migration): patterns and next numbers for admission, receipt and voucher numbering, a late-fee rule (`enabled`, `graceDays` 0-60, integer `amountMinor`, `frequency` `one_time`/`weekly`/`monthly`) and receipt header fields (`nameLatin`, `nameUrdu`, `address`, `footer`). Patterns allow `{year}` and exactly one `{seq}`; examples use the current year and a four-digit sequence. Defaults are `ADM-{year}-{seq}`, `RCP-{year}-{seq}` and `VCH-{year}-{seq}`.
* Server: `GET /v1/setup/readiness` returns `numbering` with live `example`, `lateFee` and `receiptHeader`; `POST /v1/setup/readiness/config` needs `settings.write`, checks tenant and branch scope, validates all sections together, records a `config.saved` audit event, and replays idempotently by operation id (same id with different data or actor is `operation_conflict`). OpenAPI has the new path and `SetupNumberingFormat`, `SetupNumberingInput`, `SetupLateFeeRule`, `SetupReceiptHeader`, `SetupConfigInput` and `SetupConfig` schemas; the meter schema requires the new fields.
* Flutter: `/setup-readiness` adds a config card with admission, receipt and voucher pattern/next fields and live examples, a late-fee switch with grace days, rupee amount input, frequency dropdown and summary, and receipt-header fields with a live preview. Read-only roles see disabled fields and no save button. Step and config commands share the T1 offline outbox (same operation id on replay, duplicate collapse, cross-kind and changed-payload conflict refusal). English and Urdu strings and generated localizations are updated.
* Checks: Go `go vet ./...` and `go test -count=1 ./...` pass (including new unit/HTTP tests for config defaults, validation, replay, permissions and branch scope); `go test -tags integration` passes for `customisation_studio` (config persistence, replay and RLS) and `go-live` on migrated PostgreSQL 16.16. `database/tests/run.sh` exits 0 with **54 migrations and 475 PostgreSQL checks PASS** (+2 config JSONB checks). `flutter gen-l10n`; `packages/l10n` analyze clean and parity **2 pass**; `apps/campuscore` `flutter analyze` clean; `setup_readiness_test.dart` **13 pass** (new live preview, validation, offline config save/replay and repository conflict tests). Catalogue T-19 is `done`; `validate_catalogue.py` (`566 features, 38 modules, OK`), `build_catalogue_docs.py`, `validate_crosscheck.py` (`43 screens; 20 pillars; ok`) and `build_prompts.py` (`566 of 566`) pass.
* Limits: no new golden visual review of the config card; full `apps/campuscore` suite not rerun after these additions (previous run 631 pass); no native desktop window. ASSUMED: CI PostgreSQL 18.7 behaves like local 16.16 for these checks.

### 2026-12-28 — T-19 config card golden review and runtime numbering/late-fee wiring
* Temporary Linux golden harness reviewed the setup config card in English and Urdu RTL at 1440 px and 390 px, covering numbering errors, late-fee off, late-fee on and live receipt preview with sample school data (16 renders). Fixed the numbering pattern field direction/alignment, `{year}`/`{seq}` token direction in help and error text, and auto direction/font for Latin and Urdu receipt fields and preview; all renders then had no overflow or clipping. Harness and goldens were removed.
* Runtime wiring: `customisationstudio.Service.NextDocumentNumber` allocates atomic, audited document numbers from saved patterns with optimistic version retry. Student admission numbers generate from the saved admission pattern only when blank; supplied values are kept. Voucher numbers allocate from the saved voucher pattern and store in the existing `fee_ledger_entries.reference` column (no migration). Receipt block responses carry the saved receipt `numberPattern`, the app caches it in `workspace_meta` and formats receipt number text (with plain fallback). `fees.Generate` applies the saved late-fee rule after due date plus grace days (`one_time`, `weekly`, `monthly`) and adds a `late_fee` line to totals. Docs/OpenAPI schemas updated for these fields.
* Checks: `go vet ./...`; full `go test -race -count=1 ./...`; targeted PostgreSQL integration (exit 0) plus `server/scripts/integration.sh` across all packages with no failures; `database/tests/run.sh` exit 0, 54 migrations, **475 PostgreSQL checks PASS**; `packages/l10n` 2 pass; `packages/ui_kit` 26 pass; `apps/super_admin` 35 pass; `apps/campuscore` analyze clean and full suite **636 pass, 0 fail**; `packages/id_card_engine` `npm test` **24 pass**; catalogue validators pass; SQLCipher probe OK; `tools/build_tokens.py` and `tools/build_icons.py` pass with no generated diff. Not run: `tools/build_brand.py` (local Python lacks Playwright), remote CI, native desktop window. ASSUMED: CI PostgreSQL 18.7 behaves like local 16.16.

### 2026-12-29 — b56 branch gap review, import undo window, go-live outbox key and copilot review
* Branch review: remote `freebuff/b56a6f296d77af4c056b66dd` (`de3b02b`) is content-superseded by this branch; no b56-only source file is missing. Kept the current go-live/imports implementations where they are stronger, and fixed two residual gaps: import undo now enforces the B-05/Z-01 24-hour window in memory and PostgreSQL stores (`ErrUndoExpired`, HTTP `409 undo_window_expired`, OpenAPI 409 description, import wizard note and test), and the go-live outbox store falls back to the b56 `go-live.outbox` key when the current `go_live.outbox` key is absent so queued T1 changes survive the key rename.
* Copilot prototype review (cloud browser: 1440/820/390 px, English and Urdu RTL): added language toggle, full copilot localization, read-only viewer role with disabled composer and suggestions, online/offline toggle with retained conversation, distinct refusal styling, localized answers/tables/action plans/abstentions, and a Why panel that reports real scope, mode, connection and language. Fixed HTML escaping, the clipped mobile placeholder, wrapped mobile composer, Urdu line-height/font overrides, hidden banner specificity, chat card sizing/blank space and the sidebar bottom clip from the demo bar (`components.css`). Verified answer, refusal, read-only, offline, approved plan and abstention states had no horizontal overflow or page errors; removed temporary review shots. `tools/shots_proto.py` could not regenerate `copilot-*.png` because the local Chromium lacks `libglib-2.0.so.0`.
* Checks: `/tmp/go/bin/go test ./...` passes (including the new expired-undo HTTP test); `gofmt -l` on changed Go files; `node --check` on the built prototype script; `dart format --set-exit-if-changed` on both changed Dart files. Not run: Flutter analyze/tests (Flutter SDK not installed), remote CI, native desktop window; existing `copilot-*.png` shots remain the old baseline.

### 2026-12-30 — FAM-23 governed copilot, semantic layer and action plans
* Branch status: remote `freebuff/b56a6f296d77af4c056b66dd` stays content-superseded by this branch (the two residual b56 gaps, import undo 24-hour window and go-live outbox key fallback, were fixed on 2026-12-29). Catalogue progress before this entry was 179 of 566 features done; the next prompt in run order was **FAM-23** (AI copilot: R-11, R-12, R-13, R-14, R-25).
* Semantic layer (`server/internal/semantic`): metric dictionary for `fee_dues`, `attendance_summary`, `student_profile`, `admissions_pipeline`; deterministic interpreter for English, Urdu, Roman Urdu and Hindi; every query passes `aiplan.Validate` before execution with server-injected tenant, branch and class scope; the shown query plan hides the student name filter; in-memory and PostgreSQL read stores (explicit scope SQL plus RLS session context). `aiplan` now accepts wildcard `*` tenant-admin permission and has a wider injection corpus.
* Copilot gateway (`server/internal/aigateway`): six HTTP routes (overview, ask, thread, plan decision, plan undo, skill upsert) with `ai.read`/`ai.use`/`ai.manage`; reuses FAM-17 AI service for kill switch, budget meter and fallback level through `Governance`; chat threads with memory; deterministic en/ur/roman/hi answers, refusals and abstentions; audit without personal data; persistence for threads, messages, plans, action events, audit, operations and skill state in memory and PostgreSQL. Only `send_reminders` can be prepared; forbidden actions are refused by `aiplan.MayExecute`; approval is asker-only, rejection leaves zero events, approval queues `queued` event records (nothing is sent), undo appends `cancelled` events. Six built-in role skills plus tenant-defined skills with metric/action validation, versioning and optimistic updates.
* Flutter `/copilot` feature (`apps/campuscore/lib/features/copilot/*`): models, online-only repository with saved-overview/thread caching, and a screen with fallback ladder badge, kill switch/budget notice, read-only mode, skill shortcuts, ask box, saved threads, answer cards with query plan, sources, confidence and why panel, action plan cards (approve/reject/undo), skill manager, loading/empty/error/conflict/offline states and English/Urdu RTL copy. Wired into routing, app, main, sync bootstrap and ARB/localizations (new `navCopilot` key).
* Migration `database/tenant/049_copilot.sql`: seven copilot tables with tenant/branch RLS, runtime grants, append-only messages/events/audit/operations, no-delete threads and immutable plans with one-way status transitions; `database/tests/copilot_tests.sql` checks RLS, grants, append-only guards and plan transitions; added to `database/tests/run.sh`, `database/platform/MIGRATIONS.md` and the integration package list. OpenAPI adds the six paths and Copilot schemas. Catalogue rows R-11, R-12, R-13, R-14 and R-25 marked done (184 of 566 features done).
* Checks (VERIFIED): Go `gofmt`, `go vet ./...` exit 0, `go test ./...` pass including new `internal/semantic` and `internal/aigateway` suites and `internal/academics` OpenAPI contract test; `go test -tags integration -run TestNonexistent ./internal/semantic ./internal/aigateway` compiles. Flutter `gen-l10n`; `flutter analyze` clean in `apps/campuscore` and `packages/l10n`; copilot widget/repository tests **12 pass**; targeted shell, app and localization tests **73 pass**; l10n parity **2 pass**. SQL migration and test parse with PostgreSQL parser `pglast` (test file after stripping `\set` meta-command). Catalogue validators pass (`566 features, 38 modules, OK`; crosscheck `43 screens; 20 pillars; ok`).
* Not run (STATIC/ASSUMED): PostgreSQL migration `049`, its SQL test and PostgreSQL integration tests (no PostgreSQL server or `psql` in this VM; previous sessions ran 54 migrations, now 55); full `apps/campuscore` test suite; native desktop/Android window; real model provider. The UI was not viewed in a browser or golden; only widget tests ran. Answers use deterministic rules, not a model. Only four metrics are supported; other domains are refused as out of scope and audited. Registrar, admissions officer and fee cashier roles lack `ai.read`/`ai.use` by default, so their built-in skills are listed but not usable until permission changes; no role defaults were changed.


## 2026-12-30 · FAM-24 owner private finance (PF-05..PF-14)

* Server `server/internal/ownerdraw` adds the owner draw bridge and private vault ciphertext routes: `POST/GET /v1/private-vault/header|records`, `POST/GET /v1/owner-draws/requests`, `GET /v1/owner-draws`, and approve/reject. The owner creates a pending request with an opaque `vault_ref` and a sealed vault record; the server appends that record to the owner's vault and stores only amount, direction, purpose and reference. A different user with `owner_draw.post` approves or rejects; approval posts one balanced school journal, one `school.owner_draws` row, one `owner_draw.posted` audit row and is idempotent by operation id; rejection posts no journal. The owner's own approval and any second decision are refused. Vault routes use only the verified user id; tenant-admin and platform claims never widen them.
* Migration `database/tenant/050_owner_draw_requests.sql` adds `school.owner_draw_requests` with a one-way pending to approved/rejected guard and `school.owner_draw_operations`, tenant/branch RLS, `owner_draw.read`/`owner_draw.post` policies and runtime grants; `database/tests/owner_draw_tests.sql` checks them; both registered in `database/tests/run.sh`, `database/platform/MIGRATIONS.md` and `server/scripts/integration.sh`. OpenAPI adds the eight paths and owner draw/private vault schemas; `main.go` mounts the routes.
* Flutter `/private-finance` feature (`apps/campuscore/lib/features/private_finance/*`): client-side vault key wrapped by PIN and recovery code using `campuscore_private_vault` (added path dependency; added `VaultKey.fromBytes` and `extractBytes` to the package), encrypted local store + offline outbox, new-device recovery through a sealed recovery-envelope vault record and PIN rewrap, five-attempt PIN lockout for 15 minutes, lock screen and auto-lock, PF-05 budgets/alerts/suggestions, PF-06 bills/reminders/mark paid/bill photo note, PF-07 owner draw request UI and bridge, PF-08 loans/part repayments/dispute note/uneditable sent statement, PF-09 deterministic on-device assistant that cites record ids, refuses tax/investment advice and logs only a local count, PF-10 goals/zakat calculator/charity receipts, PF-11 forecast/safe-to-spend/runway/what-if, PF-12 password-protected watermarked encrypted CSV statement export with in-vault export log, PF-13 household sharing with scopes, verified-phone check and owner-only access log, PF-14 CSV/simple PDF import with matching, ambiguous and missing rows, file kept encrypted. Wired into routing (`/private-finance`, UI guard `owner_draw.read`), permissions, app, main, sync bootstrap and ARB (`navPrivateFinance` en/ur).
* Docs: `docs/architecture/PRIVATE_FINANCE.md` rewritten with built status, controls and honest limits; `ROLES_AND_PERMISSIONS.md` notes vault route isolation and UI guard; catalogue rows PF-05..PF-14 marked done (194 of 566 features done).
* Checks (VERIFIED): Go `gofmt`, `go build ./...`, `go vet ./...`, `go test ./...` pass including new `internal/ownerdraw` memory/HTTP privacy and owner-draw tests and OpenAPI contract tests; `go test -tags integration -run TestNonexistent ./internal/ownerdraw` compiles. Flutter `gen-l10n`; `flutter analyze` clean in `apps/campuscore` and `packages/l10n`; private finance tests **12 pass** (including widget lock/unlock/auto-lock, offline queue, export password/watermark, import, sharing, owner draw bridge); l10n parity **2 pass**. SQL migration `050` and `owner_draw_tests.sql` parse with `pglast` (after stripping `\set`). Catalogue validators pass (`566 features, 38 modules, OK`; crosscheck `43 screens; 20 pillars; ok`).
* Not run (STATIC/ASSUMED): PostgreSQL migration `050`, its SQL test and PostgreSQL ownerdraw integration tests (no PostgreSQL server/`psql` in this VM); full `apps/campuscore` test suite; native desktop/Android window; UI was not visually reviewed in a browser or golden. The PostgreSQL ownerdraw store and migration are compile/parse-checked only.
* Honest limits: recovery code cannot be rotated (PIN change rewraps the key); no biometric unlock, OS keystore binding or remote wipe; assistant is deterministic rules, not a model, and writes no monthly narrative; export is encrypted watermarked CSV (Excel-compatible), not a PDF/Excel binary; statement import reads CSV and simple text PDF, not scanned pages or OCR; household phone verification is owner confirmation, not SMS OTP, and scopes are vault metadata rather than separate member keys; bill photo storage exists in the repository/vault but no camera/file-picker UI is wired; school-side approval is through the API or private-finance list, without a separate cashier screen.
* Deviations from FAM-24 file list (reported): touched migration/tests/registration docs, `server/cmd/api/main.go`, `contracts/openapi.yaml`, Flutter routing/permissions/app/main/bootstrap/pubspec, ARB files, `packages/private_vault` (key bytes helpers), docs, catalogue and PROGRESS; core feature files stayed under `apps/campuscore/lib/features/private_finance/**` and `server/internal/ownerdraw/**`.

## 2026-12-30 · FAM-24 follow-up: screen controls, PostgreSQL test, DAT-07 gaps

* Screen wiring (`private_finance_screen.dart`): loan repayment input/button per loan, goal contribution input/button per goal, charity receipt form and list, household role dropdown and remove per member, save encrypted export to file, plus recovery rotation, biometric setup/disable, device refresh/wipe and the lock-screen biometric unlock button. Export store abstraction (`MemoryPrivateExportStore`, `FilePrivateExportStore`) saves only the encrypted envelope.
* DAT-07: `flutter_secure_storage` and `local_auth` added; `private_finance_security.dart` provides OS secure-store bundle/biometric key (`OsPrivateVaultSecureStorage`) and a memory fake. The wrapped bundle moved out of the local vault JSON into the OS store (legacy bundles migrate). Recovery envelopes moved to `PUT/GET /v1/private-vault/recovery`; `rotateRecoveryCode` rewraps the data key, seals a new envelope and pushes it. Devices register with `X-Vault-Device-Id` and can be listed/wiped; wiped or unknown device ids are refused on vault routes; the client erases local key material and ciphertext when wiped.
* Server: migration `database/tenant/051_private_vault_security.sql` adds `private_vault.vault_recovery` and `private_vault.vault_devices` with owner-only RLS and runtime grants, and deletes legacy fixed-id recovery rows. `server/internal/ownerdraw/security_pg.go` adds memory/PostgreSQL security stores; `http.go` mounts the five routes, adds the device header guard and server wiring in `cmd/api/main.go`; OpenAPI paths/schemas added. `security_test.go` covers recovery rotation/isolation and device registration/wipe/guard. `pg_store_integration_test.go` adds PostgreSQL integration tests for ownerdraw atomic approval, owner/second-approver refusal, balanced journal, `owner_draws` and audit rows, replay idempotency and rollback on duplicate operation.
* Catalogue: PF-13 moved back to `todo` because household member-side access is not usable end to end (owner-side controls exist only). PF-08/PF-12 limits documented (statement not auto-shared via WhatsApp; export is encrypted CSV, saved to a file). Docs `PRIVATE_FINANCE.md`, `MIGRATIONS.md`, `ROLES_AND_PERMISSIONS.md` and PROGRESS updated.
* Temporary Linux golden harness (`test/private_finance/pf_golden_harness_test.dart` + `goldens/`): rendered create, dashboard, assistant, export, import, sharing, owner draw and lock states in English and Urdu RTL at 1000 px and 390 px with fake repo/store; no overflow/clipping exceptions; harness and PNGs removed after review. Screen copy remains English; RTL direction and Urdu data strings were reviewed.
* Checks (VERIFIED): see final report in chat: Go tests/vet/build, Flutter analyze and private finance tests, SQL parser on migration 051, catalogue build/validators. PostgreSQL integration tests and migration `051` are run in CI only (no local PostgreSQL).
* Deviations: migration/tests/docs/OpenAPI/main/bootstrap/pubspec pubspec lock/security/test files and catalogue; core feature code stayed under `apps/campuscore/lib/features/private_finance/**` and `server/internal/ownerdraw/**`.

### 2026-12-29 — Review of the cdabd branch (T-19 numbering, late fee, receipt header, imports, receipt blocks)
* Merged the `freebuff/cdabd555eb9ff64c4851c1df` tree into this branch (merge commit `6af92a8`) and reviewed it for gaps.
* Fixes:
  * `customisationstudio`: admission numbering now must give at most 40 characters at the largest sequence (`999999999`); `NextDocumentNumber` refuses an exhausted sequence with `ErrInvalid` instead of formatting past the cap; maximum sequence is one shared constant.
  * Setup screen: admission pattern length is checked on the device with a new English/Urdu message; the save button is not sent when the pattern is too long.
  * Imports spreadsheet parser: row, column, cell and merged-range limits (`50000` rows, `256` columns, `2,000,000` cells) plus natural worksheet sort (`sheet2` before `sheet10`).
  * Receipt block: issue reads the saved T-19 receipt pattern and receipt header in one config read, stores the header in the block and returns it in the HTTP view (OpenAPI `ReceiptBlock.receiptHeader`). The app pins the header in `workspace_meta` with the block and printed receipts use it when no brand version is active: brand name/address/footer win, then saved receipt header, then tenant letterhead.
  * Receipt number formatting now matches the server rule: exactly one `{seq}` and at most one `{year}`, else plain number.
  * Fees HTTP: setup store/validation errors map to `503`/`400` instead of `500`.
  * Removed the unused stale `readiness_record` path mapping in the go-live repository client.
  * Permission docs now include numbering, late fee and receipt header under `settings.write`.
* Checks: `go vet` and `go test -count=1` pass for `customisation_studio`, `fees`, `receiptblock`, `imports`, `go-live`, `students` and `cmd/api`; `flutter gen-l10n`, `packages/l10n` parity 2 pass; `flutter analyze` clean on changed client/test folders; `flutter test test/print test/customisation_studio` **81 pass**. Not run: PostgreSQL integration/SQL suites (no PostgreSQL in this VM), full Flutter suite, golden visual review, native desktop. Limits: late fee applies only when vouchers are generated, so older vouchers keep their totals; a changed receipt header reaches a device only with its next signed receipt block.

### 2026-12-29 — Remote CI check and numbering audit cap
* Remote CI for commit `fb62181`: all 8 jobs passed (`design tokens, icons, brand`, `catalogue, crosscheck, prompts`, `ID card engine`, `go (race)`, `postgres schemas and invariants`, `postgres integration`, `flutter analyze and test`, `sqlcipher workspace probe`).
* `NextDocumentNumber` audit growth is capped: the stored setup document keeps the newest 100 `number.allocated` events per branch and drops older ones. Other audit events are kept. The stored document no longer grows with every admission number, receipt number or voucher. Test `TestNextDocumentNumberAuditIsCapped` checks the cap, the kept step event and `auditCount`.
* Checks: `gofmt`, `go vet ./internal/customisation_studio`, `go test -count=1 ./internal/customisation_studio` pass. Limits: `auditCount` now reports retained audit events (other events plus at most 100 number allocations).

### 2026-12-29 — FAM-23 slice 1: read-only semantic planner
* Added `server/internal/semantic` over existing tables and permissions. No migration, no HTTP route, no model call and no UI.
* `DefaultDictionary` has three approved metrics: `student_count` (`students.read`, filters branch and class), `attendance_summary` (`attendance.read`, filters branch, class, from and to; latest event per student and session), and `fee_collection_totals` (`ledger.read`, filters branch, from and to; integer minor units by entry type). Each metric declares a row cap and source tables.
* `Planner.Prepare` calls `aiplan.Validate` first, then builds one fixed parameterised SELECT. Every filter value is an SQL argument, never joined text. Tenant, branch and class scope come from the caller's principal; tenant admins cover all branches or one filtered branch. Bad filter shapes (non-UUID branch, non-date range) are refused with `ErrInvalidFilter`.
* `Planner.Run` runs the query through an `Executor` and returns metric, filters, limit, source tables, columns, rows and row count. `semantic.Postgres` runs the query in a read-only transaction with `app.tenant_id`, `app.branch_ids` and `app.tenant_admin` set from the server scope, so RLS applies.
* `aiplan` injection pattern now refuses stacked phrases such as `ignore all previous instructions`, `ignore any prior instructions` and `ignore the rules`; the injection corpus test grew with these cases and query-shaped values.
* Checks: `gofmt`, `go vet` and `go test -count=1` pass for `internal/semantic` and `internal/aiplan`. Not run: PostgreSQL execution of the generated SQL and `semantic.Postgres` (no PostgreSQL in this VM), HTTP route, client, full Go suite. Limits: audit of refused questions, chat thread storage, route and copilot UI are not built; metric dictionary is code-level until P-12 lands; date filters use the database session time zone.

### 2026-12-29 — FAM-23 slice 2: semantic query route, refusal audit and PostgreSQL integration test
* `POST /v1/ai/semantic/query` in `server/internal/ai/http.go` accepts a proposed plan `{branchId, metric, filters, limit}`. It needs `ai.use`, branch scope and the metric permission (wildcards allowed in `aiplan.Validate`). The server injects the selected branch, refuses a plan that targets another branch, runs `semantic.Planner.Run` and returns metric, filters, limit, sources, columns, rows and row count. The route respects the school kill switch and returns `ai_disabled` when AI is off.
* Refusals (`unknown_metric`, `unknown_filter`, `permission_denied`, `out_of_scope`, `refused_value`, `invalid_filter`, `invalid_limit`, `invalid_scope`) and answers are appended to `school.ai_audit` through `ai.Store.AppendAudit` (`ai.semantic.refused` detail `reason=<code>`, `ai.semantic.query` detail `metric=<name>`). Audit detail carries no question text, filter values or scope ids. `MemoryStore` and `PostgresStore` implement the append-only write.
* `server/cmd/api/main.go` builds `semantic.Postgres` and sets it as the AI server planner, so the route mounts only when the database is configured.
* Class filters in `semantic` now match the same list labels used by school notices: class alone, class and section with a space, or class and section with a hyphen (`Grade 5`, `Grade 5 A`, `Grade 5-A`).
* `contracts/openapi.yaml` adds `/v1/ai/semantic/query`, `AiSemanticQueryInput` and `AiSemanticResult`.
* Added `server/internal/semantic/pg_integration_test.go` (`integration` tag) with seeded branches, students, attendance events and fee ledger rows; it checks all three metrics, latest-mark attendance, integer fee totals, date range, class filter, teacher branch scope, cross-tenant isolation and permission refusal. Added `./internal/semantic` to `server/scripts/integration.sh`. Extended the AI PostgreSQL integration test to append and count an audit row.
* Checks: `gofmt`; `go vet ./internal/semantic ./internal/ai ./internal/aiplan ./cmd/api`; `go test -count=1 ./internal/semantic ./internal/ai ./internal/aiplan ./internal/academics` (OpenAPI contract test) pass. Not run: PostgreSQL integration tests (no PostgreSQL in this VM; the new test skipped without `CAMPUSCORE_TEST_DATABASE_URL`), full Go suite, Flutter suite. FAM-23 catalogue rows remain `todo`: natural-language plan creation, chat thread storage, client and copilot UI are not built.

### 2026-12-29 — FAM-23 slice 3: local-rules ask, chat threads and copilot screen
* `server/internal/semantic/question.go` adds `ParseQuestion`, a deterministic local-rules parser for English, Roman Urdu and Urdu keywords. It matches `student_count`, `attendance_summary` or `fee_collection_totals`, reads an optional class (`class`, `grade`, `کلاس`) and ISO date range, refuses instruction-like text with `ErrSuspiciousValue` and refuses unmatched questions with `ErrUnsupportedQuestion`. It never sets branch scope. `aiplan.LooksLikeInstruction` exposes the existing injection check for the parser.
* `POST /v1/ai/copilot/ask` in `server/internal/ai/copilot_http.go` requires `ai.use`, branch scope and a configured planner, checks the kill switch and provider fallback, scrubs personal data before parsing or storage, injects the selected branch, runs the validated plan and saves one user message and one assistant answer card. Refusals and answers append `ai.copilot.refused` / `ai.copilot.answer` audit rows with no question text. `GET /v1/ai/threads` and `GET /v1/ai/threads/{threadId}` list and load threads under `ai.read` and branch scope.
* Migration `tenant/049_ai_copilot_threads.sql` adds `school.ai_threads` and append-only `school.ai_messages` with tenant/branch RLS, exact runtime grants and mutation guards. Migration `tenant/050_ai_message_sequence.sql` adds a per-thread `seq` column; `SaveThreadTurn` numbers messages under the branch lock and loads them in `created_at, seq, id` order so a question and its answer keep their order when they share a timestamp. `ai.Store` adds `ListThreads`, `LoadThread` and `SaveThreadTurn` for both memory and PostgreSQL. `rls_grants_tests.sql` lists `ai_messages` as append-only; `tests/ai_copilot_tests.sql` checks RLS, append-only messages and thread updates and is in `database/tests/run.sh`.
* `contracts/openapi.yaml` adds `/v1/ai/threads`, `/v1/ai/threads/{threadId}`, `/v1/ai/copilot/ask` and the `AiThread`, `AiMessage`, `AiThreadList`, `AiCopilotAskInput`, `AiCopilotAnswer`, `AiCopilotAskResult` schemas.
* Flutter: `apps/campuscore/lib/features/copilot` adds models and `CopilotScreen` (saved threads, question box, plan card, sources, result table, fallback badge, refusal message, read-only role). `AiRepository` and its HTTP source add thread and ask calls with a cached offline thread list. Shell adds `/copilot` with `ai.read` and disables asking without `ai.use`; English and Urdu l10n add `navCopilot`. Shell and copilot tests pass.
* Checks: `gofmt`, `go vet ./internal/ai ./internal/aiplan ./internal/semantic ./cmd/api`, `go test -count=1 ./internal/semantic ./internal/ai ./internal/aiplan ./internal/academics` pass; `flutter gen-l10n`, `flutter analyze lib/features/copilot lib/features/ai lib/shell/routing.dart test/copilot test/ai`, `flutter test test/copilot/copilot_test.dart test/shell_test.dart` and `packages/l10n` tests pass. Local PostgreSQL 16 check with local extension shims (pgcrypto digest only; btree_gist EXCLUDE omitted in a copied schema): migrations 049 and 050 apply, `ai_copilot_tests.sql` and `rls_grants_tests.sql` pass, and `TestPostgresAIPersistenceReplayBudgetAndRLS` passes. CI must verify the full `run.sh` in its standard image. Not run locally: full Flutter suite, golden visual review. Not built: action agent R-13, skills library R-14, P-12 dictionary governance, screen-wide command bar, Hindi model answers; catalogue rows stay `todo`.

### 2026-12-31 — FAM-25: app lock, notification centre, About wiring, release gate and performance budget

* **AP-07 biometric app lock and secure token storage**: `apps/campuscore/lib/platform/secure_token_storage.dart` stores access/refresh tokens and PIN material through `flutter_secure_storage` (memory store for tests); `app_lock.dart` adds salted PBKDF2 PIN digests (no plain PIN), five-attempt back-off, optional biometric unlock with PIN fallback, school-set idle auto-lock, timer and activity reset, and `wipeForRemoteRevoke()`. `app_lock_screen.dart` provides the lock gate used by `CampusCoreApp`; `main.dart` reads/writes tokens only through the secure store.
* **AP-10 permission rationale and notification preference centre**: `permission_rationale.dart` defines explicit reasons, OS prompt flow (ask only when needed), denied fallback copy and memory/real gateways; `notification_preferences.dart` adds per-category switches with school-critical always on and quiet hours that wrap midnight; `notification_preference_screen.dart` adds the screen and header dialog. Shell header actions `cc-notification-preferences` and `cc-about` open the centre/about on every role route without changing existing settings permissions.
* **AP-04 About dialog**: real trial state from `GET /v1/trial/state` (new tenant-only Go handler and test), update status from the release manifest, local workspace health (SQLite `PRAGMA quick_check`, outbox count, sync cursor), clickable support/privacy links, and a secret-free copyable summary. Uses the last cached trial summary offline and honest unavailable labels.
* **AP-01/AP-02 release pipeline**: `infra/release/release_gate.py` refuses missing CI signing secrets and unsigned/un-notarised/unstapled evidence; `build_msix.ps1` signs and verifies MSIX; `build_macos.sh` signs with hardened runtime, notarises, staples and validates; `.github/workflows/release.yml` runs both on clean runners, installs, uninstalls with data removal and checks clean removal with `uninstall_check.py`; secrets documented by name only in `infra/release/README.md`.
* **AP-09 performance budget job**: `docs/engineering/PERF_BUDGET.md` defines the 2 GB Android profile, older PC profile and CI proxy budgets; `apps/campuscore/test/platform/performance_budget_test.dart` enforces memory/operation budgets; `server/internal/fees` adds `BenchmarkAllocateFees`; `.github/workflows/ci.yml` adds the `perf-budget` job and `tools/validate_perf_budget.py` guards the document and test presence.
* **Checks**: `gofmt` clean; `go vet ./internal/trial ./internal/fees ./cmd/api`; `go test -count=1 ./internal/trial ./internal/fees`; `go test ./internal/fees -run '^$' -bench BenchmarkAllocateFees -benchtime=10x` pass. `flutter analyze` clean; focused platform tests pass (app lock, notification preferences/rationale, About dialog/shell wiring, performance budget). `python3 -m unittest discover -s infra/release/tests -v` 9 pass; `tools/validate_perf_budget.py` passes; shell script syntax checks pass. Added the macOS Flutter runner project under `apps/campuscore/macos` with `app.campuscore.desktop`, network-client and keychain entitlements and camera/location/contacts usage text; the macOS build scripts now refuse clearly when the runner project is missing. Catalogue status review: AP-04/AP-07/AP-10 are done on local tests and code evidence; AP-01/AP-02/AP-09 stay `in_progress` until real signed installers, notarisation, device install/uninstall and profile performance runs are verified. Not run locally: real certificate/notarisation builds, Windows MSIX install/uninstall and macOS Gatekeeper on a physical runner, native biometric/OS prompt device checks, full Flutter suite, full Go race suite, PostgreSQL checks.
## 2026-12-30 · Branch review: governed copilot client, message order, owner draw journal id, private finance fixes

Reviewed the target branch (`freebuff/cdabd555eb9ff64c4851c1df`, equal to remote `main` at `ca935f2`) for gaps, bugs and doc drift in FAM-23 governed copilot and FAM-24 private finance.

* Copilot message order: migration `database/tenant/054_copilot_message_sequence.sql` adds `school.copilot_messages.seq`; `aigateway.PostgresStore.CommitAsk` locks the thread row and numbers each message after the thread's current last seq; `LoadThread` orders by `created_at, seq, id`. Before this, messages that shared one timestamp (including turns formatted to whole seconds) came back in random UUID order on PostgreSQL. `database/tests/copilot_tests.sql` checks the order, and a new `server/internal/aigateway/pg_integration_test.go` covers ask order, replay, plan approve/undo and skill upserts on PostgreSQL. The integration test also found a replay bug: stored plan operation results lost `Actor` and `Version`, so a replayed decision or undo returned version 0. `planResultJSON`/`decodePlanResult` now preserve both beside the API fields.
* Flutter `/copilot` now matches the governed backend: `copilot_models.dart` and `CopilotScreen` use `/v1/copilot*` (overview, ask, thread view, plan decision, plan undo, skill upsert) instead of the old `/v1/ai/*` copilot calls removed from the client. The screen shows fallback/kill-switch/budget notice, skills, skill manager for `ai.manage`, saved threads, answer cards (metric, confidence, query plan, sources, table, refusals/abstentions), plan approve/reject/undo cards and read-only mode. `routing.dart` passes `canManage`. Models no longer import removed classes.
* Permissions: `server/internal/identity/roles.go` gives `registrar`, `admissions_officer` and `fee_cashier` the `ai.read` and `ai.use` permissions their built-in copilot skills need (they were listed as skill roles but could not open `/copilot`). `roles_test.go` checks it; `ROLES_AND_PERMISSIONS.md` updated.
* Ownerdraw replay: `Draw.JournalID` is now stably `owner-draw:<requestId>` in create, approve, replay and lists; previously the first call returned one value and replay/list returned the journal UUID. `ownerdraw/pg_store_integration_test.go` asserts replay equality.
* Semantic profile: `aigovsemantic.StudentProfile` attendance query now filters events by the requested month range (`scope.From`/`scope.To`), avoiding all-time attendance in a monthly profile.
* Private finance: `FilePrivateExportStore` refuses path parts in export file names (save and read); `enableBiometricUnlock` on a locked vault now refreshes records and resets lockout counters; `VaultKey` instances are disposed whenever the repository locks, wipes or replaces the key. Tests cover locked-vault biometric setup and export name traversal.
* Docs: `AI_COPILOT.md` status cleared of conflicting paragraphs and stale migration/limit claims; `PRIVATE_FINANCE.md` migration number corrected to 053; `MIGRATIONS.md` row for 054 added.

Checks (VERIFIED locally): Go `gofmt`; `go vet ./internal/aigateway ./internal/ownerdraw ./internal/identity ./internal/aigovsemantic ./cmd/api`; `go test -count=1 ./internal/aigateway ./internal/ownerdraw ./internal/identity ./internal/aigovsemantic ./internal/aiplan ./internal/academics`; `go test -tags integration -run TestPostgresCopilot` compiles and skips without a database URL. Flutter 3.50.4 / Dart 3.14.4: `flutter analyze` on `lib/features/copilot lib/features/ai lib/shell/routing.dart test/copilot test/ai test/shell_test.dart` and on `lib/features/private_finance test/private_finance`; `flutter test` copilot (8), ai (12), private finance (15) pass; earlier shell test run passed 79 tests before the copilot test compile fix. PostgreSQL checks run locally against PostgreSQL 16 with temporary extension shims (no contrib extensions in the local binary: `pgcrypto.digest` shim and the `btree_gist` EXCLUDE constraint omitted in a copied schema): `copilot_tests.sql` passes, and `TestPostgresCopilotAskOrderPlanLifecycleAndSkills` plus both ownerdraw integration tests pass. CI with PostgreSQL 18.7 and the real extensions remains the final check. Not run locally: full Flutter suite, visual review of the copilot screen.

FAM-25 (app craft and distribution) was checked as the next prompt and not started: its acceptance needs signed MSIX/macOS artefacts, clean-VM install/uninstall tests and CI performance jobs (clean VMs, signing certificates and native project changes beyond the prompt's 3 allowed paths / 12-file limit). The prompt's stop rule applies; split FAM-25 into smaller prompts before implementing. Catalogue rows AP-01..AP-11 stay `todo`.

## 2026-12-30 · FAM-25 slice S1: AP-11 supported OS policy and capability gate

Split FAM-25 into small ordered slices and started S1 only, within its 5-file limit.

* `docs/engineering/SUPPORTED_OS.md`: supported client matrix, gate order, graceful-degradation matrix for AP-03/04/05/06/07/10, release-control notes for AP-01/02/08/09, and honest limits. Floors: Windows 10/11 x64 10.0 (PRODUCT_SPEC); macOS 12.0, Android 7.0/API 24 and iOS 15.0 (Flutter 3.50 template/default floors). The non-Windows floors are toolchain floors and are not product-approved yet.
* `apps/campuscore/lib/platform/os_support.dart`: pure-Dart `SupportedOs`, `OsVersion`, `DeviceOs`, `PlatformFeature`, `FeatureLimit`, `FeatureAvailability` and `OsSupportPolicy`. The gate checks unsupported platform, then 32-bit, then version floor, then biometric hardware. No runtime detector yet.
* `apps/campuscore/lib/platform/unsupported_feature_notice.dart`: reusable notice with title, message, plain-text or button alternative, live-region semantics and a 48 px button target. Caller supplies strings, so no l10n ARB edits were needed.
* `apps/campuscore/test/platform/os_support_test.dart`: 12 tests cover version parsing, comparison, floors, old OS on each platform, unknown platforms, 32-bit refusal, biometric hardware, `checkAll`, notice rendering, callback and narrow-screen layout.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format --set-exit-if-changed` on `lib/platform` and `test/platform`; `flutter analyze lib/platform test/platform` clean; `flutter test test/platform/os_support_test.dart` **12 pass**. Not run: full Flutter suite and CI. Not viewed in a real window.
* Not done (by design): shell/settings wiring, l10n strings, runtime OS detection, native runners, and native checks. `AP-11` stays `todo` until the notice is wired into a reachable screen. No catalogue rows changed. Next slices per the split: S2 performance budget doc/checker, then S3 shell info entry (About + OS notice wiring).

## 2026-12-30 · FAM-25 S1 review and slice S2: AP-09 performance budgets

### S1 fresh-eyes review (still the same 4 code/doc files plus this log)

* Simplified the gate: `OsSupportPolicy.check` now returns `FeatureLimit?` (`null` means available). Removed the `FeatureAvailability` wrapper, `checkAll`, `minimumFor` and `OsVersion.toString`, which no caller needed. Floors stay in `minimumVersions` and the named constants.
* Removed the duplicate title label from the decorative notice icon (`ExcludeSemantics`); the visible title now provides the one announcement. Updated `SUPPORTED_OS.md` and the tests to match. Test count changed from 12 to 11 because the removed `checkAll` helper took its test with it.
* Re-verified (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format --set-exit-if-changed lib/platform test/platform`; `flutter analyze lib/platform test/platform` clean; `flutter test test/platform/os_support_test.dart` **11 pass**.

### S2 (5-file limit: 4 new files plus this log)

* `docs/engineering/PERF_BUDGET.md`: two target profiles (`android_2gb` 2 GB Android phone and `school_pc` older Windows 10 x64 PC), metric definitions, limits, report schema, checker usage, exit codes and stop points. All thresholds are **ASSUMED provisional limits**, not measured baselines and not product-approved.
* `infra/release/perf_budget_check.py`: standard-library Python checker. Strict profile and metric set; rejects missing metrics, unknown metrics, unknown profiles, wrong schema, non-numeric, boolean, negative and non-finite values. Equal to limit passes; above limit fails. Exit `0` pass, `1` schema/budget failure, `2` read/JSON error.
* `infra/release/test_perf_budget_check.py`: 16 tests (11 unit, 5 CLI) with synthetic reports only.
* `infra/release/README.md`: folder contents, usage and limits. No CI, signing or packaging tools added.
* Verification (VERIFIED, Python 3.12.3): `python3 infra/release/test_perf_budget_check.py` and `python3 -m unittest discover -s infra/release -p 'test_*.py'` both **16 pass**.
* Not done (by design): no `.github/workflows/ci.yml` change, no CI job, no device measurement on a 2 GB Android phone or older school PC, no runner setup. `AP-09` stays `todo`; no budget is claimed met. Stop before CI enforcement until target hardware and budget approval exist. No other files changed.

## 2026-12-30 · FAM-25 slice S3: About/system information entry and supported OS notice in the app shell

S1 and S2 were committed as `e2fa865` and pushed to `freebuff/b56a6f296d77af4c056b66dd` before starting S3. S3 stays within its 5-file limit: 4 code/doc/test files plus this log.

* `apps/campuscore/lib/platform/about_info.dart`: `campusCoreVersion` (`9.0.0`), `campusCoreBuild` (`1`) and `campusCoreChannel` (`Not set`), each overridable with `--dart-define`. `deviceOsFromFacts` parses numeric OS versions from platform strings; `detectDeviceOs` reads `Platform` and the 64-bit `Abi`. `CampusCoreAboutDialog` shows version, build, channel, device, workspace sync status, trial state (`Not available`), update status (`Not checked`), support/privacy links (`Not set`) and an open-source licence button. When the gate refuses About, it shows `UnsupportedFeatureNotice` with a reason-specific message and a plain-text alternative.
* `apps/campuscore/lib/shell/shell_scaffold.dart`: app bar info button (`cc-info-button`) opens the About dialog or notice. Workspace sync status comes from the shell's `SyncStatusScope`. `CampusCoreShell` accepts an optional `deviceOs` for tests; production falls back to `detectDeviceOs()`. English and Urdu strings are inline, so no l10n ARB edits.
* `apps/campuscore/test/shell_test.dart`: 6 new tests: About content, licence page, older OS notice, unsupported/32-bit notice, Urdu locale and platform-fact parsing.
* `docs/engineering/SUPPORTED_OS.md`: status and limits updated. The detector is basic; biometric hardware is not probed; no real target-hardware run happened.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format --set-exit-if-changed` on the three changed Dart files; `flutter analyze lib/platform lib/shell test/shell_test.dart` clean; `flutter test test/platform/os_support_test.dart test/shell_test.dart` **84 pass** (11 OS support + 73 shell, including the 6 new tests). Not run: full Flutter suite, CI, real window review, or `detectDeviceOs` on Windows/Android/iOS/macOS.
* Not done (by design): `AP-04` stays `todo` (trial state, channel, update status, workspace health and policy links are placeholders; no copy-to-clipboard yet). `AP-11` stays `todo` (only About is wired; settings profile, crash reporting, deep links, notification preferences and app lock remain). No native biometric probe, l10n ARB, routing or settings changes. Stop before those slices and before marking either catalogue row done.
* Fresh-eyes review (same 5 files): removed the unused `hasBiometricHardware` parameter from `deviceOsFromFacts`, compiled the version regexes once, collapsed the duplicated English/Urdu limit-message switch, and made `_SyncChip` use the shared `_syncSummary` helper (removing the unused icon tuple field). Re-verified: format clean, `flutter analyze` clean, **84 tests pass**.
* S3 was committed as `076afbe` and pushed to `freebuff/b56a6f296d77af4c056b66dd`.

## 2026-12-30 · FAM-25 slice S4: AP-06 settings profile import and export

S4 stays within its 5-file limit: 4 new files plus this log. No commit or push for S4 yet.

* `apps/campuscore/lib/platform/settings_profile.dart`: version 1 `campuscore.settings-profile` JSON format with sorted keys, 64 KiB size cap and 64-entry section cap. Strict allowlists: preferences (`themeMode`, `locale`, `lowDataMode`), shortcut actions with a checked key-chord pattern, and layout keys with integer ranges (`sidebarWidth`, `tableRows`). Unknown fields, keys, non-string values, unsafe values and secret/school-data keys are refused on export and import. Includes file read/write helpers, map equality, and preview diff (`added`, `changed`, `removed`) without writing.
* `apps/campuscore/lib/platform/settings_profile_store.dart`: `SettingsProfileStore` reads and saves the profile in `workspace_meta` key `settings.profile` through the existing `OutboxExecute`/`OutboxSelect` types. Import is two-step: `previewImport(raw)` decodes and compares without writing; `confirmImport(preview)` saves after confirmation.
* `apps/campuscore/test/platform/settings_profile_test.dart`: **17 tests** cover round-trip and sorted keys, empty sections, malformed JSON/shape/version, non-string and nested values, secret and school-data key rejection on decode and encode, shortcut and layout limits, size/entry caps, preview diffs, file round-trip, oversized file, store empty/save/read, invalid save with no SQL, preview without write, confirm import and corrupted data.
* `docs/engineering/SETTINGS_PROFILE.md`: format example, allowlist table, limits, preview flow, API summary and stop points.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean on the three Dart files; `flutter analyze lib/platform test/platform` clean; `flutter test test/platform/settings_profile_test.dart` **17 pass**. Not run: full Flutter suite, CI, UI or real window review.
* Not done (by design): `AP-06` stays `todo`. No Settings screen entry, file picker, route, l10n ARB or app theme/locale application from the imported profile. No native plugin or platform channel. Stop before UI wiring and before marking the row done.
* Fresh-eyes review (same 5 files): removed the unused `current` field from `SettingsProfilePreview` (preview now carries only `incoming` and `changes`), updated the store test, and re-verified format clean, `flutter analyze lib/platform test/platform` clean, and **17 tests pass**.
* S4 was committed as `8245d33` and pushed to `freebuff/b56a6f296d77af4c056b66dd`.

## 2026-12-30 · FAM-25 S4 wiring: Settings profile panel (5 files)

* `apps/campuscore/lib/platform/settings_profile_panel.dart`: panel with path field, Export, Preview import, Confirm import, Cancel and safe errors. Shows each change before confirm; no changes hides confirm. Optional `SettingsProfileStore`; file read/write callbacks are injectable for tests and default to the real file helpers.
* `apps/campuscore/lib/features/branding/branding_screen.dart`: embeds the panel in the reachable `/settings` route (`BrandingScreen`). Initial profile reflects the current locale (`en`/`ur`) and theme brightness (`light`/`dark`).
* `apps/campuscore/test/platform/settings_profile_panel_test.dart`: 7 widget tests cover Settings reachability, export, preview/confirm with store, cancel without write, invalid/secret file error, no-change preview and session fallback. File callbacks are faked in widget tests so they do not touch the disk.
* `docs/engineering/SETTINGS_PROFILE.md`: updated status, panel behavior and limits.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean on the three Dart files; `flutter analyze lib/platform lib/features/branding test/platform/settings_profile_panel_test.dart` clean; `flutter test test/branding/branding_screen_test.dart test/platform/settings_profile_test.dart test/platform/settings_profile_panel_test.dart` **28 pass** (4 branding, 17 codec, 7 panel). Not run: full Flutter suite, CI, real window review.
* Fresh-eyes review (same 5 files): removed the duplicate "No changes to import." message during preview (the panel now shows only the no-changes row and Close preview button), and re-verified format, analyze and the combined tests.
* Stop points and limits: no native file picker; `BrandingScreen` does not pass a workspace store, so Settings imports stay in the panel session; imported theme/locale are not applied to `CampusCoreApp`; no l10n ARB or native plugin. `AP-06` stays `todo`. S4 wiring is committed as `af51b7d`.

## 2026-12-30 · FAM-25 S4 wiring: workspace-backed settings profile store (5 files)

* `apps/campuscore/lib/platform/settings_profile_panel.dart`: added `SettingsProfileStoreScope` and resolved the store from an explicit parameter or the scope in `didChangeDependencies`; confirmed imports and previews now use that store.
* `apps/campuscore/test/platform/settings_profile_panel_test.dart`: added a scope test that confirms an import writes to the fake `workspace_meta` table; **8 panel tests** now pass.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart`: creates a `SettingsProfileStore` over the opened database and exposes it as a non-null `WorkspaceServices` field.
* `apps/campuscore/lib/main.dart`: wraps `CampusCoreApp` in `SettingsProfileStoreScope` with `opened?.settingsProfileStore`.
* `docs/engineering/SETTINGS_PROFILE.md`: updated the panel wiring, scope, limits and tests.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean on the four Dart files; targeted `flutter analyze` clean (platform, branding, workspace bootstrap, main, panel test); `flutter test test/platform/settings_profile_panel_test.dart test/platform/settings_profile_test.dart test/branding/branding_screen_test.dart` **29 pass** (8 panel, 17 codec, 4 branding). Not run: full Flutter suite, CI, real window review or a real SQLCipher workspace open.
* Limits: no native file picker and no theme/locale apply. If no workspace is open, the store is null and the panel keeps its session fallback. `AP-06` stays `todo`. S4 workspace wiring is committed as `84b44bd`.

## 2026-12-30 · FAM-25 slice S5: AP-05 crash-report consent, redaction and local log (5 files)

* `apps/campuscore/lib/platform/crash_report_log.dart`: JSONL append-only local log with `crash`, `sent` and `sendFailed` entries, tolerant read that skips malformed lines, and `readSent()` for the visible sent record. No user, tenant, device, school or financial fields.
* `apps/campuscore/lib/platform/crash_report_consent.dart`: `CrashConsentState`, allowlisted error classification, stack-trace redaction (home paths, secrets/tokens/JWT, emails, query strings, phone and long numbers), 4000-character cap, safe build id, `CrashReportConsentStore` in `workspace_meta` scoped per actor and device, and `CrashReportService`. Service always writes a local crash record; sends only when school policy allows, consent is granted and a transport exists; logs `sent` or `sendFailed` and never throws on transport failure. Corrupted consent data fails closed as `undecided`.
* `apps/campuscore/test/platform/crash_report_consent_test.dart`: **10 tests** cover redaction leaks, error/build/stack safety, consent persistence and scope isolation, corrupted data, local-only logging for undecided/denied, policy-off block, send with redacted report and sent log, transport failure without leak, device scope mismatch and read error fail-closed, and malformed log lines.
* `docs/engineering/CRASH_REPORTING.md`: rules, redaction list, usage, limits and stop points.
* Fresh-eyes review: compiled the safe build-id pattern once, moved repeated crash log entry construction into one helper, and made the device-scope test exercise a failing consent read.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean on the three Dart files; `flutter analyze lib/platform test/platform` clean; `flutter test test/platform/crash_report_consent_test.dart` **10 pass**. Not run: full Flutter suite, CI, UI or real window review.
* Not done (by design): `AP-05` stays `todo`. No global crash/error hook, no HTTP upload endpoint or transport, no server policy fetch, no l10n ARB, native plugin or CI change. UI wiring is a separate slice. S5 core is committed as `3da9143`.

## 2026-12-30 · FAM-25 S5 wiring: crash-report consent prompt and Settings logs (5 files)

* `apps/campuscore/lib/platform/crash_report_panel.dart`: new `CrashReportScope` and `CrashReportPanel`. The panel shows the consent prompt while undecided, saves Allow/Deny through the consent store, shows the current choice and lets the user change it, and lists local and sent log entries with a Refresh button. Log readers are injectable for widget tests; no HTTP transport or send action exists.
* `apps/campuscore/test/platform/crash_report_panel_test.dart`: **6 widget tests** cover the prompt saving allow to `workspace_meta`, deny and changing the choice, local/sent log display, refresh, reachability in the Settings route with the scope store, and the honest unavailable state without a workspace store.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart`: creates the workspace `CrashReportConsentStore` (actor plus device, or `unenrolled`) and `CrashLog` at `logs/crash_log.jsonl`, and exposes both as non-null `WorkspaceServices` fields.
* `apps/campuscore/lib/main.dart`: wraps the app in `CrashReportScope` with the opened consent store and log.
* `apps/campuscore/lib/features/branding/branding_screen.dart`: embeds `CrashReportPanel` at the bottom of the `/settings` route.
* `docs/engineering/CRASH_REPORTING.md`: updated status, Settings panel behavior, limits and verification.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean on the five Dart files; targeted `flutter analyze` clean (platform, branding, workspace bootstrap, main, platform tests); `flutter test test/platform/crash_report_panel_test.dart test/platform/crash_report_consent_test.dart test/platform/settings_profile_panel_test.dart test/platform/settings_profile_test.dart test/branding/branding_screen_test.dart` **45 pass** (6 panel, 10 core, 8 settings panel, 17 codec, 4 branding). Not run locally: full Flutter suite, real window review or a real SQLCipher workspace open.
* Limits and stop points: the consent prompt is inside the Settings panel, not a startup modal. No HTTP transport or upload endpoint, no global crash handler, no school policy fetch, no l10n ARB, native plugin or CI change. `AP-05` stays `todo`. S5 wiring is committed as `527f4ac`.
* Commit sequence on `freebuff/b56a6f296d77af4c056b66dd`: S4 UI `af51b7d`, S4 workspace store `84b44bd`, S5 core `3da9143`, S5 wiring `527f4ac`, then this documentation update.

## 2026-12-31 · FAM-25 S5 wiring: startup consent prompt and global crash handler (5 files)

* `apps/campuscore/lib/platform/crash_report_handler.dart`: new `CrashReportHandler` installs one `FlutterError.onError` hook and one `PlatformDispatcher.onError` hook that record redacted crashes through `CrashReportService`. `install` swaps the service without stacking hooks, the previous handlers still run, logging failures never rethrow, and `restore` resets the handlers for tests. No transport is installed.
* `apps/campuscore/lib/platform/crash_report_panel.dart`: new `CrashConsentStartupPrompt` shows a non-dismissable consent dialog once per app run while the stored state is `undecided`, saves Allow/Deny in `workspace_meta`, and shows nothing when the state is already decided or no workspace store exists.
* `apps/campuscore/lib/app.dart`: wraps the app builder with `CrashConsentStartupPrompt` using the router's root navigator key.
* `apps/campuscore/lib/main.dart`: creates a transport-less `CrashReportService` from the workspace consent store and crash log with the About build id and installs the global handler when a workspace opens. No policy fetch exists yet, so `schoolPolicyAllows` is `true`.
* `apps/campuscore/test/platform/crash_report_handler_test.dart`: **8 tests** (4 handler: Flutter error local record + chaining, platform error previous result, reinstall swaps service, restore; 4 startup prompt: allow, deny and decided stays quiet, granted stays quiet, no workspace store).
* `docs/engineering/CRASH_REPORTING.md`: updated status, startup prompt, global handler and limits.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean on the five Dart files; `flutter analyze lib/platform lib/app.dart lib/main.dart test/platform` clean; `flutter test test/platform/crash_report_handler_test.dart test/platform/crash_report_panel_test.dart test/platform/crash_report_consent_test.dart test/app_test.dart test/localization_test.dart` **30 pass**. Not run locally: full Flutter suite, CI, real window review, real SQLCipher workspace open or a real crash in a running app.
* Limits and stop points: no HTTP transport or upload endpoint, so reports stay local; no school policy fetch; no handler when no workspace is open; local log has no size cap, rotation or clear action; no l10n ARB or native plugin. `AP-05` stays `todo`. S5 startup/handler slice is committed as `1ab46c4`.

## 2026-12-31 · FAM-25 S4 wiring: apply theme/locale and in-app file picker (5 files)

* `apps/campuscore/lib/platform/settings_profile_store.dart`: added `settingsProfileThemeMode`, `settingsProfileLocale` and `SettingsProfileController`. The controller reads `workspace_meta` once at startup, exposes the active profile, theme mode and locale, keeps defaults with a safe `loadError` on corrupt data, and notifies listeners when an imported profile is applied.
* `apps/campuscore/lib/platform/settings_profile_panel.dart`: `SettingsProfileStoreScope` is now an `InheritedNotifier` carrying the store and controller. The panel resolves the store through an explicit parameter, the scope or the controller; confirmed imports call `controller.apply`. Added the **Browse** button and in-app folder picker (`SettingsProfileFileEntry`, injectable `SettingsProfileDirectoryLister`, Up and Cancel, `.json` filter, safe listing error), plus a `listDirectory` test hook.
* `apps/campuscore/lib/app.dart`: reads the controller from the scope and uses its theme mode and locale for `MaterialApp.router`, falling back to the constructor values when unset or invalid.
* `apps/campuscore/lib/main.dart`: creates one `SettingsProfileController` per start and passes it to `SettingsProfileStoreScope`.
* `apps/campuscore/test/platform/settings_profile_apply_test.dart`: **7 tests** cover preference mapping and corrupt data, apply notifications, app theme/locale at startup and after a change, panel confirm applying imported preferences, picker browse/up/select plus import, and the picker listing error.
* `docs/engineering/SETTINGS_PROFILE.md`: updated status, picker, preference application, limits and verification.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean on the five Dart files; `flutter analyze lib/platform lib/app.dart lib/main.dart lib/features/branding test/platform` clean; `flutter test test/platform/settings_profile_apply_test.dart test/platform/settings_profile_panel_test.dart test/platform/settings_profile_test.dart test/branding/branding_screen_test.dart test/localization_test.dart` **41 pass**. Not run locally: full Flutter suite, CI, real window review or a real folder browse on a desktop.
* Limits and stop points: the picker is in-app, not native; only `themeMode` and `locale` apply to the running app (`lowDataMode`, shortcuts and layouts are stored/exported only); no l10n ARB or native plugin. `AP-06` stays `todo`. S4 apply/picker slice is committed as `754a6bd`.

## 2026-12-31 · FAM-25 S5 follow-up: HTTP crash transport (4 files)

* `apps/campuscore/lib/platform/crash_report_consent.dart`: added `HttpCrashReportTransport` with the `campuscore.crash-report` version 1 body, 16 KiB cap, optional bearer header, timeout, and no response-body logging. Added `buildCrashReportTransport` which returns null for a blank or non-http(s) endpoint.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart`: added a non-null `crashReportService` to `WorkspaceServices`. It reads `CAMPUSCORE_CRASH_ENDPOINT` and `CAMPUSCORE_CRASH_REPORTS_ALLOWED` (default `true`), uses the About build id, passes the device token only for an enrolled workspace, and installs no transport when the endpoint is absent or invalid.
* `apps/campuscore/lib/main.dart`: installs `opened.crashReportService` in the global handler instead of building a transport-less service there.
* `apps/campuscore/test/platform/crash_report_transport_test.dart`: **5 tests** cover POST body and header, endpoint validation, missing token, server error without response text, and consent/policy gating.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean; `flutter analyze lib/platform lib/main.dart lib/features/sync/workspace_sync_bootstrap.dart test/platform` clean; crash suite **29 pass** at this commit.
* Limits and stop points: no server upload endpoint or server-side redaction exists in the repository; no school policy fetch (build flag only). `AP-05` stays `todo`. Committed as `7225752`.

## 2026-12-31 · FAM-25 S5 follow-up: crash log rotation, serialization and clear (4 files)

* `apps/campuscore/lib/platform/crash_report_log.dart`: `CrashLog` now serializes file actions, rotates the current file to `<file>.1` before an append would pass 512 KiB (`maxCrashLogBytes`), and adds `clear()` to delete both files.
* `apps/campuscore/lib/platform/crash_report_panel.dart`: added a **Clear log** action using the real log or an injected `clearLog` callback, and clear old errors on successful consent read, log reload and clear.
* `apps/campuscore/test/platform/crash_report_log_test.dart`: **3 tests** cover concurrent appends, rotation at the cap and clear of both files.
* `apps/campuscore/test/platform/crash_report_panel_test.dart`: **8 tests** now, adding the clear action and refresh clearing an old read error.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean; `flutter analyze lib/platform test/platform` clean; crash suite **34 pass** (3 log, 8 panel, 10 core, 8 handler/startup prompt, 5 transport). Not run locally: full Flutter suite, CI, real window review or a real SQLCipher workspace open.
* Limits and stop points: one rotated file only; Settings still reads the whole current log; async crash write and upload can lose the last record on immediate process exit; no server endpoint or policy fetch. `AP-05` stays `todo`. Committed as `e6e255b`.

## 2026-12-31 · FAM-25 S4 follow-up: native file picker and export baseline (5 files)

* `apps/campuscore/pubspec.yaml` / `pubspec.lock`: added `file_selector: ^1.1.0` (platform implementations resolved for Android, iOS, Linux, macOS, Web and Windows).
* `apps/campuscore/lib/platform/settings_profile_store.dart`: added `readOr(fallback)` so a workspace with no saved profile uses the current profile; `previewImport` accepts an optional `current` baseline.
* `apps/campuscore/lib/platform/settings_profile_panel.dart`: **Browse** now opens the platform file dialog (`openFile` with a `.json` filter). Cancel leaves the path unchanged; a platform error falls back to the in-app folder browser. The panel uses `readOr(widget.initialProfile)` and passes the shown profile as the preview baseline. Native picker is injectable with `pickFile`.
* `apps/campuscore/test/platform/settings_profile_apply_test.dart`: **11 tests** now, adding fresh-workspace export and preview baseline, native picker result, cancel and fallback.
* `docs/engineering/SETTINGS_PROFILE.md`: updated status, picker behavior, export baseline, limits and verification.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean on the three Dart files; `flutter analyze lib/platform test/platform` clean; `flutter test test/platform/settings_profile_apply_test.dart test/platform/settings_profile_panel_test.dart test/platform/settings_profile_test.dart` **36 pass** (11 apply/picker, 8 panel, 17 codec). Not run locally: full Flutter suite, CI, real window review or a real native dialog on a desktop target.
* Limits and stop points: platform dialog depends on `file_selector` plugin; in-app browser is fallback; still only `themeMode` and `locale` apply (`lowDataMode`, shortcuts and layouts stored/exported only); no l10n ARB. `AP-06` stays `todo`. Committed as `1e6e828`.

## 2026-12-31 · FAM-25 S5 follow-up: server crash endpoint and school policy (4 files)

* `server/internal/crashreport/crashreport.go`: strict `campuscore.crash-report` version 1 normalization, build id sanitization, error type allowlist, server-side stack redaction with the same patterns and 4000-rune cap, per-tenant policy (`GlobalAllowed`, `DisabledTenants`), and an append-only `FileStore` writing one JSONL line to `<dir>/crash_reports.jsonl` with mode `0600` and an fsync.
* `server/internal/crashreport/http.go`: `POST /v1/crash-reports` (authenticated tenant, policy check, 16 KiB body, unknown fields and trailing JSON rejected, `202` accepted, `403 policy_denied` for a disabled school) and `GET /v1/crash-reports/policy` returning `{"allowed": bool}`.
* `server/internal/crashreport/crashreport_test.go`: **4 tests** cover normalization/redaction/sanitization, stored redacted line without tenant, bad requests (anonymous, unknown field, trailing JSON, bad format, oversized), disabled tenant policy and policy route.
* `server/cmd/api/main.go`: `buildCrashReportAPI` reads `CAMPUSCORE_CRASH_REPORT_DIR`, `CAMPUSCORE_CRASH_REPORTS_ALLOWED` (default true) and `CAMPUSCORE_CRASH_REPORTS_DISABLED_TENANTS` (comma list), and mounts the routes when the directory is set.
* Verification (VERIFIED, Go 1.27.4): `gofmt`, `go vet ./internal/crashreport`, `go test ./internal/crashreport` **4 pass**, `go build ./cmd/api` pass. Not run: deployed upload or a real database-backed server flow.
* Limits and stop points: JSONL file store has no rotation, retention or query UI; policy is server environment configuration; both routes require a verified tenant principal. `AP-05` stays `todo`. Committed as `2f39200`.

## 2026-12-31 · FAM-25 S5 follow-up: client school policy fetch (3 files)

* `apps/campuscore/lib/platform/crash_report_consent.dart`: `parseCrashEndpoint` is shared by transport and policy; added `fetchCrashReportPolicy` (GET `{allowed: bool}`, bearer header, 4 KiB cap, timeout, null on any failure) and a mutable `CrashReportService.schoolPolicyAllows` setter.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart`: reads `CAMPUSCORE_CRASH_POLICY_ENDPOINT`; for an enrolled workspace with a token and local policy true, fetches the policy in the background and sets `schoolPolicyAllows = local && allowed`.
* `apps/campuscore/test/platform/crash_report_transport_test.dart`: **8 tests** now, adding policy answer and bearer header, bad-answer null handling, and runtime policy false stopping later sends without a restart.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean; `flutter analyze` on the three changed Dart files clean; transport tests **8 pass**.
* Limits and stop points: fetch runs only at startup for an enrolled workspace with a token; a network or format failure keeps the local flag; server policy needs a server restart after an environment change. `AP-05` stays `todo`. Committed as `4d6c15a`.

## 2026-12-31 · FAM-25 S4 follow-up: apply sidebar width, shortcuts and low-data mode (5 files)

* `apps/campuscore/lib/platform/settings_profile_shortcuts.dart`: pure chord parser for letters, digits, `F1`-`F12` and named keys, with Ctrl/Shift/Alt/Meta modifiers; unknown tokens return null so a bad chord is ignored.
* `apps/campuscore/lib/platform/settings_profile_store.dart`: controller getters for `lowDataMode`, validated `sidebarWidth` and `shortcuts`.
* `apps/campuscore/lib/shell/shell_scaffold.dart`: uses the stored sidebar width for the desktop sidebar and drawer; binds profile shortcuts through `CallbackShortcuts` with an autofocus node; maps actions to real destinations (`openAbout` opens the About dialog, `openSettings`, `newAdmission`, `collectFee`, `markAttendance`, `search`, `syncNow` navigate) and leaves unsupported actions unbound.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart`: reads the profile at startup and skips background student pull and brand refresh when `lowDataMode` is true.
* `apps/campuscore/test/platform/settings_profile_shortcuts_test.dart`: **2 tests** cover chord parsing and shell sidebar width/shortcut application, including live width change.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean; targeted `flutter analyze` clean; shortcuts and apply/picker tests **13 pass**.
* Limits and stop points: `commandPalette` is stored/exported but unbound because no command-palette screen exists; `tableRows` is stored/exported but no generic table uses it; low-data mode affects startup pulls after a restart; no l10n ARB. `AP-06` stays `todo`. Committed as `6d462e5`.

## 2026-12-31 · FAM-25 S5 follow-up: wait for startup policy before upload (3 files)

* `apps/campuscore/lib/platform/crash_report_consent.dart`: `CrashReportService` accepts an optional `schoolPolicyReady` future. `recordCrash` still writes the local `crash` log first, then awaits the gate before checking policy, consent or transport, so a startup crash cannot upload before a school opt-out is known.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart`: enrolled workspaces pass a `Completer<void>` gate and complete it when the startup policy fetch succeeds, fails or is skipped; no-fetch cases complete at once.
* `apps/campuscore/test/platform/crash_report_transport_test.dart`: **10 tests** now, adding startup crash opt-out while the gate is pending and upload after an allow result, both checking the local log is written first.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean; targeted `flutter analyze` clean; crash suite **39 pass**. Not run: real window or real SQLCipher workspace.
* Limits and stop points: policy fetch still runs only at startup for an enrolled workspace with a token; a fetch failure keeps the local build flag. `AP-05` stays `todo`. Committed as `eb87c5a`; pushed.

## 2026-12-31 · S5 follow-up: rotate server crash JSONL store (2 files)

* `server/internal/crashreport/crashreport.go`: `FileStore` now has `StoreOptions{MaxBytes, MaxBackups}` with defaults 512 KiB and 5 backups, `NewFileStoreWithOptions`, `BackupPath`, size rotation to `<file>.1`, backup shifting, and stale-file pruning on open and rotation.
* `server/internal/crashreport/crashreport_test.go`: added rotation and retention test using a small limit, confirming newest line current, backups 1-2 kept, backup 3 absent, stale `.9` removed and old lines gone (**7 crashreport tests** total).
* Verification (VERIFIED, Go 1.27.4): `gofmt`, `go vet ./internal/crashreport`, `go test ./internal/crashreport` pass.
* Limits and stop points: limits are constructor defaults, not environment settings; no query UI. Committed as `505802c`.

## 2026-12-31 · S5 follow-up: per-tenant crash policy in Postgres (8 files)

* `database/platform/008_crash_report_policy.sql`: `platform.crash_report_policies(tenant_id, allowed, updated_at)` with tenant cascade and `cc_platform_rw`/`cc_platform_ro` grants.
* `server/internal/crashreport/policy.go` and `policy_pg.go`: `PolicyStore` interface, `MemoryPolicyStore`, and `PostgresPolicyStore` (`Allowed` defaults true when missing, `SetAllowed` upsert). `policy_pg_integration_test.go` covers the DB store per tenant under the integration tag.
* `server/internal/crashreport/http.go` and `crashreport.go`: removed the static env policy type; upload and policy read call the store, return `503 policy_unavailable` on lookup failure (fail closed), and keep `403 policy_denied` for a disabled tenant.
* `server/internal/crashreport/crashreport_test.go`: memory policy per-tenant test and failing-store fail-closed test.
* `server/cmd/api/main.go`: `buildCrashReportAPI` now requires `CAMPUSCORE_DATABASE_URL` for `PostgresPolicyStore`; `CAMPUSCORE_CRASH_REPORTS_ALLOWED` and `CAMPUSCORE_CRASH_REPORTS_DISABLED_TENANTS` server flags removed.
* Verification (VERIFIED, Go 1.27.4): `gofmt`, `go vet`, `go test ./internal/crashreport` pass; `go test -tags integration -run '^$' ./internal/crashreport` compiles; `go build ./cmd/api` pass. Integration test was not run locally (no Postgres).
* Limits and stop points: only policy is in Postgres; crash reports remain JSONL files. Committed as `a4486bc`.

## 2026-12-31 · S5 follow-up: console API for crash policy (4 files)

* `server/internal/consoleapi/api.go`: added `GET` and `PUT /v1/platform/tenants/{tenantId}/crash-policy` with `platform.crash_policy.read`/`manage`, tenant lookup, strict `{"allowed": bool}` body validation, `policy_unavailable` error mapping and optional `tenant.crash_policy.update` audit event; `Config` now requires `CrashPolicies` and accepts optional `Auditor`.
* `server/cmd/api/main.go`: console API receives `PostgresPolicyStore` and the platform audit store.
* `server/internal/consoleapi/api_test.go`: added console policy test covering default, disable, allow, store state, audit, tenant denial, delegated read/write permission, bad types, missing field, unknown field and unknown tenant.
* `server/internal/consoleapi/smoke_integration_test.go`: wired the Postgres policy store and added smoke checks for default, disable, stored row, restore and tenant denial.
* Verification (VERIFIED, Go 1.27.4): `go vet ./internal/consoleapi ./internal/crashreport ./cmd/api`, `go test ./internal/consoleapi ./internal/crashreport` **9 consoleapi tests** and 7 crashreport tests pass; integration-tagged packages compile; `go build ./cmd/api` pass. Not run: Postgres integration smoke (no database).
* Limits and stop points: no Super Admin Dart screen calls these routes yet; tenant roles are denied. `AP-05` stays `todo`. Committed as `29f7605`.

## 2026-12-31 · AP-06 gap closure: remove commandPalette and apply tableRows (5 files)

* `apps/campuscore/lib/platform/settings_profile.dart`: removed `commandPalette` from `settingsProfileShortcutActions`; profiles that name it are now rejected as `not_allowed`.
* `apps/campuscore/lib/platform/settings_profile_store.dart`: added validated `SettingsProfileController.tableRows`.
* `apps/campuscore/lib/features/copilot/copilot_screen.dart`: the Copilot answer table shows at most `tableRows` rows and shows the existing truncation note when rows are hidden; a live profile change re-renders the table.
* `apps/campuscore/test/platform/settings_profile_test.dart`: asserts `commandPalette` is rejected.
* `apps/campuscore/test/copilot/copilot_test.dart`: added a widget test with 12 rows and a `tableRows` limit of 10, then a live change to 11.
* Verification (VERIFIED, Flutter 3.50.4 / Dart 3.14.4): `dart format` clean; targeted `flutter analyze` clean; settings suite **38 pass** and Copilot tests **9 pass**.
* Limits and stop points: `tableRows` applies to the Copilot answer table only; l10n/accessibility and a real window/restart check remain. `AP-06` stays `todo` for those universal definition-of-done items. Committed as `73834e4`.

## 2026-12-31 · AP-05 follow-up: Super Admin crash policy screen (8 files)

* `apps/super_admin/lib/features/crash_policy/crash_policy_repository.dart` and `console_api.dart`: typed fetch/setAllowed over `GET`/`PUT /v1/platform/tenants/{tenantId}/crash-policy`, mapping access denied, offline, validation and `policy_unavailable` errors.
* `apps/super_admin/lib/features/crash_policy/crash_policy_screen.dart`: tenant tab with current policy, toggle, save confirmation, read-only notice, and loading/error/offline/denied states with retry; 48 px save target and live-region errors.
* `apps/super_admin/lib/features/tenants/tenant_detail_screen.dart` and `app.dart`: added the **Crash policy** tab and wired it to the real console API.
* Tests: `crash_policy_screen_test.dart` has **5 widget tests**; `console_api_test.dart` adds **2 tests** for the route calls and error mapping; `shell_test.dart` checks the tab. Super Admin `flutter test` **42 pass** and `flutter analyze lib test` clean.
* Limits: the console screen uses English labels only; it is not tested against a live deployed API. Committed as `01e1313`.

## 2026-12-31 · AP-05/AP-06 follow-up: localise and accessibility panels (15 files)

* `packages/l10n/lib/l10n/app_en.arb` and `app_ur.arb`: added English and Urdu strings for crash consent, crash logs, settings profile panel, picker and validation errors; regenerated `packages/l10n/lib/gen/**` with `flutter gen-l10n`; ARB parity **2 pass**.
* `apps/campuscore/lib/platform/crash_report_panel.dart` and `settings_profile_panel.dart`: all visible strings use `AppLocalizations`; headings have header semantics, errors and messages use live regions, actions use at least 48 px targets and path fields use LTR direction inside RTL layouts.
* Tests: existing panel/widget tests now supply `appLocalizationsDelegates`; added Urdu RTL and 44 px action height tests to crash panel and settings profile panel. Crash suite **40 pass**, settings suite **39 pass**, shell plus platform **164 pass**, targeted `flutter analyze` clean.
* Limits: screen-reader hardware pass and real window review are not done. Committed as `d1ff648`.

## 2026-12-31 · AP-04 follow-up: complete About facts and system summary copy (2 files)

* `apps/campuscore/lib/platform/about_info.dart`: `CampusCoreAboutDialog` now accepts optional channel, trial state, update status, support URL and privacy URL; support/privacy default to `CAMPUSCORE_SUPPORT_URL` / `CAMPUSCORE_PRIVACY_URL`; links are selectable; added **Copy system summary** (clipboard plain text with no tokens or identifiers), live-region copy result and 48 px actions.
* `apps/campuscore/test/shell_test.dart`: added a widget test with mocked clipboard confirming supplied values, selectable links and summary text; existing About expectations updated for the separate support and privacy rows. Shell plus platform **164 pass**.
* Limits: shell still passes no runtime trial/update/workspace health; there is no URL launcher and no real window review. `AP-04` stays `todo`. Committed as `6eb7791`.

## 2026-12-31 · Current prompt completion check (FAM-25 App craft and distribution)

* Status: **in progress, not complete**. Implemented so far: AP-11 OS policy/gate and About wiring, AP-09 performance budget doc, AP-04 About dialog (optional facts and safe copy), AP-06 settings profile export/import/preview/apply with native picker fallback, AP-05 crash consent/redaction/local log/transport/startup gate/server JSONL rotation/database policy/console API and screen.
* FAM-25 acceptance is not met: there is no release pipeline that refuses unsigned artefacts, no clean-VM install/uninstall test, and no CI budget job on a 2 GB Android device and older PC. `infra/release/**` work and target-hardware CI remain.
* Catalogue: all AP rows remain `todo`; no row is marked done without evidence. Next candidate slices: AP-07 biometric lock/secure token storage and AP-10 permission rationale/notification preference centre; release-packaging work needs signing keys and CI runners not present in this VM.

## 2026-12-31 · FAM-25 merge status update

* Merged the parallel `freebuff/b56a6f296d77af4c056b66dd` work (OS support gate, About facts/copy, settings profile, crash reporting, console policy) into this branch and combined the single About dialog: live trial/update/workspace-health values and clickable support/privacy links now feed the existing OS-gated About dialog.
* Added the real macOS Flutter runner project and test hook for the OS gate. Catalogue status after review: AP-04, AP-07 and AP-10 are `done` on local test evidence; AP-01, AP-02 and AP-09 remain `in_progress` until signed installers, notarisation, clean-runner install/uninstall and target-hardware performance reports are verified.
* Checks after merge: `flutter analyze` clean; 199 merged platform/shell/app tests pass; `go vet` and `go test` focused pass; release gate 9 tests and performance checker 16 tests pass; catalogue and perf-budget validators pass.

### 2026-12-31 — AP-07/AP-10 runtime wiring (app lock settings and preference-aware alert delivery)

* **AP-07 wiring**: `AppLockSettingsPanel` and `showAppLockSettingsDialog` add enable/disable, set/change PIN (4–64 characters, current PIN required, same back-off), biometric choice with availability, and school idle timeout editing gated by `settingsWrite` (read-only for other roles). The shell header button `cc-app-lock` opens it from `CampusCoreShell`, and `main.dart` creates and initializes the controller before the workspace. `changePin` and idle timeout bounds (15 seconds to 24 hours) are validated in `AppLockController`.
* **AP-07 remote revoke**: `DeviceEnrolmentService` accepts `onRemoteRevoke`, calls it when a receipt-block answer carries `device_not_active`, and `main.dart` passes `appLock.wipeForRemoteRevoke`. A startup `GET /v1/sync/device-status` check (`server/internal/receiptblock`) detects revokes even when a block already exists; `HttpDeviceRevocationTransport` and problem-code parsing support it, and offline checks are ignored.
* **AP-10 delivery path**: `NotificationDeliveryService`, `NotificationDeliveryScope` and `NotificationDeliveryHost` apply `NotificationPreferences.allows(category, localNow)` before delivery and show a shell snackbar for delivered alerts. Real call sites now deliver timetable closures (`schoolCritical`), transport missing scans (`attendance`) and staff contract alerts (`announcements`); `main.dart` loads preferences before the app starts. School-critical alerts always pass category switches and quiet hours.
* **Review and contract**: `contracts/openapi.yaml` now documents `GET /v1/sync/device-status` (query `tenantId`, `deviceId`; 200 `{status, active}`; problem codes `invalid_request`, `device_not_active`, `status_failed`, `store_missing`) and states that the app calls its remote-revoke wipe on `device_not_active`. Server `DeviceStatus` and `Issue` share one active-device check. Screen diffs stay minimal. Screen-level tests prove the timetable closure alert passes through `NotificationDeliveryScope` during quiet hours as `schoolCritical`, and the transport missing-scan alert is held during quiet hours and delivered after them. Shell header test also proves the idle-timeout control appears only for `settingsWrite`. The tests were restored to keep only the new cases, not unrelated formatting.
* **Checks**: `flutter analyze` clean; focused Flutter tests passed: `test/platform/app_lock_test.dart` (18), `test/platform/notification_delivery_test.dart` (5), `test/platform/notification_preferences_test.dart`, `test/setup/device_enrolment_test.dart` (10), `test/shell_test.dart`, `test/timetable/timetable_test.dart`, `test/transport/transport_test.dart`, `test/staff/staff_test.dart`; `go test ./internal/receiptblock` passed; `contracts/openapi.yaml` parsed with Dart `yaml` (`YAML_OK`, `/v1/sync/device-status` present). Not run: full Flutter suite, full Go suite, native biometric/OS prompt on devices. Catalogue rows AP-07 and AP-10 remain `done` now that runtime wiring and tests are in place; no CSV status change needed.

### 2027-01-01 — Branch audit: remote revoke clears the live workspace session

* Audited ``freebuff/cdabd555eb9ff64c4851c1df`` merged over main: AP-07 app lock and settings panel, AP-10 delivery/preferences/rationale, the `GET /v1/sync/device-status` contract and the release/perf additions. Found that `wipeForRemoteRevoke` cleared only the secure store and the controller's own token; the workspace closures kept the old bearer token, the live session stayed active and the shell exposed the workspace until restart.
* `apps/campuscore/lib/shell/session_identity.dart`: added `WorkspaceSession` for the live in-memory token and parsed identity. `revoke()` clears the token, subject, roles and marks the session revoked immediately.
* `apps/campuscore/lib/platform/app_lock.dart`: `AppLockController` accepts an optional `WorkspaceSession`. `wipeForRemoteRevoke` clears the live token and session before the secure-store wipe, sets `revoked`, and `readAccessToken` fails closed. `clearTokens` also revokes the session; `saveTokens` updates the live token.
* `apps/campuscore/lib/platform/app_lock_screen.dart`: `AppLockGate` shows a revoked screen instead of the workspace after a remote wipe.
* `apps/campuscore/lib/features/sync/workspace_sync_bootstrap.dart`: accepts an injected `WorkspaceSession`, exposes it on `WorkspaceServices`, and every repository, crash-report and About token callback reads the live session token. `main.dart` creates one shared session and passes it to the controller and workspace.
* `apps/campuscore/lib/setup/device_enrolment.dart`: added a live token provider; a failed remote-wipe callback is retried instead of being marked done. `apps/campuscore/lib/platform/secure_token_storage.dart`: `wipe()` attempts every key before rethrowing the first error so one failed delete cannot skip the rest.
* Focused tests: `test/platform/app_lock_test.dart` **22 pass** (including live token/session clear, secure-store failure, revoked gate screen); `test/setup/device_enrolment_test.dart` **10 pass**. Targeted `flutter analyze` clean. Not run: full Flutter suite, full Go suite, real window, native biometric prompt, deployed revoke.
* Branch/doc review: corrected stale AP-04/AP-07/AP-10 status in `docs/engineering/SUPPORTED_OS.md`. No catalogue row changed. FAM-25 remains incomplete: AP-01/AP-02/AP-09 are `in_progress` (real signing, notarisation, clean-VM install/uninstall, target-hardware measurements not run) and AP-03/AP-11 are `todo` (deep links and per-feature OS gate matrix).
* Next slice (AP-11 partial): the shell notification-preference entry now runs `OsSupportPolicy.check(deviceOs, PlatformFeature.notificationPreferences)`; a limited device gets `UnsupportedFeatureNotice` with the in-app alert alternative and no preference dialog. `test/platform/about_dialog_test.dart` **7 pass** including the limited-OS notice test. AP-11 stays `todo` for settings profile, crash reporting, deep links, app lock and a CI matrix.

### 2027-01-01 — AP-11 remaining gates, CI matrix and AP-03 deep-link parser

* `apps/campuscore/lib/platform/os_support.dart`: added `platformFeatureLimit`, `featureLimitMessage`, `platformFeatureTitle`, `platformFeatureUnavailableMessage` and `platformFeatureAlternative` so every feature and limit has one plain-English title, message and alternative.
* `settings_profile_panel.dart`: accepts `deviceOs`; a limited device gets `UnsupportedFeatureNotice` and no export/import controls. `branding_screen.dart` passes the device facts, and `routing.dart` supplies `deviceOs ?? detectDeviceOs()` to the settings route.
* `crash_report_panel.dart`: accepts `deviceOs`; a limited device shows the notice, keeps the local diagnostic log, hides consent controls and the sent log, and the startup consent prompt is skipped. `app.dart` passes the app's device facts; `main.dart` now supplies `detectDeviceOs()` explicitly. `workspace_sync_bootstrap.dart` drops the crash transport and policy fetch when the OS gate refuses crash reporting, so nothing is sent.
* `app_lock_settings_panel.dart`/`shell_scaffold.dart`: biometric controls check `PlatformFeature.biometricAppLock`; a refused device shows the notice, disables biometrics, and keeps PIN setup/unlock working. `_enableLock` now uses the gated biometric availability, not only `controller.biometricAvailable`. `AppLockController` also accepts `deviceOs`; `main.dart` passes `detectDeviceOs()`, and `_probeBiometrics` refuses biometrics on a limited OS even when the OS sensor reports available. `DeviceOs.hasBiometricHardware` is now nullable: null means not probed, so the real local-auth probe decides; explicit false returns `hardwareMissing`.
* `apps/campuscore/lib/platform/deep_link.dart`: new pure parser for `campuscore://students/<id>`, `campuscore://receipts/<id>`, `campuscore://academics/report-cards/verify/<token>` and `campuscore://verify/certificate/<tenant>/<branch>/<serial>?token=<token>`. It rejects non-`campuscore` schemes, user info, ports, fragments, traversal, encoded separators, extra path parts, other query keys, duplicate or empty tokens and links over 2048 characters. Unknown/invalid links return a safe message without echoing the input. The parser also runs the AP-11 `deepLinks` gate. OS registration and live dispatch are not wired, so AP-03 stays `todo`.
* Tests: `os_support_test.dart` new all-feature/all-limit fallback test and capability matrix over supported floors, old versions, 32-bit, unsupported platform and missing-biometric hardware; `deep_link_test.dart` **10 pass**; `settings_profile_panel_test.dart` limited-OS notice test; `crash_report_panel_test.dart` limited-OS local-log-only and skipped-consent tests; `app_lock_test.dart` limited-OS PIN fallback and unknown-hardware runtime-probe tests. Combined focused run **69 pass**; broader shell/branding/crash/settings/enrolment run **121 pass**. Targeted `flutter analyze` clean. Not run: full Flutter suite, full Go suite, real window, real device, OS deep-link registration/dispatch, native biometric prompt.
* No catalogue status changed: AP-01/AP-02/AP-09 remain `in_progress`, AP-03/AP-11 remain `todo`, AP-04/AP-07/AP-10 remain `done`. `docs/engineering/SUPPORTED_OS.md` and `VERIFICATION.md` updated.

### 2027-01-01 — Branch consistency audit and AP-11 l10n notices

* Branch audit (STATIC): `origin/main` is `93484fa`, `origin/freebuff/cdabd555eb9ff64c4851c1df` is `b4d4e99`, and this chat branch is `25fdc29`. This branch contains all commits from both remote branches; no merge or rebase is needed. `origin/main` and the target branch remain behind this branch and were not rewritten. Local `main` and `freebuff-base` are stale local refs and were not changed.
* Current-doc consistency fixes: `docs/engineering/SUPPORTED_OS.md` wrongly said the macOS runner was absent and that no macOS runner exists; the runner is present at `apps/campuscore/macos/`. `apps/campuscore/README.md` wrongly listed Linux desktop as a client target; it now lists Windows and macOS desktop and notes Linux is a headless Edge Node. `docs/engineering/SUPPORTED_OS.md` now records that gate notices for settings profile, crash reporting and app lock use l10n, while About and notification preferences still use inline bilingual strings.
* AP-11 l10n slice: added 22 `os*` keys for feature titles, bodies, alternatives and limit reasons in `packages/l10n/lib/l10n/app_en.arb` and `app_ur.arb`; regenerated `packages/l10n/lib/gen/**` with `flutter gen-l10n`. Added `apps/campuscore/lib/platform/os_support_text.dart` and switched settings profile, crash report and app-lock notices to it. The pure Dart helpers in `os_support.dart` stay for parsers and tests.
* Tests: `packages/l10n` parity **2 pass**, analyze clean. Focused app tests (settings profile, crash report, app lock, OS support, deep links) **70 pass**, targeted analyze clean, including a new Urdu limited-OS notice test. Not run locally: full Flutter suite, full Go suite, real window, real device, native biometric/deep-link prompt; the full Flutter suite is left to CI.
* Honest FAM-25 completion check: **not complete**. Acceptance items remain unmet for AP-01/AP-02 (real signed MSIX and notarised macOS artefacts plus clean-VM install/uninstall), AP-03 (OS deep-link registration and live dispatch; parser only), AP-08 (store listing assets/checklists not implemented), AP-09 (target-hardware measurements on a 2 GB Android profile and older PC not measured), and AP-11 (real-window/device notice check; About and notification inline strings still outside ARB). AP-04, AP-07 and AP-10 are `done` on local test evidence; AP-05 and AP-06 are implemented with local tests but stay `todo` in the catalogue pending full universal DoD evidence; AP-01/AP-02/AP-09 are `in_progress`; AP-03/AP-05/AP-06/AP-08/AP-11 are `todo`. No catalogue row changed.
* AP-11 final gate l10n: moved About and notification-preference gate titles, headings, limit messages, alternatives and close actions into English and Urdu ARB keys; added `localizedAboutNoticeMessage`; added a focused Urdu limited-OS test covering both About and notification notices. Gate strings no longer live inline in `about_info.dart` or `shell_scaffold.dart`.
* AP-03 deep-link dispatch and OS registration: added `openCampusCoreDeepLink` with localized safe notices; valid links open through the existing router guards, and tenant isolation stays in workspace repositories and the server. `CampusCoreApp` handles the initial link and the `app.campuscore/deep_links` method channel; `main` accepts a Windows process argument. Windows MSIX manifest registers the `campuscore` protocol; macOS `Info.plist` registers the scheme and `AppDelegate.swift` forwards open URLs to Dart. Tests cover a valid link, a permission-denied link, unknown links without echo, limited-OS notice, native channel delivery and process-argument parsing. `deep_link_tenant_guard_test.dart` proves a student link uses only the workspace tenant token and a receipt link cannot reuse another tenant's cached receipt; `server/internal/students/http_test.go` proves the student HTTP server returns 404 and no student data to another tenant. The dispatcher uses one localized title path after review simplification.
* AP-08 store-listing readiness slice: added `infra/release/store_listing/` with English and Urdu listing text, data-map privacy-label inputs, bilingual release-note template, Apple/Google review checklist, validator and README. The validator derives Apple and Google privacy inputs from collected data-map categories and refuses missing locales, over-limit or placeholder text, tracking purposes, missing template placeholders and missing checklist sections. Extended with `shot_list.json` and `screenshot_shot_list.md`: a checked screenshot and preview-video shot list using the synthetic `demo-school-v1` dataset only; the validator checks English/Urdu coverage, synthetic data flags, fixture IDs, the 30-second video limit and one unchecked markdown item per shot.
* Current honest status: FAM-25 is still **not complete**. AP-03 remains `todo`: desktop OS registration is wired but a real Windows/macOS build, live URL launch, macOS Swift compile and mobile runners are unverified. AP-08 remains `todo`: the readiness pack and synthetic shot list are validated, but real captures, store console entry and store review are open. AP-11 remains `todo`: all gate notices now use ARB, but real-window/device layout and RTL checks are open. The status line in `SUPPORTED_OS.md` was corrected to match these limits. No catalogue row changed.

### 2027-01-01 — AP-05/AP-06 DoD reviews, AP-03 deep-link targets and local hardening

* Branch state: this branch was fast-forwarded to target `freebuff/b56a6f296d77af4c056b66dd` at `6502a4a`; no remote work was overwritten and no force push is used. Catalogue rows were not changed: AP-01/AP-02/AP-09 `in_progress`, AP-03/AP-05/AP-06/AP-08/AP-11 `todo`, AP-04/AP-07/AP-10 `done`.
* AP-05 and AP-06 definition-of-done review: `docs/engineering/CRASH_REPORTING.md` and `docs/engineering/SETTINGS_PROFILE.md` now list all 12 universal DoD items, all ten overlay controls plus the AP module row, applicability or N/A reasons, and the exact evidence still missing. Both rows stay `todo`: AP-05 needs Super Admin policy screen EN/UR localization and RTL, real deployed upload/policy checks, real window/screen-reader checks, Postgres migration up/rollback and integration run, upload latency/queue/retry observability, and redacted log export. AP-06 needs real desktop native dialog/restart, real-window RTL/focus/contrast/200% scaling/screen-reader checks and an executed `/settings` permission-denied test; its earlier unapplied-preference gap is closed.
* AP-03 deep-link target slice: `routing.dart` now passes receipt, report-card verify and certificate query values into the target screens. `AcademicsScreen` verifies an initial token on the Reports tab and shows one page-level result/error instead of repeating it under every report card. `FeeCounterRepository.findReceipt` reads a saved tenant-scoped local receipt by idempotency key; `FeeCounterScreen` shows it above the search results or a safe not-found/read error. `PublicDataSource`/`PublicRepository` add anonymous `verifyCredential` against `GET /v1/website/{tenantId}/{branchId}/verify/{token}`; `PublicScreen` shows only a minimal valid/invalid status with offline retry. Existing route permission and tenant guards stay in place.
* Local hardening: `HttpCrashReportTransport` now bounds `postUrl`, response close and response drain with its timeout; `CrashReportPanel` clears stale consent state when a read fails; the crash handler comment no longer says no transport exists. Settings profile validation and the shortcut parser refuse bare letters/digits/named keys so global shortcuts never capture typing; `SettingsProfileController` falls back to defaults when workspace storage throws; `launchExternalUri` refuses non-http(s) schemes.
* Tests added or updated locally: Flutter analyze clean; 236 focused tests pass across settings profile (codec, apply, panel, shortcuts, idempotent save/import, storage read failure), crash transport (slow-server timeout logs `sendFailed`), crash panel, About launcher schemes, deep-link dispatch (receipt/academics/certificate values), tenant guard, fees (linked receipt, fakes), academics (one result for two cards), public (valid/invalid/offline-retry certificate verification), quick collect, print flow and shell. Go `go vet` and `go test -count=1 ./internal/crashreport ./internal/consoleapi` pass (plus `-tags integration -run '^$'` compile); full Flutter suite (`flutter test --concurrency=1`) **856 pass**; Python release tests **24 pass** and perf-budget checker **16 pass**; catalogue/crosscheck/docs/prompts/perf-budget/store-listing validators pass. Not run: deployed server upload, Postgres integration/migration execution, native desktop dialogs or builds, real window, real device, screen reader.
* FAM-25 completion check (still **not complete**): AP-01/AP-02 need real signed MSIX and notarised macOS artefacts and clean-VM install/uninstall; AP-03 needs a real Windows/macOS build launching a link, macOS Swift compile/run and mobile runners; AP-05 needs the evidence listed above; AP-06 needs the real desktop/window/screen-reader evidence above; AP-08 needs real captures and store review; AP-09 needs target-hardware measurements (2 GB Android profile and older PC); AP-11 needs real-window/device notice layout/RTL checks. Locally testable next slices remain: Super Admin crash-policy screen EN/UR ARB localization tests, an executed `/settings` permission-denied route test, certificate verification route permission/tenant tests, and (if added) redacted crash-log export tests.

### 2027-01-01 — AP-05/AP-06 local suggestions: Super Admin l10n, redacted export, timing and guard tests

* `packages/l10n/lib/l10n/app_en.arb` and `app_ur.arb`: added 26 crash-policy and crash-log export/timing keys; regenerated `packages/l10n/lib/gen/**` with `flutter gen-l10n` (never hand-edited).
* `apps/super_admin/lib/features/crash_policy/crash_policy_screen.dart` and `tenants/tenant_detail_screen.dart`: moved visible labels, notices, errors, offline/denied states and the Crash policy tab to `AppLocalizations`; `crash_policy_screen_test.dart` now supplies l10n delegates and adds an Urdu RTL/44 px test; `shell_test.dart` adds delegates for the tenant detail widget test.
* `apps/campuscore/lib/platform/crash_report_log.dart`: `CrashLogEntry.durationMs` (JSON serialize/parse, non-negative int only); `CrashLog.exportRedacted({redact})` exports rotated and current JSONL with allowlisted fields only.
* `apps/campuscore/lib/platform/crash_report_consent.dart`: `CrashReportService` times the upload attempt and stores `durationMs` on `sent` and `sendFailed` entries.
* `apps/campuscore/lib/platform/crash_report_panel.dart`: added **Export log** button (48 px, disabled when local entries are empty or loading), injectable exporter, platform save-dialog default writing UTF-8 JSONL, re-redaction with `redactStackTrace`, localized saved/error notice, and duration line per entry. Export includes the rotated file when using the workspace log; injected readers export the supplied entries only.
* Tests: `crash_report_log_test.dart` adds rotated+current redacted export; `crash_report_panel_test.dart` adds export (redaction, path notice, duration display) and includes export in the Urdu target-height loop; `crash_report_transport_test.dart` asserts duration is recorded on failure; `deep_link_dispatch_test.dart` adds certificate-link denial without `public.read`; `public_test.dart` adds a loopback HTTP test proving the anonymous scoped verify path and no Authorization header. `/settings` permission-denied test already existed in `shell_test.dart` and is now recorded as executed in `SETTINGS_PROFILE.md`.
* Docs: `CRASH_REPORTING.md` (AP-05) and `SETTINGS_PROFILE.md` (AP-06) updated to close the Super Admin l10n, `/settings` denied-test, redacted export, timing and permission test gaps; both rows remain `todo` for deployed/native/real-window/Postgres/signed-distribution evidence. `VERIFICATION.md` updated.
* Checks (VERIFIED, run locally): `packages/l10n`, `super_admin` and `campuscore` `flutter analyze` clean; super_admin focused tests **10 pass**; campuscore focused crash/deep-link/public tests **64 pass**; full campuscore suite and repo validators recorded in `VERIFICATION.md`.
* FAM-25 completion check (still **not complete**): all locally testable suggestions from the AP-05/AP-06 review are now implemented. Remaining AP-05/AP-06 evidence needs deployed/native/Postgres/real-window environments not present in this VM; no catalogue status changed (AP-01/AP-02/AP-09 `in_progress`; AP-03/AP-05/AP-06/AP-08/AP-11 `todo`; AP-04/AP-07/AP-10 `done`).


### 2027-01-01 — SLC-001 C-09 defaulter management (local slice)

* Added `server/internal/fees_accounts_and_cash` (domain service, memory and Postgres stores, HTTP routes under `/v1/fees/defaulters*`) with `fees.defaulter.read` and `fees.defaulter.manage`. The ladder advances reminder → call → meeting without skipping or repeating; call and meeting stages open a family call task. A tone checker refuses shaming or threatening wrappers in English, Roman Urdu and Urdu before storage. Promises to pay use integer minor units, one open promise per student, a broken promise needs a note, and the first decision is final. Ageing uses the oldest open ledger charge `posted_at` because the ledger has no due-date column (documented limit).
* Added `database/tenant/055_defaulter_management.sql`: append-only `defaulter_stage_events` and `defaulter_promise_events`, tenant and branch RLS, partial unique indexes, an open-promise guard trigger, mutation-rejection triggers and runtime grants. Rollback path is listed in `database/platform/MIGRATIONS.md`.
* Added `apps/campuscore/lib/features/fees_accounts_and_cash`: family-level ageing view, bucket and open-task display, stage dialog with default dignity-safe messages, promise create/decision dialogs, read-only banner, loading/empty/error/offline/denied states and a T1 outbox in `workspace_meta` (`defaulter.outbox`) that replays the same operation id. Added `/defaulters` shell route, role holders and permission codes, workspace bootstrap wiring, and English/Urdu ARB keys regenerated with `flutter gen-l10n`.
* Overlay controls for C-09: tenant/branch boundary (API, RLS and store tests), deny-by-default permissions (role map and HTTP denial tests), offline T1 queue/replay, audit events without message text, PII minimization (family view shows needed fields only), responsive/Urdu RTL/read-only/denied states, exact integer minor units and append-only events, bounded HTTP timeouts, privacy-filtered structured error logging, and tests. Module C enhancement: immutable ledger read-only, no edits to ledger entries, promise amounts validated against the overdue balance, idempotent stage/promise operations.
* Tests run locally: `go vet` and `go test` for `./internal/fees_accounts_and_cash`, `./internal/identity`, `./cmd/api` pass; integration-tag compile passes. `flutter analyze` (changed files) clean; `flutter test test/fees_accounts_and_cash/defaulter_test.dart` **10 pass**; `flutter test test/shell_test.dart` **75 pass**; `packages/l10n` tests **2 pass**; catalogue validator OK (C-09 set to `in_progress`); OpenAPI parsed.
* Not run: PostgreSQL migration 055 and `pg_store_integration_test.go` (no `psql`, Docker or Postgres in this VM), so RLS and append-only triggers are **STATIC** only. No real window, device or screen-reader review was done. Module C acceptance pack's five existing scenarios cover ledger, reversal, fee-plan generation, payment matching and cash close; none is specific to C-09, and the related immutable-ledger scenarios were not re-executed here.
* C-09 stays `in_progress` until the Postgres/RLS integration test and migration run in an environment with PostgreSQL. No other catalogue row changed. Out-of-list files used by repo convention: migration docs, roles/permissions code and docs, API server wiring, l10n ARB/gen, app shell/app/main/bootstrap wiring, OpenAPI, catalogue, integration script and engineering records.


## 2027-01-02 · Deep branch review fixes, AP-05/AP-06 DoD evidence and FAM-25 remaining review

* AP-05: `CrashReportConsentStore.record` now appends an immutable `crash_report.consent_history.<micros>.<state>` row (`ON CONFLICT(key) DO NOTHING`) before updating the latest-decision projection, closing the DoD #4 last-write-wins contradiction; client and server redaction accept mixed Windows separators; `CrashReportService.schoolPolicyAllows` cannot re-enable sending after a false value; panel refresh keeps a consent-read error after a successful log reload. `CRASH_REPORTING.md` DoD #4/#5/#9 and overlay mapping updated; exact missing evidence now also names real SQLCipher workspace persistence.
* AP-06: `SettingsProfilePanel` and `_readSettingsProfile` catch any store read failure (not only `SettingsProfileException`), keep `initialProfile`/defaults at startup and show the new localized `settingsProfileStoredReadError`; added a widget test with a throwing workspace store. `SETTINGS_PROFILE.md` DoD #6 and exact missing evidence updated.
* AP-03 local hardening: `FeeCounterScreen`, `AcademicsScreen` and `PublicScreen` react to changed deep-link values while the route stays open, ignore stale verification responses, and `AcademicsScreen` shows a report-card verification result even when the report list fails to load. Added widget tests for changed tokens/receipt keys, changed certificate links and verification-with-list-failure. `SUPPORTED_OS.md` stale inline-l10n/detector wording corrected.
* C-09: promise creation uses the family currency instead of hard-coded PKR; create/decide replay matches promised date and note (mismatched replay returns `ErrOperationConflict`); memory and Postgres stores enforce one open promise per student (student advisory lock and query in Postgres) and the service uses `promiseViewFor` in `promiseStateByStudent`; Postgres stage 23505 maps mismatched operation data to conflict. Added Go unit and race tests.
* AP-08: tenant listing builder validates logo URL host and rejects credentials in the URL; caps `approvedBy` at 120 and `reviewNotes` at 2000 characters; added Python tests.
* FAM-25 remaining gaps (still **not complete**; no catalogue row changed): AP-01 `in_progress` — release gate and signed/notarised CI pipeline exist, but certificate-expiry alerts, real signed MSIX/DMG runs and clean-VM install/uninstall are open; AP-02 `in_progress` — uninstall scripts keep data by default, remove on `--remove-data` and local `uninstall_check` passes, but typed confirmation, verified backup, device-registry logging and real clean-VM runs are open; AP-03 `todo` — local link target reload/guards fixed, real Windows/macOS link launch, Swift compile/run and mobile runners open; AP-05 `todo` — local hardening done, exact missing evidence in `CRASH_REPORTING.md`; AP-06 `todo` — local storage fallback done, exact missing evidence in `SETTINGS_PROFILE.md`; AP-08 `todo` — builder validation done, real captures, console entry, store review and signed store builds open; AP-09 `in_progress` — checker/CI job exist, target-hardware measurements on 2 GB Android profile and older school PC open; AP-11 `todo` — all gate notices now ARB, real-window/device layout, RTL, screen-reader and real-device detector runs open.
* What can still be tested locally (candidates): AP-01 certificate-expiry alert helper and test with a generated certificate and openssl (not implemented yet); AP-02 typed-confirmation/verified-backup/device-registry-log script and check tests (native clean-VM run still unavailable); more Postgres integration wiring cannot execute here without PostgreSQL; perf-budget and store-listing validators/tests already run; real store captures, live store review and signed native builds are not local-only work.
* Checks (VERIFIED, run locally): `go vet` and `go test -count=1 ./internal/crashreport ./internal/fees_accounts_and_cash ./internal/consoleapi` pass; targeted `go test -race` for the promise race/store guard passes; `python3 -m unittest discover -s infra/release/tests -v` **37 pass** and `validate_store_listing.py` passes; `flutter gen-l10n`, l10n `flutter analyze` clean and ARB parity **2 pass**; Super Admin and campuscore `flutter analyze` clean; focused Flutter suite (crash consent/panel/transport, settings panel, academics, fees, defaulter, public) **114 pass** (crash panel **13**, settings panel **12**). Not run after these changes: full campuscore Flutter suite, CI, PostgreSQL migration 008/055 and integration tests, real SQLCipher workspace, deployed crash upload, real window/device/screen reader, native dialog, real signed artefacts or store review.


## 2027-01-02 · AP-01 certificate-expiry gate and AP-02 safer data removal

* AP-01: `release_gate.py` adds `certificate_expiry`, `certificate_expiry_errors` and `--check-cert` with `--cert-min-days` (default 30). It reads the certificate end date with `openssl x509 -enddate -noout` and refuses an expired, near-expiry, unreadable or missing certificate with exit 2. `build_msix.ps1` exports the imported certificate to a temporary PEM and checks it before the Flutter build; `build_macos.sh` reads the Developer ID certificate from the temporary keychain and checks it before the build. Temporary PEM cleanup is included. Local tests generate valid, near-expiry and expired certificates with `openssl`, test malformed/missing files and missing `openssl`, and test the CLI pass/refuse output; `bash -n` and static script checks pass.
* AP-02: `uninstall_macos.sh` now keeps data by default and requires `--confirm-remove-data "REMOVE CAMPUSCORE DATA"` plus `--backup-path` outside the data folder for removal. It creates a `.tar.gz` backup, extracts it to a temporary folder and verifies the file list matches before deleting app/data/cache/preferences. It refuses an existing backup path, missing/wrong confirmation, missing backup and a backup inside the data folder, leaving app and data in place. The choice is logged as JSONL (`CAMPUSCORE_REGISTRY_LOG`, default `~/Library/Preferences/app.campuscore.uninstall.jsonl`) with time, choice, backup path, backup-verified flag and data-existed flag, and to `app.campuscore.uninstall` defaults when `defaults` exists.
* AP-02 Windows: `uninstall_windows.ps1` adds `-ConfirmRemoveData`, `-BackupPath`, a zip backup via `Compress-Archive` with entry-list verification, refusal of an existing or inside-data backup path, and registry logging under `HKCU:\Software\CampusCore\Uninstall` (`DataChoice`, `BackupPath`, `BackupVerified`, `DataExisted`, `LoggedAtUtc`). Windows PowerShell is not installed in this VM, so this script has static checks only.
* Docs: `infra/release/README.md`, `SUPPORTED_OS.md`, `VERIFICATION.md` and this record updated. `AP-01` and `AP-02` stay `in_progress` until real signed builds, real certificate checks and clean-VM Windows/macOS install/uninstall runs pass. No catalogue row changed.
* Checks (VERIFIED, run locally): `python3 -m unittest discover -s infra/release/tests -v` **43 pass** (including generated-certificate expiry tests, macOS uninstall backup/confirmation/registry tests, refusal cases, shell syntax and static script checks); `python3 infra/release/store_listing/validate_store_listing.py infra/release/store_listing` passes; `bash -n` on both shell scripts passes. Not run: real Windows/macOS signing, notarisation, clean-VM install/uninstall, real CI certificate expiry, PowerShell execution, other Flutter/Go/Python validators in this slice.


## 2027-01-02 · AP-08 version history readiness

* Added `infra/release/store_listing/version_history.json` with schema version 1 and a newest-first planned `9.0.0` entry carrying English and Urdu parent-friendly summaries.
* `validate_store_listing.py` now requires and validates version history: semantic version, unique versions, valid ISO date, newest-first date order, `planned`/`released` status, both summaries, Urdu script and not copied English, and placeholder rejection. Added Python tests for duplicate versions, copied/English-only Urdu, date order and the missing file. README updated with the rules.
* Checks (VERIFIED, run locally): `python3 -m unittest discover -s infra/release/tests -v` and `validate_store_listing.py infra/release/store_listing` pass; catalogue/crosscheck/perf-budget validators pass. `AP-08` stays `todo` because real captures, store-console entry and store review are still open. No catalogue row changed.


## 2027-01-02 · AP-05 rotated sent log and AP-09 report metadata

* AP-05: `CrashLog.readSent()` now reads the rotated log and the current log under the serialized file lock, oldest first, so sent reports stay visible after log rotation. `CrashLog.read()` still shows the current file only. Added a test with rotated sent/crash lines and current sent/sendFailed lines; the sent list returns only the two sent entries in order. Updated `CRASH_REPORTING.md`.
* AP-09: `perf_budget_check.py` now requires report metadata before checking metrics: non-empty `device` (at most 200 characters) and `method` (at most 300 characters), placeholder rejection, and `measuredAt` as an ISO-8601 date-time with a timezone. Added Python tests for missing, blank, wrong-type, placeholder and timezone-less metadata. Updated the report sample and rules in `PERF_BUDGET.md`.
* Checks (VERIFIED, run locally): `python3 infra/release/test_perf_budget_check.py` and `python3 -m unittest discover -s infra/release/tests -v` pass; perf-budget and store-listing validators pass; focused Flutter crash log test passes. No catalogue row changed: AP-05 remains `todo`, AP-09 remains `in_progress`.


## 2027-01-02 · AP-02 release workflow uninstall flags

* Fixed `.github/workflows/release.yml` after the AP-02 hardening: both clean-runner jobs called the uninstall scripts with data removal but no typed confirmation or backup path, so the scripts would refuse. The Windows job now writes a data marker, passes `-ConfirmRemoveData 'REMOVE CAMPUSCORE DATA'` and `-BackupPath $backupPath`, checks the zip contains the marker and checks the `HKCU:\Software\CampusCore\Uninstall` registry values. The macOS job writes a data marker, passes `--confirm-remove-data "REMOVE CAMPUSCORE DATA"` and `--backup-path "$BACKUP_PATH"`, checks the tar.gz contains the marker, checks the JSONL log records removal with `backupVerified:true`, and checks the preference plist is gone.
* Added a local Python guard test that reads `release.yml` and asserts the confirmation, backup and log checks stay present. Updated `infra/release/README.md`.
* Checks (VERIFIED, run locally): release Python tests pass with the new guard; shell syntax and script tests unchanged. NOT RUN: real Windows/macOS release workflow jobs and clean-runner install/uninstall. No catalogue row changed; AP-02 remains `in_progress`.


## 2027-01-02 · SLC-002 Desktop Workspace core slice (DW-04, DW-05, DW-14)

* Started the next prompt SLC-002 after the local SLC-001 slice. Added `apps/campuscore/lib/features/desktop_workspace/` with three local core services:
  * `workspace_relocation.dart` (DW-14): validates paths and target, calls the quiesce/resume hooks, checkpoints the WAL, records `workspace_migration` states (`quiescing`, `copying`, `verifying`, `switched`, `rolled_back`, `cleaned`), copies with preserved modification times, compares the SHA-256 and byte-length manifest, reopens the staged and target databases, swaps a JSON pointer file atomically, keeps the old copy until `finalize`, and cleans up staging/target on failure.
  * `storage_budget.dart` (DW-05): learns per-role entity use in `workspace_meta`, orders prefetch as today/fees/people/history from that history, scans workspace files, protects `local_only`/`queued` attachments and non-media folders, and plans and enforces oldest-first cold-media eviction with a shortfall report when the budget cannot be met.
  * `prioritized_sync.dart` (DW-04): classifies entity types into today/fees/people/history, orders and estimates a first-sync plan, and stores resumable cursor, counts and size estimate in `workspace_meta` per stream.
* Added `docs/engineering/DESKTOP_WORKSPACE.md` with the contracts, overlay mapping and exact missing evidence. Updated catalogue rows DW-04, DW-05 and DW-14 from `todo` to `in_progress` on this local evidence; full DoD, UI, app wiring, server priority endpoint and real desktop/encrypted runs remain open.
* Checks (VERIFIED, run locally): `flutter test test/desktop_workspace/desktop_workspace_test.dart` **7 pass**; `flutter analyze lib/features/desktop_workspace test/desktop_workspace` clean; catalogue and crosscheck validators pass after status update. NOT RUN: full Flutter suite, real SQLCipher/desktop relocation, UI/RTL/screen-reader, server and PostgreSQL checks, two-PC first sync.


## 2027-01-02 · SLC-002 Desktop Workspace app wiring, review fixes and server first-sync API

* Review fixes with focused tests:
  * `workspace_relocation.dart`: added `WorkspacePointer` and `resolveWorkspaceRoot`, prevented a late error after the committed pointer swap from deleting the active target, made `finalize` refuse invalid paths/rows and delete the old copy before marking `cleaned`.
  * `storage_budget.dart`: eviction re-checks protections and file size/time before each delete and returns actual reclaimed bytes/shortfall; media folder prefix comes from `WorkspacePaths`.
  * `prioritized_sync.dart`: zero-change progress is complete; replayed pages are idempotent and do not double-count; a cursor different from `page.nextCursor` is rejected.
* App wiring: start-up reads the relocation pointer (`CAMPUSCORE_WORKSPACE_POINTER` or default user config) and falls back to `CAMPUSCORE_WORKSPACE_ROOT` if the pointer target database is missing. Added `WorkspaceDesktopWorkspaceRepository`, `/workspace` route with `sync.read` read guard and `settings.write` write actions, shell destination, and a desktop workspace screen for relocation, storage budget and first-sync progress with English and Urdu strings. Production relocation closes the workspace database and offers a restart action; restart rebuilds the app over the pointer target or old root. `main.dart`, `app.dart`, `routing.dart` and `workspace_sync_bootstrap.dart` are wired.
* Widget tests: `apps/campuscore/test/desktop_workspace/desktop_workspace_widget_test.dart` **5 pass** (progress/loading, relocate/restart/finalize, shortfall/enforce/retry, read-only role, Urdu RTL). Service tests `desktop_workspace_test.dart` **10 pass** (7 existing + pointer resolution, finalize pointer mismatch, empty/replayed first sync).
* Server: new `server/internal/desktop_workspace` with `GET /v1/desktop-workspace/first-sync`, priority buckets today/fees/people/history, per-bucket cursor, branch scope, `sync.read` permission, published entitlement snapshot with feature `desktop_workspace: true` and plan permission cap, tenant/branch RLS context, memory store and PostgreSQL store. Read-only route, no audit event. Migration `056_desktop_workspace_first_sync.sql` adds `school.tenant_desktop_entitlement()` and `sync_inbox_branch_commit_idx`; migration table updated. OpenAPI path/schemas and `sync.read` role defaults/docs updated. Route mounted in `cmd/api`.
* Server tests: Go `desktop_workspace` unit/HTTP tests pass, `identity` and `cmd/api` pass, `go vet ./...` passes, integration-tag test compile passes.
* Checks (VERIFIED, run locally): `flutter analyze` (full app) clean; `flutter test test/desktop_workspace/desktop_workspace_test.dart test/desktop_workspace/desktop_workspace_widget_test.dart` **15 pass**; `flutter test test/shell_test.dart` **75 pass**; l10n `flutter analyze` and **2 pass**; catalogue, crosscheck, perf-budget and store-listing validators pass; OpenAPI YAML parsed with desktop path/schemas; `python3 database/tests/local_tests.py` pass; release tests **45 pass**. NOT RUN: PostgreSQL migration 056 and `database/tests/run.sh`, `server/scripts/integration.sh` (no psql/docker/PostgreSQL here), real SQLCipher/desktop relocation/window/RTL/screen-reader, real two-PC first sync, target-hardware storage measurements. DW-04, DW-05 and DW-14 remain `in_progress`.


## 2027-01-02 · SLC-002 Desktop Workspace crash cleanup and prioritized pull wiring

* DW-14: `WorkspaceRelocationService` now calls `_cleanupAbandonedTarget` before the target-not-empty check. When a crash left a target folder between the staging rename and the pointer swap, the target database has a `verifying` or `switched` migration row for this source and target, the pointer does not name the target, and the source database has the same migration row. The abandoned folder is removed and the old source row is marked `rolled_back`. A target named by the pointer is never removed. Added focused tests for both cases.
* DW-04 client pull: added `prioritized_pull.dart` with `FirstSyncServerPage`, `HttpFirstSyncPullTransport` for `GET /v1/desktop-workspace/first-sync`, and `PrioritizedFirstSyncPull`. The runner follows today, fees, people then history using `nextPriority`, applies pages with `PullApplier` under a separate `sync_cursors` stream key per priority, persists priority and next priority in `FirstSyncProgress`, and resumes from the saved priority and cursor. A progress write failure after a page commit replays that page safely; counts are not double-counted. `workspace_sync_bootstrap.dart` starts this pull after the window opens for an enrolled workspace with a token, when low-data mode is off and first sync is not complete. The existing first-sync progress object is shared with the desktop workspace repository.
* Checks (VERIFIED, run locally): `flutter analyze` (full app) clean; `flutter test test/desktop_workspace/desktop_workspace_test.dart test/desktop_workspace/desktop_workspace_widget_test.dart test/desktop_workspace/first_sync_pull_test.dart` **20 pass** (12 service, 5 widget, 3 pull); catalogue/crosscheck validators and `git diff --check` pass. NOT RUN: live server/HTTP socket test, real killed-process crash, two-PC first sync, real SQLCipher/desktop window, PostgreSQL. DW-04/DW-05/DW-14 remain `in_progress`.


## 2027-01-02 · SLC-002 Desktop Workspace cleanup hardening, HTTP stub, PostgreSQL run

* DW-14 cleanup hardening: after a successful pointer swap, `WorkspaceRelocationService` now marks the source migration row `switched`. `_cleanupAbandonedTarget` accepts only a source row still in `copying` or `verifying`. A moved and used workspace therefore stays in place when the pointer file is missing or broken, and relocation refuses it as `target_not_empty`. Added a focused test that relocates, writes new data in the target, deletes or corrupts the pointer and checks the target is preserved.
* DW-04 HTTP test: added a local `HttpServer` stub test for `HttpFirstSyncPullTransport`. It checks `GET /v1/desktop-workspace/first-sync`, query parameters, `Bearer` token, page parsing and the `feature_disabled` problem error code/message.
* Server/PostgreSQL: migration 056 `tenant/056_desktop_workspace_first_sync.sql` applied through `database/platform/migrate.sh` on a local embedded PostgreSQL 16.2 database with `pgcrypto` and `btree_gist`. The migration runner reported 63 applied on first run, skipped all 63 on the second run, and `database/tests/migration_tests.sh` passed all four checks. Running `go test -tags integration ./internal/desktop_workspace` exposed two real failures, both fixed: the integration seed used a 3-byte `payload_sha256` instead of the required 32 bytes, and `PostgresStore.FirstSyncPlan` called `octet_length(jsonb)`, which PostgreSQL has no function for; it now uses `octet_length(payload_json::text)`. The integration test then passed, including entitlement, RLS/branch isolation and priority order.
* Checks (VERIFIED, run locally): Flutter full app analyze clean; `flutter test test/desktop_workspace/desktop_workspace_test.dart test/desktop_workspace/desktop_workspace_widget_test.dart test/desktop_workspace/first_sync_pull_test.dart` **22 pass** (13 service, 5 widget, 4 pull); Go `test ./internal/desktop_workspace ./internal/identity ./cmd/api` and `go vet` pass; PostgreSQL migration runner and `migration_tests.sh` pass; `go test -tags integration ./internal/desktop_workspace` passes. NOT RUN: full `database/tests/run.sh`, compose PostgreSQL 18.7, real two-PC/live-server sync, real killed-process crash, real SQLCipher/desktop window. DW-04/DW-05/DW-14 remain `in_progress`.

## 2027-01-01 · SLC-001 C-09 closure: CI fixes, replay conflicts and PostgreSQL proof

* Fixed two replay-conflict defects in `server/internal/fees_accounts_and_cash/defaulters.go`: creating or deciding a promise-to-pay now compares the full payload (student, amount, currency, promised date and note) before returning a replay. Before, a changed note or promised date reused under the same operation id was silently treated as a replay.
* Hardened `apps/campuscore/lib/features/fees_accounts_and_cash/defaulter_screen.dart`: the promise dialog now sends the family currency from the server view instead of the hard-coded `PKR`.
* Fixed the CI grant invariant by listing `defaulter_stage_events` and `defaulter_promise_events` in the documented append-only exception list in `database/tests/rls_grants_tests.sql`, matching migration 055 which grants only `SELECT, INSERT`.
* PostgreSQL 18.7 checks (VERIFIED locally): migration runner applied 62 migrations; `database/tests/run.sh` reported **ALL PASSED (533 postgres checks)**; `server/scripts/integration.sh` against a migrated database passed all 46 packages, including `TestPostgresDefaulterEventsReplayRLSAndAppendOnly` (RLS, tenant and branch isolation, append-only triggers, audit rows, restart replay). GitHub CI run `53144572171` (this branch) and `53144582287` (parallel branch) passed all 10 jobs for commit `574ce17`; the earlier run failed on the grant list and on a non-deterministic replay view that returned `open` when the decision UUID sorted before the creation UUID. `promiseViewFor` now builds from the single created event and the terminal event directly, with `TestPromiseViewIsOrderIndependent`.
* C-09 Definition of Done evidence (VERIFIED unless marked):
  1. Catalogue ID and tests: Go unit/HTTP tests, PostgreSQL integration test, 10 Flutter widget/outbox tests, 2 ARB parity tests. Module C acceptance scenarios 1–5 cover receipt idempotency, reversal, voucher generation, bank-slip review and cash close; they do not exercise C-09 and are marked not applicable to this slice, not skipped silently.
  2. Permission: `fees.defaulter.read` and `fees.defaulter.manage` in `identity/roles.go`; HTTP tests cover allowed reader, missing permission, platform token, wrong branch and read-only write denial; widget tests cover read-only state.
  3. T1 offline: local outbox in `workspace_meta` keeps queued stage/promise commands across restart and sends the same operation id; unit/widget tests cover queue, offline cache, flush replay and conflict removal.
  4. Append-only: migration 055 rejects UPDATE, DELETE and TRUNCATE through `school.reject_mutation()`; rows are new events only; integration test asserts update/delete refusal.
  5. Audit: stage and promise events write `fees.defaulter.stage` / `fees.defaulter.promise` audit rows with actor, tenant, branch, target and reason (`stage=…`, `kind=…`), never the message or note text; integration test asserts at least three rows.
  6. Screen states: loading, empty, error with retry, offline empty, cached banner, permission denied, read-only banner, queued banner with flush, success notice and action/conflict error banner.
  7. Language and identity: English and Urdu ARB keys, RTL widget test, no hard-coded school identity.
  8. Accessibility: 44 px action targets are set in the screen and tested; controls use standard labels. Screen-reader hardware and a real desktop window were NOT RUN.
  9. Privacy: server default error log records only the Go error type; HTTP responses use problem codes; audit rows exclude message and note text.
  10. Migration: forward-only `database/tenant/055_defaulter_management.sql`, rollback path recorded in `database/platform/MIGRATIONS.md`; applied on an empty database and exercised with seeded data in the integration test.
  11. Overlay controls: tenant/branch boundary (API, RLS, store tests); role and entitlement (deny-by-default permission map, HTTP denial tests); offline/sync (T1 queue, replay, conflict banner); audit (append-only audit rows); privacy/consent (no message/note in audit or logs); responsive/accessibility (states, 44 px, EN/UR RTL); data correctness (integer minor units, append-only events, immutable decisions); resilience (idempotent replay, conflict code); observability (problem codes and typed error log); verification (unit, HTTP, widget, outbox, PostgreSQL integration). Module C row: immutable ledger and exact money kept (no ledger edit; minor units), reversals not used here, cashier reconciliation not in scope; payment-proof review, dual approval and shift reconciliation belong to other C rows.
  12. Docs and status: this record, `docs/engineering/VERIFICATION.md`, `contracts/openapi.yaml` and catalogue `C-09` updated together.
* Known limit: the fee ledger has no due-date column, so ageing uses the oldest open charge `posted_at`; real-window, device and screen-reader checks remain NOT RUN. C-09 is marked `done` with these limits recorded.

* Repo audit: `prompts/RUN_ORDER.txt` omitted all 116 generated `SLC-*` slices because `tools/build_prompts.py` built its dependency graph only from handwritten prompts; the generator now includes slices and the generated order contains every prompt.


## 2027-01-02 · SLC-003 MB-08 Branch Manager delegation matrix

* MB-08 server: `server/internal/multi-branch` adds the fixed setting-area matrix (`branding`, `staff`, `fees`, `admissions`, `academics`, `attendance`, `communication`, `transport`, `hostel`, `policies`), defaulting every area to `admin_only`. Tenant route `POST /v1/multi-branch/delegation-matrix` requires `multibranch.write` and group scope, is idempotent and actor-aware, refuses a locked row with `delegation_locked`, and appends a `delegation_updated` audit event. Platform routes `GET /v1/platform/tenants/{tenantId}/delegation-matrix` (`platform.multibranch.read`) and `PUT /v1/platform/tenants/{tenantId}/delegation-matrix/{area}/lock` (`platform.multibranch.manage`) let Super Admin read rows and lock or unlock a row with a required reason; each change appends `delegation_locked` or `delegation_unlocked` with actor, area and reason. Migration `tenant/057_branch_delegation_matrix.sql` adds a JSONB-array shape guard and a partial index on the existing tenant-scoped `school.multi_branch_state` document; RLS from migration 043 still applies. The store code did not change.
* Client: the campuscore `/multi-branch` screen adds the matrix section with localized area labels, current mode, locked badge and 44 px controls. T2 changes use the existing outbox path (`delegation_set`) and show a conflict banner for `delegation_locked`. The Super Admin console adds `apps/super_admin/lib/features/multi_branch_management/**` (repository and screen) with the delegation tab in `TenantDetailScreen` and `ConsoleApi` wiring; English and Urdu strings are in `packages/l10n`.
* Overlay controls: tenant/branch boundary (tenant RLS from migration 043, group-scope check, platform tenant path UUID validated, tenant isolation in the integration test); role and entitlement (tenant edits need `multibranch.write`; Super Admin routes need `platform.multibranch.*`; HTTP denied tests for a branch manager writer and a read-only platform operator; UI read-only state); offline/sync (T2 outbox queue and replay path shared by `delegation_set`; conflict banner for a locked row); audit (actor, area and reason on update, lock and unlock events; no free-text PII in logs); privacy and consent (no PII in logs or audit rows; reason bounded to 300 characters); responsive and accessibility (loading, empty, error, offline, denied and read-only states, 44 px controls, English/Urdu RTL widget test; real window and screen-reader NOT RUN); data correctness (no money arithmetic; optimistic version, idempotent operations, lock state); resilience (retry, repeated lock is a no-op, optimistic conflict); observability (problem codes and typed error log); verification (Go unit/HTTP tests, PostgreSQL migration/RLS suite and integration test, Flutter tests and analyze). Module MB row: branch limits stay entitlement-driven and transfer history and consolidated reports are unchanged; the two module pack scenarios (stale branch, transfer approval) do not apply to MB-08 and remain covered by FAM-20 tests.
* Checks (VERIFIED, run locally): `go vet` and `go test` for `./internal/multi-branch`, `./internal/identity` and `./cmd/api` pass; PostgreSQL `database/tests/run.sh` exits 0 with **64 migrations and 535 PostgreSQL checks**; fresh database migration (64 applied) and `go test -tags integration ./internal/multi-branch` pass; full `apps/super_admin` suite **47 pass** and analyze clean; campuscore full analyze clean and `test/multi_branch/multi_branch_test.dart` **14 pass**; l10n tests **2 pass**; catalogue and crosscheck validators pass; OpenAPI YAML parsed; `git diff --check` clean. NOT RUN: full campuscore Flutter suite locally, real desktop window and visual RTL review, screen-reader, deployed environment. MB-08 is marked `done` with these limits recorded.
* Path note: the prompt lists `multi_branch_management` paths. The repository's existing MB module is `server/internal/multi-branch` and `apps/campuscore/lib/features/multi-branch`; this slice extended that module instead of creating a duplicate package. The new Super Admin console directory uses `apps/super_admin/lib/features/multi_branch_management/**` as the prompt lists.

## 2027-01-02 · SLC-004 Offline platform layer (OF-03, OF-08, OF-15)

* OF-03: `tools/build_offline_tier_registry.py` generates the tier registry from `docs/spec/FEATURE_CATALOGUE.csv` into both `server/internal/offline_platform_layer/tier_registry_gen.go` and `apps/campuscore/lib/features/offline_platform_layer/offline_tier_registry.g.dart`; CI runs the generator. The Go package `offlineplatform` serves `GET /v1/offline/tiers` with one tier per feature and T1/T2/T3 counts. The app registry fails closed for an unknown feature and refuses T2 local writes and T3 offline work.
* OF-08: pure-Dart Urdu normalization/fuzzy search (`urdu_search.dart`) and register/CNIC field extraction (`urdu_ocr.dart`) show per-field OCR confidence and require an explicit confirmation for every field; CNIC values must contain 13 digits. Confirmed fields are append-only in `school.offline_ocr_confirmations` through tenant/branch RLS and a hashed idempotent `POST /v1/offline/ocr-confirmations`. T1 commands queue in `workspace_meta` and replay with the same operation id.
* OF-15: the self-test service runs eight named probes (`local_database`, `keys`, `cache_age`, `printer_bridge`, `queue_capacity`, `model_pack_signature`, `edge_node`, `lease_freshness`). Missing, unobserved or failing probes block with remediation; `healthy` is computed by the server and a pass never upgrades T2/T3. Reports are append-only in `school.offline_self_test_reports` through hashed `POST /v1/offline/self-tests`; the workspace bootstrap supplies real local database, key, cache age, outbox and model-pack probes, while printer bridge, Edge Node reachability and lease freshness honestly report warn until those integrations are wired. Both writes append tenant audit events in the same transaction.
* Client and wiring: new `/offline-platform` route, permission guard `offline.read`/`offline.write`, English and Urdu strings, loading/empty/error/offline/denied/read-only/queued states and 44 px controls. Migration `tenant/058_offline_platform_layer.sql` adds the two tables, RLS policies, append-only triggers, runtime grants and `school.tenant_offline_entitlement()`. Permissions are in `identity/roles.go` and `ROLES_AND_PERMISSIONS.md`; OpenAPI has five paths and schema definitions.
* Checks (VERIFIED, run locally): Go `test ./internal/offline_platform_layer ./internal/identity ./cmd/api` and `go vet` pass; PostgreSQL `database/tests/run.sh` exits 0 with **65 migrations and 550 checks**; fresh database migration and `-tags integration ./internal/offline_platform_layer` pass; Flutter `test/offline_platform_layer/offline_platform_test.dart` **17 pass** and targeted analyze clean; l10n regeneration and tests; catalogue/crosscheck validators; OpenAPI parsed; `git diff --check`. NOT RUN: full campuscore Flutter suite, full `server/scripts/integration.sh`, real device probes, deployed environment. Known limits: the on-device OCR capture engine is an injected adapter, so the screen states clearly that no OCR engine is connected when the adapter is absent; real desktop window, visual RTL review and screen-reader hardware were NOT RUN. OF-03, OF-08 and OF-15 are marked `done` with these limits recorded.
