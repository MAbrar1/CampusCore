/// Models and the allocation rule for the offline fee counter (C-04, C-06).
///
/// Every amount is an integer in minor units (paisa). No step uses a double, so
/// an allocation always sums exactly to the amount taken.
library;

enum PaymentMethod {
  cash('Cash'),
  bankTransfer('Bank transfer'),
  jazzCash('JazzCash'),
  easyPaisa('Easypaisa'),
  card('Card');

  const PaymentMethod(this.label);

  final String label;
}

/// One unpaid charge shown at the counter.
class DueVoucher {
  const DueVoucher({
    required this.id,
    required this.label,
    required this.dueOn,
    required this.outstandingMinor,
    this.currency = 'PKR',
  });

  final String id;
  final String label;
  final DateTime dueOn;
  final int outstandingMinor;
  final String currency;
}

/// A student and the charges that are still open.
class StudentFees {
  const StudentFees({
    required this.id,
    required this.name,
    required this.className,
    required this.vouchers,
  });

  final String id;
  final String name;
  final String className;
  final List<DueVoucher> vouchers;

  int get outstandingMinor =>
      vouchers.fold(0, (sum, voucher) => sum + voucher.outstandingMinor);

  /// Oldest first, which is the order a payment must follow.
  List<DueVoucher> get oldestFirst {
    final sorted = [...vouchers]..sort((a, b) {
        final byDate = a.dueOn.compareTo(b.dueOn);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });
    return sorted;
  }
}

/// One tender line of a split payment (for example cash and JazzCash).
class PaymentTender {
  const PaymentTender({required this.method, required this.amountMinor});

  final PaymentMethod method;
  final int amountMinor;

  Map<String, Object?> toJson() => <String, Object?>{
        'method': method.name,
        'amountMinor': amountMinor,
      };

  static PaymentTender fromJson(Map<String, Object?> json) => PaymentTender(
        method: PaymentMethod.values.firstWhere(
          (value) => value.name == json['method'],
          orElse: () => PaymentMethod.cash,
        ),
        amountMinor: (json['amountMinor'] as num?)?.toInt() ?? 0,
      );
}

/// Part of a payment applied to one voucher.
class AllocationLine {
  const AllocationLine({required this.voucherId, required this.amountMinor});

  final String voucherId;
  final int amountMinor;

  Map<String, Object?> toJson() => <String, Object?>{
        'voucherId': voucherId,
        'amountMinor': amountMinor,
      };

  static AllocationLine fromJson(Map<String, Object?> json) => AllocationLine(
        voucherId: '${json['voucherId']}',
        amountMinor: (json['amountMinor'] as num).toInt(),
      );
}

/// Result of applying an amount to a student's open charges.
class Allocation {
  const Allocation({
    required this.lines,
    required this.appliedMinor,
    required this.advanceMinor,
  });

  final List<AllocationLine> lines;
  final int appliedMinor;

  /// Money left after every open charge is settled. It is only allowed when the
  /// counter explicitly accepts an advance.
  final int advanceMinor;

  int get totalMinor => appliedMinor + advanceMinor;
}

class FeeAllocationException implements Exception {
  const FeeAllocationException(this.code);

  final String code;

  @override
  String toString() => 'FeeAllocationException($code)';
}

/// Applies [amountMinor] to [vouchers], oldest first.
///
/// A partial payment is normal. Money beyond the open charges is refused unless
/// [allowAdvance] is true.
Allocation allocateFees({
  required List<DueVoucher> vouchers,
  required int amountMinor,
  bool allowAdvance = false,
}) {
  if (amountMinor <= 0) {
    throw const FeeAllocationException('amount_must_be_positive');
  }
  final ordered = [...vouchers]..sort((a, b) {
      final byDate = a.dueOn.compareTo(b.dueOn);
      return byDate != 0 ? byDate : a.id.compareTo(b.id);
    });

  var remaining = amountMinor;
  final lines = <AllocationLine>[];
  for (final voucher in ordered) {
    if (remaining == 0) break;
    final outstanding = voucher.outstandingMinor;
    if (outstanding <= 0) continue;
    final take = remaining < outstanding ? remaining : outstanding;
    lines.add(AllocationLine(voucherId: voucher.id, amountMinor: take));
    remaining -= take;
  }

  if (remaining > 0 && !allowAdvance) {
    throw FeeAllocationException(
      remaining == amountMinor ? 'nothing_to_pay' : 'excess_payment',
    );
  }
  return Allocation(
    lines: List<AllocationLine>.unmodifiable(lines),
    appliedMinor: amountMinor - remaining,
    advanceMinor: remaining,
  );
}

/// What the cashier entered before collection.
class CollectRequest {
  const CollectRequest({
    required this.studentId,
    required this.amountMinor,
    required this.method,
    required this.idempotencyKey,
    required this.vouchers,
    this.allowAdvance = false,
    this.currency = 'PKR',
    this.tenders = const <PaymentTender>[],
  });

  final String studentId;
  final int amountMinor;
  final PaymentMethod method;

  /// The tender lines when the payment is split across methods. Empty for a
  /// single-method payment. The lines always add up to [amountMinor].
  final List<PaymentTender> tenders;

  /// Open charges at the time of collection; the allocation follows their due
  /// dates, oldest first.
  final List<DueVoucher> vouchers;

