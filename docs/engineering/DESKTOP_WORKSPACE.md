# Desktop Workspace (DW-04, DW-05, DW-14)

Status (2027-01-02): local core services, app pointer wiring, an English/Urdu
desktop workspace screen, and the server DW-04 first-sync route with migration
056 exist and pass focused tests. **All three rows remain `in_progress`** because
real encrypted desktop runs, a real two-PC first sync fed by the new route, and
target-hardware storage measurements are still missing.

| Feature | Local evidence | Still open |
|---|---|---|
| DW-14 verified workspace relocation with atomic rollback (T1) | `WorkspaceRelocationService`, `WorkspacePointer`, `resolveWorkspaceRoot`, app start-up pointer read, `/workspace` screen actions and abandoned-target cleanup on the next start | Real SQLCipher move on Windows/macOS, real crash/power-loss run, real path picker, native-window/RTL/screen-reader check |
| DW-05 smart prefetch and storage budget (T2) | `StorageBudgetService`, screen budget/enforce section, role usage persisted in `workspace_meta` | Real role usage events from screens, scheduled prefetch execution, target-hardware storage run |
| DW-04 account sign-in on any PC (T3) | `FirstSyncPlanner`, `PrioritizedFirstSync`, `PrioritizedFirstSyncPull` with HTTP priority transport wired at startup and stub-server test, screen progress section, server `GET /v1/desktop-workspace/first-sync`, migration 056, PostgreSQL integration test and tests | No same-account two-PC live-server run |

## DW-14 relocation contract

`WorkspaceRelocationService.relocate` runs these steps:

1. Refuse the same path, nested source/target paths, a missing source database,
   or a non-empty target folder.
2. Call the caller's `quiesce` hook.
3. Open the current workspace database, run `PRAGMA wal_checkpoint(TRUNCATE)`,
   and record `workspace_migration` states `quiescing` then `copying`.
4. Copy the complete workspace tree to a sibling staging folder. Symbolic links
   are refused. Copied files keep their modification times.
5. Compare the full source and staging manifest (relative path, SHA-256 and byte
   length). Open the staged database and mark its migration row `verifying`.
6. Rename staging to the new target path, reopen the new database, mark the row
   `switched`, and compare the target file manifest (except the database, whose
   state row changed intentionally).
7. Write the pointer JSON to a temporary file and rename it atomically over the
   pointer path.

On failure before the pointer swap, staging and the temporary pointer are
removed and a target that was already renamed is removed. After the pointer
swap commits, the target is never deleted by a late error. The current workspace
database is marked `rolled_back`, the old workspace stays in place, and the
`resume` hook runs in `finally`. The old copy is retained after success until
`finalize` checks the pointer and target database, refuses an invalid path or a
row not in `switched`, removes the old folder, and only then marks the migration
`cleaned`.

Start-up reads `defaultWorkspacePointerFile()` (`CAMPUSCORE_WORKSPACE_POINTER`,
otherwise the user config `.campuscore/workspace-pointer.json`).
`resolveWorkspaceRoot` uses the pointer target only when its workspace database
exists; otherwise it uses `CAMPUSCORE_WORKSPACE_ROOT`. The `/workspace` screen
shows the current path, pending old copy, storage budget and first-sync progress.
Relocation, old-copy cleanup and cold-media removal need `settings.write`
(Tenant Admin); other `sync.read` roles see read-only data.

Production relocation closes the live workspace database in the `quiesce` hook.
After success or failure the screen shows a restart action; restart rebuilds the
app, which reopens the pointer target or the old root. The screen accepts a path
in a text field, not a native folder picker.

Crash cleanup: if the process stops after the staging rename but before the
pointer swap, the old workspace stays active and the target holds a `verifying`
or `switched` migration row for the same source and target. On the next
relocation start, `_cleanupAbandonedTarget` checks that the pointer does not
name the target, that the source database holds the same migration row still in
`copying` or `verifying`, then removes the abandoned target folder and marks the
old source row `rolled_back`. After a successful pointer swap, relocation marks
the source row `switched`. Cleanup refuses a source row in `switched`, so a
moved and used workspace is not deleted when the pointer file is missing or
broken. A target named by the pointer is never cleaned this way.

Limits: no real SQLCipher relocation, crash/power-loss test, cross-disk check or
native desktop window run was done here. The cleanup path is tested by creating
the on-disk state left by that crash, not by killing a real process. There is no
separate rollback after a committed pointer swap; restart opens the new target
and `finalize` removes the old copy.

