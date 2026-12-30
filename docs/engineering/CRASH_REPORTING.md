# Opt-in crash reporting and consent (AP-05, slice S5)

Status (2026-12-30): the platform consent store, redaction, local log, send gate and tests exist. **AP-05 stays `todo`** because no consent dialog, Settings entry, upload endpoint, HTTP transport or global crash handler is wired yet.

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

## Current limits and stop points

- No UI asks for consent. No Settings entry shows the consent state, local log or sent log yet.
- No `FlutterError.onError` or platform error hook is installed.
- No HTTP endpoint, transport implementation or server-side redaction exists.
- No school-wide policy fetch is wired; the caller supplies `schoolPolicyAllows`.
- No l10n ARB, native plugin, CI or device test was added.
- Consent scope identifiers stay in the local workspace database only; they are never part of a report.
- Stop before wiring UI or HTTP if that exceeds the 5-file slice limit. `AP-05` stays `todo` until the consent dialog, transport and global handler are reachable and verified.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform test/platform
flutter test test/platform/crash_report_consent_test.dart
```
