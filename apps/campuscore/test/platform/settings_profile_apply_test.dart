import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/platform/settings_profile.dart';
import 'package:campuscore_app/platform/settings_profile_panel.dart';
import 'package:campuscore_app/platform/settings_profile_store.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const SettingsProfile _initial = SettingsProfile(
  preferences: <String, String>{'themeMode': 'light', 'locale': 'en'},
);

const SettingsProfile _darkUrdu = SettingsProfile(
  preferences: <String, String>{
    'themeMode': 'dark',
    'locale': 'ur',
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

SettingsProfileStore _store(_FakeMeta meta) =>
    SettingsProfileStore(execute: meta.execute, select: meta.select);

void main() {
  group('settings profile controller', () {
    test('maps stored theme and locale preferences', () {
      final meta = _FakeMeta();
      final store = _store(meta)..save(_darkUrdu);
      final controller = SettingsProfileController(store: store);

      expect(controller.profile, _darkUrdu);
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.locale, const Locale('ur'));
      expect(controller.loadError, isNull);
      expect(settingsProfileThemeMode('light'), ThemeMode.light);
      expect(settingsProfileThemeMode('system'), ThemeMode.system);
      expect(settingsProfileThemeMode('purple'), isNull);
      expect(settingsProfileLocale('en'), const Locale('en'));
      expect(settingsProfileLocale('fr'), isNull);
    });

    test('corrupted stored preferences keep defaults and a safe error', () {
      final meta = _FakeMeta();
      meta.rows[SettingsProfileStore.key] = 'not-json';
      final controller = SettingsProfileController(store: _store(meta));

      expect(controller.profile, const SettingsProfile());
      expect(controller.themeMode, isNull);
      expect(controller.locale, isNull);
      expect(controller.loadError, isNotNull);
    });

    test('a storage failure keeps defaults and records a safe error', () {
      List<Map<String, Object?>> failSelect(
        String sql, [
        List<Object?> parameters = const <Object?>[],
      ]) => throw StateError('local read failed');
      final controller = SettingsProfileController(
        store: SettingsProfileStore(
          execute: _FakeMeta().execute,
          select: failSelect,
        ),
      );

      expect(controller.profile, const SettingsProfile());
      expect(controller.themeMode, isNull);
      expect(controller.locale, isNull);
      expect(controller.loadError, isNotNull);
    });

    test('apply notifies listeners only when the profile changes', () {
      final meta = _FakeMeta();
      final controller = SettingsProfileController(store: _store(meta));
      var notifications = 0;
      controller.addListener(() => notifications++);

      controller.apply(_darkUrdu);
      controller.apply(_darkUrdu);

      expect(notifications, 1);
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.locale, const Locale('ur'));
    });
  });

  group('settings profile app application', () {
    testWidgets(
      'app applies stored theme and locale at startup and on change',
      (tester) async {
        final meta = _FakeMeta();
        final store = _store(meta)..save(_darkUrdu);
        final controller = SettingsProfileController(store: store);
        await tester.pumpWidget(
          SettingsProfileStoreScope(
            store: store,
            controller: controller,
            child: const CampusCoreApp(localeOverride: Locale('en')),
          ),
        );
        await tester.pumpAndSettle();

        var context = tester.element(find.byType(Scaffold).first);
        expect(Directionality.of(context), TextDirection.rtl);
        expect(Theme.of(context).brightness, Brightness.dark);

        controller.apply(_initial);
        await tester.pumpAndSettle();

        context = tester.element(find.byType(Scaffold).first);
        expect(Directionality.of(context), TextDirection.ltr);
        expect(Theme.of(context).brightness, Brightness.light);
      },
    );

    testWidgets('panel confirm applies imported theme and locale', (
      tester,
    ) async {
      const path = '/tmp/incoming.json';
      final files = _FakeFiles()
        ..contents[path] = encodeSettingsProfile(_darkUrdu);
      final meta = _FakeMeta();
      final store = _store(meta)..save(_initial);
      final controller = SettingsProfileController(store: store);
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        SettingsProfileStoreScope(
          store: store,
          controller: controller,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SettingsProfilePanel(
                  initialFilePath: path,
                  readFile: files.read,
                  writeFile: files.write,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('settings-profile-import-preview')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings-profile-confirm')));
      await tester.pumpAndSettle();

      expect(controller.profile, _darkUrdu);
      expect(controller.themeMode, ThemeMode.dark);
      expect(controller.locale, const Locale('ur'));
      expect(store.read(), _darkUrdu);
    });
  });

  group('settings profile file picker', () {
    testWidgets('picker browses folders and selects a json file to import', (
      tester,
    ) async {
      final dirs = <String, List<SettingsProfileFileEntry>>{
        '/profiles': const <SettingsProfileFileEntry>[
          SettingsProfileFileEntry(
            name: 'sub',
            path: '/profiles/sub',
            isDirectory: true,
          ),
          SettingsProfileFileEntry(
            name: 'profile.json',
            path: '/profiles/profile.json',
            isDirectory: false,
          ),
        ],
        '/profiles/sub': const <SettingsProfileFileEntry>[
          SettingsProfileFileEntry(
            name: 'nested.json',
            path: '/profiles/sub/nested.json',
            isDirectory: false,
          ),
        ],
        '/': const <SettingsProfileFileEntry>[
          SettingsProfileFileEntry(
            name: 'profiles',
            path: '/profiles',
            isDirectory: true,
          ),
        ],
      };
      final files = _FakeFiles()
        ..contents['/profiles/profile.json'] = encodeSettingsProfile(_darkUrdu);
      final meta = _FakeMeta();
      final store = _store(meta)..save(_initial);
      final controller = SettingsProfileController(store: store);
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        SettingsProfileStoreScope(
          store: store,
          controller: controller,
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SettingsProfilePanel(
                  initialFilePath: '/profiles/current.json',
                  readFile: files.read,
                  writeFile: files.write,
                  pickFile: () async => throw StateError('no platform plugin'),
                  listDirectory: (path) async =>
                      dirs[path] ?? const <SettingsProfileFileEntry>[],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings-profile-browse')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings-profile-picker-dialog')),
        findsOneWidget,
      );
      expect(find.text('sub'), findsOneWidget);
      expect(find.text('profile.json'), findsOneWidget);

      await tester.tap(find.text('sub'));
      await tester.pumpAndSettle();
      expect(find.text('nested.json'), findsOneWidget);
      expect(find.text('profile.json'), findsNothing);

      await tester.tap(find.byKey(const Key('settings-profile-picker-up')));
      await tester.pumpAndSettle();
      expect(find.text('profile.json'), findsOneWidget);

      await tester.tap(find.text('profile.json'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings-profile-picker-dialog')),
        findsNothing,
      );
      final pathField = tester.widget<TextField>(
        find.byKey(const Key('settings-profile-path')),
      );
      expect(pathField.controller?.text, '/profiles/profile.json');

      await tester.tap(
        find.byKey(const Key('settings-profile-import-preview')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings-profile-confirm')));
      await tester.pumpAndSettle();
      expect(store.read(), _darkUrdu);
      expect(controller.profile, _darkUrdu);
    });

    testWidgets('fresh workspace export uses the current profile as baseline', (
      tester,
    ) async {
      const exportPath = '/tmp/export.json';
      const importPath = '/tmp/import.json';
      final files = _FakeFiles()
        ..contents[importPath] = encodeSettingsProfile(_darkUrdu);
      final meta = _FakeMeta();
      final store = _store(meta);
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        SettingsProfileStoreScope(
          store: store,
          controller: SettingsProfileController(store: store),
          child: MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SettingsProfilePanel(
                  initialProfile: _initial,
                  initialFilePath: exportPath,
                  readFile: files.read,
                  writeFile: files.write,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings-profile-export')));
      await tester.pumpAndSettle();
      expect(decodeSettingsProfile(files.contents[exportPath]!), _initial);

      await tester.enterText(
        find.byKey(const Key('settings-profile-path')),
        importPath,
      );
      await tester.tap(
        find.byKey(const Key('settings-profile-import-preview')),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('preferences.themeMode: light -> dark (changed)'),
        findsOneWidget,
      );
    });

    testWidgets('native picker result fills the path without in-app dialog', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SettingsProfilePanel(
                initialFilePath: '/old/file.json',
                readFile: _FakeFiles().read,
                writeFile: _FakeFiles().write,
                pickFile: () async => '/picked/native.json',
                listDirectory: (path) async => throw StateError('unused'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings-profile-browse')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings-profile-picker-dialog')),
        findsNothing,
      );
      final pathField = tester.widget<TextField>(
        find.byKey(const Key('settings-profile-path')),
      );
      expect(pathField.controller?.text, '/picked/native.json');
    });

    testWidgets('native picker cancel leaves the path unchanged', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SettingsProfilePanel(
                initialFilePath: '/old/file.json',
                readFile: _FakeFiles().read,
                writeFile: _FakeFiles().write,
                pickFile: () async => null,
                listDirectory: (path) async => throw StateError('unused'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings-profile-browse')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings-profile-picker-dialog')),
        findsNothing,
      );
      final pathField = tester.widget<TextField>(
        find.byKey(const Key('settings-profile-path')),
      );
      expect(pathField.controller?.text, '/old/file.json');
    });

    testWidgets('native picker failure falls back to the in-app picker', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SettingsProfilePanel(
                initialFilePath: '/profiles/current.json',
                readFile: _FakeFiles().read,
                writeFile: _FakeFiles().write,
                pickFile: () async => throw StateError('no platform plugin'),
                listDirectory: (path) async => const <SettingsProfileFileEntry>[
                  SettingsProfileFileEntry(
                    name: 'fallback.json',
                    path: '/profiles/fallback.json',
                    isDirectory: false,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings-profile-browse')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings-profile-picker-dialog')),
        findsOneWidget,
      );
      expect(find.text('fallback.json'), findsOneWidget);
    });

    testWidgets('picker shows a safe error when a folder cannot be listed', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SettingsProfilePanel(
                initialFilePath: '/missing/profile.json',
                readFile: _FakeFiles().read,
                writeFile: _FakeFiles().write,
                pickFile: () async => throw StateError('no platform plugin'),
                listDirectory: (path) async => throw StateError('denied'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('settings-profile-browse')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings-profile-picker-error')),
        findsOneWidget,
      );
      expect(find.text('Could not open this folder.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings-profile-picker-cancel')));
      await tester.pumpAndSettle();
      final pathField = tester.widget<TextField>(
        find.byKey(const Key('settings-profile-path')),
      );
      expect(pathField.controller?.text, '/missing/profile.json');
    });
  });
}
