# Supported operating systems and graceful degradation (AP-11)

Status (2027-01-02): policy floors, capability gate and the `UnsupportedFeatureNotice` fallback are wired into every runtime feature: About, settings profile, crash reporting, deep links, notification preferences and biometric app lock. A limited device keeps the local crash log, keeps PIN app lock, and shows a plain message plus an alternative instead of the refused part. The capability matrix and every feature/limit fallback are covered by `test/platform/os_support_test.dart`, which runs in the Flutter CI job. Deep-link parsing, in-app dispatch and desktop OS registration are wired for student, receipt, report-card verification and certificate verification links; unknown or malformed links show a localized safe notice. Target screens now reload when a deep-link target changes while the route is open, stale verification results are ignored, and report-card verification stays visible if the report list fails to load. All gate notices, including About and notification preferences, use the l10n ARB keys in English and Urdu. **AP-11 stays `todo`** until the notice is checked in a real window and on real devices. **AP-03 stays `todo`** until a real Windows/macOS build launches a link and the macOS Swift handler is compiled and run; mobile OS registration also stays open. **AP-04/AP-07/AP-10 are `done`** on local test evidence; real window, device and screen-reader checks remain unverified. This document and `apps/campuscore/lib/platform/*.dart` must stay in sync.

These floors are **toolchain floors, not a product-approved commitment**. The product spec confirms Windows 10/11 x64 first. The other floors are the minimums of the pinned Flutter 3.50 toolchain. Product must confirm or raise them before release; the code and tests must change together if a floor changes.

## Supported client targets

| Platform | Oldest supported | Basis for this floor | Target shape | Runner in repo |
|---|---|---|---|---|
| Windows | Windows 10/11 x64, version 10.0 or newer, 64-bit | `PRODUCT_SPEC.md`: CampusCore Desktop is Windows 10/11 x64 first; compatibility row says Windows 10/11 x64 | Desktop | `apps/campuscore/windows/` exists |
| macOS | macOS 12.0 or newer, 64-bit | Flutter 3.50 app template uses `MACOSX_DEPLOYMENT_TARGET = 12.0` | Signed and notarised desktop app (planned) | Present (`apps/campuscore/macos/`); signed output not verified |
| Android | Android 7.0 or newer, API level 24 | Flutter 3.50 default Android `minSdkVersion = 24` | Phone and tablet | Not present |
| iOS | iOS 15.0 or newer | Flutter 3.50 app template uses `IPHONEOS_DEPLOYMENT_TARGET = 15.0` | iPhone and iPad | Not present |
| Linux desktop, web and other platforms | Not supported client targets | Product spec lists Windows, Android and iOS clients; the Linux Edge Node is a headless service, not this app | None | Not present |

Notes:

- Windows 11 reports its version as `10.0.x`. The floor `10.0` therefore covers both Windows 10 and Windows 11.
- 32-bit devices are refused by the gate. The detector must report the real architecture; `DeviceOs.is64Bit` defaults to `true` only so tests and callers can opt in explicitly.
- The pinned toolchain is Flutter 3.50.0 / Dart 3.14.x. CI uses Flutter 3.50.0. Local checks used Flutter 3.50.4.
- The basic detector in `platform/about_info.dart` reads the OS, numeric version and 64-bit ABI with `dart:io` and `dart:ffi`. It does not probe biometric hardware, so it leaves `hasBiometricHardware` null (unknown) and the runtime `LocalAuthBiometricAuthenticator.isAvailable()` probe decides. An explicit `false` from a future native detector returns `hardwareMissing`; an old or unsupported OS refuses biometrics before the probe. Web and Linux desktop report no supported OS and show the notice. A real-device detection run has not happened.

## Gate order

`OsSupportPolicy.check(device, feature)` checks in this order and returns the first limit. It returns `null` when the feature is available.

1. Unknown or unsupported platform → `unsupportedOperatingSystem`.
2. 32-bit device → `unsupportedArchitecture`.
3. Operating-system version below the floor → `operatingSystemTooOld`.
4. Biometric app lock with explicit biometric hardware `false` → `hardwareMissing`. A null (not probed) value lets the runtime biometric check decide.
5. Otherwise return `null` (available).

Version text such as `10.0.19045`, `15.0`, `v12` or `7` parses with `OsVersion.tryParse`. Labels such as `Windows 10` do not parse; the detector must extract a numeric version first. A `null` from `tryParse` must be shown as an unsupported-OS notice, never treated as supported.

## Graceful degradation matrix

Each runtime feature has one alternative when the gate refuses it. The UI uses `UnsupportedFeatureNotice` with a title, a plain message and an alternative label. The English helpers in `os_support.dart` stay pure Dart for parsers and tests. All gate notices, including settings profile, crash report, app lock, About and notification preferences, use the `os*` ARB keys in English and Urdu.

