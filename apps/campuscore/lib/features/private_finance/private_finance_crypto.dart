import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:campuscore_private_vault/campuscore_private_vault.dart';

import 'private_finance_models.dart';

class VaultUnlockException implements Exception {
  const VaultUnlockException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Result of creating a new vault: the key bundle, unlocked key, and the
/// recovery envelope record that a new device can fetch and open with the
/// recovery code.
class CreatedVault {
  const CreatedVault({
    required this.bundle,
    required this.key,
    required this.recoveryEnvelope,
  });
  final VaultKeyBundle bundle;
  final VaultKey key;
  final SealedBytes recoveryEnvelope;
}

class RecoveredVault {
  const RecoveredVault({
    required this.bundle,
    required this.key,
    required this.recoveryEnvelope,
  });
  final VaultKeyBundle bundle;
  final VaultKey key;
  final SealedBytes recoveryEnvelope;
}

/// Client-side key wrapping and record sealing for the owner private vault.
///
/// A random 32-byte data key encrypts every vault record. The data key is
/// wrapped with a key derived from the owner's PIN and again with the recovery
/// code. The recovery-wrapped bundle is kept as one sealed vault record so a
/// new device can restore the key with the recovery code alone. The server
/// never sees the data key or any plaintext.
class PrivateVaultCrypto {
  const PrivateVaultCrypto({this.iterations = 100000});

  final int iterations;

  static const String _wrapContext = 'campuscore-private-finance-key-wrap-v1';
  static const String _recoveryContext =
      'campuscore-private-finance-recovery-v1';
  static const String _exportContext = 'campuscore-private-export-v1';

  Future<CreatedVault> createVault({
    required String pin,
    required String recoveryCode,
    int keyVersion = 1,
  }) async {
    if (pin.trim().length < 4) {
      throw const VaultUnlockException('PIN must have at least 4 characters.');
    }
    if (recoveryCode.trim().length < 8) {
      throw const VaultUnlockException(
        'Recovery code must have at least 8 characters.',
      );
    }
    final rng = Random.secure();
    final dataKeyBytes = Uint8List.fromList(
      List<int>.generate(32, (_) => rng.nextInt(256)),
    );
    final pinSalt = await newSalt();
    final recoverySalt = await newSalt();
    final pinWrapKey = await deriveVaultKey(
      secret: pin,
      recoveryCode: _wrapContext,
      salt: pinSalt,
      iterations: iterations,
    );
    final recoveryWrapKey = await deriveVaultKey(
      secret: recoveryCode,
      recoveryCode: _wrapContext,
      salt: recoverySalt,
      iterations: iterations,
    );
    final pinSealed = await vaultEncrypt(pinWrapKey, dataKeyBytes);
    final recoverySealed = await vaultEncrypt(recoveryWrapKey, dataKeyBytes);
    final dataKey = VaultKey.fromBytes(dataKeyBytes);
    final check = await keyCheck(dataKey);
    pinWrapKey.dispose();
    recoveryWrapKey.dispose();
    final bundle = VaultKeyBundle(
      pinSalt: pinSalt,
      recoverySalt: recoverySalt,
      wrappedByPin: SealedBytes(
        ciphertext: pinSealed.ciphertext,
        nonce: pinSealed.nonce,
      ),
      wrappedByRecovery: SealedBytes(
        ciphertext: recoverySealed.ciphertext,
        nonce: recoverySealed.nonce,
      ),
      keyCheck: check,
      iterations: iterations,
      keyVersion: keyVersion,
    );
    final envelope = await _sealRecoveryEnvelope(
      bundle,
      dataKeyBytes,
      recoveryCode,
    );
    return CreatedVault(
      bundle: bundle,
      key: dataKey,
      recoveryEnvelope: envelope,
    );
  }

  Future<VaultKey> unlockWithPin(VaultKeyBundle bundle, String pin) async {
    final wrapKey = await deriveVaultKey(
      secret: pin,
      recoveryCode: _wrapContext,
      salt: bundle.pinSalt,
      iterations: bundle.iterations,
    );
    return _unwrap(bundle, wrapKey, bundle.wrappedByPin);
  }

  Future<VaultKey> unlockWithRecovery(
    VaultKeyBundle bundle,
    String recoveryCode,
  ) async {
    final wrapKey = await deriveVaultKey(
      secret: recoveryCode,
      recoveryCode: _wrapContext,
      salt: bundle.recoverySalt,
      iterations: bundle.iterations,
    );
    return _unwrap(bundle, wrapKey, bundle.wrappedByRecovery);
  }

