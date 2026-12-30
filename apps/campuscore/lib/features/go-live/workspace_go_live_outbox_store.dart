import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'go_live_repository.dart';

/// Persists the go-live outbox in `workspace_meta` so T1 changes queued
/// offline survive a restart and replay in order with the same operation id.
class WorkspaceGoLiveOutboxStore implements GoLiveOutboxStore {
  WorkspaceGoLiveOutboxStore({
    required OutboxExecute execute,
    required OutboxSelect select,
  }) : _execute = execute,
       _select = select;

  static const String key = 'go_live.outbox';

  /// Older builds of the go-live branch used this key. Read it once so queued
  /// T1 changes survive the key rename; the next write stores them under [key].
  static const String legacyKey = 'go-live.outbox';

  final OutboxExecute _execute;
  final OutboxSelect _select;

  @override
  Map<String, Object?> read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isNotEmpty) return _decode(rows.first['value']);
    final legacy = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[legacyKey],
    );
    if (legacy.isEmpty) return <String, Object?>{};
    return _decode(legacy.first['value']);
  }

  Map<String, Object?> _decode(Object? value) {
    final raw = '${value ?? ''}'.trim();
    if (raw.isEmpty) return <String, Object?>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, Object?>{};
      return Map<String, Object?>.from(decoded);
    } catch (_) {
      return <String, Object?>{};
    }
  }

  @override
  void write(Map<String, Object?> value) {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      <Object?>[
        key,
        jsonEncode(value),
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }
}
