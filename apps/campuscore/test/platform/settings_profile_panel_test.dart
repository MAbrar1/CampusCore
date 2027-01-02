import 'package:campuscore_app/features/branding/branding_repository.dart';
import 'package:campuscore_app/features/branding/branding_screen.dart';
import 'package:campuscore_app/platform/os_support.dart';
import 'package:campuscore_app/platform/settings_profile.dart';
import 'package:campuscore_app/platform/settings_profile_panel.dart';
import 'package:campuscore_app/platform/settings_profile_store.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const SettingsProfile _initial = SettingsProfile(
  preferences: <String, String>{'themeMode': 'light', 'locale': 'en'},
);

const SettingsProfile _incoming = SettingsProfile(
  preferences: <String, String>{
    'themeMode': 'dark',
    'locale': 'en',
    'lowDataMode': 'true',
  },
  shortcuts: <String, String>{'syncNow': 'Ctrl+Shift+S'},
  layouts: <String, String>{'sidebarWidth': '280'},
);

class _FakeMeta {
  final Map<String, String> rows = <String, String>{};
  final List<String> executed = <String>[];

  void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
    executed.add(sql);
    final key = parameters[0] as String;
    rows[key] = parameters[1] as String;
  }

  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> parameters = const <Object?>[],
  ]) {
    final key = parameters.first as String;
    final value = rows[key];
    if (value == null) return const <Map<String, Object?>>[];
    return <Map<String, Object?>>[
      <String, Object?>{'key': key, 'value': value},
    ];
  }
}

class _FakeFiles {
  final Map<String, String> contents = <String, String>{};

  Future<String> read(String path) async {
    final raw = contents[path];
    if (raw == null) throw StateError('missing fake file');
    return raw;
  }

  Future<void> write(String path, SettingsProfile profile) async {
    contents[path] = encodeSettingsProfile(profile);
  }
}

