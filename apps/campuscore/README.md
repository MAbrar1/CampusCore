# CampusCore app

The Flutter client for CampusCore v9. It targets Windows and macOS desktop and
contains the role-aware shell, offline workspace, sync, fee counter, student,
attendance, teacher, parent, gate, ID Studio, branding and admissions features.
Linux desktop is not a supported client; the Linux Edge Node is a separate
headless service. Android and iOS runners are not present yet.

## Development

Use the repository-pinned Flutter 3.50.0 SDK. Do not lower package versions to
run on an older SDK.

```bash
flutter pub get
flutter test --concurrency=1
flutter analyze
```

See `docs/engineering/VERIFICATION.md` for the current verified test results and
known platform limits. See `docs/architecture/ROLES_AND_PERMISSIONS.md` for the
role and permission model used by the shell routes.

## Structure

- `lib/app.dart` and `lib/main.dart`: app entry and dependency wiring.
- `lib/shell/`: routing, navigation and permission guards.
- `lib/features/`: feature modules such as admissions, fees, students, attendance,
  teacher, parent, gate, branding, idstudio and setup.
- `test/`: widget, repository and golden tests for the app.
