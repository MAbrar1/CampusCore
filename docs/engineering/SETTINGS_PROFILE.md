# Settings profile import and export (AP-06, slice S4)

Status (2026-12-30): the platform format, file helpers, workspace store, preview flow and Settings panel exist. The panel is reachable inside the Settings route (`BrandingScreen` at `/settings`) and receives the workspace-backed store when a workspace is open. **AP-06 stays `todo`** because there is no native file picker and imported preferences are not applied to the running app theme or locale.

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
| `shortcuts` | `commandPalette`, `search`, `syncNow`, `openAbout`, `openSettings`, `newAdmission`, `collectFee`, `markAttendance` | Key chord 1-40 characters matching `^[A-Za-z0-9]+(?:[+-][A-Za-z0-9]+)*$`, for example `Ctrl+Shift+S` or `F1` |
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
- **Export**, which writes the current profile with `writeSettingsProfileFile`;
- **Preview import**, which reads the file and shows each `section.key: before -> after (kind)` change without saving;
- **Confirm import** and **Cancel**; only confirm saves. A file with no changes shows a message and no confirm button;
- safe errors that never echo imported values.

`BrandingScreen` passes a profile built from the current screen locale (`en` or `ur`) and theme brightness (`light` or `dark`). `main.dart` wraps `CampusCoreApp` in `SettingsProfileStoreScope`; `openWorkspaceServices` creates the `SettingsProfileStore` over `workspace_meta`. `SettingsProfilePanel` uses an explicit `store` first, then the scope store, so confirmed imports are saved in `workspace_meta` when a workspace is open. Tests inject fake file callbacks and a fake workspace store; production uses the real file helpers.

## Current limits and stop points

- No native file picker: the user types or pastes a path. Path handling uses `dart:io`.
- `BrandingScreen` itself does not hold a `SettingsProfileStore`; the store comes from `SettingsProfileStoreScope`. If no workspace is open (`store` is null), confirmed imports fall back to the panel session only.
- Imported preferences are stored or held in the panel but not applied to `CampusCoreApp` theme or locale yet; those are still constructor inputs.
- No l10n ARB entries; the panel uses English labels like the rest of `BrandingScreen`.
- No native plugin, platform channel, CI or real window review was added.
- Tests cover codec, allowlist rejection (including secret and school-data keys), limits, preview diffs, file round-trip, store read/save, preview without write, confirm import, Settings panel reachability, export, preview/confirm, cancel, invalid file errors, no-change preview, session fallback and workspace-store scope save through `workspace_meta`.
- Stop before wiring a native file picker or applying imported theme/locale if that exceeds the 5-file slice limit. `AP-06` stays `todo` until those gaps are closed and verified.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform lib/features/branding test/platform
flutter test test/platform/settings_profile_test.dart
flutter test test/platform/settings_profile_panel_test.dart
```
