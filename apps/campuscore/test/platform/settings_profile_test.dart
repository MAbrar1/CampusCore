import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/platform/settings_profile.dart';
import 'package:campuscore_app/platform/settings_profile_store.dart';
import 'package:flutter_test/flutter_test.dart';

const SettingsProfile _sample = SettingsProfile(
  preferences: <String, String>{
    'themeMode': 'dark',
    'locale': 'ur',
    'lowDataMode': 'true',
  },
  shortcuts: <String, String>{'syncNow': 'Ctrl+Shift+S', 'openAbout': 'F1'},
  layouts: <String, String>{'sidebarWidth': '280', 'tableRows': '25'},
);

Matcher _throwsProfile(String code) => throwsA(
  isA<SettingsProfileException>().having((error) => error.code, 'code', code),
);

String _rawProfile({
  Object? format = settingsProfileFormat,
  Object? version = settingsProfileVersion,
  Object? preferences = const <String, Object?>{},
  Object? shortcuts = const <String, Object?>{},
  Object? layouts = const <String, Object?>{},
  String extraKey = 'extraKey',
  Object? extraValue,
  bool includeExtra = false,
}) {
  final map = <String, Object?>{
    'format': format,
    'version': version,
    'preferences': preferences,
    'shortcuts': shortcuts,
    'layouts': layouts,
  };
  if (includeExtra) map[extraKey] = extraValue;
  return jsonEncode(map);
}

class _FakeMeta {
  final Map<String, String> rows = <String, String>{};
  final List<String> executed = <String>[];

