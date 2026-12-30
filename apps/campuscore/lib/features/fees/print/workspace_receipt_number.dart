import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:cryptography/cryptography.dart';

import 'receipt_document.dart';
import 'receipt_number.dart';

/// Issues receipt numbers from the signed device block in `receipt_blocks`.
///
/// A block is issued by the server with its signature; this store only advances
/// `next_number`. When the branch has no block, or every block is used up,
/// printing stops with an honest error. A number is never created on the device.
///
/// The number handed to one saved receipt is stored in `receipt_number_issue`, so
/// a reprint after a restart shows the same number instead of spending a second
/// one. The advance is guarded by the value it read, so a second writer cannot
/// take the same number.
class WorkspaceReceiptNumberIssuer
    implements
        ReceiptNumberIssuer,
        ReceiptNumberPatternSource,
        ReceiptHeaderSource {
  WorkspaceReceiptNumberIssuer({
    required OutboxExecute execute,
    required OutboxSelect select,
    required String branchId,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _branchId = branchId,
        _clock = clock ?? DateTime.now;

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final String _branchId;
  final DateTime Function() _clock;

  @override
  String get receiptNumberPattern =>
      _meta('receipt_block.number_pattern.$_branchId');

  @override
  ReceiptHeaderOverride? get receiptHeaderOverride {
    final raw = _meta('receipt_block.receipt_header.$_branchId');
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final header = ReceiptHeaderOverride(
          nameLatin: '${decoded['nameLatin'] ?? ''}'.trim(),
          nameUrdu: '${decoded['nameUrdu'] ?? ''}'.trim(),
          address: '${decoded['address'] ?? ''}'.trim(),
          footer: '${decoded['footer'] ?? ''}'.trim(),
        );
        return header.isEmpty ? null : header;
      }
    } on FormatException {
      // A broken cache falls back to the workspace letterhead.
    }
    return null;
  }

  @override
  Future<int> issue({required String receiptReference}) async {
    final reference = receiptReference.trim();
    if (reference.isEmpty) {
      throw const ReceiptNumberUnavailable('the receipt has no reference');
    }
    final saved = _select(
      'SELECT number FROM receipt_number_issue WHERE receipt_reference = ?',
      <Object?>[reference],
    );
    if (saved.isNotEmpty) {
      return (saved.first['number'] as num).toInt();
    }

    final rows = _select(
      'SELECT block_id, first_number, last_number, next_number, signature '
      'FROM receipt_blocks WHERE branch_id = ? '
      'ORDER BY first_number ASC, block_id ASC',
      <Object?>[_branchId],
    );
    if (rows.isEmpty) {
      throw const ReceiptNumberUnavailable('this device has no receipt number block');
    }
    // A device can hold several blocks over time. Use the oldest one that still
    // has a number; an exhausted block is skipped, not treated as the end.
    Map<String, Object?>? row;
    for (final candidate in rows) {
      final next = (candidate['next_number'] as num).toInt();
      final last = (candidate['last_number'] as num).toInt();
      if (next <= last) {
        row = candidate;
        break;
      }
    }
    if (row == null) {
      throw const ReceiptNumberExhausted();
    }
    // Checking again at print time, not only when the block arrived, means a
    // block changed on disk cannot spend a number that the server never signed.
    await _verifyBlock(row);
    final next = (row['next_number'] as num).toInt();
    final blockId = '${row['block_id']}';

    // The block is advanced before the receipt prints, so a crash between the two
    // leaves a gap, never a repeated number. The guard on the old value means a
    // second writer that read the same number loses instead of taking it too.
    _execute(
      'UPDATE receipt_blocks SET next_number = ? WHERE block_id = ? AND next_number = ?',
      <Object?>[next + 1, blockId, next],
    );
    final advanced = _select(
      'SELECT next_number FROM receipt_blocks WHERE block_id = ?',
      <Object?>[blockId],
    );
    if (advanced.isEmpty || (advanced.first['next_number'] as num).toInt() != next + 1) {
      throw const ReceiptNumberUnavailable(
        'another print took this number; open the receipt again',
      );
    }

    _execute(
      'INSERT INTO receipt_number_issue (receipt_reference, number, block_id, issued_at) '
      'VALUES (?, ?, ?, ?) ON CONFLICT(receipt_reference) DO NOTHING',
      <Object?>[reference, next, blockId, _clock().toUtc().toIso8601String()],
    );
    // If another window stored this receipt first, its number wins and this one
    // is spent; two windows must never show different numbers for one receipt.
    final stored = _select(
      'SELECT number FROM receipt_number_issue WHERE receipt_reference = ?',
      <Object?>[reference],
    );
    if (stored.isNotEmpty) {
      return (stored.first['number'] as num).toInt();
    }
    return next;
  }

  /// Checks one stored block against the key this device pinned when the block
  /// arrived. The bytes are the same the server signs: tenant, branch, device and
  /// range, so a widened range or another device is refused before a number is
  /// spent.
  Future<void> _verifyBlock(Map<String, Object?> row) async {
    final keyId = _meta('receipt_block.key_id');
    final publicKey = _meta('receipt_block.public_key');
    if (keyId.isEmpty || publicKey.isEmpty) {
      throw const ReceiptNumberUnavailable(
        'this device has no receipt block key, so it cannot check its numbers; '
        'ask the server for a new block',
      );
    }
    final identity = _select(
      'SELECT device_id, tenant_id FROM device_identity LIMIT 2',
    );
    if (identity.length != 1) {
      throw const ReceiptNumberUnavailable('this device is not enrolled');
    }
    final tenant = '${identity.first['tenant_id'] ?? ''}';
    final device = '${identity.first['device_id'] ?? ''}';
    if (tenant.isEmpty || device.isEmpty) {
      throw const ReceiptNumberUnavailable('this device has no tenant or device id');
    }

    final signature = row['signature'];
    final List<int>? bytes = switch (signature) {
      final List<int> value => value,
      final List value => value.cast<int>(),
      _ => null,
    };
    if (bytes == null || bytes.length != 64) {
      throw const ReceiptNumberUnavailable(
        'this receipt number block cannot be verified; ask the server for a new block',
      );
    }
    final List<int> keyBytes;
    try {
      keyBytes = base64Decode(publicKey);
    } on FormatException {
      throw const ReceiptNumberUnavailable('the pinned receipt block key is not base64');
    }
    if (keyBytes.length != 32) {
      throw const ReceiptNumberUnavailable('the pinned receipt block key is not ed25519');
    }

    final message = 'ccb1|$tenant|$_branchId|$device|'
        '${(row['first_number'] as num).toInt()}|'
        '${(row['last_number'] as num).toInt()}|$keyId';
    final ok = await Ed25519().verify(
      utf8.encode(message),
      signature: Signature(
        bytes,
        publicKey: SimplePublicKey(keyBytes, type: KeyPairType.ed25519),
      ),
    );
    if (!ok) {
      throw const ReceiptNumberUnavailable(
        'this receipt number block does not match its signature; printing is stopped '
        'until the server issues a new block',
      );
    }
  }

  String _meta(String key) {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    return rows.isEmpty ? '' : '${rows.first['value'] ?? ''}'.trim();
  }
}
