# Opt-in crash reporting and consent (AP-05, slice S5)

Status (2027-01-02): the platform consent store with an append-only local decision history, redaction, local log, send gate, startup consent prompt, global crash handler, HTTP transport with bounded timeouts, server upload endpoint, server-side redaction, rotating JSONL store, per-tenant database policy, console policy routes and screen, startup policy gate, Settings log view with redacted export and upload timing exist. The startup prompt asks once per run while the choice is undecided, crashes are recorded locally through the global handler, and sending works only when consent, policy and a configured endpoint all allow it. The client panel, startup dialog and Super Admin crash-policy screen use English and Urdu ARB strings with right-to-left layout and 48 px actions. **AP-05 stays `todo`** for the missing evidence listed under the DoD review below: real deployed device-to-server upload/policy fetch, real-window/screen-reader checks, Postgres migration/integration test evidence and signed distribution evidence.

## Rules implemented

- **Opt-in only.** Consent states are `undecided`, `granted` and `denied`. The service sends only when the stored state is `granted`.
- **Per user and device.** `CrashReportConsentStore` stores the actor scope and device scope beside the decision in `workspace_meta` key `crash_report.consent`. Each decision also appends an immutable history row under `crash_report.consent_history.<micros>.<state>` with `ON CONFLICT DO NOTHING`, so earlier choices remain as evidence; the `crash_report.consent` row is the latest-decision projection. Another actor or device reads as `undecided`. Corrupted data fails closed as `undecided`.
- **School policy can force off.** `CrashReportService(schoolPolicyAllows: false)` records the crash locally and never sends, even when consent is granted. A build flag starts it off; a fetched server policy can also turn sending off at runtime without a restart.
- **Local log always works.** Every crash appends a redacted `crash` entry to the JSONL log first, including when reporting is off, denied or undecided. `CrashLog.read()` returns local entries from the current file; `readSent()` returns only `sent` entries from the rotated and current files as the visible record of what was sent.
- **No personal, school or financial data.** The report has only `buildId`, allowlisted `errorType` and redacted `stackTrace`. It has no user, tenant, device, actor, student, receipt or amount fields. The raw error message and `Object.toString()` are never included.
- **Tied to a build, not a person.** `buildId` is sanitized to letters, digits, `.`, `_`, `+`, `-` up to 64 characters; anything else becomes `unknown`.
- **Transport failures fail quietly.** A failed send appends `sendFailed` with reason `transport_failed`, never rethrows and never logs the transport error text.

## Redaction

`redactStackTrace` replaces:

- Windows and Unix home paths with `[redacted-home]`;
- bearer/token/password/secret key-value text, JWT-like values and 32+ character token-like strings with `[redacted-secret]`;
- email addresses with `[redacted-email]`;
- query strings with `[redacted-query]`;
- phone-like and 5+ digit number runs with `[redacted-number]`.

The stack trace is capped at 4000 characters with `...[truncated]`. File names and short line numbers stay readable for debugging.

`classifyCrashErrorType` accepts only `StateError`, `ArgumentError`, `FormatException`, `RangeError`, `TypeError`, `UnsupportedError`, `PlatformException`, `Exception` and `OtherError`; any other name becomes `OtherError`.

## Usage

```dart
final store = CrashReportConsentStore(
  execute: database.execute,
  select: database.select,
  actorScope: actorId,
  deviceScope: deviceId,
);
store.record(CrashConsentState.granted); // or denied

final service = CrashReportService(
  consentStore: store,
  log: CrashLog(file),
  buildId: '$campusCoreVersion+$campusCoreBuild',
  schoolPolicyAllows: policyAllows,
  transport: sendReport, // optional; null means local log only
);

await service.recordCrash(event);
```

## Settings panel (wiring slice)

