# Supported operating systems and graceful degradation (AP-11)

Status (2026-12-30): policy floors and capability gate drafted. The gate is not wired into the app shell yet, so **AP-11 stays `todo`**. This document and `apps/campuscore/lib/platform/os_support.dart` must stay in sync.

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

## Gate order

`OsSupportPolicy.check(device, feature)` checks in this order and returns the first limit. It returns `null` when the feature is available.

1. Unknown or unsupported platform → `unsupportedOperatingSystem`.
2. 32-bit device → `unsupportedArchitecture`.
3. Operating-system version below the floor → `operatingSystemTooOld`.
4. Biometric app lock without biometric hardware → `hardwareMissing`.
5. Otherwise return `null` (available).

Version text such as `10.0.19045`, `15.0`, `v12` or `7` parses with `OsVersion.tryParse`. Labels such as `Windows 10` do not parse; the future detector must extract a numeric version first. A `null` from `tryParse` must be shown as an unsupported-OS notice, never treated as supported.

## Graceful degradation matrix

Each runtime feature has one alternative when the gate refuses it. The UI uses `UnsupportedFeatureNotice` with a title, a plain message and an alternative label. The caller supplies English or Urdu strings from l10n in a later slice.

| Feature | Catalogue | Minimum requirement | Supported behaviour | Older or unsupported behaviour | Alternative |
|---|---|---|---|---|---|
| About, licence and system information | AP-04 | Supported OS | Show About dialog with version, build, channel, licence, trial state, device and workspace health, update status and policy links | No crash; show the same information through the best available static entry, or explain that About needs a newer OS | Open help/status page or contact support |
| Settings profile import and export | AP-06 | Supported OS | Export and import non-secret preferences, shortcuts and layouts | No crash; keep current settings | Set preferences manually |
| Opt-in crash reporting | AP-05 | Supported OS; crash reporting can stay off | Ask once for consent; send only after consent; keep a visible sent log and a local log | Local log only; nothing sent | Open the local diagnostic log |
| Deep links and file associations | AP-03 | Supported OS | Open the linked receipt, student or verification screen when the parser and route exist | No crash; explain that links are not available | Open the screen manually, or pick the backup file in the app |
| Notification preferences and permission rationale | AP-10 | Supported OS | Show a plain reason before asking for a permission; save each person's alert choices | No crash; show alerts inside the app only | Read notices in the in-app list |
| Biometric app lock and secure token storage | AP-07 | Supported OS plus biometric hardware | Biometric unlock with automatic lock; tokens only in OS secure storage | No crash; PIN and recovery-code unlock still apply | Use PIN or recovery code |

Release and hardware controls do not use the runtime gate:

- **AP-01 signed installers:** build and signing pipeline control.
- **AP-02 clean uninstall:** installer and data-keep policy control.
- **AP-08 store listing and review readiness:** release evidence and checklists.
- **AP-09 performance budgets:** measured on a 2 GB Android profile and an older school PC; no threshold is met or claimed yet.

## Current limits and next step

- The gate is not wired into routing, shell or settings yet.
- No runtime OS detector exists. A later slice supplies the real platform, numeric OS version, architecture and biometric availability.
- No Android, iOS or macOS runner exists. Native checks and permissions need a separate approved slice.
- Strings are passed into the notice widget; no l10n ARB entries exist yet.
- `AP-11` remains `todo` until the notice is wired into a reachable screen and the behaviour is verified.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform test/platform
flutter test test/platform/os_support_test.dart
```
