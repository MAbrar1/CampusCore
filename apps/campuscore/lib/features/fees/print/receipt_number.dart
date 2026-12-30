/// Receipt numbering for one device block (MON-04, S-06).
///
/// A server issues each device a block of numbers for one branch. The device
/// consumes the block in order and never repeats a number. A block is saved
/// before the receipt prints, so a restart continues after the last issued
/// number instead of starting again from the first.
library;

import 'dart:math' as math;

/// A contiguous, branch-scoped range of receipt numbers owned by one device.
class ReceiptNumberBlock {
  ReceiptNumberBlock({
    required this.branchId,
    required this.deviceId,
    required this.first,
    required this.last,
    required this.next,
  }) {
    if (branchId.trim().isEmpty || deviceId.trim().isEmpty) {
      throw ArgumentError('a block needs a branch and a device');
    }
    if (first < 1 || last < first || next < first || next > last + 1) {
      throw ArgumentError('block $first..$last cannot continue at $next');
    }
  }

  factory ReceiptNumberBlock.fromJson(Map<String, Object?> json) =>
      ReceiptNumberBlock(
        branchId: '${json['branchId']}',
        deviceId: '${json['deviceId']}',
        first: (json['first'] as num).toInt(),
        last: (json['last'] as num).toInt(),
        next: (json['next'] as num).toInt(),
      );

  final String branchId;
  final String deviceId;
  final int first;
  final int last;

  /// The next number to issue. `last + 1` means the block is used up.
  final int next;

  bool get isExhausted => next > last;

  int get remaining => math.max(0, last - next + 1);

  /// True when this block and [other] can never issue the same number.
  bool isDisjointFrom(ReceiptNumberBlock other) =>
      last < other.first || other.last < first;

  ReceiptNumberBlock copyWith({int? next}) => ReceiptNumberBlock(
        branchId: branchId,
        deviceId: deviceId,
        first: first,
        last: last,
        next: next ?? this.next,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'branchId': branchId,
        'deviceId': deviceId,
        'first': first,
        'last': last,
        'next': next,
      };
}

/// The device block has no numbers left. The counter must request a new block;
/// it never reuses a number.
class ReceiptNumberExhausted implements Exception {
  const ReceiptNumberExhausted();

  @override
  String toString() => 'ReceiptNumberExhausted: request a new device block';
}

/// Issues numbers in order from one block.
class ReceiptNumberAllocator {
  ReceiptNumberAllocator(this._block);

  ReceiptNumberBlock _block;

  ReceiptNumberBlock get block => _block;

  /// Takes the next number and advances the block. Throws when the block is
  /// used up, so a number can never repeat.
  int allocate() {
    if (_block.isExhausted) throw const ReceiptNumberExhausted();
    final number = _block.next;
    _block = _block.copyWith(next: number + 1);
    return number;
  }
}

/// Durable home for the device block. The desktop workspace backs this with its
/// `receipt_blocks` table; a test can use [InMemoryReceiptNumberStore].
abstract interface class ReceiptNumberStore {
  Future<ReceiptNumberBlock?> read({required String branchId, required String deviceId});

  Future<void> write(ReceiptNumberBlock block);
}

class InMemoryReceiptNumberStore implements ReceiptNumberStore {
  final Map<String, ReceiptNumberBlock> _blocks = <String, ReceiptNumberBlock>{};

  @override
  Future<ReceiptNumberBlock?> read({required String branchId, required String deviceId}) async =>
      _blocks['$branchId/$deviceId'];

  @override
  Future<void> write(ReceiptNumberBlock block) async {
    _blocks['${block.branchId}/${block.deviceId}'] = block;
  }
}

/// The branch has no receipt number block on this device. Printing stops until
/// the server issues one; a number is never made up locally.
class ReceiptNumberUnavailable implements Exception {
  const ReceiptNumberUnavailable(this.message);

  final String message;

  @override
  String toString() => 'ReceiptNumberUnavailable: $message';
}

/// Formats a numeric receipt number with the saved T-19 pattern.
///
/// An empty or invalid pattern falls back to the plain block number, so an old
/// block still prints honestly.
String formatReceiptNumber(int number, {String pattern = '', int? year}) {
  final raw = pattern.trim();
  if (raw.isEmpty ||
      '{seq}'.allMatches(raw).length != 1 ||
      '{year}'.allMatches(raw).length > 1) {
    return '$number';
  }
  final rest = raw.replaceAll('{seq}', '').replaceAll('{year}', '');
  if (rest.contains('{') || rest.contains('}')) return '$number';
  final formattedYear = (year ?? DateTime.now().year).toString().padLeft(4, '0');
  final formattedSeq = number.toString().padLeft(4, '0');
  return raw.replaceAll('{year}', formattedYear).replaceAll('{seq}', formattedSeq);
}

/// Supplies the receipt number for one saved receipt.
///
/// A durable issuer receives the same number for the same receipt, so a reprint
/// never spends a second number.
abstract interface class ReceiptNumberIssuer {
  Future<int> issue({required String receiptReference});
}

/// An issuer that also knows the saved T-19 receipt number pattern.
abstract interface class ReceiptNumberPatternSource {
  String get receiptNumberPattern;
}

/// Issues from the saved device block, creating the block from [blockFirst] and
/// [blockLast] the first time.
class BlockReceiptNumberIssuer implements ReceiptNumberIssuer {
  const BlockReceiptNumberIssuer({
    required this.store,
    required this.branchId,
    required this.deviceId,
    required this.blockFirst,
    required this.blockLast,
  });

  final ReceiptNumberStore store;
  final String branchId;
  final String deviceId;
  final int blockFirst;
  final int blockLast;

  @override
  Future<int> issue({required String receiptReference}) => issueReceiptNumber(
        store: store,
        branchId: branchId,
        deviceId: deviceId,
        blockFirst: blockFirst,
        blockLast: blockLast,
      );
}

/// Issues one receipt number and saves the advanced block before returning it.
///
/// The number is spent even if printing later fails. A refuser that gave the
/// number back would risk two devices printing the same receipt, and a gap in a
/// device block is visible in audit; a repeat is not.
Future<int> issueReceiptNumber({
  required ReceiptNumberStore store,
  required String branchId,
  required String deviceId,
  required int blockFirst,
  required int blockLast,
}) async {
  final saved = await store.read(branchId: branchId, deviceId: deviceId);
  final allocator = ReceiptNumberAllocator(
    saved ??
        ReceiptNumberBlock(
          branchId: branchId,
          deviceId: deviceId,
          first: blockFirst,
          last: blockLast,
          next: blockFirst,
        ),
  );
  final number = allocator.allocate();
  await store.write(allocator.block);
  return number;
}
