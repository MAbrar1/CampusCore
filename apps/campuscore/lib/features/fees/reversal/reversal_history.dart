import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import '../fees_models.dart';
import '../fees_repository.dart';

/// Lists the reversals saved on this device with the receipt each one corrects.
///
/// A reversal never edits its receipt. This read pairs the compensating entry
/// with the original receipt row from `local_entities`, so a reader can open the
/// original and compare the two.
class ReversalHistoryEntry {
  const ReversalHistoryEntry({required this.reversal, this.original});

  final ReceiptReversal reversal;

  /// The receipt the reversal corrects. Null when the receipt row is not on this
  /// device (for example a reversal restored from a backup without its receipt).
  final Receipt? original;
}

abstract interface class ReversalHistory {
  Future<List<ReversalHistoryEntry>> list();
}

class WorkspaceReversalHistory implements ReversalHistory {
  WorkspaceReversalHistory({
    required OutboxSelect select,
    required String tenantId,
  })  : _select = select,
        _tenantId = tenantId;

  final OutboxSelect _select;
  final String _tenantId;

  @override
  Future<List<ReversalHistoryEntry>> list() async {
    final rows = _select(
      'SELECT entity_id, payload_json FROM local_entities '
      'WHERE tenant_id = ? AND entity_type = ? AND tombstone = 0',
      <Object?>[_tenantId, OutboxFeeCounterRepository.entityType],
    );

    final byReference = <String, Receipt>{};
    final reversals = <ReceiptReversal>[];
    for (final row in rows) {
      final payload = _payload(row);
      if (payload == null) continue;
      final entityId = '${row['entity_id']}';
      if (entityId.startsWith('fee_receipt_')) {
        try {
          final receipt = Receipt.fromJson(payload);
          byReference[receipt.reference] = receipt;
        } catch (_) {
          // A malformed receipt row is skipped, not shown as a false zero.
        }
      } else if (entityId.startsWith('fee_reversal_')) {
        try {
          reversals.add(ReceiptReversal.fromJson(payload));
        } catch (_) {
          // Same rule for a malformed reversal.
        }
      }
    }

    reversals.sort((a, b) => b.reversedAt.compareTo(a.reversedAt));
    return [
      for (final reversal in reversals)
        ReversalHistoryEntry(
          reversal: reversal,
          original: byReference[reversal.receiptReference],
        ),
    ];
  }

  static Map<String, Object?>? _payload(Map<String, Object?> row) {
    final raw = row['payload_json'];
    if (raw == null) return null;
    try {
      final decoded = jsonDecode('$raw');
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }
}
