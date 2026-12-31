# Settings profile import and export (AP-06, slice S4)

Status (2026-12-31): the platform format, file helpers, workspace store, preview flow, Settings panel, native file picker with in-app fallback and theme/locale application exist. The panel is reachable inside the Settings route (`BrandingScreen` at `/settings`) and receives the workspace-backed store when a workspace is open. **AP-06 stays `todo`** because shortcut, layout and low-data preferences are stored but not applied to the running app yet.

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
| `shortcuts` | `search`, `syncNow`, `openAbout`, `openSettings`, `newAdmission`, `collectFee`, `markAttendance` | Key chord 1-40 characters matching `^[A-Za-z0-9]+(?:[+-][A-Za-z0-9]+)*$`, for example `Ctrl+Shift+S` or `F1` |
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
- **Shortcuts** (`shortcuts`) bind in the shell with `CallbackShortcuts`. Supported key tokens are letters, digits, `F1`-`F12`, `Space`, `Enter`, `Escape`, `Tab`, `Backspace`, `Delete`, arrow keys, `Home`, `End`, `PageUp` and `PageDown`; modifiers are `Ctrl`/`Control`, `Shift`, `Alt`/`Option` and `Meta`/`Cmd`/`Command`/`Super`. Bound actions with real destinations are `openAbout`, `openSettings`, `newAdmission`, `collectFee`, `markAttendance`, `search` and `syncNow`. An unknown token or duplicate chord is ignored, and the first action in that fixed order wins a shared chord.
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
- Tests cover codec, allowlist rejection (including secret and school-data keys), limits, preview diffs, file round-trip, store read/save, preview without write, confirm import, Settings panel reachability, export, preview/confirm, cancel, invalid file errors, no-change preview, session fallback, workspace-store scope save through `workspace_meta`, controller preference mapping and corrupt data, app theme/locale apply at startup and after confirm, fresh-workspace export and preview baseline, native picker result, cancel and fallback, in-app picker browse/up/select, picker listing error, and Urdu right-to-left layout with 44 px minimum action height.
- Stop before verifying a real window and restart flow and a real device screen-reader pass. `AP-06` stays `todo` for those universal definition-of-done checks; the earlier shortcut, table-row, l10n and accessibility gaps are closed.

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
