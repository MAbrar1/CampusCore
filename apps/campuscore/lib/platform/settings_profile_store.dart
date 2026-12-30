import 'package:campuscore_sync_client/campuscore_sync_client.dart';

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

  /// Parses [raw] and compares it with the current profile. Does not write.
  SettingsProfilePreview previewImport(String raw) {
    final incoming = decodeSettingsProfile(raw);
    return previewSettingsProfileImport(current: read(), incoming: incoming);
  }

  /// Saves [preview.incoming] after the caller has shown [preview].
  SettingsProfile confirmImport(SettingsProfilePreview preview) {
    save(preview.incoming);
    return preview.incoming;
  }
}
