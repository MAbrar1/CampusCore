# Settings profile import and export (AP-06, slice S4)

Status (2027-01-02): the platform format, file helpers, workspace store, preview flow, Settings panel, native file picker with in-app fallback and application of theme, locale, sidebar width, table rows, shortcuts and low-data startup behavior exist. The panel is reachable inside the Settings route (`BrandingScreen` at `/settings`) and receives the workspace-backed store when a workspace is open. **AP-06 stays `todo`** only for the universal definition-of-done evidence still missing (real-window/restart/native-dialog/screen-reader checks); the earlier unapplied-preference gap and permission-denied test gap are closed. A storage read failure now falls back to defaults in the controller, the workspace startup bootstrap and the panel; the panel keeps `initialProfile` and shows a localized error.

## Format (version 1)

Exported files are UTF-8 JSON with sorted keys and a trailing newline. All five top-level fields are required; unknown fields are refused.

```json
{
  "format": "campuscore.settings-profile",
  "version": 1,
  "preferences": {
    "locale": "en",
    "lowDataMode": "false",
    "themeMode": "dark"
  },
  "shortcuts": {
    "openAbout": "F1",
    "syncNow": "Ctrl+Shift+S"
  },
  "layouts": {
    "sidebarWidth": "280",
    "tableRows": "25"
  }
}
```

## Strict allowlist

The format is an allowlist, not a copy of app storage. Any other key is refused on both export and import, so passwords, tokens, keys and school or student data cannot pass through it.

| Section | Allowed keys | Allowed values |
|---|---|---|
| `preferences` | `themeMode` | `system`, `light`, `dark` |
| `preferences` | `locale` | `en`, `ur` |
| `preferences` | `lowDataMode` | `true`, `false` |
| `shortcuts` | `search`, `syncNow`, `openAbout`, `openSettings`, `newAdmission`, `collectFee`, `markAttendance` | Key chord 1-40 characters matching `^[A-Za-z0-9]+(?:[+-][A-Za-z0-9]+)*$`, for example `Ctrl+Shift+S` or `F1`. A chord without a modifier must be `F1`-`F12`; a bare letter, digit or navigation key is refused so typing in a field is never captured. |
| `layouts` | `sidebarWidth` | Integer 200-400 |
| `layouts` | `tableRows` | Integer 10-100 |

Other limits:

- Maximum file size: 64 KiB. The file reader checks the size before reading.
- Maximum entries per section: 64.
- Values must be strings; nested objects, lists, numbers and booleans are refused.
- Error messages name only allowlisted keys and never echo imported values.
- The stored profile uses `workspace_meta` key `settings.profile`.

## Preview before import

1. Read the file text with `readSettingsProfileFile` (or from another source).
2. Call `SettingsProfileStore.previewImport(raw)`. It decodes, validates and compares the incoming profile with the stored one. It does not write.
3. Show `preview.changes` to the user. Each change has a section, key, kind (`added`, `changed`, `removed`), before value and after value.
4. Only after confirmation call `SettingsProfileStore.confirmImport(preview)`. It saves `preview.incoming` and returns it.
5. Cancel leaves the stored profile unchanged.

Export uses `encodeSettingsProfile` and `writeSettingsProfileFile(file, profile)`.

## Settings panel (wiring slice)

`SettingsProfilePanel` is embedded at the bottom of `BrandingScreen` on the `/settings` route. It provides:

- a file path field, prefilled with `campuscore-settings-profile.json` in the user home folder or system temp folder when no home is set;
- **Browse**, which opens the platform file dialog for `.json` files and writes the chosen path into the field; the in-app folder browser is the fallback when the platform dialog fails;
- **Export**, which writes the current profile with `writeSettingsProfileFile`;
- **Preview import**, which reads the file and shows each `section.key: before -> after (kind)` change without saving;
- **Confirm import** and **Cancel**; only confirm saves. A file with no changes shows a message and no confirm button;
- safe errors that never echo imported values.