| Feature | Catalogue | Minimum requirement | Supported behaviour | Older or unsupported behaviour | Alternative |
|---|---|---|---|---|---|
| About, licence and system information | AP-04 | Supported OS | Show About dialog with version, build, channel, licence, trial state, device and workspace health, update status and policy links | No crash; show the same information through the best available static entry, or explain that About needs a newer OS | Open help/status page or contact support |
| Settings profile import and export | AP-06 | Supported OS | Export and import non-secret preferences, shortcuts and layouts | No crash; keep current settings | Set preferences manually |
| Opt-in crash reporting | AP-05 | Supported OS; crash reporting can stay off | Ask once for consent; send only after consent; keep a visible sent log and a local log | Local log only; nothing sent | Open the local diagnostic log |
| Deep links and file associations | AP-03 | Supported OS | Open the linked receipt, student or verification screen when the parser and route exist | No crash; explain that links are not available | Open the screen manually, or pick the backup file in the app |
| Notification preferences and permission rationale | AP-10 | Supported OS | Show a plain reason before asking for a permission; save each person's alert choices | No crash; the shell shows `UnsupportedFeatureNotice` instead of the preference dialog; alerts still show inside the app | Read notices in the in-app list |
| Biometric app lock and secure token storage | AP-07 | Supported OS plus biometric hardware | Biometric unlock with automatic lock; tokens only in OS secure storage | No crash; PIN and recovery-code unlock still apply | Use PIN or recovery code |

The current About dialog shows version, build, channel (`Not set` by default, override with `CAMPUSCORE_CHANNEL`), device, workspace sync status, trial state (`Not available` unless supplied by the caller), update status (`Not checked` unless supplied), support link and privacy policy (selectable when set from caller values or `CAMPUSCORE_SUPPORT_URL` / `CAMPUSCORE_PRIVACY_URL`), and buttons for the open-source licence page and **Copy system summary**. The copied summary contains only those display values and no tokens, identifiers or personal data; a confirmation or failure message is announced as a live region. Action buttons have at least a 48 px target.

Release and hardware controls do not use the runtime gate:

- **AP-01 signed installers:** build and signing pipeline control. Both build scripts run `release_gate.py --check-cert` and refuse an expired certificate or one that expires within 30 days. Local tests cover the gate with generated certificates; real signing certificate and native build runs are still open.
- **AP-02 clean uninstall:** installer and data-keep policy control. Data is kept by default. Data removal needs the typed phrase `REMOVE CAMPUSCORE DATA`, a new verified backup archive outside the data folder, and logs the choice (Windows registry; macOS JSONL registry log and defaults). The macOS script is tested locally; the Windows script is static-checked only.
- **AP-08 store listing and review readiness:** readiness pack in `infra/release/store_listing/` with English and Urdu listing text, newest-first version history, privacy-label inputs from the data map, synthetic-only screenshot and preview-video shot list, release-note template and Apple/Google review checklist. Real captures, store-console entry and real store review remain open.
- **AP-09 performance budgets:** measured on a 2 GB Android profile and an older school PC; no threshold is met or claimed yet.

## Current limits and next step

- The gate is wired into the About dialog, notification preference entry, settings-profile panel, crash-report panel and startup consent prompt, biometric app-lock controls and deep-link parser. Crash reporting on a limited OS keeps the local diagnostic log and sends nothing; the workspace also drops the crash transport and policy fetch on that device. Biometric refusal keeps PIN and recovery-code unlock. Deep-link parsing returns a safe notice on a limited OS.
- Deep-link parsing, in-app dispatch and desktop OS registration are wired. `openCampusCoreDeepLink` opens valid links through the router, so role and permission guards still apply, and tenant checks stay in the workspace repositories and server. Unknown or malformed links show a localized safe notice without echoing the input. `FeeCounterScreen`, `AcademicsScreen` and `PublicScreen` react to changed deep-link values while the route stays open, ignore stale verification responses, and keep a report-card verification result visible when the report list fails to load (local widget tests). The Windows MSIX manifest registers the `campuscore` protocol and Windows passes the link to `main` as a process argument. The macOS `Info.plist` registers the scheme and `AppDelegate.swift` forwards open URLs over the `app.campuscore/deep_links` method channel. These desktop paths have not run on a real Windows or macOS build; the Swift handler has not been compiled. Android and iOS runners are absent, so mobile OS registration and live dispatch stay unverified.
- `detectDeviceOs()` reads the platform, numeric version and 64-bit ABI. It does not probe biometric hardware. Unparseable version strings become 0.0.0 and show the too-old notice. No detector run on real target hardware has happened.
- Windows and macOS runners exist (`apps/campuscore/windows/`, `apps/campuscore/macos/`). Android and iOS runners are not present; native checks and permissions need a separate approved slice.
- All AP-11 gate notices, including About and notification preferences, now use l10n ARB keys in English and Urdu. A real-window and real-device check of the notice layout and RTL text is still open. Support and privacy URLs are copied as text; the default link launcher is injectable.
- `AP-04`, `AP-07` and `AP-10` are `done` on local test evidence. Real window, device, OS biometric prompt and screen-reader checks are still not run.
- `AP-11` remains `todo` until the notice is verified in a real window and on real devices. The per-feature gate wiring and CI matrix test are in place.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform lib/shell test/shell_test.dart
flutter test test/platform/os_support_test.dart test/platform/deep_link_test.dart test/platform/deep_link_dispatch_test.dart test/platform/about_dialog_test.dart
flutter test test/platform/settings_profile_panel_test.dart test/platform/crash_report_panel_test.dart test/platform/app_lock_test.dart
flutter test test/shell_test.dart
```