  Future<VaultKey> _unwrap(
    VaultKeyBundle bundle,
    VaultKey wrapKey,
    SealedBytes sealed,
  ) async {
    try {
      final raw = await vaultDecrypt(wrapKey, sealed.ciphertext, sealed.nonce);
      final key = VaultKey.fromBytes(raw);
      if (!await verifyKeyCheck(key, bundle.keyCheck)) {
        throw const VaultUnlockException(
          'Wrong PIN, recovery code or damaged vault key.',
        );
      }
      return key;
    } on VaultUnlockException {
      rethrow;
    } catch (_) {
      throw const VaultUnlockException(
        'Wrong PIN, recovery code or damaged vault key.',
      );
    } finally {
      wrapKey.dispose();
    }
  }

  Future<SealedBytes> _sealRecoveryEnvelope(
    VaultKeyBundle bundle,
    List<int> dataKeyBytes,
    String recoveryCode,
  ) async {
    final salt = await newSalt();
    final key = await deriveVaultKey(
      secret: recoveryCode,
      recoveryCode: _recoveryContext,
      salt: salt,
      iterations: iterations,
    );
    final plain = utf8.encode(
      jsonEncode(<String, Object?>{
        'bundle': bundle.toJson(),
        'dataKey': base64Encode(dataKeyBytes),
      }),
    );
    final sealed = await vaultEncrypt(key, plain);
    key.dispose();
    return SealedBytes(
      ciphertext: <int>[...salt, ...sealed.ciphertext],
      nonce: sealed.nonce,
    );
  }

  /// Opens the recovery envelope record fetched from the server on a new
  /// device, using only the recovery code.
  Future<RecoveredVault> openRecoveryEnvelope(
    SealedBytes envelope,
    String recoveryCode,
  ) async {
    try {
      if (envelope.ciphertext.length <= 16)
        throw const FormatException('short envelope');
      final salt = envelope.ciphertext.sublist(0, 16);
      final body = envelope.ciphertext.sublist(16);
      final key = await deriveVaultKey(
        secret: recoveryCode,
        recoveryCode: _recoveryContext,
        salt: salt,
        iterations: iterations,
      );
      final List<int> plain;
      try {
        plain = await vaultDecrypt(key, body, envelope.nonce);
      } finally {
        key.dispose();
      }
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is! Map) throw const FormatException('bad envelope');
      final bundle = VaultKeyBundle.fromJson(
        Map<String, Object?>.from(decoded['bundle'] as Map),
      );
      final dataKey = VaultKey.fromBytes(base64Decode('${decoded['dataKey']}'));
      if (!await verifyKeyCheck(dataKey, bundle.keyCheck)) {
        throw const FormatException('key check failed');
      }
      return RecoveredVault(
        bundle: bundle,
        key: dataKey,
        recoveryEnvelope: envelope,
      );
    } catch (_) {
      throw const VaultUnlockException(
        'Wrong recovery code or damaged recovery record.',
      );
    }
  }

  /// Seals the current bundle for a recovery code. Used after a PIN change so
  /// a new device recovers the new bundle, and for recovery code rotation.
  Future<SealedBytes> sealRecoveryEnvelopeForCode({
    required VaultKeyBundle bundle,
    required VaultKey key,
    required String recoveryCode,
  }) async {
    final dataKeyBytes = await key.extractBytes();
    return _sealRecoveryEnvelope(bundle, dataKeyBytes, recoveryCode);
  }

  /// Rotates the recovery code: rewraps the data key with the new code and
  /// returns the updated bundle plus a new recovery envelope. The old code no
  /// longer opens the new envelope.
  Future<RotatedRecovery> rotateRecovery({
    required VaultKeyBundle bundle,
    required VaultKey key,
    required String newRecoveryCode,
  }) async {
    if (newRecoveryCode.trim().length < 8) {
      throw const VaultUnlockException('Recovery code must have at least 8 characters.');
    }
    final dataKeyBytes = await key.extractBytes();
    if (dataKeyBytes.length != 32) {
      throw const VaultUnlockException('The vault key has the wrong length.');
    }
    final recoverySalt = await newSalt();
    final recoveryKey = await deriveVaultKey(
      secret: newRecoveryCode,
      recoveryCode: _wrapContext,
      salt: recoverySalt,
      iterations: iterations,
    );
    final sealed = await vaultEncrypt(recoveryKey, dataKeyBytes);
    recoveryKey.dispose();
    final next = bundle.copyWith(
      recoverySalt: recoverySalt,
      wrappedByRecovery: SealedBytes(ciphertext: sealed.ciphertext, nonce: sealed.nonce),
      keyVersion: bundle.keyVersion + 1,
    );
    final envelope = await _sealRecoveryEnvelope(next, dataKeyBytes, newRecoveryCode);
    return RotatedRecovery(bundle: next, envelope: envelope);
  }