  /// Stable for one attempt. A tap, a retry and ten syncs reuse this key, so the
  /// server accepts one receipt only.
  final String idempotencyKey;
  final bool allowAdvance;
  final String currency;
}

/// One collected payment, saved locally as an append-only operation.
class Receipt {
  const Receipt({
    required this.reference,
    required this.studentId,
    required this.amountMinor,
    required this.currency,
    required this.method,
    required this.lines,
    required this.advanceMinor,
    required this.collectedAt,
    required this.idempotencyKey,
    this.tenders = const <PaymentTender>[],
  });

  final String reference;
  final String studentId;
  final int amountMinor;
  final String currency;
  final PaymentMethod method;

  /// The tender lines of a split payment. Empty for a single-method receipt.
  final List<PaymentTender> tenders;
  final List<AllocationLine> lines;
  final int advanceMinor;
  final DateTime collectedAt;
  final String idempotencyKey;

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': 1,
        'reference': reference,
        'studentId': studentId,
        'amountMinor': amountMinor,
        'currency': currency,
        'method': method.name,
        'lines': <Object?>[for (final line in lines) line.toJson()],
        'advanceMinor': advanceMinor,
        'collectedAt': collectedAt.toUtc().toIso8601String(),
        'idempotencyKey': idempotencyKey,
        if (tenders.isNotEmpty)
          'tenders': <Object?>[for (final tender in tenders) tender.toJson()],
      };

  static Receipt fromJson(Map<String, Object?> json) {
    final rawLines = json['lines'];
    return Receipt(
      reference: '${json['reference']}',
      studentId: '${json['studentId']}',
      amountMinor: (json['amountMinor'] as num).toInt(),
      currency: '${json['currency'] ?? 'PKR'}',
      method: PaymentMethod.values.firstWhere(
        (value) => value.name == json['method'],
        orElse: () => PaymentMethod.cash,
      ),
      lines: <AllocationLine>[
        if (rawLines is List)
          for (final line in rawLines)
            AllocationLine.fromJson(Map<String, Object?>.from(line as Map)),
      ],
              advanceMinor: (json['advanceMinor'] as num?)?.toInt() ?? 0,
        collectedAt: DateTime.parse('${json['collectedAt']}').toUtc(),
        idempotencyKey: '${json['idempotencyKey']}',
        tenders: <PaymentTender>[
          if (json['tenders'] is List)
            for (final item in json['tenders'] as List)
              if (item is Map)
                PaymentTender.fromJson(Map<String, Object?>.from(item)),
        ],
      );
  }
}

/// What a cashier entered to correct a wrong receipt.
class ReverseRequest {
  const ReverseRequest({
    required this.receipt,
    required this.reason,
    this.approvedBy = '',
  });

  final Receipt receipt;
  final String reason;

  /// Required above the branch limit by the server. Empty when not needed.
  final String approvedBy;
}

/// One compensating entry for a saved receipt.
///
/// The original receipt is never changed: this is a new append-only
/// `finance_ledger` operation whose amount is the negative of the receipt. The
/// server applies the approval rule; the device cannot lower it.
class ReceiptReversal {
  const ReceiptReversal({
    required this.reference,
    required this.receiptReference,
    required this.studentId,
    required this.amountMinor,
    required this.currency,
    required this.reason,
    required this.approvedBy,
    required this.reversedAt,
  });

  final String reference;
  final String receiptReference;
  final String studentId;

  /// The negative of the receipt amount, in minor units.
  final int amountMinor;
  final String currency;
  final String reason;
  final String approvedBy;
  final DateTime reversedAt;

  Map<String, Object?> toJson() => <String, Object?>{
        'schemaVersion': 1,
        'kind': 'receipt_reversal',
        'reference': reference,
        'receiptReference': receiptReference,
        'studentId': studentId,
        'amountMinor': amountMinor,
        'currency': currency,
        'reason': reason,
        'approvedBy': approvedBy,
        'reversedAt': reversedAt.toUtc().toIso8601String(),
      };

  static ReceiptReversal fromJson(Map<String, Object?> json) => ReceiptReversal(
        reference: '${json['reference']}',
        receiptReference: '${json['receiptReference']}',
        studentId: '${json['studentId']}',
        amountMinor: (json['amountMinor'] as num).toInt(),
        currency: '${json['currency'] ?? 'PKR'}',
        reason: '${json['reason'] ?? ''}',
        approvedBy: '${json['approvedBy'] ?? ''}',
        reversedAt: DateTime.parse('${json['reversedAt']}').toUtc(),
      );
}

/// The caller has no permission to collect fees.
class FeeCounterDeniedException implements Exception {
  const FeeCounterDeniedException();
}

/// Formats integer minor units for display, with grouping and two decimals.
String formatMinor(int minor, {String currency = 'PKR'}) {
  final negative = minor < 0;
  final abs = minor.abs();
  final whole = (abs ~/ 100).toString();
  final decimals = (abs % 100).toString().padLeft(2, '0');
  final grouped = StringBuffer();
  for (var i = 0; i < whole.length; i++) {
    if (i > 0 && (whole.length - i) % 3 == 0) grouped.write(',');
    grouped.write(whole[i]);
  }
  return '${negative ? '-' : ''}$currency ${grouped.toString()}.$decimals';
}
