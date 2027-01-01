# Supported operating systems and graceful degradation (AP-11)

Status (2027-01-01): policy floors, capability gate, the OS-gated About dialog, the AP-07 app lock and the AP-10 notification preference centre are wired into the app. The About dialog runs `PlatformFeature.about` and shows `UnsupportedFeatureNotice` on a limited device. About shows live trial state, update status, workspace health and support/privacy values, and copies a safe system summary. **AP-11 stays `todo`** because the gate is applied to About and notification preferences only; settings profile, crash reporting, deep links and app lock still need their own gate checks and a CI matrix. **AP-04/AP-07/AP-10 are `done`** on local test evidence; real window, device and screen-reader checks remain unverified. This document and `apps/campuscore/lib/platform/*.dart` must stay in sync.

These floors are **toolchain floors, not a product-approved commitment**. The product spec confirms Windows 10/11 x64 first. The other floors are the minimums of the pinned Flutter 3.50 toolchain. Product must confirm or raise them before release; the code and tests must change together if a floor changes.

## Supported client targets

| Platform | Oldest supported | Basis for this floor | Target shape | Runner in repo |
|---|---|---|---|---|
| Windows | Windows 10/11 x64, version 10.0 or newer, 64-bit | `PRODUCT_SPEC.md`: CampusCore Desktop is Windows 10/11 x64 first; compatibility row says Windows 10/11 x64 | Desktop | `apps/campuscore/windows/` exists |
| macOS | macOS 12.0 or newer, 64-bit | Flutter 3.50 app template uses `MACOSX_DEPLOYMENT_TARGET = 12.0` | Signed and notarised desktop app (planned) | Not present |
| Android | Android 7.0 or newer, API level 24 | Flutter 3.50 default Android `minSdkVersion = 24` | Phone and tablet | Not present |
| iOS | iOS 15.0 or newer | Flutter 3.50 app template uses `IPHONEOS_DEPLOYMENT_TARGET = 15.0` | iPhone and iPad | Not present |
| Linux desktop, web and other platforms | Not supported client targets | Product spec lists Windows, Android and iOS clients; the Linux Edge Node is a headless service, not this app | None | Not present |

Notes:

- Windows 11 reports its version as `10.0.x`. The floor `10.0` therefore covers both Windows 10 and Windows 11.
- 32-bit devices are refused by the gate. The future native detector must report the real architecture; `DeviceOs.is64Bit` defaults to `true` only so tests and callers can opt in explicitly.
- The pinned toolchain is Flutter 3.50.0 / Dart 3.14.x. CI uses Flutter 3.50.0. Local checks used Flutter 3.50.4.
- The basic detector in `platform/about_info.dart` reads the OS, numeric version and 64-bit ABI with `dart:io` and `dart:ffi`. It does not probe biometric hardware; app lock therefore reports `hardwareMissing` until a native check lands. Web and Linux desktop report no supported OS and show the notice. A real-device detection run has not happened.

## Gate order

`OsSupportPolicy.check(device, feature)` checks in this order and returns the first limit. It returns `null` when the feature is available.

1. Unknown or unsupported platform → `unsupportedOperatingSystem`.
2. 32-bit device → `unsupportedArchitecture`.
3. Operating-system version below the floor → `operatingSystemTooOld`.
4. Biometric app lock without biometric hardware → `hardwareMissing`.
5. Otherwise return `null` (available).

Version text such as `10.0.19045`, `15.0`, `v12` or `7` parses with `OsVersion.tryParse`. Labels such as `Windows 10` do not parse; the future detector must extract a numeric version first. A `null` from `tryParse` must be shown as an unsupported-OS notice, never treated as supported.

## Graceful degradation matrix

Each runtime feature has one alternative when the gate refuses it. The UI uses `UnsupportedFeatureNotice` with a title, a plain message and an alternative label. Only the About entry is wired so far; it passes English and Urdu strings inline. Moving those strings to l10n is a later slice.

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

- **AP-01 signed installers:** build and signing pipeline control.
- **AP-02 clean uninstall:** installer and data-keep policy control.
- **AP-08 store listing and review readiness:** release evidence and checklists.
- **AP-09 performance budgets:** measured on a 2 GB Android profile and an older school PC; no threshold is met or claimed yet.

## Current limits and next step

- The gate is wired into the About dialog and the notification preference entry. Settings profile, crash reporting, deep links and app lock still need their own gate checks and degradation paths.
- `detectDeviceOs()` reads the platform, numeric version and 64-bit ABI. It does not probe biometric hardware. Unparseable version strings become 0.0.0 and show the too-old notice. No detector run on real target hardware has happened.
- No Android, iOS or macOS runner exists. Native checks and permissions need a separate approved slice.
- The About dialog and notice use inline English and Urdu strings; no l10n ARB entries exist yet. Support and privacy URLs are copied as text; the default link launcher is injectable.
- `AP-04`, `AP-07` and `AP-10` are `done` on local test evidence. Real window, device, OS biometric prompt and screen-reader checks are still not run.
- `AP-11` remains `todo` until every runtime feature uses the gate, the gate matrix is covered in CI, and the notice is verified in a real window.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform lib/shell test/shell_test.dart
flutter test test/platform/os_support_test.dart
flutter test test/shell_test.dart
```
