import 'dart:convert';
import 'dart:io';

/// Versioned, non-secret settings profile format for AP-06.
///
/// The format is a strict allowlist: unknown top-level fields, unknown keys and
/// unsupported values are refused. Passwords, keys and school data therefore
/// cannot be exported or imported through this format.
const String settingsProfileFormat = 'campuscore.settings-profile';
const int settingsProfileVersion = 1;
const int settingsProfileMaxBytes = 64 * 1024;
const int settingsProfileMaxEntries = 64;

/// Allowed preference keys and their exact string values.
const Map<String, Set<String>> settingsProfilePreferenceValues =
    <String, Set<String>>{
      'themeMode': <String>{'system', 'light', 'dark'},
      'locale': <String>{'en', 'ur'},
      'lowDataMode': <String>{'true', 'false'},
    };

/// Allowed shortcut action names. The key chord is checked separately.
const Set<String> settingsProfileShortcutActions = <String>{
  'search',
  'syncNow',
  'openAbout',
  'openSettings',
  'newAdmission',
  'collectFee',
  'markAttendance',
};

/// Allowed layout keys and inclusive integer ranges.
const Map<String, (int, int)> settingsProfileLayoutRanges =
    <String, (int, int)>{'sidebarWidth': (200, 400), 'tableRows': (10, 100)};

final RegExp _shortcutChord = RegExp(r'^[A-Za-z0-9]+(?:[+-][A-Za-z0-9]+)*$');

/// Thrown when a settings profile fails validation or parsing.
class SettingsProfileException implements Exception {
  const SettingsProfileException(this.code, this.message);

  /// Stable short code for tests and UI messages.
  final String code;

  /// Plain description that never contains imported values.
  final String message;

  @override
  String toString() => 'SettingsProfileException($code): $message';
}

/// Non-secret preferences, shortcuts and layouts that can move between devices.
class SettingsProfile {
  const SettingsProfile({
    this.preferences = const <String, String>{},
    this.shortcuts = const <String, String>{},
    this.layouts = const <String, String>{},
  });

  final Map<String, String> preferences;
  final Map<String, String> shortcuts;
  final Map<String, String> layouts;

  bool get isEmpty =>
      preferences.isEmpty && shortcuts.isEmpty && layouts.isEmpty;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SettingsProfile &&
          _mapsEqual(preferences, other.preferences) &&
          _mapsEqual(shortcuts, other.shortcuts) &&
          _mapsEqual(layouts, other.layouts);

  @override
  int get hashCode => Object.hash(
    _mapHash(preferences),
    _mapHash(shortcuts),
    _mapHash(layouts),
  );
}

enum SettingsProfileChangeKind { added, changed, removed }

/// One difference between the current profile and an imported profile.
class SettingsProfileChange {
  const SettingsProfileChange({
    required this.section,
    required this.key,
    required this.kind,
    this.before,
    this.after,
  });

  final String section;
  final String key;
  final SettingsProfileChangeKind kind;
  final String? before;
  final String? after;
}

/// Result of comparing an incoming profile with the current one. It does not
/// write anything; the caller shows the changes before confirmation.
class SettingsProfilePreview {
  const SettingsProfilePreview({required this.incoming, required this.changes});

  final SettingsProfile incoming;
  final List<SettingsProfileChange> changes;

  bool get hasChanges => changes.isNotEmpty;
}

/// Checks every key and value against the allowlist.
void validateSettingsProfile(SettingsProfile profile) {
  _validateSection(profile.preferences, 'preferences', (key, value) {
    final allowed = settingsProfilePreferenceValues[key];
    if (allowed == null) {
      throw const SettingsProfileException(
        'not_allowed',
        'preferences contains a key that is not allowed',
      );
    }
    if (!allowed.contains(value)) {
      throw SettingsProfileException(
        'invalid_value',
        'preference "$key" has an unsupported value',
      );
    }
  });

  _validateSection(profile.shortcuts, 'shortcuts', (action, chord) {
    if (!settingsProfileShortcutActions.contains(action)) {
      throw const SettingsProfileException(
        'not_allowed',
        'shortcuts contains an action that is not allowed',
      );
    }
    if (chord.length > 40 || !_shortcutChord.hasMatch(chord)) {
      throw SettingsProfileException(
        'invalid_value',
        'shortcut "$action" has an unsupported key chord',
      );
    }
    // A global shortcut without a modifier must be a function key. A bare
    // letter, digit or navigation key would capture typing in text fields.
    final parts = chord.split('+');
    if (parts.length == 1 &&
        !RegExp(r'^[Ff]([1-9]|1[0-2])$').hasMatch(chord)) {
      throw SettingsProfileException(
        'invalid_value',
        'shortcut "$action" needs a modifier or an F1-F12 key',
      );
    }
  });

  _validateSection(profile.layouts, 'layouts', (key, value) {
    final range = settingsProfileLayoutRanges[key];
    if (range == null) {
      throw const SettingsProfileException(
        'not_allowed',
        'layouts contains a key that is not allowed',
      );
    }
    final number = int.tryParse(value);
    if (number == null || number < range.$1 || number > range.$2) {
      throw SettingsProfileException(
        'invalid_value',
        'layout "$key" must be between ${range.$1} and ${range.$2}',
      );
    }
  });
}

