import 'dart:math';

/// One counter's cash day (MON-06). Business dates are date-only; the server
/// owns them and the device sends the same `YYYY-MM-DD` string back.
class CashDay {
  const CashDay({
    required this.id,
    required this.counterCode,
    required this.businessDate,
    required this.currency,
    required this.openingFloatMinor,
    required this.state,
    required this.ledgerCashMinor,
    required this.unlinkedCount,
    required this.unlinkedMinor,
  });

  final String id;
  final String counterCode;
  final String businessDate;
  final String currency;
  final int openingFloatMinor;
  final String state;

  /// Cash payments the ledger links to this day. This is the expected handover
  /// cash; the device never computes it.
  final int ledgerCashMinor;

  /// Cash taken on the same business date that no day owns. The server refuses a
  /// close while this is above zero, so the screen shows it before the close.
  final int unlinkedCount;
  final int unlinkedMinor;

  bool get isOpen => state == 'open';

  factory CashDay.fromJson(Map<String, Object?> json) => CashDay(
        id: '${json['id'] ?? ''}',
        counterCode: '${json['counterCode'] ?? ''}',
        businessDate: '${json['businessDate'] ?? ''}',
        currency: '${json['currency'] ?? 'PKR'}',
        openingFloatMinor: _int(json['openingFloatMinor']),
        state: '${json['state'] ?? 'open'}',
        ledgerCashMinor: _int(json['ledgerCashMinor']),
        unlinkedCount: _int(json['unlinkedCount']),
        unlinkedMinor: _int(json['unlinkedMinor']),
      );
}

/// A handover slip. The verification code comes back only when the slip is
/// created, because the server stores only its hash.
class HandoverSlip {
  const HandoverSlip({
    required this.id,
    required this.slipNo,
    this.cashDayId = '',
    required this.counterCode,
    required this.businessDate,
    required this.currency,
    required this.openingFloatMinor,
    required this.cashReceivedMinor,
    required this.expensesMinor,
    required this.totalMinor,
    required this.closedBy,
    required this.closedAt,
    this.verificationCode = '',
    this.replayed = false,
  });

  final String id;
  final String slipNo;
  final String cashDayId;
  final String counterCode;
  final String businessDate;
  final String currency;
  final int openingFloatMinor;
  final int cashReceivedMinor;
  final int expensesMinor;
  final int totalMinor;
  final String closedBy;
  final String closedAt;
  final String verificationCode;
  final bool replayed;

  factory HandoverSlip.fromJson(Map<String, Object?> json) => HandoverSlip(
        id: '${json['id'] ?? ''}',
        slipNo: '${json['slipNo'] ?? ''}',
        cashDayId: '${json['cashDayId'] ?? ''}',
        counterCode: '${json['counterCode'] ?? ''}',
        businessDate: '${json['businessDate'] ?? ''}',
        currency: '${json['currency'] ?? 'PKR'}',
        openingFloatMinor: _int(json['openingFloatMinor']),
        cashReceivedMinor: _int(json['cashReceivedMinor']),
        expensesMinor: _int(json['expensesMinor']),
        totalMinor: _int(json['totalMinor']),
        closedBy: '${json['closedBy'] ?? ''}',
        closedAt: '${json['closedAt'] ?? ''}',
        verificationCode: '${json['verificationCode'] ?? ''}',
        replayed: json['replayed'] == true,
      );
}

/// One receiver's count of a slip.
class HandoverReceipt {
  const HandoverReceipt({
    required this.id,
    required this.countedMinor,
    required this.expectedMinor,
    required this.varianceMinor,
    required this.outcome,
    required this.reason,
    required this.receivedAt,
    this.approverId = '',
  });

  final String id;
  final int countedMinor;
  final int expectedMinor;
  final int varianceMinor;
  final String outcome;
  final String reason;
  final String receivedAt;
  final String approverId;

  bool get hasVariance => varianceMinor != 0;

  factory HandoverReceipt.fromJson(Map<String, Object?> json) => HandoverReceipt(
        id: '${json['id'] ?? ''}',
        countedMinor: _int(json['countedMinor']),
        expectedMinor: _int(json['expectedMinor']),
        varianceMinor: _int(json['varianceMinor']),
        outcome: '${json['outcome'] ?? 'accepted'}',
        reason: '${json['reason'] ?? ''}',
        receivedAt: '${json['receivedAt'] ?? ''}',
        approverId: '${json['approverId'] ?? ''}',
      );
}

/// One active drawer expense category. A null cap means no per-entry limit.
class ExpenseCategory {
  const ExpenseCategory({
    required this.id,
    required this.name,
    this.nameUr = '',
    this.perEntryCapMinor,
    this.requiresPhoto = false,
  });

  final String id;
  final String name;
  final String nameUr;
  final int? perEntryCapMinor;
  final bool requiresPhoto;

  factory ExpenseCategory.fromJson(Map<String, Object?> json) => ExpenseCategory(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        nameUr: '${json['nameUr'] ?? ''}',
        perEntryCapMinor: json['perEntryCapMinor'] is num
            ? (json['perEntryCapMinor'] as num).toInt()
            : null,
        requiresPhoto: json['requiresPhoto'] == true,
      );
}

