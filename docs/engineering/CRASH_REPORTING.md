# Opt-in crash reporting and consent (AP-05, slice S5)

Status (2026-12-31): the platform consent store, redaction, local log, send gate, startup consent prompt, global crash handler, HTTP transport and Settings log view exist. The startup prompt asks once per run while the choice is undecided, crashes are recorded locally through the global handler, and sending works only when consent, policy and a configured endpoint all allow it. **AP-05 stays `todo`** because no server upload endpoint exists in this repository and the school policy is a build-time flag, not a fetched policy.

## Rules implemented

- **Opt-in only.** Consent states are `undecided`, `granted` and `denied`. The service sends only when the stored state is `granted`.
- **Per user and device.** `CrashReportConsentStore` stores the actor scope and device scope beside the decision in `workspace_meta` key `crash_report.consent`. Another actor or device reads as `undecided`. Corrupted data fails closed as `undecided`.
- **School policy can force off.** `CrashReportService(schoolPolicyAllows: false)` records the crash locally and never sends, even when consent is granted.
- **Local log always works.** Every crash appends a redacted `crash` entry to the JSONL log first, including when reporting is off, denied or undecided. `CrashLog.read()` returns local entries; `readSent()` returns only `sent` entries as the visible record of what was sent.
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

The enrolled workspace passes the device token as an optional bearer header; an unenrolled workspace sends no token. There is no server endpoint implementation in this repository yet; the client expects `POST` of the JSON body above.

## Global crash handler

`CrashReportHandler` in `crash_report_handler.dart` installs one `FlutterError.onError` hook and one `PlatformDispatcher.onError` hook. `main.dart` calls `CrashReportHandler.install(opened.crashReportService)`. `openWorkspaceServices` builds that service from the workspace consent store and crash log, with the build id from `about_info.dart` (`campusCoreVersion+campusCoreBuild`), the policy define and the optional HTTP transport.

- `install` replaces the service when the workspace reopens after enrolment, so hooks never stack.
- The previous Flutter and platform handlers still run after the crash is recorded.
- A logging failure is caught and never rethrown from the hook.
- `FlutterErrorDetails.exception` and `stack` are used directly; `toString` of the details is never logged.
- `restore` puts the previous handlers back and is used by tests.

## Local log retention and clear

`CrashLog` serializes its file actions, so concurrent crashes cannot interleave lines. Before an append that would pass 512 KiB (`maxCrashLogBytes`), the current file is renamed to `<file>.1` and a new file starts. `CrashLog.clear()` deletes both files. The Settings panel has a **Clear log** button with the same disabled/loading rules as Refresh; Refresh and a successful log reload clear an old panel error message.

## Current limits and stop points

- No server upload endpoint or server-side redaction exists in this repository. The client transport is verified against a local test HTTP server only.
- The school policy is the `CAMPUSCORE_CRASH_REPORTS_ALLOWED` build flag, not a fetched school policy; no policy fetch is wired.
- Without an opened workspace no handler is installed, because there is no workspace log or consent store to write to.
- The log keeps one rotated file (`.1`) and has no configurable retention count. The Settings panel still reads the whole current log file.
- Crash write and upload are asynchronous. A crash followed by immediate process exit can lose the last record or send.
- Tear-off: errors caught by app code and errors inside child isolates are not recorded by the global hooks.
- No l10n ARB, native plugin, CI or device test was added.
- Consent scope identifiers stay in the local workspace database only; they are never part of a report.
- Stop before a server endpoint, server-side redaction or policy fetch. `AP-05` stays `todo` until the endpoint and policy are reachable and verified.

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