  void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
    executed.add(sql);
    final key = parameters[0] as String;
    if (sql.contains('DELETE')) {
      rows.remove(key);
      return;
    }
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

void main() {
  group('settings profile codec', () {
    test('round-trips a valid profile with sorted keys and all sections', () {
      final encoded = encodeSettingsProfile(_sample);
      final decodedJson = jsonDecode(encoded) as Map<String, dynamic>;

      expect(decodedJson.keys.toList(), <String>[
        'format',
        'version',
        'preferences',
        'shortcuts',
        'layouts',
      ]);
      expect(decodedJson['format'], settingsProfileFormat);
      expect(decodedJson['version'], settingsProfileVersion);
      expect(
        (decodedJson['preferences'] as Map<String, dynamic>).keys.toList(),
        <String>['locale', 'lowDataMode', 'themeMode'],
      );
      expect(decodeSettingsProfile(encoded), _sample);
      expect(decodeSettingsProfile(encoded).hashCode, _sample.hashCode);
    });

    test('accepts empty sections', () {
      final empty = const SettingsProfile();
      final decoded = decodeSettingsProfile(encodeSettingsProfile(empty));
      expect(decoded, empty);
      expect(decoded.isEmpty, isTrue);
    });

    test('rejects malformed JSON, wrong shape and wrong version', () {
      expect(() => decodeSettingsProfile('{'), _throwsProfile('invalid_json'));
      expect(
        () => decodeSettingsProfile('[]'),
        _throwsProfile('invalid_shape'),
      );

      final missing = jsonEncode(<String, Object?>{
        'format': settingsProfileFormat,
        'version': settingsProfileVersion,
        'preferences': <String, Object?>{},
        'shortcuts': <String, Object?>{},
      });
      expect(
        () => decodeSettingsProfile(missing),
        _throwsProfile('invalid_shape'),
      );

      expect(
        () => decodeSettingsProfile(
          _rawProfile(includeExtra: true, extraValue: true),
        ),
        _throwsProfile('unknown_field'),
      );
      expect(
        () => decodeSettingsProfile(_rawProfile(format: 'other')),
        _throwsProfile('wrong_format'),
      );
      for (final version in <Object?>[0, 2, '1', true, null]) {
        expect(
          () => decodeSettingsProfile(_rawProfile(version: version)),
          _throwsProfile('unsupported_version'),
          reason: 'version $version',
        );
      }
    });

    test('rejects non-object sections and non-string values', () {
      expect(
        () => decodeSettingsProfile(_rawProfile(preferences: <Object?>[])),
        _throwsProfile('invalid_shape'),
      );
      expect(
        () => decodeSettingsProfile(
          _rawProfile(preferences: <String, Object?>{'themeMode': true}),
        ),
        _throwsProfile('invalid_value'),
      );
      expect(
        () => decodeSettingsProfile(
          _rawProfile(
            preferences: <String, Object?>{
              'themeMode': <String, Object?>{'value': 'dark'},
            },
          ),
        ),
        _throwsProfile('invalid_value'),
      );
    });

    test('rejects secrets and school data keys on import and export', () {
      for (final key in <String>[
        'password',
        'apiKey',
        'secret',
        'tenant.name',
        'student.name',
      ]) {
        final raw = _rawProfile(preferences: <String, Object?>{key: 'value'});
        expect(
          () => decodeSettingsProfile(raw),
          _throwsProfile('not_allowed'),
          reason: key,
        );
        expect(
          () => encodeSettingsProfile(
            SettingsProfile(preferences: <String, String>{key: 'value'}),
          ),
          _throwsProfile('not_allowed'),
          reason: key,
        );
      }

      expect(
        () => encodeSettingsProfile(
          const SettingsProfile(
            shortcuts: <String, String>{'password': 'Ctrl+P'},
          ),
        ),
        _throwsProfile('not_allowed'),
      );
      expect(
        () => encodeSettingsProfile(
          const SettingsProfile(
            shortcuts: <String, String>{'commandPalette': 'Ctrl+K'},
          ),
        ),
        _throwsProfile('not_allowed'),
      );
      expect(
        () => encodeSettingsProfile(
          const SettingsProfile(
            layouts: <String, String>{'studentName': 'Ali'},
          ),
        ),
        _throwsProfile('not_allowed'),
      );
    });

    test('rejects unsupported preference, shortcut and layout values', () {
      expect(
        () => encodeSettingsProfile(
          const SettingsProfile(
            preferences: <String, String>{'themeMode': 'purple'},
          ),
        ),
        _throwsProfile('invalid_value'),
      );
      expect(
        () => encodeSettingsProfile(
          const SettingsProfile(preferences: <String, String>{'locale': 'fr'}),
        ),
        _throwsProfile('invalid_value'),
      );
      for (final chord in <String>[
        'Ctrl+',
        'Ctrl++P',
        'Ctrl P',
        'student=Ali',
        'S',
        'Enter',
        'Ctrl+Shift+${'X' * 40}',
      ]) {
        expect(
          () => encodeSettingsProfile(
            SettingsProfile(shortcuts: <String, String>{'syncNow': chord}),
          ),
          _throwsProfile('invalid_value'),
          reason: chord,
        );
      }
      expect(
        () => encodeSettingsProfile(
          const SettingsProfile(
            layouts: <String, String>{'sidebarWidth': '199'},
          ),
        ),
        _throwsProfile('invalid_value'),
      );
      expect(
        () => encodeSettingsProfile(
          const SettingsProfile(layouts: <String, String>{'tableRows': '101'}),
        ),
        _throwsProfile('invalid_value'),
      );
      expect(
        () => encodeSettingsProfile(
          const SettingsProfile(layouts: <String, String>{'tableRows': 'many'}),
        ),
        _throwsProfile('invalid_value'),
      );
    });

    test('enforces size and entry limits', () {
      expect(
        () => decodeSettingsProfile('x' * (settingsProfileMaxBytes + 1)),
        _throwsProfile('too_large'),
      );
      final many = <String, String>{
        for (var i = 0; i <= settingsProfileMaxEntries; i++) 'key$i': 'value',
      };
      expect(
        () => encodeSettingsProfile(SettingsProfile(preferences: many)),
        _throwsProfile('too_many_entries'),
      );
    });
  });

  group('settings profile preview', () {
    test('reports added, changed and removed entries without writing', () {
      const current = SettingsProfile(
        preferences: <String, String>{'themeMode': 'light', 'locale': 'en'},
        shortcuts: <String, String>{'syncNow': 'Ctrl+S'},
        layouts: <String, String>{'sidebarWidth': '264'},
      );
      const incoming = SettingsProfile(
        preferences: <String, String>{
          'themeMode': 'dark',
          'locale': 'en',
          'lowDataMode': 'true',
        },
        shortcuts: <String, String>{'openAbout': 'F1'},
        layouts: <String, String>{'sidebarWidth': '264'},
      );
      final preview = previewSettingsProfileImport(
        current: current,
        incoming: incoming,
      );

      expect(preview.hasChanges, isTrue);
      expect(preview.changes.length, 4);
      final changes = <String, SettingsProfileChange>{
        for (final change in preview.changes)
          '${change.section}.${change.key}': change,
      };
      expect(
        changes['preferences.themeMode']?.kind,
        SettingsProfileChangeKind.changed,
      );
      expect(changes['preferences.themeMode']?.before, 'light');
      expect(changes['preferences.themeMode']?.after, 'dark');
      expect(
        changes['preferences.lowDataMode']?.kind,
        SettingsProfileChangeKind.added,
      );
      expect(
        changes['shortcuts.syncNow']?.kind,
        SettingsProfileChangeKind.removed,
      );
      expect(
        changes['shortcuts.openAbout']?.kind,
        SettingsProfileChangeKind.added,
      );
      expect(changes.containsKey('layouts.sidebarWidth'), isFalse);
    });

    test('reports no changes when the profiles match', () {
      final preview = previewSettingsProfileImport(
        current: _sample,
        incoming: _sample,
      );
      expect(preview.hasChanges, isFalse);
      expect(preview.changes, isEmpty);
    });

    test('validates both profiles before preview', () {
      expect(
        () => previewSettingsProfileImport(
          current: const SettingsProfile(
            preferences: <String, String>{'password': 'secret'},
          ),
          incoming: _sample,
        ),
        _throwsProfile('not_allowed'),
      );
    });
  });

  group('settings profile file', () {
    test('writes and reads the versioned JSON file', () async {
      final dir = await Directory.systemTemp.createTemp('cc-settings-profile-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/profile.json');

      await writeSettingsProfileFile(file, _sample);
      final raw = await readSettingsProfileFile(file);
      expect(raw.endsWith('\n'), isTrue);
      expect(decodeSettingsProfile(raw), _sample);
    });

    test('refuses a file above the size limit before reading it', () async {
      final dir = await Directory.systemTemp.createTemp('cc-settings-profile-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/large.json');
      await file.writeAsString('x' * (settingsProfileMaxBytes + 1));

      await expectLater(
        readSettingsProfileFile(file),
        throwsA(
          isA<SettingsProfileException>().having(
            (error) => error.code,
            'code',
            'too_large',
          ),
        ),
      );
    });
  });

  group('settings profile store', () {
    test('returns an empty profile when none is stored', () {
      final meta = _FakeMeta();
      final store = SettingsProfileStore(
        execute: meta.execute,
        select: meta.select,
      );
      expect(store.read(), const SettingsProfile());
      expect(meta.executed, isEmpty);
    });

    test('saves and reads the profile through workspace_meta', () {
      final meta = _FakeMeta();
      final store = SettingsProfileStore(
        execute: meta.execute,
        select: meta.select,
        clock: () => DateTime.utc(2026, 12, 30, 10),
      );
      store.save(_sample);

      expect(meta.executed.single, contains('workspace_meta'));
      expect(
        meta.rows[SettingsProfileStore.key],
        encodeSettingsProfile(_sample),
      );
      expect(meta.rows.containsKey(SettingsProfileStore.key), isTrue);
      expect(store.read(), _sample);
    });

    test('refuses to save an invalid or secret-bearing profile', () {
      final meta = _FakeMeta();
      final store = SettingsProfileStore(
        execute: meta.execute,
        select: meta.select,
      );
      expect(
        () => store.save(
          const SettingsProfile(
            preferences: <String, String>{'password': 'secret'},
          ),
        ),
        _throwsProfile('not_allowed'),
      );
      expect(meta.executed, isEmpty);
      expect(meta.rows, isEmpty);
    });

    test('preview does not write and confirm imports after preview', () {
      final meta = _FakeMeta();
      final store = SettingsProfileStore(
        execute: meta.execute,
        select: meta.select,
      );
      store.save(
        const SettingsProfile(
          preferences: <String, String>{'themeMode': 'light'},
        ),
      );
      meta.executed.clear();
      final raw = encodeSettingsProfile(_sample);

      final preview = store.previewImport(raw);
      expect(preview.incoming, _sample);
      expect(preview.hasChanges, isTrue);
      expect(meta.executed, isEmpty);
      expect(store.read().preferences['themeMode'], 'light');

      final imported = store.confirmImport(preview);
      expect(imported, _sample);
      expect(store.read(), _sample);
      expect(meta.executed, hasLength(1));
    });

    test('repeated save and confirmed import are idempotent', () {
      final meta = _FakeMeta();
      final store = SettingsProfileStore(
        execute: meta.execute,
        select: meta.select,
      );
      store.save(_sample);
      final first = meta.rows[SettingsProfileStore.key];
      store.save(_sample);
      expect(meta.rows[SettingsProfileStore.key], first);

      final preview = store.previewImport(encodeSettingsProfile(_sample));
      expect(preview.hasChanges, isFalse);
      store.confirmImport(preview);
      expect(meta.rows[SettingsProfileStore.key], first);
    });

    test('rejects invalid import text and corrupted stored data', () {
      final meta = _FakeMeta();
      final store = SettingsProfileStore(
        execute: meta.execute,
        select: meta.select,
      );
      expect(() => store.previewImport('{'), _throwsProfile('invalid_json'));
      expect(meta.executed, isEmpty);

      meta.rows[SettingsProfileStore.key] = 'not-json';
      expect(() => store.read(), _throwsProfile('invalid_json'));
      expect(
        () => store.previewImport(encodeSettingsProfile(_sample)),
        _throwsProfile('invalid_json'),
      );
    });
  });
}