`CrashReportPanel` is embedded at the bottom of `BrandingScreen` on the `/settings` route. It shows the consent prompt while the stored choice is `undecided`, with **Allow crash reports** and **Do not send** buttons. Each choice is saved through `CrashReportConsentStore` in `workspace_meta`; the choice can be changed later. The panel also shows the local crash log (`CrashLog.read()`) and the sent crash reports (`CrashLog.readSent()`) with a **Refresh** button. The list is display-only; no report is sent from the panel.

`main.dart` wraps `CampusCoreApp` in `CrashReportScope`. `openWorkspaceServices` creates the `CrashReportConsentStore` for the actor and device (or `unenrolled` when no device row exists) and a `CrashLog` in the workspace `logs` folder as `crash_log.jsonl`. Tests inject fake metadata and fake log readers; production uses the real workspace store and file.

## Startup prompt (AP-05 wiring)

`CrashConsentStartupPrompt` wraps the app builder in `app.dart`. On the first frame after a workspace opens, it reads the consent store. When the choice is `undecided`, it shows a dialog with **Allow crash reports** and **Do not send**. The dialog cannot be dismissed without a choice; the choice is saved through `CrashReportConsentStore` in `workspace_meta`. It is checked once per app run and is not shown when the choice is already `granted` or `denied`, or when no workspace store is present. The Settings panel stays available to change the choice later.

## HTTP transport

`HttpCrashReportTransport` sends one redacted report as JSON `POST` to an explicit endpoint. The body has only `format` (`campuscore.crash-report`), `version` (`1`), `buildId`, `errorType` and `stackTrace`; it has no user, tenant, device or actor fields. A bearer token, when supplied, stays in the `Authorization` header and is never logged. The body is capped at 16 KiB. Any non-2xx response throws; the service catches it, logs `sendFailed` with reason `transport_failed`, and never logs response text or transport error text.

`buildCrashReportTransport` returns null for a blank or non-http(s) URL. `openWorkspaceServices` reads two build defines:

- `CAMPUSCORE_CRASH_ENDPOINT`: absolute http(s) URL. Blank or invalid means local log only. Use HTTPS in production.
- `CAMPUSCORE_CRASH_REPORTS_ALLOWED`: `true` by default. `false` makes `schoolPolicyAllows` false, so nothing is sent even with granted consent.

The enrolled workspace passes the device token as an optional bearer header; an unenrolled workspace sends no token.

## Server endpoint and school policy

The API server mounts the crash routes when `CAMPUSCORE_CRASH_REPORT_DIR` is set and a database URL is configured for the tenant policy:

- `POST /v1/crash-reports`: requires a verified tenant principal. It reads the tenant policy from `platform.crash_report_policies`, rejects unknown fields and extra JSON values, caps the body at 16 KiB, checks `format` and `version`, sanitizes `buildId`, allowlists `errorType`, redacts the stack trace again on the server, and appends one JSONL line to `<dir>/crash_reports.jsonl` with only the redacted fields and a received timestamp. It returns `202` with `{"accepted": true}`. A disabled school gets `403 policy_denied` and nothing is stored. A policy lookup error returns `503 policy_unavailable` and stores nothing.
- `GET /v1/crash-reports/policy`: requires the same tenant principal and returns `{"allowed": true|false}` for that tenant.

Policy is stored per tenant in `platform.crash_report_policies` (migration `database/platform/008_crash_report_policy.sql`). A tenant with no row is allowed by default; a stored `false` forces reporting off. The server environment flags `CAMPUSCORE_CRASH_REPORTS_ALLOWED` and `CAMPUSCORE_CRASH_REPORTS_DISABLED_TENANTS` were removed. The client-side build define `CAMPUSCORE_CRASH_REPORTS_ALLOWED` still exists as a local off switch.

Server environment settings:

- `CAMPUSCORE_CRASH_REPORT_DIR`: folder for the `crash_reports.jsonl` store; blank leaves the routes unmounted.
- `CAMPUSCORE_DATABASE_URL` (or `DATABASE_URL`): required for the per-tenant policy store; without it the crash routes are not mounted.