void _validateSection(
  Map<String, String> values,
  String section,
  void Function(String key, String value) validate,
) {
  if (values.length > settingsProfileMaxEntries) {
    throw SettingsProfileException(
      'too_many_entries',
      '$section has too many entries',
    );
  }
  for (final entry in values.entries) {
    validate(entry.key, entry.value);
  }
}

/// Serializes a valid profile to deterministic JSON with sorted keys.
String encodeSettingsProfile(SettingsProfile profile) {
  validateSettingsProfile(profile);
  final encoded = jsonEncode(<String, Object?>{
    'format': settingsProfileFormat,
    'version': settingsProfileVersion,
    'preferences': _sortedMap(profile.preferences),
    'shortcuts': _sortedMap(profile.shortcuts),
    'layouts': _sortedMap(profile.layouts),
  });
  if (utf8.encode(encoded).length > settingsProfileMaxBytes) {
    throw const SettingsProfileException(
      'too_large',
      'settings profile is too large',
    );
  }
  return encoded;
}

/// Parses and validates a versioned profile JSON string.
SettingsProfile decodeSettingsProfile(String raw) {
  if (utf8.encode(raw).length > settingsProfileMaxBytes) {
    throw const SettingsProfileException(
      'too_large',
      'settings profile is too large',
    );
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    throw const SettingsProfileException(
      'invalid_json',
      'settings profile is not valid JSON',
    );
  }
  if (decoded is! Map<String, dynamic>) {
    throw const SettingsProfileException(
      'invalid_shape',
      'settings profile must be a JSON object',
    );
  }
  final map = decoded;
  const required = <String>{
    'format',
    'version',
    'preferences',
    'shortcuts',
    'layouts',
  };
  for (final key in map.keys) {
    if (!required.contains(key)) {
      throw const SettingsProfileException(
        'unknown_field',
        'settings profile has an unknown top-level field',
      );
    }
  }
  for (final key in required) {
    if (!map.containsKey(key)) {
      throw const SettingsProfileException(
        'invalid_shape',
        'settings profile is missing a required field',
      );
    }
  }
  if (map['format'] != settingsProfileFormat) {
    throw const SettingsProfileException(
      'wrong_format',
      'settings profile format is not supported',
    );
  }
  final version = map['version'];
  if (version is! int || version != settingsProfileVersion) {
    throw const SettingsProfileException(
      'unsupported_version',
      'settings profile version is not supported',
    );
  }

  final profile = SettingsProfile(
    preferences: _readSection(map['preferences']),
    shortcuts: _readSection(map['shortcuts']),
    layouts: _readSection(map['layouts']),
  );
  validateSettingsProfile(profile);
  return profile;
}

Map<String, String> _readSection(Object? raw) {
  if (raw is! Map<String, dynamic>) {
    throw const SettingsProfileException(
      'invalid_shape',
      'settings profile section must be a JSON object',
    );
  }
  final result = <String, String>{};
  for (final entry in raw.entries) {
    final value = entry.value;
    if (value is! String) {
      throw const SettingsProfileException(
        'invalid_value',
        'settings profile values must be strings',
      );
    }
    result[entry.key] = value;
  }
  return result;
}

/// Compares [incoming] with [current] without writing anything.
SettingsProfilePreview previewSettingsProfileImport({
  required SettingsProfile current,
  required SettingsProfile incoming,
}) {
  validateSettingsProfile(current);
  validateSettingsProfile(incoming);
  final changes = <SettingsProfileChange>[];
  void diff(
    String section,
    Map<String, String> before,
    Map<String, String> after,
  ) {
    final keys = <String>{...before.keys, ...after.keys}.toList()..sort();
    for (final key in keys) {
      final oldValue = before[key];
      final newValue = after[key];
      if (oldValue == newValue) continue;
      final kind = oldValue == null
          ? SettingsProfileChangeKind.added
          : newValue == null
          ? SettingsProfileChangeKind.removed
          : SettingsProfileChangeKind.changed;
      changes.add(
        SettingsProfileChange(
          section: section,
          key: key,
          kind: kind,
          before: oldValue,
          after: newValue,
        ),
      );
    }
  }

  diff('preferences', current.preferences, incoming.preferences);
  diff('shortcuts', current.shortcuts, incoming.shortcuts);
  diff('layouts', current.layouts, incoming.layouts);
  return SettingsProfilePreview(incoming: incoming, changes: changes);
}

/// Writes the validated profile to [file] as UTF-8 JSON with a trailing newline.
Future<void> writeSettingsProfileFile(
  File file,
  SettingsProfile profile,
) async {
  final encoded = encodeSettingsProfile(profile);
  await file.writeAsString('$encoded\n', flush: true);
}

/// Reads raw profile JSON from [file]. Decode it with [decodeSettingsProfile]
/// or pass the text to the store's preview step.
Future<String> readSettingsProfileFile(File file) async {
  final length = await file.length();
  if (length > settingsProfileMaxBytes) {
    throw const SettingsProfileException(
      'too_large',
      'settings profile is too large',
    );
  }
  return file.readAsString();
}

Map<String, String> _sortedMap(Map<String, String> input) {
  final keys = input.keys.toList()..sort();
  return <String, String>{for (final key in keys) key: input[key]!};
}

bool _mapsEqual(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (b[entry.key] != entry.value) return false;
  }
  return true;
}

int _mapHash(Map<String, String> map) {
  final entries =
      map.entries.map((entry) => '${entry.key}=${entry.value}').toList()
        ..sort();
  return Object.hashAll(entries);
}
