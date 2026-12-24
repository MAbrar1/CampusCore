import 'dart:convert';
import 'dart:typed_data';

/// Record kinds matching the `private_vault` schema CHECK constraint.
enum VaultRecordType {
  account,
  income,
  expense,
  bill,
  budget,
  loan,
  goal,
  note,
}

extension VaultRecordTypeX on VaultRecordType {
  String get wire => name;

  static VaultRecordType fromWire(String value) {
    for (final candidate in VaultRecordType.values) {
      if (candidate.name == value) return candidate;
    }
    throw FormatException('Unknown VaultRecordType wire value: "$value".');
  }
}

/// Plaintext envelope stored inside the ciphertext. Amounts are integer minor
/// units; the server never sees them.
class VaultEntry {
  const VaultEntry({
    required this.type,
    required this.accountId,
    required this.amountMinor,
    required this.currency,
    required this.occurredAt,
    this.note,
  });

  final VaultRecordType type;
  final String accountId;
  final int amountMinor;
  final String currency;
  final DateTime occurredAt;
  final String? note;

  VaultEntry copyWith({
    VaultRecordType? type,
    String? accountId,
    int? amountMinor,
    String? currency,
    DateTime? occurredAt,
    String? note,
    bool clearNote = false,
  }) {
    return VaultEntry(
      type: type ?? this.type,
      accountId: accountId ?? this.accountId,
      amountMinor: amountMinor ?? this.amountMinor,
      currency: currency ?? this.currency,
      occurredAt: occurredAt ?? this.occurredAt,
      note: clearNote ? null : (note ?? this.note),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'type': type.wire,
        'account_id': accountId,
        'amount_minor': amountMinor,
        'currency': currency,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        if (note != null) 'note': note,
      };

  static VaultEntry fromJson(Map<String, Object?> json) {
    final rawType = json['type'];
    if (rawType is! String) {
      throw const FormatException('VaultEntry "type" must be a String.');
    }

    final rawAccountId = json['account_id'];
    if (rawAccountId is! String || rawAccountId.isEmpty) {
      throw const FormatException(
        'VaultEntry "account_id" must be a non-empty String.',
      );
    }

    final rawAmount = json['amount_minor'];
    if (rawAmount is! num || rawAmount.isNaN || rawAmount.isInfinite) {
      throw const FormatException(
        'VaultEntry "amount_minor" must be a finite number.',
      );
    }
    final amountMinor = rawAmount.toInt();
    if (amountMinor != rawAmount) {
      throw const FormatException(
        'VaultEntry "amount_minor" must be an integer.',
      );
    }

    final rawCurrency = json['currency'];
    if (rawCurrency is! String || rawCurrency.isEmpty) {
      throw const FormatException(
        'VaultEntry "currency" must be a non-empty String.',
      );
    }

    final rawOccurredAt = json['occurred_at'];
    if (rawOccurredAt is! String) {
      throw const FormatException(
        'VaultEntry "occurred_at" must be an ISO-8601 String.',
      );
    }
    final occurredAt = DateTime.parse(rawOccurredAt).toUtc();

    final rawNote = json['note'];
    if (rawNote != null && rawNote is! String) {
      throw const FormatException('VaultEntry "note" must be a String or null.');
    }

    return VaultEntry(
      type: VaultRecordTypeX.fromWire(rawType),
      accountId: rawAccountId,
      amountMinor: amountMinor,
      currency: rawCurrency,
      occurredAt: occurredAt,
      note: rawNote as String?,
    );
  }

  Uint8List toBytes() => Uint8List.fromList(utf8.encode(jsonEncode(toJson())));

  static VaultEntry fromBytes(List<int> bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'VaultEntry payload must decode to a JSON object.',
      );
    }
    return fromJson(decoded);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VaultEntry &&
        other.type == type &&
        other.accountId == accountId &&
        other.amountMinor == amountMinor &&
        other.currency == currency &&
        other.occurredAt == occurredAt &&
        other.note == note;
  }

  @override
  int get hashCode => Object.hash(
        type,
        accountId,
        amountMinor,
        currency,
        occurredAt,
        note,
      );

  @override
  String toString() =>
      'VaultEntry(type: ${type.wire}, accountId: $accountId, amountMinor: $amountMinor, currency: $currency, occurredAt: ${occurredAt.toIso8601String()}, note: $note)';
}