The server redaction repeats the client patterns and the 4000-character cap, so a modified client cannot store raw personal or secret text. The server logs no report body and stores no tenant, user, device or school fields.

## Server JSONL rotation and retention

`FileStore` uses defaults of 512 KiB per file (`DefaultMaxFileBytes`) and 5 backup files (`DefaultMaxBackups`); `NewFileStoreWithOptions` accepts other limits. Before an append would pass the size limit, the current file rotates to `<file>.1`, older backups shift up, and `<file>.<MaxBackups>` is removed. Files beyond the retention limit are pruned on open and after rotation.

## Console policy API

The Super Admin console routes read and change one tenant policy:

- `GET /v1/platform/tenants/{tenantId}/crash-policy`: returns `{"tenantId": "...", "allowed": true|false}`. Requires platform scope and `platform.crash_policy.read`.
- `PUT /v1/platform/tenants/{tenantId}/crash-policy`: body `{"allowed": true|false}`; validates the tenant and body, stores the value, returns the same shape and appends a `tenant.crash_policy.update` audit event with the actor and value. Requires platform scope and `platform.crash_policy.manage`.

Super Admin holds both through `*`; delegated platform operators need an explicit grant. Tenant roles are denied. Both routes return `404` for an unknown tenant and `400` for unknown fields, a missing or non-boolean `allowed`, or a bad body.

The Super Admin console shows this policy as a **Crash policy** tab in the tenant detail (`apps/super_admin/lib/features/crash_policy/`). It loads the current value, toggles and saves with a confirmation, hides controls for read-only callers, and has loading, error, offline and access-denied states with retry.

## School policy fetch

The client reads `CAMPUSCORE_CRASH_POLICY_ENDPOINT` (absolute http(s) URL; blank or invalid skips the fetch). For an enrolled workspace with a device token, `openWorkspaceServices` fetches that URL in the background through `fetchCrashReportPolicy`: GET with `Accept: application/json` and the bearer token in the header, a 4 KiB response cap, and a 10-second timeout. A valid `{"allowed": bool}` answer sets `CrashReportService.schoolPolicyAllows = localFlag && allowed`, so a false answer stops sends without a restart. Any network, status or format failure returns null and keeps the local build flag. A build flag already false is never turned on.

The service always appends the local crash log first, then awaits the `schoolPolicyReady` gate before it checks policy, consent or uploads. `openWorkspaceServices` completes that gate after the startup policy fetch succeeds, fails, or is skipped because no fetch is needed. A crash during startup therefore cannot upload before a school opt-out is known. Tests cover both an opt-out and an allow answer while the fetch is pending.

## Global crash handler

`CrashReportHandler` in `crash_report_handler.dart` installs one `FlutterError.onError` hook and one `PlatformDispatcher.onError` hook. `main.dart` calls `CrashReportHandler.install(opened.crashReportService)`. `openWorkspaceServices` builds that service from the workspace consent store and crash log, with the build id from `about_info.dart` (`campusCoreVersion+campusCoreBuild`), the policy define and the optional HTTP transport.

- `install` replaces the service when the workspace reopens after enrolment, so hooks never stack.
- The previous Flutter and platform handlers still run after the crash is recorded.
- A logging failure is caught and never rethrown from the hook.
- `FlutterErrorDetails.exception` and `stack` are used directly; `toString` of the details is never logged.
- `restore` puts the previous handlers back and is used by tests.

## Local log retention and clear

`CrashLog` serializes its file actions, so concurrent crashes cannot interleave lines. Before an append that would pass 512 KiB (`maxCrashLogBytes`), the current file is renamed to `<file>.1` and a new file starts. `CrashLog.clear()` deletes both files. `CrashLog.exportRedacted()` reads the rotated and current files and writes JSONL with only the allowlisted fields; the Settings panel passes `redactStackTrace` so exported stack text is re-redacted, then saves through a platform save dialog (injectable for tests). The Settings panel has **Clear log** (same disabled/loading rules as Refresh) and **Export log** (enabled when local entries exist); **Refresh** and a successful log reload clear an old panel error message. `sent` and `sendFailed` entries record `durationMs` for the upload attempt, shown in the panel with the localized duration label. Refresh and the local display still read the current file only; the sent display and export include the rotated file.

