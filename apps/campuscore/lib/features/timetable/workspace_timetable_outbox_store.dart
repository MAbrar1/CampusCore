import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'timetable_repository.dart';

/// Persists the timetable outbox in `workspace_meta` so offline timetable
/// publishes, calendar saves, assessment plans and closure alerts survive an
/// app restart with their operation ids.
class WorkspaceTimetableOutboxStore implements TimetableOutboxStore {
  WorkspaceTimetableOutboxStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  static const String key = 'timetable.outbox';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  @override
  TimetableOutbox read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return TimetableOutbox();
    final raw = '${rows.first['value'] ?? ''}'.trim();
    if (raw.isEmpty) return TimetableOutbox();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return TimetableOutbox();
      return TimetableOutbox.fromJson(Map<String, Object?>.from(decoded));
    } catch (_) {
      return TimetableOutbox();
    }
  }

  @override
  void write(TimetableOutbox outbox) {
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
