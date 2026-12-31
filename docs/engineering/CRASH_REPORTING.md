# Opt-in crash reporting and consent (AP-05, slice S5)

Status (2026-12-31): the platform consent store, redaction, local log, send gate, startup consent prompt, global crash handler and Settings log view exist. The startup prompt asks once per run while the choice is undecided, and crashes are recorded locally through the global handler. **AP-05 stays `todo`** because no HTTP upload endpoint or transport is wired.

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

## Global crash handler

`CrashReportHandler` in `crash_report_handler.dart` installs one `FlutterError.onError` hook and one `PlatformDispatcher.onError` hook. `main.dart` creates a `CrashReportService` from the workspace consent store and crash log with the build id from `about_info.dart` (`campusCoreVersion+campusCoreBuild`) and calls `CrashReportHandler.install(service)`. The service has no transport, so crashes are written to the local log only.

- `install` replaces the service when the workspace reopens after enrolment, so hooks never stack.
- The previous Flutter and platform handlers still run after the crash is recorded.
- A logging failure is caught and never rethrown from the hook.
- `FlutterErrorDetails.exception` and `stack` are used directly; `toString` of the details is never logged.
- `restore` puts the previous handlers back and is used by tests.

## Current limits and stop points

- No HTTP endpoint, transport implementation or server-side redaction exists yet. Crashes are recorded locally only.
- No school-wide policy fetch is wired; `main.dart` passes `schoolPolicyAllows: true`, and the caller still must supply the real value when policy fetch lands.
- Without an opened workspace no handler is installed, because there is no workspace log or consent store to write to.
- The local log has no size cap, rotation or clear action yet. The Settings log view reads the whole file.
- No l10n ARB, native plugin, CI or device test was added.
- Consent scope identifiers stay in the local workspace database only; they are never part of a report.
- Stop before wiring HTTP transport or server policy fetch. `AP-05` stays `todo` until the transport is reachable and verified.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform test/platform
flutter test test/platform/crash_report_consent_test.dart
flutter test test/platform/crash_report_panel_test.dart
```

Verified on 2026-12-30: the core has **10 tests**; the panel has **6 tests**; the combined platform and Settings run has **45 tests** passing and targeted analysis is clean.

Verified on 2026-12-31 (Flutter 3.50.4 / Dart 3.14.4): `flutter test test/platform/crash_report_handler_test.dart test/platform/crash_report_panel_test.dart test/platform/crash_report_consent_test.dart test/app_test.dart test/localization_test.dart` **30 pass** (8 handler/startup prompt, 6 panel, 10 core, 1 app, 5 localization); `flutter analyze lib/platform lib/app.dart lib/main.dart test/platform` clean. Full Flutter suite, CI, real window review and a real SQLCipher workspace open were not run locally.