`BrandingScreen` passes a profile built from the current screen locale (`en` or `ur`) and theme brightness (`light` or `dark`). `main.dart` wraps `CampusCoreApp` in `SettingsProfileStoreScope`; `openWorkspaceServices` creates the `SettingsProfileStore` over `workspace_meta`. `SettingsProfilePanel` uses an explicit `store` first, then the scope store, so confirmed imports are saved in `workspace_meta` when a workspace is open. When `workspace_meta` has no saved profile, the panel uses `initialProfile` as the export and preview baseline (`SettingsProfileStore.readOr`), so a fresh workspace exports its current locale and theme instead of an empty profile. `previewImport(raw, current: ...)` compares against the profile shown in the panel. Tests inject fake file callbacks, a fake picker and a fake workspace store; production uses the real file helpers and platform dialog.

## Native file picker and in-app fallback

The **Browse** button first calls the platform file dialog through `file_selector` (`openFile` with a `.json` filter). A cancelled dialog leaves the path unchanged. If the platform dialog throws (for example, the plugin is unavailable), the panel opens the in-app folder browser. It starts in the folder of the current path field, lists subfolders and `.json` files (hidden entries skipped), supports **Up** and **Cancel**, and puts the selected file path into the path field. Listing errors show "Could not open this folder." The native picker and the lister are injectable for widget tests; production uses `file_selector` and `Directory.list` from `dart:io`. Export still uses the path field and the file helper; there is no native save dialog.

## Applying preferences to the running app

`SettingsProfileController` in `settings_profile_store.dart` reads the stored profile once at startup and exposes `themeMode`, `locale`, `lowDataMode`, `sidebarWidth`, `tableRows` and `shortcuts`. `main.dart` creates one controller per start and passes it to `SettingsProfileStoreScope`. `CampusCoreApp` reads the controller from the scope and uses its values for `MaterialApp.router.themeMode` and `locale`, falling back to the constructor `themeMode` and `localeOverride` when the profile does not set a valid value. Confirming an import in `SettingsProfilePanel` calls `controller.apply(imported)`, so the applied values change without a restart, including in the session fallback when no workspace is open. Corrupted stored data keeps defaults and records a safe `loadError` message.

- **Theme and locale** apply at once through `MaterialApp.router`.
- **Sidebar width** (`layouts.sidebarWidth`, 200-400) changes the desktop sidebar and drawer width at once; the 900-1023 px icon rail keeps its compact width.
- **Shortcuts** (`shortcuts`) bind in the shell with `CallbackShortcuts`. Supported key tokens are letters, digits, `F1`-`F12`, `Space`, `Enter`, `Escape`, `Tab`, `Backspace`, `Delete`, arrow keys, `Home`, `End`, `PageUp` and `PageDown`; modifiers are `Ctrl`/`Control`, `Shift`, `Alt`/`Option` and `Meta`/`Cmd`/`Command`/`Super`. A chord without a modifier must be an `F1`-`F12` key; bare letters, digits and named keys are ignored by the parser and refused by profile validation so a global shortcut never captures typing in a text field. Bound actions with real destinations are `openAbout`, `openSettings`, `newAdmission`, `collectFee`, `markAttendance`, `search` and `syncNow`. An unknown token or duplicate chord is ignored, and the first action in that fixed order wins a shared chord.
- **Low-data mode** (`preferences.lowDataMode`) is read when the workspace opens. When true, startup background student pulls and the background brand refresh are skipped. A change takes effect for those pulls on the next start.
- **Table rows** (`layouts.tableRows`, 10-100) limits the rows shown in the Copilot answer table at once; when rows are hidden, the existing "Showing the first rows only." note appears. A confirmed import changes the limit without a restart.
- **`commandPalette`** was removed from the allowed shortcut actions because no command-palette screen exists. A profile that still names it is rejected as `not_allowed`.

## Current limits and stop points

