import 'dart:convert';
import 'dart:typed_data';

import '../outbox/canonical_json.dart';

/// Wire format of a CampusCore local backup file.
///
/// Layout: `"CCBK1\n"` (6 bytes) | uint32 header length (big endian) | UTF-8
/// canonical JSON header | AES-GCM ciphertext (ciphertext followed by a 16-byte
/// tag). The header is authenticated as AES-GCM additional data, so editing the
/// scope, cursor or row counts is detected even before the database opens.
const String kBackupFormat = 'campuscore.backup.v1';

/// Legacy readable name kept next to the format string for logs.
const String kBackupFileExtension = '.ccb';

const List<int> kBackupMagic = <int>[0x43, 0x43, 0x42, 0x4b, 0x31, 0x0a];

/// Tenant, branch and device scope of a restore point. Scope ids are not PII.
class BackupScope {
  const BackupScope({
    required this.tenantId,
    required this.branchId,
    required this.deviceId,
  });

  final String tenantId;
  final String branchId;
  final String deviceId;

  Map<String, Object?> toJson() => <String, Object?>{
        'tenantId': tenantId,
        'branchId': branchId,
        'deviceId': deviceId,
      };

  static BackupScope fromJson(Object? json) {
    if (json is! Map) {
      throw const BackupFormatException('scope_missing', 'backup scope is missing');
    }
    return BackupScope(
      tenantId: _requiredString(json, 'tenantId'),
      branchId: _requiredString(json, 'branchId'),
      deviceId: _requiredString(json, 'deviceId'),
    );
  }
}

/// One verified restore point. Everything except [nonce] and
/// [ciphertextSha256] is authenticated by AES-GCM additional data.
class BackupManifest {
  BackupManifest({
    required this.backupId,
    required this.createdAt,
    required this.schemaVersion,
    required this.scope,
    required this.cursor,
    required this.rowCounts,
    required this.plaintextBytes,
    required this.plaintextSha256,
    required this.nonce,
    required this.ciphertextSha256,
  });

  final String backupId;
  final DateTime createdAt;
  final int schemaVersion;
  final BackupScope scope;

  /// Last applied pull cursor inside the snapshot. A new device pulls after it.
  final int cursor;
  final Map<String, int> rowCounts;
  final int plaintextBytes;
  final String plaintextSha256;

  /// 12-byte AES-GCM nonce.
  final Uint8List nonce;

  /// SHA-256 of the ciphertext, stored so a truncated file fails before decrypt.
  final String ciphertextSha256;

  /// The exact bytes protected by AES-GCM additional data.
  List<int> authenticatedBytes() => utf8.encode(canonicalJson(<String, Object?>{
        'format': kBackupFormat,
        'backupId': backupId,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'schemaVersion': schemaVersion,
        'scope': scope.toJson(),
        'cursor': cursor,
        'rowCounts': rowCounts,
        'plaintextBytes': plaintextBytes,
        'plaintextSha256': plaintextSha256,
      }));

  Map<String, Object?> toJson() => <String, Object?>{
        ...jsonDecode(utf8.decode(authenticatedBytes())) as Map<String, Object?>,
        'nonce': base64Encode(nonce),
        'ciphertextSha256': ciphertextSha256,
      };

  factory BackupManifest.fromJson(Object? json) {
    if (json is! Map) {
      throw const BackupFormatException('header_missing', 'backup header is missing');
    }
    if (json['format'] != kBackupFormat) {
      throw BackupFormatException(
        'unsupported_format',
        'expected $kBackupFormat, found ${json['format']}',
      );
    }
    final rawCounts = json['rowCounts'];
    if (rawCounts is! Map) {
      throw const BackupFormatException('row_counts_missing', 'row counts are missing');
    }
    final counts = <String, int>{};
    for (final entry in rawCounts.entries) {
      final value = entry.value;
      if (value is! num || value.isNegative || value != value.truncate()) {
        throw BackupFormatException(
          'bad_row_count',
          'row count for ${entry.key} is not a whole number',
        );
      }
      counts['${entry.key}'] = value.toInt();
    }
    final schemaVersion = json['schemaVersion'];
    final cursor = json['cursor'];
    final plaintextBytes = json['plaintextBytes'];
    if (schemaVersion is! int || schemaVersion < 1) {
      throw const BackupFormatException('bad_schema_version', 'schema version must be >= 1');
    }
    if (cursor is! int || cursor < 0) {
      throw const BackupFormatException('bad_cursor', 'cursor must be >= 0');
    }
    if (plaintextBytes is! int || plaintextBytes < 0) {
      throw const BackupFormatException('bad_length', 'plaintext length must be >= 0');
    }
    final createdAt = DateTime.tryParse('${json['createdAt']}')?.toUtc();
    if (createdAt == null) {
      throw const BackupFormatException('bad_time', 'created time is not ISO-8601');
    }
    final nonce = _decodeBase64('nonce', json['nonce']);
    if (nonce.length != 12) {
      throw const BackupFormatException('bad_nonce', 'nonce must be 12 bytes');
    }
    final plaintextSha = _requiredString(json, 'plaintextSha256');
    final ciphertextSha = _requiredString(json, 'ciphertextSha256');
    if (!_isSha256(plaintextSha) || !_isSha256(ciphertextSha)) {
      throw const BackupFormatException('bad_hash', 'a checksum is not a SHA-256 hex digest');
    }
    return BackupManifest(
      backupId: _requiredString(json, 'backupId'),
      createdAt: createdAt,
      schemaVersion: schemaVersion,
      scope: BackupScope.fromJson(json['scope']),
      cursor: cursor,
      rowCounts: Map<String, int>.unmodifiable(counts),
      plaintextBytes: plaintextBytes,
      plaintextSha256: plaintextSha,
      nonce: nonce,
      ciphertextSha256: ciphertextSha,
    );
  }
}