## Current limits and stop points

- The server store is JSONL files in one folder with rotation and backup retention, but no database store or query UI. The Super Admin policy screen and tenant tab use English and Urdu ARB entries, like the tenant-app panels; real-window RTL/layout checks were not run.
- Both server routes require a verified tenant principal, so an unenrolled workspace or a server without auth cannot upload. The client policy fetch runs only when an endpoint, a device token and the local build flag allow it, and only at startup.
- A policy change takes effect on the next client start (the client fetches policy once at startup); the upload route reads the database on every request.
- Without an opened workspace no handler is installed, because there is no workspace log or consent store to write to.
- The client log keeps one rotated file (`.1`) and has no configurable retention count. The Settings panel reads the whole current log file for display and both files for export; there is no share action beyond saving the exported JSONL file.
- Crash write and upload are asynchronous. A crash followed by immediate process exit can lose the last record or send.
- Tear-off: errors caught by app code and errors inside child isolates are not recorded by the global hooks.
- No native plugin, CI device test or real screen-reader pass was added.
- Consent scope identifiers stay in the local workspace database only; they are never part of a report.
- Stop before a real deployed upload check, a screen-reader pass on a real device and an end-to-end device test. `AP-05` stays `todo` until those checks pass.

## AP-05 universal definition of done review (2027-01-01)

Catalogue row: `AP-05`, offline tier T2. Local evidence is labelled **VERIFIED (executed locally)**, **STATIC (read, not run)** or **N/A** with a reason. `AP-05` stays `todo` in `FEATURE_CATALOGUE.csv`.