- The native dialog depends on the `file_selector` platform plugin. When it fails, the in-app browser is the fallback. The path field still accepts a typed or pasted path.
- `BrandingScreen` itself does not hold a `SettingsProfileStore`; the store comes from `SettingsProfileStoreScope`.
- Low-data mode applies to startup student and brand pulls after a restart; changing it does not cancel pulls already running.
- `layouts.tableRows` applies to the Copilot answer table; other screens with lists do not use it yet. A profile with `commandPalette` in `shortcuts` is now refused.
- Panel, picker and error strings use English and Urdu ARB entries (`app_en.arb` / `app_ur.arb`) with right-to-left layout; action buttons have at least a 48 px minimum target, errors and notices use live regions, and section titles are marked as headers.
- No CI, real window review, native dialog run on a desktop target or real screen-reader pass was done locally.
- A storage read failure (`workspace_meta` missing or throwing) now falls back to defaults instead of failing app startup or the settings build. `SettingsProfileController` keeps a safe `loadError`; `SettingsProfilePanel` catches any store read failure, keeps `initialProfile` as the export/preview baseline and shows the localized `settingsProfileStoredReadError`; `_readSettingsProfile` in `workspace_sync_bootstrap.dart` catches any read failure and returns defaults.
- Tests cover codec, allowlist rejection (including secret and school-data keys), limits, preview diffs, file round-trip, store read/save, preview without write, confirm import, Settings panel reachability, export, preview/confirm, cancel, invalid file errors, no-change preview, session fallback, workspace-store scope save through `workspace_meta`, controller preference mapping and corrupt data, app theme/locale apply at startup and after confirm, fresh-workspace export and preview baseline, panel unreadable-store fallback with localized error, native picker result, cancel and fallback, in-app picker browse/up/select, picker listing error, and Urdu right-to-left layout with 44 px minimum action height.
- Stop before verifying a real window and restart flow and a real device screen-reader pass. `AP-06` stays `todo` for those universal definition-of-done checks; the earlier shortcut, table-row, l10n and accessibility gaps are closed.

## AP-06 universal definition of done review (2027-01-01)

Catalogue row: `AP-06`, offline tier T1. Local evidence is labelled **VERIFIED (executed locally)**, **STATIC (read, not run)** or **N/A** with a reason. `AP-06` stays `todo` in `FEATURE_CATALOGUE.csv`.

