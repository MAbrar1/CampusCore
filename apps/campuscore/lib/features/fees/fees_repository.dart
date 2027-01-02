import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'fees_models.dart';

/// Reads the students and open charges the counter may show.
///
/// The desktop workspace supplies this from its synced projections. Keeping it
/// separate means the collection path below can be proved without a screen.
abstract interface class FeeCounterLookup {
  Future<List<StudentFees>> search(String query);
}

class FeeCollectException implements Exception {
  const FeeCollectException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'FeeCollectException($code): $message';
}

abstract interface class FeeCounterRepository {
  Future<List<StudentFees>> search(String query);

  /// Returns a receipt saved on this device for the current tenant by its
  /// idempotency key, or null when no such receipt is stored here.
  Future<Receipt?> findReceipt(String idempotencyKey);
  Future<Receipt> collect(CollectRequest request);

  /// Appends a compensating entry for a saved receipt. It never edits the
  /// receipt, so a printed paper and the stored row still agree.
  Future<ReceiptReversal> reverse(ReverseRequest request);
}

/// Used when no local fee workspace is open. It fails honestly, so the counter
/// shows its error state with a retry instead of an invented student list.
class UnavailableFeeCounterRepository implements FeeCounterRepository {
  const UnavailableFeeCounterRepository();

  @override
  Future<List<StudentFees>> search(String query) async =>
      throw StateError('the local fee workspace is not open');

  @override
  Future<Receipt?> findReceipt(String idempotencyKey) async =>
      throw StateError('the local fee workspace is not open');

  @override
  Future<Receipt> collect(CollectRequest request) async =>
      throw StateError('the local fee workspace is not open');

  @override
  Future<ReceiptReversal> reverse(ReverseRequest request) async =>
      throw StateError('the local fee workspace is not open');
}

