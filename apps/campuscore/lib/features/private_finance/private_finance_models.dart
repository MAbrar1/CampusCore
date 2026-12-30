/// Plaintext private finance models. These objects live only on the owner's
/// device; the server stores them solely as ciphertext.
library;

import 'dart:convert';

List<String> _stringList(Object? value) => <String>[
  if (value is List)
    for (final item in value)
      if (item != null) '$item',
];

int _intOf(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

/// One private finance record. `kind` matches the vault record types allowed by
/// the server: account, income, expense, bill, budget, loan, goal or note.
/// Structured extra fields live in [meta]; the server never reads them.
class PrivateRecord {
  const PrivateRecord({
    required this.id,
    required this.kind,
    this.amountMinor = 0,
    this.currency = 'PKR',
    required this.occurredAt,
    this.category = 'other',
    this.note = '',
    this.accountId = 'cash',
    this.meta = const <String, Object?>{},
    this.revision = 1,
    this.deviceOperationId = '',
  });

  final String id;
  final String kind;
  final int amountMinor;
  final String currency;
  final DateTime occurredAt;
  final String category;
  final String note;
  final String accountId;
  final Map<String, Object?> meta;
  final int revision;
  final String deviceOperationId;

  static const List<String> kinds = <String>[
    'account',
    'income',
    'expense',
    'bill',
    'budget',
    'loan',
    'goal',
    'note',
  ];

  PrivateRecord copyWith({
    String? id,
    String? kind,
    int? amountMinor,
    String? currency,
    DateTime? occurredAt,
    String? category,
    String? note,
    String? accountId,
    Map<String, Object?>? meta,
    int? revision,
    String? deviceOperationId,
  }) => PrivateRecord(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    amountMinor: amountMinor ?? this.amountMinor,
    currency: currency ?? this.currency,
    occurredAt: occurredAt ?? this.occurredAt,
    category: category ?? this.category,
    note: note ?? this.note,
    accountId: accountId ?? this.accountId,
    meta: meta ?? this.meta,
    revision: revision ?? this.revision,
    deviceOperationId: deviceOperationId ?? this.deviceOperationId,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'kind': kind,
    'amountMinor': amountMinor,
    'currency': currency,
    'occurredAt': occurredAt.toUtc().toIso8601String(),
    'category': category,
    'note': note,
    'accountId': accountId,
    'meta': meta,
    'revision': revision,
  };

  factory PrivateRecord.fromJson(Map<String, Object?> json) => PrivateRecord(
    id: '${json['id'] ?? ''}',
    kind: '${json['kind'] ?? 'note'}',
    amountMinor: _intOf(json['amountMinor']),
    currency: '${json['currency'] ?? 'PKR'}',
    occurredAt:
        DateTime.tryParse('${json['occurredAt'] ?? ''}')?.toUtc() ??
        DateTime.utc(1970),
    category: '${json['category'] ?? 'other'}',
    note: '${json['note'] ?? ''}',
    accountId: '${json['accountId'] ?? 'cash'}',
    meta: json['meta'] is Map
        ? Map<String, Object?>.from(json['meta'] as Map)
        : const <String, Object?>{},
    revision: _intOf(json['revision']),
  );
}

/// One sealed ciphertext record as it travels to and from the vault API.
class SealedVaultRecord {
  const SealedVaultRecord({
    required this.operationId,
    required this.recordType,
    required this.ciphertext,
    required this.nonce,
    required this.keyVersion,
    this.id = '',
    this.createdAt = '',
  });

  final String operationId;
  final String recordType;
  final List<int> ciphertext;
  final List<int> nonce;
  final int keyVersion;
  final String id;
  final String createdAt;

  factory SealedVaultRecord.fromJson(Map<String, Object?> json) =>
      SealedVaultRecord(
        id: '${json['id'] ?? ''}',
        operationId: '${json['operationId'] ?? ''}',
        recordType: '${json['recordType'] ?? 'note'}',
        ciphertext: _b64(json['ciphertext']),
        nonce: _b64(json['nonce']),
        keyVersion: _intOf(json['keyVersion']),
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

List<int> _b64(Object? value) {
  if (value is String && value.isNotEmpty) {
    try {
      return base64Decode(value);
    } catch (_) {
      return const <int>[];
    }
  }
  return const <int>[];
}

/// Wrapped data key, salts and key check. Stored on the device only; the key
/// check blob goes to the server header so a new device can verify unlock.
class VaultKeyBundle {
  const VaultKeyBundle({
    required this.pinSalt,
    required this.recoverySalt,
    required this.wrappedByPin,
    required this.wrappedByRecovery,
    required this.keyCheck,
    this.iterations = 100000,
    this.keyVersion = 1,
  });

  final List<int> pinSalt;
  final List<int> recoverySalt;
  final SealedBytes wrappedByPin;
  final SealedBytes wrappedByRecovery;
  final List<int> keyCheck;
  final int iterations;
  final int keyVersion;

  VaultKeyBundle copyWith({
    List<int>? pinSalt,
    List<int>? recoverySalt,
    SealedBytes? wrappedByPin,
    SealedBytes? wrappedByRecovery,
    int? keyVersion,
  }) => VaultKeyBundle(
    pinSalt: pinSalt ?? this.pinSalt,
    recoverySalt: recoverySalt ?? this.recoverySalt,
    wrappedByPin: wrappedByPin ?? this.wrappedByPin,
    wrappedByRecovery: wrappedByRecovery ?? this.wrappedByRecovery,
    keyCheck: keyCheck,
    iterations: iterations,
    keyVersion: keyVersion ?? this.keyVersion,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'pinSalt': base64Encode(pinSalt),
    'recoverySalt': base64Encode(recoverySalt),
    'wrappedByPin': wrappedByPin.toJson(),
    'wrappedByRecovery': wrappedByRecovery.toJson(),
    'keyCheck': base64Encode(keyCheck),
    'iterations': iterations,
    'keyVersion': keyVersion,
  };

  factory VaultKeyBundle.fromJson(Map<String, Object?> json) => VaultKeyBundle(
    pinSalt: _b64(json['pinSalt']),
    recoverySalt: _b64(json['recoverySalt']),
    wrappedByPin: SealedBytes.fromJson(
      Map<String, Object?>.from(json['wrappedByPin'] as Map),
    ),
    wrappedByRecovery: SealedBytes.fromJson(
      Map<String, Object?>.from(json['wrappedByRecovery'] as Map),
    ),
    keyCheck: _b64(json['keyCheck']),
    iterations: _intOf(json['iterations']),
    keyVersion: _intOf(json['keyVersion']),
  );
}

class SealedBytes {
  const SealedBytes({required this.ciphertext, required this.nonce});

  final List<int> ciphertext;
  final List<int> nonce;

  Map<String, Object?> toJson() => <String, Object?>{
    'ciphertext': base64Encode(ciphertext),
    'nonce': base64Encode(nonce),
  };

  factory SealedBytes.fromJson(Map<String, Object?> json) => SealedBytes(
    ciphertext: _b64(json['ciphertext']),
    nonce: _b64(json['nonce']),
  );
}

/// School-side owner draw request. No private vault detail is present.
class OwnerDrawRequest {
  const OwnerDrawRequest({
    this.id = '',
    this.branchId = '',
    this.direction = 'draw',
    this.amountMinor = 0,
    this.currency = 'PKR',
    this.purpose = '',
    this.vaultRef = '',
    this.status = 'pending',
    this.approvedBy = '',
    this.decidedAt = '',
    this.createdAt = '',
  });

  final String id;
  final String branchId;
  final String direction;
  final int amountMinor;
  final String currency;
  final String purpose;
  final String vaultRef;
  final String status;
  final String approvedBy;
  final String decidedAt;
  final String createdAt;

  factory OwnerDrawRequest.fromJson(Map<String, Object?> json) =>
      OwnerDrawRequest(
        id: '${json['id'] ?? ''}',
        branchId: '${json['branchId'] ?? ''}',
        direction: '${json['direction'] ?? 'draw'}',
        amountMinor: _intOf(json['amountMinor']),
        currency: '${json['currency'] ?? 'PKR'}',
        purpose: '${json['purpose'] ?? ''}',
        vaultRef: '${json['vaultRef'] ?? ''}',
        status: '${json['status'] ?? 'pending'}',
        approvedBy: '${json['approvedBy'] ?? ''}',
        decidedAt: '${json['decidedAt'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

/// School-side posted owner draw.
class OwnerDraw {
  const OwnerDraw({
    this.id = '',
    this.direction = 'draw',
    this.amountMinor = 0,
    this.currency = 'PKR',
    this.purpose = '',
    this.approvedBy = '',
    this.vaultRef = '',
    this.journalId = '',
    this.postedAt = '',
  });

  final String id;
  final String direction;
  final int amountMinor;
  final String currency;
  final String purpose;
  final String approvedBy;
  final String vaultRef;
  final String journalId;
  final String postedAt;

  factory OwnerDraw.fromJson(Map<String, Object?> json) => OwnerDraw(
    id: '${json['id'] ?? ''}',
    direction: '${json['direction'] ?? 'draw'}',
    amountMinor: _intOf(json['amountMinor']),
    currency: '${json['currency'] ?? 'PKR'}',
    purpose: '${json['purpose'] ?? ''}',
    approvedBy: '${json['approvedBy'] ?? ''}',
    vaultRef: '${json['vaultRef'] ?? ''}',
    journalId: '${json['journalId'] ?? ''}',
    postedAt: '${json['postedAt'] ?? ''}',
  );
}

/// One device registered to the owner's private vault. A wiped device can no
/// longer fetch or append vault ciphertext.
class VaultDevice {
  const VaultDevice({
    required this.deviceId,
    this.deviceName = '',
    this.state = 'active',
    this.createdAt = '',
    this.lastSeenAt = '',
    this.wipedAt = '',
  });

  final String deviceId;
  final String deviceName;
  final String state;
  final String createdAt;
  final String lastSeenAt;
  final String wipedAt;

  bool get isWiped => state == 'wiped';

  factory VaultDevice.fromJson(Map<String, Object?> json) => VaultDevice(
    deviceId: '${json['deviceId'] ?? ''}',
    deviceName: '${json['deviceName'] ?? ''}',
    state: '${json['state'] ?? 'active'}',
    createdAt: '${json['createdAt'] ?? ''}',
    lastSeenAt: '${json['lastSeenAt'] ?? ''}',
    wipedAt: '${json['wipedAt'] ?? ''}',
  );
}

List<String> stringListOf(Object? value) => _stringList(value);
