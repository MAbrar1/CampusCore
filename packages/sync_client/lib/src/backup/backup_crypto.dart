import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../db/workspace_key.dart';
import 'backup_archive.dart';

/// Backups are sealed under the same 32-byte workspace key.
const int kBackupKeyLength = kWorkspaceKeyLengthBytes;
const int kBackupNonceLength = 12;
const int kBackupTagLength = 16;

/// Seals backup plaintext with AES-256-GCM.
///
/// [aad] is the canonical header. A changed row count, scope or cursor makes
/// authentication fail even when the ciphertext itself is untouched.
Future<({Uint8List nonce, Uint8List ciphertext})> sealBackup({
  required List<int> key,
  required List<int> plaintext,
  required List<int> aad,
}) async {
  _requireKey(key);
  final algorithm = AesGcm.with256bits();
  final nonce = algorithm.newNonce();
  if (nonce.length != kBackupNonceLength) {
    throw StateError('unexpected AES-GCM nonce length ${nonce.length}');
  }
  final box = await algorithm.encrypt(
    plaintext,
    secretKey: SecretKey(key),
    nonce: nonce,
    aad: aad,
  );
  final out = Uint8List(box.cipherText.length + box.mac.bytes.length);
  out.setRange(0, box.cipherText.length, box.cipherText);
  out.setRange(box.cipherText.length, out.length, box.mac.bytes);
  return (nonce: Uint8List.fromList(nonce), ciphertext: out);
}

/// Opens a sealed backup. A wrong key or any tampering throws
/// [BackupIntegrityException]; plaintext is never returned on failure.
Future<Uint8List> openBackup({
  required List<int> key,
  required List<int> ciphertext,
  required List<int> nonce,
  required List<int> aad,
}) async {
  _requireKey(key);
  if (nonce.length != kBackupNonceLength) {
    throw const BackupFormatException('bad_nonce', 'nonce must be 12 bytes');
  }
  if (ciphertext.length < kBackupTagLength) {
    throw const BackupIntegrityException('truncated', 'ciphertext is too short');
  }
  final macStart = ciphertext.length - kBackupTagLength;
  final box = SecretBox(
    ciphertext.sublist(0, macStart),
    nonce: nonce,
    mac: Mac(ciphertext.sublist(macStart)),
  );
  try {
    final plain = await AesGcm.with256bits().decrypt(
      box,
      secretKey: SecretKey(key),
      aad: aad,
    );
    return Uint8List.fromList(plain);
  } on SecretBoxAuthenticationError {
    throw const BackupIntegrityException(
      'authentication_failed',
      'the backup key is wrong or the file was tampered with',
    );
  }
}

void _requireKey(List<int> key) => requireWorkspaceKey(key, label: 'backup key');
