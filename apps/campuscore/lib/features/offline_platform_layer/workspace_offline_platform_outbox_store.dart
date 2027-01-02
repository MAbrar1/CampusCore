import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'offline_platform_repository.dart';

/// Persists the offline platform outbox in `workspace_meta` so T1 OCR
/// confirmations and self-test reports queued offline survive a restart and
/// replay in order with the same operation id.
class WorkspaceOfflinePlatformOutboxStore implements OfflinePlatformOutboxStore {
  WorkspaceOfflinePlatformOutboxStore({
    required OutboxExecute execute,
    required OutboxSelect select,
  })  : _execute = execute,
        _select = select;

  static const String key = 'offline_platform.outbox';

  final OutboxExecute _execute;
  final OutboxSelect _select;

  @override
  Map<String, Object?> read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return <String, Object?>{};
    final raw = '${rows.first['value'] ?? ''}'.trim();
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