/// A parsed backup file: authenticated header plus ciphertext.
class BackupArchive {
  const BackupArchive({required this.manifest, required this.ciphertext});

  final BackupManifest manifest;
  final Uint8List ciphertext;

  Uint8List encode() {
    final header = utf8.encode(canonicalJson(manifest.toJson()));
    final out = Uint8List(kBackupMagic.length + 4 + header.length + ciphertext.length);
    out.setRange(0, kBackupMagic.length, kBackupMagic);
    ByteData.view(out.buffer).setUint32(kBackupMagic.length, header.length, Endian.big);
    out.setRange(kBackupMagic.length + 4, kBackupMagic.length + 4 + header.length, header);
    out.setRange(kBackupMagic.length + 4 + header.length, out.length, ciphertext);
    return out;
  }

  /// Parses the container and checks the ciphertext checksum. It does not
  /// decrypt; tamper beyond the checksum is refused by [openBackup].
  static BackupArchive decode(Uint8List bytes) {
    if (bytes.length < kBackupMagic.length + 4 + 16) {
      throw const BackupFormatException('truncated', 'backup file is too short');
    }
    for (var i = 0; i < kBackupMagic.length; i++) {
      if (bytes[i] != kBackupMagic[i]) {
        throw const BackupFormatException('bad_magic', 'not a CampusCore backup file');
      }
    }
    final headerLength =
        ByteData.sublistView(bytes, kBackupMagic.length, kBackupMagic.length + 4)
            .getUint32(0, Endian.big);
    final cipherStart = kBackupMagic.length + 4 + headerLength;
    if (headerLength <= 0 || cipherStart >= bytes.length) {
      throw const BackupFormatException('bad_header_length', 'backup header length is invalid');
    }
    final headerBytes = bytes.sublist(kBackupMagic.length + 4, cipherStart);
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(headerBytes));
    } on FormatException {
      throw const BackupFormatException('bad_header', 'backup header is not valid JSON');
    }
    final manifest = BackupManifest.fromJson(decoded);
    final ciphertext = Uint8List.fromList(bytes.sublist(cipherStart));
    if (sha256Hex(ciphertext) != manifest.ciphertextSha256) {
      throw const BackupIntegrityException(
        'ciphertext_checksum',
        'the backup content does not match its checksum',
      );
    }
    return BackupArchive(manifest: manifest, ciphertext: ciphertext);
  }
}

/// The file is structurally invalid. Nothing was decrypted.
class BackupFormatException implements Exception {
  const BackupFormatException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'BackupFormatException($code): $message';
}

/// The file was readable but failed authentication or a content check.
class BackupIntegrityException implements Exception {
  const BackupIntegrityException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'BackupIntegrityException($code): $message';
}

String _requiredString(Map<dynamic, dynamic> json, String key) {
  final value = json[key];
  if (value is String && value.trim().isNotEmpty) return value;
  throw BackupFormatException('$key', 'backup field "$key" is missing');
}

Uint8List _decodeBase64(String key, Object? value) {
  if (value is! String || value.isEmpty) {
    throw BackupFormatException('$key', 'backup field "$key" is missing');
  }
  try {
    return base64Decode(value);
  } on FormatException {
    throw BackupFormatException('$key', 'backup field "$key" is not base64');
  }
}

bool _isSha256(String value) => RegExp(r'^[0-9a-f]{64}$').hasMatch(value);