/// Collects a fee payment as one append-only `finance_ledger` operation.
///
/// The receipt id and the operation id are the caller's idempotency key. Before
/// writing, the repository looks for that receipt in `local_entities`; a tap, a
/// retry or ten syncs therefore produce one local receipt and one operation. The
/// server dedupes the same operation id, so one receipt reaches the ledger.
class OutboxFeeCounterRepository implements FeeCounterRepository {
  OutboxFeeCounterRepository({
    required OutboxExecute execute,
    required OutboxSelect select,
    required OutboxWriteContext context,
    required FeeCounterLookup lookup,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _context = context,
        _lookup = lookup,
        _clock = clock ?? DateTime.now;

  static const String entityType = 'finance_ledger';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final OutboxWriteContext _context;
  final FeeCounterLookup _lookup;
  final DateTime Function() _clock;

  @override
  Future<List<StudentFees>> search(String query) => _lookup.search(query.trim());

  @override
  Future<Receipt?> findReceipt(String idempotencyKey) async {
    final key = idempotencyKey.trim();
    if (key.isEmpty) return null;
    final existing = _select(
      'SELECT payload_json FROM local_entities '
      'WHERE tenant_id = ? AND entity_type = ? AND entity_id = ?',
      <Object?>[_context.tenantId, entityType, 'fee_receipt_$key'],
    );
    if (existing.isEmpty) return null;
    try {
      final payload = jsonDecode('${existing.first['payload_json']}');
      if (payload is Map) {
        return Receipt.fromJson(Map<String, Object?>.from(payload));
      }
    } catch (_) {
      // Fall through to the stored receipt error below.
    }
    throw const FeeCollectException('stored_receipt', 'the stored receipt is invalid');
  }

  @override
  Future<Receipt> collect(CollectRequest request) async {
    final key = request.idempotencyKey.trim();
    if (key.isEmpty) {
      throw const FeeCollectException('idempotency_key', 'a receipt key is required');
    }
    if (request.amountMinor <= 0) {
      throw const FeeCollectException('amount', 'the amount must be positive');
    }
    if (request.tenders.isNotEmpty) {
      var tendered = 0;
      for (final tender in request.tenders) {
        if (tender.amountMinor <= 0) {
          throw const FeeCollectException('tenders', 'each tender line must be positive');
        }
        tendered += tender.amountMinor;
      }
      if (tendered != request.amountMinor) {
        throw const FeeCollectException('tenders', 'the split payment does not add up');
      }
    }
    final Allocation allocation;
    try {
      allocation = allocateFees(
        vouchers: request.vouchers,
        amountMinor: request.amountMinor,
        allowAdvance: request.allowAdvance,
      );
    } on FeeAllocationException catch (error) {
      throw FeeCollectException(error.code, 'the amount cannot be allocated');
    }
    final entityId = 'fee_receipt_$key';

    final existing = _select(
      'SELECT payload_json FROM local_entities '
      'WHERE tenant_id = ? AND entity_type = ? AND entity_id = ?',
      <Object?>[_context.tenantId, entityType, entityId],
    );
    if (existing.isNotEmpty) {
      final payload = jsonDecode('${existing.first['payload_json']}');
      if (payload is Map) {
        return Receipt.fromJson(Map<String, Object?>.from(payload));
      }
      throw const FeeCollectException('stored_receipt', 'the stored receipt is invalid');
    }

    final receipt = Receipt(
      reference: _reference(key),
      studentId: request.studentId,
      amountMinor: request.amountMinor,
      currency: request.currency,
      method: request.method,
      lines: allocation.lines,
      advanceMinor: allocation.advanceMinor,
      collectedAt: _clock().toUtc(),
      idempotencyKey: key,
      tenders: request.tenders,
    );

    // The writer generates the outbox operation id; fixing it to the receipt key
    // makes a retry carry the same id to the server.
    OutboxWriter(
      execute: _execute,
      select: _select,
      clock: _clock,
      newOperationId: () => key,
    ).write(
      context: _context,
      change: EntityChange(
        entityType: entityType,
        entityId: entityId,
        payload: receipt.toJson(),
        operationType: OutboxOperationType.create,
      ),
    );
    return receipt;
  }

  /// Appends one reversal operation for a saved receipt.
  ///
  /// The entity id derives from the receipt key, so a second tap, a retry or ten
  /// syncs return the reversal stored first instead of appending a second one.
  /// The local write is an `append` on the append-only `finance_ledger` class;
  /// the server applies the approval rule and posts the mirror entry.
  @override
  Future<ReceiptReversal> reverse(ReverseRequest request) async {
    final reason = request.reason.trim();
    if (reason.length < 4) {
      throw const FeeCollectException('reason_required', 'a reversal needs a short reason');
    }
    final approver = request.approvedBy.trim();
    // The server applies the limit and this same rule. Catching it here means a
    // cashier learns before a queue write, not after a rejected sync.
    if (approver.isNotEmpty && approver == _context.actorId) {
      throw const FeeCollectException(
        'approver_is_cashier',
        'the second approver cannot be the cashier',
      );
    }
    final receipt = request.receipt;
    final receiptKey = receipt.idempotencyKey.trim();
    if (receiptKey.isEmpty) {
      throw const FeeCollectException('idempotency_key', 'the receipt has no key');
    }
    final entityId = 'fee_reversal_$receiptKey';
    final existing = _select(
      'SELECT payload_json FROM local_entities '
      'WHERE tenant_id = ? AND entity_type = ? AND entity_id = ?',
      <Object?>[_context.tenantId, entityType, entityId],
    );
    if (existing.isNotEmpty) {
      final payload = jsonDecode('${existing.first['payload_json']}');
      if (payload is Map) {
        return ReceiptReversal.fromJson(Map<String, Object?>.from(payload));
      }
      throw const FeeCollectException('stored_reversal', 'the stored reversal is invalid');
    }

    final reversal = ReceiptReversal(
      reference: _reversalReference(receipt.reference),
      receiptReference: receipt.reference,
      studentId: receipt.studentId,
      amountMinor: -receipt.amountMinor,
      currency: receipt.currency,
      reason: reason,
      approvedBy: approver,
      reversedAt: _clock().toUtc(),
    );
    OutboxWriter(
      execute: _execute,
      select: _select,
      clock: _clock,
    ).write(
      context: _context,
      change: EntityChange(
        entityType: entityType,
        entityId: entityId,
        payload: reversal.toJson(),
        operationType: OutboxOperationType.append,
      ),
    );
    return reversal;
  }

  static String _reversalReference(String receiptReference) {
    final text = receiptReference.trim();
    return text.startsWith('RC-') ? 'RV-${text.substring(3)}' : 'RV-$text';
  }

  static String _reference(String key) {
    final compact = key.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
    final tail = compact.length <= 8 ? compact : compact.substring(compact.length - 8);
    return 'RC-$tail';
  }
}
