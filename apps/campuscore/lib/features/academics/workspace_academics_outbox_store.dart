import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'academics_repository.dart';

/// Persists the academics outbox in `workspace_meta` so offline diary posts,
/// grading saves and report card batches survive an app restart with their
/// operation ids.
class WorkspaceAcademicsOutboxStore implements AcademicsOutboxStore {
  WorkspaceAcademicsOutboxStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  static const String key = 'academics.outbox';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  @override
  AcademicsOutbox read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return AcademicsOutbox();
    final raw = '${rows.first['value'] ?? ''}'.trim();
    if (raw.isEmpty) return AcademicsOutbox();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return AcademicsOutbox();
      return AcademicsOutbox.fromJson(Map<String, Object?>.from(decoded));
    } catch (_) {
      return AcademicsOutbox();
    }
  }

  @override
  void write(AcademicsOutbox outbox) {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[
        key,
        jsonEncode(outbox.toJson()),
        _clock().toUtc().toIso8601String(),
      ],
    );
  }
}
