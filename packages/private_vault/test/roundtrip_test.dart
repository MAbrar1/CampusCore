import 'dart:typed_data';

import 'package:campuscore_private_vault/campuscore_private_vault.dart';
import 'package:test/test.dart';

void main() {
  test('derive + encrypt + decrypt round trip', () async {
    final salt = await newSalt();
    final key = await deriveVaultKey(secret: 's3cret', recoveryCode: 'RECOVERY-123', salt: salt);
    final plain = Uint8List.fromList('hello vault'.codeUnits);
    final r = await vaultEncrypt(key, plain);
    final out = await vaultDecrypt(key, r.ciphertext, r.nonce);
    expect(out, equals(plain));
  });

  test('wrong key fails to decrypt', () async {
    final salt = await newSalt();
    final key = await deriveVaultKey(secret: 's3cret', recoveryCode: 'RECOVERY-123', salt: salt);
    final r = await vaultEncrypt(key, 'data'.codeUnits);
    final wrong = await deriveVaultKey(secret: 'other', recoveryCode: 'RECOVERY-123', salt: salt);
    expect(() => vaultDecrypt(wrong, r.ciphertext, r.nonce), throwsA(anything));
  });

  test('key check round trips', () async {
    final salt = await newSalt();
    final key = await deriveVaultKey(secret: 's', recoveryCode: 'r', salt: salt);
    final blob = await keyCheck(key);
    expect(await verifyKeyCheck(key, blob), isTrue);
    final wrong = await deriveVaultKey(secret: 'x', recoveryCode: 'r', salt: salt);
    expect(await verifyKeyCheck(wrong, blob), isFalse);
  });

  test('tampered ciphertext fails', () async {
    final salt = await newSalt();
    final key = await deriveVaultKey(secret: 's', recoveryCode: 'r', salt: salt);
    final r = await vaultEncrypt(key, 'data'.codeUnits);
    final tampered = Uint8List.fromList(r.ciphertext);
    tampered[0] ^= 0xFF;
    expect(() => vaultDecrypt(key, tampered, r.nonce), throwsA(anything));
  });
}
