import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

const int kVaultKeyVersion = 1;
const int kAesGcmNonceLength = 12;
const int kAesGcmTagLength = 16;
const int kVaultSaltLength = 16;
const int kDefaultPbkdf2Iterations = 600000;
const String _kKeyCheckPlaintext = 'campuscore-vault-ok-v$kVaultKeyVersion';

class VaultKey {
  VaultKey._(this._key);

  /// Builds a key from 32 raw bytes, for a data key wrapped by a PIN and a
  /// recovery code (owner private finance vault, PF-01/PF-02).
  factory VaultKey.fromBytes(List<int> bytes) {
    if (bytes.length != 32) {
      throw ArgumentError.value(bytes.length, 'bytes.length', 'A vault key must be 32 bytes.');
    }
    return VaultKey._(SecretKey(bytes));
  }

  final SecretKey _key;

  /// Copies the raw key bytes for client-side key rewrapping (PIN change and
  /// recovery). Callers must not log or send these bytes.
  Future<List<int>> extractBytes() => _key.extractBytes();
  bool _disposed = false;

  SecretKey get secretKey {
    if (_disposed) {
      throw StateError('VaultKey has already been disposed.');
    }
    return _key;
  }

  bool get isDisposed => _disposed;

  void dispose() {
    _disposed = true;
  }
}

Uint8List _lengthPrefixedBytes(String value) {
  final raw = utf8.encode(value);
  final out = Uint8List(4 + raw.length);
  ByteData.view(out.buffer).setUint32(0, raw.length, Endian.big);
  out.setRange(4, out.length, raw);
  return out;
}

List<int> _buildKeyMaterial({
  required String secret,
  required String recoveryCode,
}) {
  final versionBytes = utf8.encode('campuscore-vault-v$kVaultKeyVersion');
  final secretPart = _lengthPrefixedBytes(secret);
  final recoveryPart = _lengthPrefixedBytes(recoveryCode);

  final combined = Uint8List(
    versionBytes.length + secretPart.length + recoveryPart.length,
  );
  var offset = 0;
  combined.setRange(offset, offset + versionBytes.length, versionBytes);
  offset += versionBytes.length;
  combined.setRange(offset, offset + secretPart.length, secretPart);
  offset += secretPart.length;
  combined.setRange(offset, offset + recoveryPart.length, recoveryPart);
  return combined;
}

Future<VaultKey> deriveVaultKey({
  required String secret,
  required String recoveryCode,
  required List<int> salt,
  int iterations = kDefaultPbkdf2Iterations,
}) async {
  if (salt.length < kVaultSaltLength) {
    throw ArgumentError.value(
      salt.length,
      'salt.length',
      'Salt must be at least $kVaultSaltLength bytes.',
    );
  }
  if (iterations < 100000) {
    throw ArgumentError.value(
      iterations,
      'iterations',
      'PBKDF2 iterations must be at least 100000.',
    );
  }

  final pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: iterations,
    bits: 256,
  );
  final key = await pbkdf2.deriveKey(
    secretKey: SecretKey(
      _buildKeyMaterial(secret: secret, recoveryCode: recoveryCode),
    ),
    nonce: salt,
  );
  return VaultKey._(key);
}

Future<Uint8List> newSalt({int length = kVaultSaltLength}) async {
  if (length < kVaultSaltLength) {
    throw ArgumentError.value(
      length,
      'length',
      'Salt length must be at least $kVaultSaltLength bytes.',
    );
  }
  final rng = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => rng.nextInt(256)),
  );
}

Future<({Uint8List ciphertext, Uint8List nonce})> vaultEncrypt(
  VaultKey key,
  List<int> plaintext,
) async {
  final algorithm = AesGcm.with256bits();
  final nonce = algorithm.newNonce();
  if (nonce.length != kAesGcmNonceLength) {
    throw StateError(
      'Unexpected AES-GCM nonce length: ${nonce.length} (expected $kAesGcmNonceLength).',
    );
  }

  final box = await algorithm.encrypt(
    plaintext,
    secretKey: key.secretKey,
    nonce: nonce,
  );
  final out = Uint8List(box.cipherText.length + box.mac.bytes.length);
  out.setRange(0, box.cipherText.length, box.cipherText);
  out.setRange(box.cipherText.length, out.length, box.mac.bytes);

  return (
    ciphertext: out,
    nonce: Uint8List.fromList(nonce),
  );
}

Future<Uint8List> vaultDecrypt(
  VaultKey key,
  List<int> ciphertext,
  List<int> nonce,
) async {
  if (nonce.length != kAesGcmNonceLength) {
    throw ArgumentError.value(
      nonce.length,
      'nonce.length',
      'AES-GCM nonce must be $kAesGcmNonceLength bytes.',
    );
  }
  if (ciphertext.length < kAesGcmTagLength) {
    throw StateError(
      'vault: ciphertext too short (${ciphertext.length} bytes, minimum $kAesGcmTagLength).',
    );
  }

  final macStart = ciphertext.length - kAesGcmTagLength;
  final ct = ciphertext.sublist(0, macStart);
  final macBytes = ciphertext.sublist(macStart);

  final algorithm = AesGcm.with256bits();
  final box = SecretBox(
    ct,
    nonce: nonce,
    mac: Mac(macBytes),
  );
  final plain = await algorithm.decrypt(box, secretKey: key.secretKey);
  return Uint8List.fromList(plain);
}

/// Self-contained key check blob: nonce(12) || ciphertext-with-mac.
Future<Uint8List> keyCheck(VaultKey key) async {
  final encrypted = await vaultEncrypt(key, utf8.encode(_kKeyCheckPlaintext));
  final out = Uint8List(kAesGcmNonceLength + encrypted.ciphertext.length);
  out.setRange(0, kAesGcmNonceLength, encrypted.nonce);
  out.setRange(kAesGcmNonceLength, out.length, encrypted.ciphertext);
  return out;
}

Future<bool> verifyKeyCheck(VaultKey key, List<int> blob) async {
  if (blob.length < kAesGcmNonceLength + kAesGcmTagLength) {
    return false;
  }
  try {
    final nonce = blob.sublist(0, kAesGcmNonceLength);
    final ct = blob.sublist(kAesGcmNonceLength);
    final plain = await vaultDecrypt(key, ct, nonce);
    return utf8.decode(plain) == _kKeyCheckPlaintext;
  } on SecretBoxAuthenticationError {
    return false;
  } on FormatException {
    return false;
  }
}