## DW-05 storage budget contract

`StorageBudgetService` stores per-role entity-use counts in
`workspace_meta` under `desktop_workspace.usage.v1`. `prefetchOrder` returns the
learned order of `today`, `fees`, `people`, `history`, with the default order
when a role has no history.

`evaluate` scans the workspace, protects every file referenced by
`attachment_manifest` rows in `local_only` or `queued`, and only considers old
media files (under the workspace `media` folder) as cold candidates
(`coldAfterDays`, default 30). Candidates are ordered oldest first. `enforce`
deletes planned cold media but re-checks protections and file size/time before
every delete; a file that becomes queued, changes, or is recent is skipped. It
returns the actual reclaimed bytes and remaining shortfall. Files under `data`,
`backups`, `logs`, `updates`, `exports` and `id-cards`, recent media, and
protected media are never deleted.

The app screen uses `CAMPUSCORE_STORAGE_BUDGET_BYTES` when set, otherwise a
5 GiB default. It shows used/budget, protected/reclaimable bytes, prefetch order,
shortfall and a cold-media removal action.

Limits: eviction is still limited to media; there are no real role usage events
from feature screens, no scheduled run and no target-hardware measurements.
Tests use synthetic files and a plain-SQLite workspace database.

## DW-04 first-sync contract and server API

Client: `FirstSyncPlanner.plan` orders items by `today`, `fees`, `people`, then
`history`, and by commit index within each bucket. It estimates payload bytes
and returns per-bucket counts. `priorityForEntityType` maps timetable,
attendance, class, lesson, schedule and today types to `today`; fee, voucher,
payment, receipt, ledger and defaulter types to `fees`; student, guardian,
family, staff and teacher types to `people`; everything else to `history`.

`PrioritizedFirstSync` stores the pull cursor, priority, next priority,
`hasMore`, applied and skipped counts, per-bucket counts and size estimate in
`workspace_meta` under `desktop_workspace.first_sync.v1.<streamKey>`. Progress
with zero changes and no later page is complete. A replayed page in the same
priority (cursor not after the stored cursor) is idempotent: it returns the
stored progress and does not double-count. A cursor that does not equal
`page.nextCursor` is rejected.

`PrioritizedFirstSyncPull` in `prioritized_pull.dart` calls
`HttpFirstSyncPullTransport` and applies each page through `PullApplier`. Each
priority uses its own `sync_cursors` stream key
(`<streamKey>:first-sync:<priority>`) because the server keeps a separate commit
cursor for each priority. The runner follows `nextPriority` from the server,
rejects a priority or cursor that moves backwards, resumes from the saved
priority and cursor, and leaves the saved cursor in place if a request fails.
If a progress write fails after `PullApplier` commits a page, the next run
fetches that page again; duplicate revisions are skipped and counts are not
double-counted. At app start, the enrolled workspace starts this pull in the
background when a token exists, low-data mode is off, and saved progress is not
complete. A completed first sync is not pulled again at start.

Server package `server/internal/desktop_workspace` adds
`GET /v1/desktop-workspace/first-sync`:

- Tenant comes from the verified token. The branch must be a UUID inside the
  token branch list (`Admin=true` allows a tenant-wide token; an empty branch
  list is denied).
- Permission: `sync.read`, expanded for documented roles. The route fails
  closed without a published entitlement snapshot. The snapshot must have
  feature `desktop_workspace: true` and plan permission `sync.read`.
- Query: `branchId` (required), `priority` (`today|fees|people|history`, default
  `today`), `cursor` (commit cursor inside that priority, default 0), `limit`
  (1..500, default 100).
- Response: one priority page of accepted changes in commit order, its
  `nextCursor`, `hasMore`, `nextPriority`, `completed`, all four bucket counts
  and size estimates, and the total estimate.
- `school.sync_inbox` remains the append-only source; migration 056 adds the
  tenant-scoped `school.tenant_desktop_entitlement()` function and a
  branch/commit index. No new state table is needed.
- The route is read-only and changes no state, so it writes no audit event.
  Tenant and branch isolation also uses row-level security and the tenant
  context in the read transaction.
- OpenAPI path and schemas are in `contracts/openapi.yaml`; permission table is
  in `docs/architecture/ROLES_AND_PERMISSIONS.md`.

