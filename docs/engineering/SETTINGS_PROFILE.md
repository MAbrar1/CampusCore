# Settings profile import and export (AP-06, slice S4)

Status (2026-12-30): the platform format, file helpers, workspace store, preview flow and tests exist. **AP-06 stays `todo`** because the Settings screen entry, file picker and applying imported preferences to the running app are not wired yet.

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

## Current limits and stop points

- No Settings screen button, file picker or route is wired. `BrandingScreen` at `/settings` is unchanged.
- No l10n ARB entries; any later UI supplies English and Urdu strings.
- Imported preferences are stored but not applied to `CampusCoreApp` theme or locale yet; those are still constructor inputs.
- No native plugin, platform channel, CI or device test was added.
- Tests cover codec, allowlist rejection (including secret and school-data keys), limits, preview diffs, file round-trip, store read/save, preview without write and confirm import.
- Stop before wiring UI if this exceeds the 5-file slice limit. `AP-06` stays `todo` until the user-facing flow is reachable and verified.

## Verification

```bash
cd apps/campuscore
flutter analyze lib/platform test/platform
flutter test test/platform/settings_profile_test.dart
```