/// One drawer expense and its decision. `decision` is empty until a second
/// person acts on an above-cap expense.
class ExpenseEntry {
  const ExpenseEntry({
    required this.id,
    required this.cashDayId,
    required this.categoryId,
    required this.categoryLabel,
    required this.amountMinor,
    required this.currency,
    this.counterCode = '',
    this.businessDate = '',
    this.note = '',
    this.needsApproval = false,
    this.photoFileId = '',
    this.enteredBy = '',
    this.enteredAt = '',
    this.decision = '',
    this.decisionReason = '',
    this.decidedBy = '',
  });

  final String id;
  final String cashDayId;
  final String categoryId;
    final String categoryLabel;
  final int amountMinor;
  final String currency;
  final String counterCode;
  final String businessDate;
  final String note;
  final bool needsApproval;
  final String photoFileId;
  final String enteredBy;
  final String enteredAt;
  final String decision;
  final String decisionReason;
  final String decidedBy;

  bool get isApproved => decision == 'approved';
  bool get isRejected => decision == 'rejected';
  bool get isPending => needsApproval && decision.isEmpty;

  factory ExpenseEntry.fromJson(Map<String, Object?> json) => ExpenseEntry(
        id: '${json['id'] ?? ''}',
        cashDayId: '${json['cashDayId'] ?? ''}',
        categoryId: '${json['categoryId'] ?? ''}',
        categoryLabel: '${json['categoryLabel'] ?? ''}',
        amountMinor: _int(json['amountMinor']),
        currency: '${json['currency'] ?? 'PKR'}',
        counterCode: '${json['counterCode'] ?? ''}',
        businessDate: '${json['businessDate'] ?? ''}',
        note: '${json['note'] ?? ''}',
        needsApproval: json['needsApproval'] == true,
        photoFileId: '${json['photoFileId'] ?? ''}',
        enteredBy: '${json['enteredBy'] ?? ''}',
        enteredAt: '${json['enteredAt'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        decisionReason: '${json['decisionReason'] ?? ''}',
        decidedBy: '${json['decidedBy'] ?? ''}',
      );
}

/// One closed or disputed day for the auditor's read. It never changes a day.
class CashDayHistory {
  const CashDayHistory({
    required this.cashDayId,
    required this.counterCode,
    required this.businessDate,
    required this.currency,
    required this.state,
    this.slipNo = '',
    this.closedBy = '',
    this.closedAt = '',
    this.totalMinor = 0,
    this.countedMinor = 0,
    this.varianceMinor = 0,
    this.outcome = '',
    this.reason = '',
    this.approverId = '',
    this.approverName = '',
  });

  final String cashDayId;
  final String counterCode;
  final String businessDate;
  final String currency;
  final String state;
  final String slipNo;
  final String closedBy;
  final String closedAt;
  final int totalMinor;
  final int countedMinor;
  final int varianceMinor;
  final String outcome;
  final String reason;
  final String approverId;

  /// The approver's display name. The id stays for the audit trail; the screen
  /// shows the name, so an auditor can tell who approved the count.
  final String approverName;

  bool get hasVariance => varianceMinor != 0;

  factory CashDayHistory.fromJson(Map<String, Object?> json) => CashDayHistory(
        cashDayId: '${json['cashDayId'] ?? ''}',
        counterCode: '${json['counterCode'] ?? ''}',
        businessDate: '${json['businessDate'] ?? ''}',
        currency: '${json['currency'] ?? 'PKR'}',
        state: '${json['state'] ?? ''}',
        slipNo: '${json['slipNo'] ?? ''}',
        closedBy: '${json['closedBy'] ?? ''}',
        closedAt: '${json['closedAt'] ?? ''}',
        totalMinor: _int(json['totalMinor']),
        countedMinor: _int(json['countedMinor']),
        varianceMinor: _int(json['varianceMinor']),
        outcome: '${json['outcome'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        approverId: '${json['approverId'] ?? ''}',
        approverName: '${json['approverName'] ?? ''}',
      );
}

/// One active staff member of the branch, offered as the second person on a
/// reopen. The server and the database still check the id.
class CashApprover {
  const CashApprover({required this.id, required this.displayName});

  final String id;
  final String displayName;

  factory CashApprover.fromJson(Map<String, Object?> json) => CashApprover(
        id: '${json['id'] ?? ''}',
        displayName: '${json['displayName'] ?? ''}',
      );
}

/// Outcomes the server and the database accept.
abstract final class CashOutcome {
  static const accepted = 'accepted';
  static const acceptedWithVariance = 'accepted_with_variance';
  static const disputed = 'disputed';
}

/// A random idempotency key. It is created once when a close is prepared and kept
/// for every retry, so a repeat cannot raise a second slip.
String newCashKey() {
  final random = Random.secure();
  return List<String>.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// Formats a business date as the server's `YYYY-MM-DD`. It uses the device's
/// local calendar day: the server maps that day to the branch's timezone.
String cashDateOnly(DateTime value) {
  final month = value.month.toString().padLeft(2, '0');
  final day = value.day.toString().padLeft(2, '0');
  return '${value.year}-$month-$day';
}

int _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