Limits: no live-server or two-PC end-to-end test was run. The startup pull is
best effort and quietly keeps saved progress on a network or permission error.
The HTTP priority transport is tested against a local stub HTTP server for
request path, query, bearer token, page parsing and a problem error; the runner
also uses a scripted transport. The normal incremental pull path after first
sync is still not wired to this first-sync route. Migration 056 and the
PostgreSQL integration test passed on a local embedded PostgreSQL 16.2 server;
the compose PostgreSQL 18.7 environment was not run.

## Overlay mapping (ten universal controls and module DW row)

| Control | Applies? | Evidence and gap |
|---|---|---|
| 1. Tenant and branch boundary | Applies | Relocation works only on the local workspace folder; pointer and progress hold no school data. Server route takes tenant from the verified token, checks the branch list, sets tenant/branch context and relies on RLS. |
| 2. Role and entitlement | Applies (local + server) | `/workspace` route needs `sync.read`; writes need `settings.write`. Server needs `sync.read`, a published plan snapshot, `desktop_workspace: true` and the plan permission cap. No custom-role UI test. |
| 3. Offline and sync | Partial | Relocation works offline (T1); storage budget works locally (T2); first-sync progress is resumable (T3), and startup pull uses the server priority route with per-priority cursors. No live-server or two-PC run; normal incremental pull is not wired to this route. |
| 4. Audit and traceability | Partial | Relocation writes `workspace_migration` states with paths and timestamps. Server first-sync route is read-only with no audit event by design. No UI history list. |
| 5. Privacy and consent | Applies (local + server) | Pointer and progress contain no student, guardian or financial data; usage counts are local. Cold media eviction protects unsynced `local_only` and `queued` attachments. Server response stays inside the verified tenant and branch. |
| 6. Responsive and accessible UI | Partial | Screen has loading, error/retry, read-only, shortfall, success and restart states in English and Urdu; widget test checks Urdu RTL. No real desktop window, keyboard, screen-reader or screen-size check. |
| 7. Data correctness | VERIFIED (local) | Manifest compares SHA-256 and byte length; database reopen checks run through `WorkspaceDatabase.open`; eviction never deletes non-media, changed, recent or protected files; payload sizes are integer bytes; server buckets use the same priority keywords. |
| 8. Resilience | VERIFIED (local) / PARTIAL | Failed copy leaves source and pointer in place and marks `rolled_back`; target is not deleted after a committed pointer swap; old copy kept until `finalize`; abandoned target after a crash before pointer swap is cleaned on the next relocation start; a moved and used workspace is kept when the pointer is missing or broken; first-sync progress survives restart, failed pages and page replay. No real crash/power-loss test or cross-disk check. |
| 9. Observability | Partial | Local migration states and structured error codes exist; screen shows load errors and action failure codes. No metrics or UI migration history. |
| 10. Verification | VERIFIED (local) | Flutter desktop workspace service tests **13 pass**, widget tests **5 pass**, first-sync pull tests **4 pass** (22 total desktop tests); shell tests **75 pass**; l10n analyze/tests pass; full app analyze clean. Go unit tests for `desktop_workspace`, `identity`, `cmd/api`, `go vet` pass. Migration 056 applied through the real runner (63 migrations, idempotent second run, checksum checks pass). PostgreSQL desktop workspace integration test passes on local PostgreSQL 16.2 after fixing a JSONB size query and a seed hash length. OpenAPI YAML parsed. No real window, device, live production server or encrypted-workspace run. |
| DW — Desktop Workspace | Partial (module-wide) | This slice covers DW-04/DW-05/DW-14 core services, screen, pointer read and server priority route. DW-02 workspace folder manager and other DW rows remain separate; scenario 2 (move checksummed and switched atomically, old copy kept) has local evidence, scenario 1 (first run wizard) is outside this slice. |

## Exact evidence still missing

1. Real encrypted SQLCipher relocation on Windows and macOS, including
   disk-full/interrupted-move and restart checks through a real window.
2. Real live-server two-PC same-account first sync through the app startup pull,
   with progress resume after disconnect and a replay after a killed process.
3. PostgreSQL 18.7 compose environment and full `database/tests/run.sh` /
   `server/scripts/integration.sh` run. The local pass used embedded PostgreSQL
   16.2 for migration 056, the migration runner checks and the desktop workspace
   integration test only.
4. Real role usage events, scheduled prefetch execution and target-hardware
   storage-budget measurements.
5. Native screen-reader, keyboard and small/split-window checks for English and
   Urdu.