| DoD item | Label | Evidence and remaining gap |
|---|---|---|
| 1. Catalogue ID and module acceptance pack scenarios | VERIFIED (local) | AP-05 maps to AP module acceptance pack scenario #5 (crash reporting off sends nothing and the local log is available), covered by `crash_report_transport_test.dart` (consent/policy gate, failed upload and timeout fail quietly) and `crash_report_consent_test.dart`/`crash_report_panel_test.dart`. AP pack scenarios #1-#4 belong to install, uninstall, 2 GB cold start and old-OS notice rows. |
| 2. Server permission allowed/denied, tenant and branch | VERIFIED (local Go) | `go test -count=1 ./internal/crashreport ./internal/consoleapi` passes. Crash upload and policy routes reject anonymous requests (401) and require a tenant from the verified principal; a disabled tenant gets 403 `policy_denied`; console crash-policy routes allow platform/read permissions and deny tenant roles, read-only platform roles on PUT and bad bodies, with `tenant.crash_policy.update` audit. Branch boundary is N/A because the report deliberately carries no branch, user, device or tenant data and policy is tenant-level. |
| 3. Offline tier (T2) | VERIFIED (local) | Every crash appends to the local JSONL log first, before policy, consent or network; upload failures and timeouts append `sendFailed` with reason `transport_failed`, never throw and never expose the transport error. No upload queue or idempotent replay exists; T2 does not require the T1 replay test. Not run: real device offline upload attempt. |
| 4. Sensitive classes use append-only or review-item conflict handling | VERIFIED (local, append-only) / N/A review conflict | The local crash log is append-only JSONL with rotation; the server store is append-only rotating JSONL. Each client consent decision appends an immutable `crash_report.consent_history.<micros>.<state>` row with `ON CONFLICT DO NOTHING`; the `crash_report.consent` row is a latest-decision projection, so earlier decisions are never overwritten. School policy changes are audited append-only through `tenant.crash_policy.update`. No review-item conflict class exists. |
| 5. Audit event for state changes | PARTIAL (local) | Super Admin policy PUT appends `tenant.crash_policy.update` with actor and value, tested in `consoleapi` Go tests. Client consent keeps an append-only local history but no server audit (device-local privacy preference); crash upload is not audited because the report body and store row contain no tenant/user/device data. Not run: deployed audit store verification. |
| 6. Loading, empty, error, offline and permission-denied states | VERIFIED (local client+console) / NOT RUN real window | Settings panel and startup prompt cover loading/read, empty log, error, retry, empty export disabled and export success/failure notices; the panel is local-only so offline network state is N/A; the `/settings` route guard has an executed permission-denied test in `shell_test.dart`. The Super Admin policy screen has loading, ready, offline, error and denied states with retry in widget tests. Not run: real-window/device state review. |
| 7. English and Urdu strings, RTL, no hard-coded school identity | VERIFIED (local UI) / NOT RUN real window | Client panel, startup prompt and Super Admin crash-policy screen use English/Urdu ARB entries; widget tests cover Urdu RTL layout and 44/48 px actions for the client panel and Super Admin screen; no hard-coded school identity. Not run: real-window RTL layout review. |
| 8. Accessibility (targets, focus, contrast, screen-reader labels) | PARTIAL (local) | Client panel actions (consent, refresh, clear, export) use 48 px targets, live regions and headers; console save action is 48 px and the Super Admin screen has an Urdu RTL test. Missing: real device screen-reader pass, real-window focus visibility, 4.5:1 contrast and 200% text scaling. |
| 9. No PII beyond the minimum in logs, analytics or notifications | VERIFIED (local) / NOT RUN deployed | Client and server redaction tests remove home paths (including mixed Windows separators), emails, tokens, query strings and numbers; export and export-panel tests prove exported JSONL re-redacts raw stack values and excludes raw home paths/emails; transport test proves the body has no actor/tenant/device/token; server store test proves the stored line has no PII or tenant id; responses are drained and dropped. Missing: inspection of a real deployed upload and server log file. |
| 10. Migration forward-only, reversible path, tested empty and populated | STATIC / NOT RUN | `database/platform/008_crash_report_policy.sql` is forward-only with `cc_platform_rw`/`cc_platform_ro` grants and a documented rollback path in `database/platform/MIGRATIONS.md`; `policy_pg_integration_test.go` exists under the integration tag. Missing executed evidence: migration up and rollback on empty and populated Postgres databases and `go test -tags integration ./internal/crashreport` against a real database (no Postgres in this VM). |
| 11. Overlay controls listed (ten universal plus module row) | VERIFIED (docs) | Table below lists all ten universal controls and the AP module row with evidence or N/A reason. |
| 12. Documentation and catalogue status updated in the same change | VERIFIED (docs) / catalogue unchanged | This document, `PROGRESS.md` and `VERIFICATION.md` are updated. The catalogue row stays `todo` because the evidence below is not yet executed. |

### Overlay mapping (ten universal controls and AP module row)