  /// Sets a new PIN by rewrapping the existing data key. Vault records stay
  /// valid because the data key does not change.
  Future<VaultKeyBundle> rewrapPin({
    required VaultKeyBundle bundle,
    required VaultKey key,
    required String newPin,
  }) async {
    if (newPin.trim().length < 4) {
      throw const VaultUnlockException('PIN must have at least 4 characters.');
    }
    final dataKeyBytes = await key.extractBytes();
    if (dataKeyBytes.length != 32) {
      throw const VaultUnlockException('The vault key has the wrong length.');
    }
    final pinSalt = await newSalt();
    final pinWrapKey = await deriveVaultKey(
      secret: newPin,
      recoveryCode: _wrapContext,
      salt: pinSalt,
      iterations: iterations,
    );
    final pinSealed = await vaultEncrypt(pinWrapKey, dataKeyBytes);
    pinWrapKey.dispose();
    return bundle.copyWith(
      pinSalt: pinSalt,
      wrappedByPin: SealedBytes(
        ciphertext: pinSealed.ciphertext,
        nonce: pinSealed.nonce,
      ),
      keyVersion: bundle.keyVersion + 1,
    );
  }

  Future<SealedBytes> sealRecord(VaultKey key, PrivateRecord record) async {
    final sealed = await vaultEncrypt(key, record.toJsonBytes());
    return SealedBytes(ciphertext: sealed.ciphertext, nonce: sealed.nonce);
  }

  Future<PrivateRecord> openRecord(
    VaultKey key,
    List<int> ciphertext,
    List<int> nonce,
  ) async {
    final plain = await vaultDecrypt(key, ciphertext, nonce);
    final decoded = jsonDecode(utf8.decode(plain));
    if (decoded is! Map) {
      throw const FormatException('Vault record is not a JSON object.');
    }
    return PrivateRecord.fromJson(Map<String, Object?>.from(decoded));
  }

  /// Password-protected export envelope. Wrong password fails authentication.
  Future<PasswordExport> sealExport({
    required String password,
    required String fileName,
    required String content,
    required String watermark,
    List<int>? salt,
  }) async {
    if (password.trim().length < 4) {
      throw const VaultUnlockException(
        'Export password must have at least 4 characters.',
      );
    }
    final exportSalt = salt ?? await newSalt();
    final saltCopy = Uint8List.fromList(exportSalt);
    final wrapKey = await deriveVaultKey(
      secret: password,
      recoveryCode: _exportContext,
      salt: saltCopy,
      iterations: iterations,
    );
    final sealed = await vaultEncrypt(wrapKey, utf8.encode(content));
    wrapKey.dispose();
    return PasswordExport(
      fileName: fileName,
      salt: saltCopy,
      ciphertext: sealed.ciphertext,
      nonce: sealed.nonce,
      iterations: iterations,
      watermark: watermark,
      format: 'encrypted-csv',
    );
  }

  Future<String> openExport(PasswordExport export, String password) async {
    final wrapKey = await deriveVaultKey(
      secret: password,
      recoveryCode: _exportContext,
      salt: export.salt,
      iterations: export.iterations,
    );
    try {
      final plain = await vaultDecrypt(
        wrapKey,
        export.ciphertext,
        export.nonce,
      );
      return utf8.decode(plain);
    } catch (_) {
      throw const VaultUnlockException(
        'Wrong export password or damaged export.',
      );
    } finally {
      wrapKey.dispose();
    }
  }
}

class RotatedRecovery {
  const RotatedRecovery({required this.bundle, required this.envelope});
  final VaultKeyBundle bundle;
  final SealedBytes envelope;
}

class PasswordExport {
  const PasswordExport({
    required this.fileName,
    required this.salt,
    required this.ciphertext,
    required this.nonce,
    required this.iterations,
    required this.watermark,
    required this.format,
  });

  final String fileName;
  final List<int> salt;
  final List<int> ciphertext;
  final List<int> nonce;
  final int iterations;
  final String watermark;
  final String format;

  Map<String, Object?> toJson() => <String, Object?>{
        'fileName': fileName,
        'salt': base64Encode(salt),
        'ciphertext': base64Encode(ciphertext),
        'nonce': base64Encode(nonce),
        'iterations': iterations,
        'watermark': watermark,
        'format': format,
      };

  factory PasswordExport.fromJson(Map<String, Object?> json) => PasswordExport(
    fileName: '${json['fileName'] ?? ''}',
    salt: base64Decode('${json['salt'] ?? ''}'),
    ciphertext: base64Decode('${json['ciphertext'] ?? ''}'),
    nonce: base64Decode('${json['nonce'] ?? ''}'),
    iterations: (json['iterations'] as num?)?.toInt() ?? 100000,
    watermark: '${json['watermark'] ?? ''}',
    format: '${json['format'] ?? 'encrypted-csv'}',
  );
}

extension on PrivateRecord {
  Uint8List toJsonBytes() =>
      Uint8List.fromList(utf8.encode(jsonEncode(toJson())));
}