Future<void> _pumpPanel(
  WidgetTester tester, {
  SettingsProfileStore? store,
  SettingsProfileStore? scopeStore,
  SettingsProfile initialProfile = const SettingsProfile(),
  required String path,
  required _FakeFiles files,
}) async {
  tester.view.physicalSize = const Size(1000, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final app = MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: SettingsProfilePanel(
          store: store,
          initialProfile: initialProfile,
          initialFilePath: path,
          readFile: files.read,
          writeFile: files.write,
        ),
      ),
    ),
  );
  await tester.pumpWidget(
    scopeStore == null
        ? app
        : SettingsProfileStoreScope(store: scopeStore, child: app),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Settings screen shows the settings profile panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: BrandingScreen(repository: UnavailableBrandingRepository()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-profile-panel')), findsOneWidget);
    expect(find.byKey(const Key('settings-profile-export')), findsOneWidget);
    expect(
      find.byKey(const Key('settings-profile-import-preview')),
      findsOneWidget,
    );
  });

  testWidgets('exports the current profile to the chosen path', (tester) async {
    const path = '/tmp/profile.json';
    final files = _FakeFiles();
    await _pumpPanel(
      tester,
      initialProfile: _initial,
      path: path,
      files: files,
    );

    await tester.tap(find.byKey(const Key('settings-profile-export')));
    await tester.pumpAndSettle();

    expect(decodeSettingsProfile(files.contents[path]!), _initial);
    expect(find.byKey(const Key('settings-profile-message')), findsOneWidget);
    expect(find.byKey(const Key('settings-profile-error')), findsNothing);
  });

  testWidgets('unreadable stored settings fall back to defaults with an error', (
    tester,
  ) async {
    const path = '/tmp/profile.json';
    final files = _FakeFiles();
    final store = SettingsProfileStore(
      execute: (String sql, [List<Object?> parameters = const <Object?>[]]) {},
      select: (String sql, [List<Object?> parameters = const <Object?>[]]) =>
          throw StateError('meta read failed'),
    );
    await _pumpPanel(
      tester,
      store: store,
      initialProfile: _initial,
      path: path,
      files: files,
    );

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('settings-profile-error')), findsOneWidget);
    expect(find.textContaining('Defaults are used'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-profile-export')));
    await tester.pumpAndSettle();
    expect(decodeSettingsProfile(files.contents[path]!), _initial);
  });

  testWidgets('preview shows changes and confirm saves to the store', (
    tester,
  ) async {
    const path = '/tmp/incoming.json';
    final files = _FakeFiles()
      ..contents[path] = encodeSettingsProfile(_incoming);
    final meta = _FakeMeta();
    final store = SettingsProfileStore(
      execute: meta.execute,
      select: meta.select,
    );
    store.save(_initial);
    meta.executed.clear();

    await _pumpPanel(tester, store: store, path: path, files: files);
    await tester.tap(find.byKey(const Key('settings-profile-import-preview')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-profile-change-0')), findsOneWidget);
    expect(find.byKey(const Key('settings-profile-confirm')), findsOneWidget);
    expect(find.byKey(const Key('settings-profile-cancel')), findsOneWidget);
    expect(meta.executed, isEmpty);
    expect(store.read(), _initial);

    await tester.tap(find.byKey(const Key('settings-profile-confirm')));
    await tester.pumpAndSettle();

    expect(meta.executed, hasLength(1));
    expect(store.read(), _incoming);
    expect(find.byKey(const Key('settings-profile-confirm')), findsNothing);
    expect(find.byKey(const Key('settings-profile-message')), findsOneWidget);
  });

  testWidgets('cancelling the preview leaves the store unchanged', (
    tester,
  ) async {
    const path = '/tmp/incoming.json';
    final files = _FakeFiles()
      ..contents[path] = encodeSettingsProfile(_incoming);
    final meta = _FakeMeta();
    final store = SettingsProfileStore(
      execute: meta.execute,
      select: meta.select,
    );
    store.save(_initial);
    meta.executed.clear();

    await _pumpPanel(tester, store: store, path: path, files: files);
    await tester.tap(find.byKey(const Key('settings-profile-import-preview')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-profile-cancel')));
    await tester.pumpAndSettle();

    expect(meta.executed, isEmpty);
    expect(store.read(), _initial);
    expect(find.byKey(const Key('settings-profile-confirm')), findsNothing);
    expect(find.text('Import cancelled.'), findsOneWidget);
  });

  testWidgets('invalid import file shows an error and no confirm button', (
    tester,
  ) async {
    const path = '/tmp/bad.json';
    final files = _FakeFiles()
      ..contents[path] =
          '{"format":"campuscore.settings-profile","version":1,'
          '"preferences":{"password":"hunter2"},"shortcuts":{},"layouts":{}}';
    final meta = _FakeMeta();
    final store = SettingsProfileStore(
      execute: meta.execute,
      select: meta.select,
    );

    await _pumpPanel(tester, store: store, path: path, files: files);
    await tester.tap(find.byKey(const Key('settings-profile-import-preview')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-profile-error')), findsOneWidget);
    expect(find.textContaining('not allowed'), findsOneWidget);
    expect(find.textContaining('hunter2'), findsNothing);
    expect(find.byKey(const Key('settings-profile-confirm')), findsNothing);
    expect(meta.executed, isEmpty);
  });

  testWidgets('reports no changes when the imported profile matches', (
    tester,
  ) async {
    const path = '/tmp/same.json';
    final files = _FakeFiles()
      ..contents[path] = encodeSettingsProfile(_initial);

    await _pumpPanel(
      tester,
      initialProfile: _initial,
      path: path,
      files: files,
    );
    await tester.tap(find.byKey(const Key('settings-profile-import-preview')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('settings-profile-no-changes')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('settings-profile-confirm')), findsNothing);
    expect(find.byKey(const Key('settings-profile-cancel')), findsOneWidget);
  });

  testWidgets(
    'workspace store scope saves a confirmed import to workspace_meta',
    (tester) async {
      const path = '/tmp/incoming.json';
      final files = _FakeFiles()
        ..contents[path] = encodeSettingsProfile(_incoming);
      final meta = _FakeMeta();
      final store = SettingsProfileStore(
        execute: meta.execute,
        select: meta.select,
      );
      store.save(_initial);
      meta.executed.clear();

      await _pumpPanel(tester, scopeStore: store, path: path, files: files);
      await tester.tap(
        find.byKey(const Key('settings-profile-import-preview')),
      );
      await tester.pumpAndSettle();
      expect(meta.executed, isEmpty);

      await tester.tap(find.byKey(const Key('settings-profile-confirm')));
      await tester.pumpAndSettle();

      expect(meta.executed, hasLength(1));
      expect(meta.executed.single, contains('workspace_meta'));
      expect(store.read(), _incoming);
    },
  );

  testWidgets('without a store, confirm updates the session and export', (
    tester,
  ) async {
    const incomingPath = '/tmp/incoming.json';
    const exportPath = '/tmp/exported.json';
    final files = _FakeFiles()
      ..contents[incomingPath] = encodeSettingsProfile(_incoming);

    await _pumpPanel(
      tester,
      initialProfile: _initial,
      path: incomingPath,
      files: files,
    );
    await tester.tap(find.byKey(const Key('settings-profile-import-preview')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-profile-confirm')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('settings-profile-path')),
      exportPath,
    );
    await tester.tap(find.byKey(const Key('settings-profile-export')));
    await tester.pumpAndSettle();

    expect(decodeSettingsProfile(files.contents[exportPath]!), _incoming);
  });

  testWidgets('Urdu locale renders right-to-left labels and 44 px actions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ur'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SettingsProfilePanel(
              initialFilePath: '/tmp/profile.json',
              readFile: (_) async => throw StateError('not read'),
              writeFile: (_, _) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ترتیبات پروفائل'), findsOneWidget);
    expect(find.text('برآمد کریں'), findsOneWidget);
    expect(
      Directionality.of(
        tester.element(find.byKey(const Key('settings-profile-card'))),
      ),
      TextDirection.rtl,
    );
    for (final key in const [
      'settings-profile-browse',
      'settings-profile-export',
      'settings-profile-import-preview',
    ]) {
      expect(
        tester.getSize(find.byKey(Key(key))).height,
        greaterThanOrEqualTo(44),
        reason: key,
      );
    }
  });

  testWidgets('limited OS replaces the settings profile panel with a notice', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: BrandingScreen(
            repository: UnavailableBrandingRepository(),
            deviceOs: DeviceOs(
              os: SupportedOs.windows,
              version: OsVersion(6, 3),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-profile-notice')), findsOneWidget);
    expect(find.byKey(const Key('settings-profile-export')), findsNothing);
    expect(
      find.textContaining('Set preferences manually'),
      findsOneWidget,
    );
    // The branding studio itself still works on the limited OS.
    expect(find.byKey(const Key('brand-primary-color')), findsOneWidget);
  });

  testWidgets('limited OS notice is shown in Urdu', (tester) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('ur'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: BrandingScreen(
            repository: UnavailableBrandingRepository(),
            deviceOs: DeviceOs(
              os: SupportedOs.windows,
              version: OsVersion(6, 3),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-profile-notice')), findsOneWidget);
    expect(find.text('ترتیبات پروفائل دستیاب نہیں'), findsOneWidget);
    expect(
      find.textContaining('ترجیحات دستی طور پر مقرر کریں'),
      findsOneWidget,
    );
    expect(find.text('Settings profile is not available'), findsNothing);
  });
}
