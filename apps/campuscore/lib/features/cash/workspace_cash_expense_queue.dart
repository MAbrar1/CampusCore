import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'cash_expense_queue.dart';

/// Keeps the offline expense queue, including the photo bytes, in
/// `workspace_meta`, so an expense and its photo survive an app restart.
class WorkspaceCashExpenseQueueStore implements CashExpenseQueueStore {
  WorkspaceCashExpenseQueueStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    this.clock,
  })  : _execute = execute,
        _select = select;

  static const key = 'cash.expense_queue';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function()? clock;

  @override
  Future<List<QueuedExpense>> load() async {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return <QueuedExpense>[];
    return decodeQueuedExpenses('${rows.first['value'] ?? ''}');
  }

  @override
  Future<void> save(List<QueuedExpense> queued) async {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[
        key,
        encodeQueuedExpenses(queued),
        (clock ?? DateTime.now)().toUtc().toIso8601String(),
      ],
    );
  }
}