| DoD item | Label | Evidence and remaining gap |
|---|---|---|
| 1. Catalogue ID and module acceptance pack scenarios | VERIFIED (local) | AP-06 is covered by the settings-profile codec, store, panel, picker, controller and shell-shortcut tests. The AP module acceptance pack has no settings-profile-only scenario; its nearest scenario #4 (old-OS notice) is covered locally by the limited-OS notice test in `settings_profile_panel_test.dart`. Scenarios #1/#2/#3/#5 belong to installer, uninstall, 2 GB cold start and crash reporting. |
| 2. Server permission allowed/denied, tenant and branch | N/A (server/local-only) / VERIFIED (local route guard) | AP-06 has no server route, server table or branch data. The profile is stored only in the local workspace `workspace_meta`; the `/settings` route is guarded by `settingsWrite`, covered by an executed permission-denied test in `shell_test.dart` (role without `settingsWrite` sees a lock and the role that would grant it). No server permission or tenant/branch test applies. |
| 3. Offline tier and idempotent replay (T1) | VERIFIED (local) | The profile is read and saved with no network. `settings_profile_test.dart` covers store read/save/preview without write/confirm import and the new repeated-save and confirmed-import idempotency test (same stored value, no-change preview); a read failure keeps defaults with a safe error. Not run: a real desktop restart with the encrypted workspace for low-data startup behavior. |
| 4. Sensitive classes use append-only or review-item conflict handling | N/A (reason) | The strict allowlist excludes passwords, tokens, keys and school or student data; the remaining theme/locale/layout/shortcut preferences are non-sensitive local values where last-write-wins is acceptable. No review-item conflict class exists. |
| 5. Audit event for state changes | N/A (reason) | Importing or applying a profile changes only reversible device-local preferences, creates no server or shared record and carries no school identity. No audit rule is defined for this local preference; no audit event is written. |
| 6. Loading, empty, error, offline and permission-denied states | PARTIAL (local) | The panel has busy/disabled, empty/no-change, error and preview/cancel states; picker listing errors, corrupted profile errors and an unreadable store fallback (defaults kept, localized error shown) are tested. Offline is N/A because profile files and storage are local. Permission-denied relies on the `/settings` route guard (`settingsWrite`), covered by an executed test in `shell_test.dart`; no dedicated panel denied state exists. Real-window states are not run. |
| 7. English and Urdu strings, RTL, no hard-coded school identity | VERIFIED (local UI) / NOT RUN real window | Panel, picker and error strings are ARB entries with an Urdu RTL test; the allowlist and tests refuse school/student keys, and the panel shows no hard-coded school identity. Not run: real-window RTL/layout review. |
| 8. Accessibility (targets, focus, contrast, screen-reader labels) | PARTIAL (local) | Action targets are at least 44/48 px, notices use live regions and section titles are headers, covered by widget tests. Missing: real screen-reader pass, real focus-visible, 4.5:1 contrast and 200% text-scaling review. |
| 9. No PII beyond the minimum in logs, analytics or notifications | VERIFIED (local) | The allowlist rejects secret, password, token, tenant, school and student keys on export and import; validation errors name only allowed keys and never echo imported values; preview displays only allowlisted profile values; no analytics or notification payload includes profile data. |
| 10. Migration forward-only, reversible path, tested empty and populated | N/A (DB migration) / VERIFIED (format version) | No database migration or server table is added; the JSON lives under existing `workspace_meta` key `settings.profile` and is versioned (`version: 1`). Tests reject wrong, missing and non-string versions; there is no version-0 data and no version-2 yet. |
| 11. Overlay controls listed (ten universal plus module row) | VERIFIED (docs) | Table below lists each control and the AP module row; gaps are marked. |
| 12. Documentation and catalogue status updated in the same change | VERIFIED (docs) / catalogue unchanged | This document, `PROGRESS.md` and `VERIFICATION.md` are updated. The catalogue row stays `todo` because the missing evidence below is not yet executed. |

### Overlay mapping (ten universal controls and AP module row)

| Control | Applies? | Evidence and gap |
|---|---|---|
| 1. Tenant and branch boundary | N/A | No tenant or branch record is created or changed; the profile is inside the local workspace database and the allowlist rejects tenant/school identifiers. |
| 2. Role and entitlement | Partial | `/settings` requires `settingsWrite`; an executed permission-denied test in `shell_test.dart` shows the lock and the role that would grant it. Limited OS hides export/import behind the `UnsupportedFeatureNotice` gate with a local test. |
| 3. Offline and sync | Applies (T1) | Local-only store, no network or outbox; offline read/save and idempotent repeated save/import are tested locally. No server sync exists to conflict. |
| 4. Audit and traceability | N/A (reason) | Device-local, reversible preference change with no shared record or school data; no audit rule or audit event. |
| 5. Privacy and consent | Applies | Strict allowlist and non-echoing errors keep secrets, PII and school data out of exported/imported files; tests cover secret and school/student keys. |
| 6. Responsive and accessible UI | Partial | English/Urdu ARB, RTL widget test, 48 px targets, live regions and headers are local-tested. Missing real-window 200% scaling/focus/contrast review and real screen-reader pass. |
| 7. Data correctness | Applies | Theme/locale are typed mappings; sidebar width 200-400 and table rows 10-100 are range-checked integers; no money or date arithmetic. |
| 8. Resilience | Applies | File size is checked before reading (64 KiB), codec limits entries/bytes, malformed/unknown/version data is refused, native picker has an in-app folder fallback and corrupt or failing storage falls back to defaults without stopping startup. |
| 9. Observability | N/A (reason) | A local preference import has safe local error text and no telemetry, logs or metrics; no operational metric is defined for this non-critical local flow. |
| 10. Verification | Applies | Codec, preview, file round-trip, store, panel, picker, shortcut safety, controller/startup and idempotent save/import tests run locally; real desktop/restart/window/screen-reader checks are not run. |
| AP — App Craft and Distribution | Partial (module-wide) | AP-06 contributes portable, versioned settings and localized accessible controls. Signed installers/store builds, update channels with rollback, clean uninstall, onboarding, About/licence and crash reporting belong to AP-01/AP-02/AP-04/AP-05/AP-08 and remain open; they are not AP-06 evidence. |

