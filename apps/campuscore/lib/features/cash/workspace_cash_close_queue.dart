import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'cash_close_queue.dart';

/// Keeps the offline close queue in `workspace_meta`, so a close made without a
/// connection survives an app restart. The value is one JSON array under one key;
/// the rows hold no cash amounts in the clear beyond the queued entry itself.
class WorkspaceCashCloseQueueStore implements CashCloseQueueStore {
  WorkspaceCashCloseQueueStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    this.clock,
  })  : _execute = execute,
        _select = select;

  static const key = 'cash.close_queue';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function()? clock;

  @override
  Future<List<QueuedClose>> load() async {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return <QueuedClose>[];
    return decodeQueuedCloses('${rows.first['value'] ?? ''}');
  }

  @override
  Future<void> save(List<QueuedClose> queued) async {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[
        key,
        encodeQueuedCloses(queued),
        (clock ?? DateTime.now)().toUtc().toIso8601String(),
      ],
    );
  }
}