| Control | Applies? | Evidence and gap |
|---|---|---|
| 1. Tenant and branch boundary | Applies (tenant; branch N/A) | Tenant comes from the verified server principal, never the report body; policy is read per tenant; stored reports carry no tenant, user or device id. Local Go tests cover 401 anonymous and tenant policy denial; deployed RLS/tenant DB check not run and branch is N/A because no branch field exists. |
| 2. Role and entitlement | Applies | Console policy routes test allowed read/manage and denied tenant/read-only roles; upload/policy require any authenticated tenant principal (opt-in crash reporting is not role-restricted). No branch-scoped role rule exists for this tenant-level policy. |
| 3. Offline and sync | Applies (T2) | Local log always appends offline; send happens only with consent, policy and transport; failure/timeout logs `sendFailed` without throwing; no outbox or retry queue. Real device offline run missing. |
| 4. Audit and traceability | Partial | Policy change writes `tenant.crash_policy.update` audit event with actor and value (Go test). Consent is device-local and keeps an append-only local history; crash upload is intentionally not audited and carries no user/tenant data. Deployed audit storage check missing. |
| 5. Privacy and consent | Applies | Opt-in consent scoped to actor and device, fail-closed consent read, build/school policy can force off, redaction on client and server, no PII in body/storage and no response text logged. Real deployed upload/log inspection missing. |
| 6. Responsive and accessible UI | Partial | Client and Super Admin screens use EN/UR ARB with RTL widget tests, 48 px actions, live regions and headers; real window, 200% text scaling, focus/contrast and screen-reader pass missing. |
| 7. Data correctness | Applies (limited) | Crash reports carry only build id, allowlisted error type and redacted stack; build id sanitized; no money or date arithmetic. Server stamps receipt time. |
| 8. Resilience | Applies | Transport post/close/drain and policy fetch have bounded timeouts; policy lookup failure fails closed (503/upload, disabled on client); local log and server store rotate by size with backup retention; failed send logged quietly. Documented limit: immediate process exit can lose the last async write; no retry loop. |
| 9. Observability | Partial (local) | Local structured log kinds `crash`, `sent`, `sendFailed` with safe reason plus `durationMs` on upload attempts, displayed in the panel, and server JSONL entries provide privacy-filtered success/failure events with upload latency. Queue-age and retry metrics are N/A by design because there is no upload queue or retry loop. No metrics endpoint or dashboard exists; real deployed log/telemetry inspection is missing. |
| 10. Verification | Applies (local) | Go unit/HTTP tests, Flutter unit/widget tests including redacted export, timing and Super Admin EN/UR RTL, and acceptance scenario #5 pass locally. Missing: deployed upload, Postgres integration/migration run, real device and real-window/screen-reader checks. |
| AP — App Craft and Distribution | Partial (module-wide) | AP-05 covers opt-in crash reporting, local log view/clear/redacted export, timing and redacted transport/server. AP module items signed installers, update channels with rollback, clean uninstall, store builds, onboarding, About/licence belong to AP-01/AP-02/AP-04/AP-08 and remain open. |

### Exact evidence still missing for AP-05

