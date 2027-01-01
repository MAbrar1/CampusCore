import 'dart:ui' show Locale;

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:material_ui/material_ui.dart' show ThemeMode;

import 'settings_profile.dart';

/// Reads and writes the local settings profile in `workspace_meta`.
///
/// The stored value is the versioned, allowlisted JSON from
/// `settings_profile.dart`. It contains no passwords, keys or school data.
/// Import is a two-step flow: [previewImport] parses and compares without
/// writing; [confirmImport] writes only after the caller has shown the preview.
class SettingsProfileStore {
  SettingsProfileStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  }) : _execute = execute,
       _select = select,
       _clock = clock ?? DateTime.now;

  static const String key = 'settings.profile';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  /// Returns the stored profile, or an empty profile when none is saved.
  SettingsProfile read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return const SettingsProfile();
    final raw = '${rows.first['value'] ?? ''}';
    if (raw.trim().isEmpty) return const SettingsProfile();
    return decodeSettingsProfile(raw);
  }

  /// Returns the stored profile, or [fallback] when no profile is saved yet.
  /// Corrupted stored data still throws [SettingsProfileException].
  SettingsProfile readOr(SettingsProfile fallback) {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return fallback;
    final raw = '${rows.first['value'] ?? ''}';
    if (raw.trim().isEmpty) return fallback;
    return decodeSettingsProfile(raw);
  }

  /// Validates and saves [profile]. Invalid or sensitive values are refused
  /// before any SQL runs.
  void save(SettingsProfile profile) {
    final encoded = encodeSettingsProfile(profile);
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[key, encoded, _clock().toUtc().toIso8601String()],
    );
  }

  /// Parses [raw] and compares it with [current], or with the stored profile
  /// when [current] is null. Does not write.
  SettingsProfilePreview previewImport(String raw, {SettingsProfile? current}) {
    final incoming = decodeSettingsProfile(raw);
    return previewSettingsProfileImport(
      current: current ?? read(),
      incoming: incoming,
    );
  }

  /// Saves [preview.incoming] after the caller has shown [preview].
  SettingsProfile confirmImport(SettingsProfilePreview preview) {
    save(preview.incoming);
    return preview.incoming;
  }
}

/// Maps the stored `themeMode` preference to a theme mode, or null when the
/// profile does not set a valid value.
ThemeMode? settingsProfileThemeMode(String? value) => switch (value) {
  'light' => ThemeMode.light,
  'dark' => ThemeMode.dark,
  'system' => ThemeMode.system,
  _ => null,
};

/// Maps the stored `locale` preference to a supported app locale, or null when
/// the profile does not set a valid value.
Locale? settingsProfileLocale(String? value) => switch (value) {
  'en' => const Locale('en'),
  'ur' => const Locale('ur'),
  _ => null,
};

/// Holds the active settings profile for the running app.
///
/// The controller reads `workspace_meta` once at startup through the optional
/// [store]. Confirming an import in the Settings panel calls [apply], so theme
/// and locale preferences change without a restart.
class SettingsProfileController extends ChangeNotifier {
  SettingsProfileController({
    SettingsProfileStore? store,
    SettingsProfile? initial,
  }) : _store = store,
       _profile = initial ?? const SettingsProfile() {
    _load();
  }

  final SettingsProfileStore? _store;
  SettingsProfile _profile;
  String? _loadError;

  SettingsProfileStore? get store => _store;
  SettingsProfile get profile => _profile;

  /// Safe message when the stored profile could not be read, else null.
  String? get loadError => _loadError;

  /// Stored theme preference, or null when the profile does not set one.
  ThemeMode? get themeMode =>
      settingsProfileThemeMode(_profile.preferences['themeMode']);

  /// Stored locale preference, or null when the profile does not set one.
  Locale? get locale => settingsProfileLocale(_profile.preferences['locale']);

  /// True when the profile asks the app to avoid background data pulls.
  bool get lowDataMode => _profile.preferences['lowDataMode'] == 'true';

  /// Stored sidebar width in logical pixels, or null when unset or invalid.
  double? get sidebarWidth {
    final value = int.tryParse(_profile.layouts['sidebarWidth'] ?? '');
    final range = settingsProfileLayoutRanges['sidebarWidth'];
    if (value == null ||
        range == null ||
        value < range.$1 ||
        value > range.$2) {
      return null;
    }
    return value.toDouble();
  }

  /// Stored table row limit, or null when unset or invalid.
  int? get tableRows {
    final value = int.tryParse(_profile.layouts['tableRows'] ?? '');
    final range = settingsProfileLayoutRanges['tableRows'];
    if (value == null ||
        range == null ||
        value < range.$1 ||
        value > range.$2) {
      return null;
    }
    return value;
  }

  /// Stored shortcut action to key chord map.
  Map<String, String> get shortcuts => _profile.shortcuts;

  void _load() {
    final store = _store;
    if (store == null) return;
    try {
      _profile = store.read();
      _loadError = null;
    } on SettingsProfileException catch (error) {
      _profile = const SettingsProfile();
      _loadError = error.message;
    } catch (_) {
      // A missing table or failed read must not stop app startup.
      _profile = const SettingsProfile();
      _loadError = 'The saved settings could not be read.';
    }
  }

  /// Applies an imported profile to the running app.
  void apply(SettingsProfile profile) {
    if (profile == _profile) return;
    _profile = profile;
    _loadError = null;
    notifyListeners();
  }
}