### Exact evidence still missing for AP-06

1. Real Windows/macOS desktop run of the native `file_selector` dialog, export, preview/confirm import and cancel on real files, plus a restart of the app with the encrypted workspace to verify low-data startup behavior and the real unreadable-store fallback (local tests use fake file/store callbacks).
2. Real-window visual review of English and Urdu RTL layout, focus visibility, 4.5:1 contrast and 200% text scaling on Windows/macOS, and a real device screen-reader pass.
3. Module-level AP distribution evidence (signed installers, store builds, update channels/rollback, clean uninstall) stays with AP-01/AP-02/AP-08 and is not covered by AP-06.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform lib/features/branding test/platform
flutter test test/platform/settings_profile_test.dart
flutter test test/platform/settings_profile_panel_test.dart
flutter test test/platform/settings_profile_apply_test.dart
```

Verified on 2026-12-31 (Flutter 3.50.4 / Dart 3.14.4): `flutter test test/platform/settings_profile_apply_test.dart test/platform/settings_profile_panel_test.dart test/platform/settings_profile_test.dart` **36 pass** (11 apply/picker, 8 panel, 17 codec); `flutter analyze lib/platform test/platform` clean. Earlier combined branding and localization run passed 41 tests. Not run locally: full Flutter suite, CI, real window review, or a real native dialog on Windows.

Verified after applying sidebar width, shortcuts and low-data mode (Flutter 3.50.4 / Dart 3.14.4): `flutter test test/platform/settings_profile_shortcuts_test.dart test/platform/settings_profile_apply_test.dart` **13 pass** (2 shortcut parser/shell apply, 11 apply/picker); `flutter analyze` on the changed files clean. Not run locally: full Flutter suite, CI, a real window, or a real low-data restart.

Verified after removing `commandPalette` and applying `tableRows` (Flutter 3.50.4 / Dart 3.14.4): settings suite **38 pass** (17 codec, 11 apply/picker, 8 panel, 2 shortcuts); `flutter test test/copilot/copilot_test.dart` **9 pass** including the live `tableRows` limit; `flutter analyze` on the five changed Dart files clean. Not run locally: full Flutter suite, CI, a real window or a real low-data restart.

Verified after panel localisation and accessibility (Flutter 3.50.4 / Dart 3.14.4): ARB parity **2 pass**; settings suite **39 pass** (panel **9**, adding an Urdu RTL and 44 px action test); shell plus platform suite **164 pass**; targeted `flutter analyze` clean. Not run locally: CI, real window, native dialog or real screen-reader pass.

Verified after local suggestions (2027-01-01): the executed `/settings` permission-denied route test (`shell_test.dart`, "a denied route names the role that would grant it") passed in the full campuscore suite (**860 pass**). AP-06 remains `todo` only for the real desktop/native-dialog/restart and real-window/screen-reader evidence listed above.

Verified after storage-failure hardening (2027-01-02, Flutter 3.50.0 / Dart 3.14.0): `flutter analyze` clean for l10n, Super Admin and campuscore; `test/platform/settings_profile_panel_test.dart` **12 pass**, including a new test where the workspace store select throws, the panel shows the localized error, keeps `initialProfile` for export and does not throw; focused crash/academics/fees/defaulter/public/settings suite **114 pass**; l10n ARB parity **2 pass**. Not run after this change: full campuscore Flutter suite, CI, real Windows/macOS native dialog, encrypted-workspace restart, real window/RTL/focus/contrast/200% scaling or real screen-reader pass.