1. Real deployed device-to-server upload with an enrolled workspace/device token, inspection of the server-stored redacted line, deployed `GET /v1/crash-reports/policy` response behavior, and a real SQLCipher workspace run of consent history/log persistence (local tests use fake callbacks and temporary files).
2. Real device screen-reader pass and real-window checks for focus visibility, 4.5:1 contrast and 200% text scaling, plus a real-window English/Urdu RTL layout review on the crash panel, startup prompt and Super Admin policy screen.
3. Postgres migration `008_crash_report_policy.sql` applied, checked and rolled back on empty and populated databases, plus executed `go test -tags integration ./internal/crashreport` (only static/compile evidence exists locally).
4. Module-level AP distribution evidence (signed installers, store builds, update channels/rollback, clean uninstall) stays with AP-01/AP-02/AP-08 and is not covered by AP-05.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform test/platform
flutter test test/platform/crash_report_consent_test.dart
flutter test test/platform/crash_report_panel_test.dart
```

Verified on 2026-12-30: the core has **10 tests**; the panel has **6 tests**; the combined platform and Settings run has **45 tests** passing and targeted analysis is clean.

Verified on 2026-12-31 (Flutter 3.50.4 / Dart 3.14.4): `flutter test test/platform/crash_report_handler_test.dart test/platform/crash_report_panel_test.dart test/platform/crash_report_consent_test.dart test/app_test.dart test/localization_test.dart` **30 pass** (8 handler/startup prompt, 6 panel, 10 core, 1 app, 5 localization); `flutter analyze lib/platform lib/app.dart lib/main.dart test/platform` clean.

Verified after transport and log hardening (Flutter 3.50.4 / Dart 3.14.4): `flutter test test/platform/crash_report_log_test.dart test/platform/crash_report_panel_test.dart test/platform/crash_report_consent_test.dart test/platform/crash_report_handler_test.dart test/platform/crash_report_transport_test.dart` **34 pass** (3 log, 8 panel, 10 core, 8 handler/startup prompt, 5 transport); `flutter analyze lib/platform lib/main.dart lib/features/sync/workspace_sync_bootstrap.dart test/platform` clean. Full Flutter suite, CI, real window review and a real SQLCipher workspace open were not run locally.

Verified after server endpoint and policy fetch (2026-12-31, Go 1.27.4 / Flutter 3.50.4 / Dart 3.14.4): `go vet ./internal/crashreport`, `go test ./internal/crashreport` **4 tests pass**, `go build ./cmd/api` pass; `flutter test test/platform/crash_report_transport_test.dart` **8 tests pass**; targeted Dart analysis clean. Not run locally: deployed server upload, real window review or a real SQLCipher workspace.

Verified after the startup gate, server rotation and database policy (2026-12-31, Go 1.27.4 / Flutter 3.50.4 / Dart 3.14.4): `go test ./internal/crashreport ./internal/consoleapi` pass (**7 crashreport tests**: redaction, stored line, bad requests, rotation/retention, memory policy, disabled tenant route, failing policy fail-closed; **9 consoleapi tests** including console crash policy); `go test -tags integration -run '^$' ./internal/crashreport ./internal/consoleapi` compiles; `go build ./cmd/api` pass; crash Flutter suite **39 tests pass** (3 log, 8 panel, 10 core, 8 handler/startup prompt, 10 transport including two startup policy-gate tests); targeted Dart analysis clean. Not run locally: Postgres integration tests (no database in this VM), deployed upload, real window or real SQLCipher workspace.

Verified after the Super Admin screen and panel localisation (2026-12-31, Flutter 3.50.4 / Dart 3.14.4): ARB parity **2 pass**; Super Admin `flutter analyze lib test` clean and `flutter test` **42 pass** (5 crash-policy screen tests plus console API crash-policy mapping); campuscore targeted analysis clean; crash suite **40 pass** (panel **9**, now with an Urdu RTL and 44 px action test); settings suite **39 pass** (panel **9** with an Urdu RTL and 44 px action test); shell plus platform suite **164 pass**. Not run: deployed upload, real device screen reader or real window.

Verified after local suggestions (2027-01-01, Flutter 3.50.6 / Dart 3.14.6): `packages/l10n` analyze clean; Super Admin analyze clean and `flutter test test/crash_policy_screen_test.dart test/shell_test.dart` **10 pass** (6 crash-policy including Urdu RTL, 4 shell); campuscore analyze clean and focused `flutter test` on crash log/consent/panel/transport, deep-link dispatch and public **64 pass**; redacted JSONL export, export failure/cancel path via injected exporter, upload `durationMs` recording/display, certificate deep-link permission denial and anonymous scoped certificate HTTP route (no Authorization header) verified. Not run in that focused pass: full Flutter suite, Go/Python validators, deployed upload, Postgres integration/migration, real window/screen reader.

Verified after local DoD hardening (2027-01-02, Flutter 3.50.0 / Dart 3.14.0 / Go 1.27.4): client and server redaction tests remove mixed-separator Windows home paths; `CrashReportConsentStore.record` appends an immutable history row before updating the projection and tests check both the current choice and history rows; the consent prompt tests assert two rows per decision; the policy setter cannot re-enable sending after a false value; panel refresh preserves a consent-read error after a successful log reload. `flutter analyze` clean for l10n, Super Admin and campuscore; `flutter test test/platform/crash_report_consent_test.dart test/platform/crash_report_panel_test.dart test/platform/crash_report_transport_test.dart test/platform/settings_profile_panel_test.dart test/academics/academics_test.dart test/fees_test.dart test/fees_accounts_and_cash/defaulter_test.dart test/public/public_test.dart` **114 pass**; Go `go vet` and `go test -count=1 ./internal/crashreport ./internal/fees_accounts_and_cash ./internal/consoleapi` pass (plus targeted race run). Not run after these changes: full campuscore Flutter suite, Postgres migration 008/integration, deployed upload, real SQLCipher workspace, real window/screen reader.
