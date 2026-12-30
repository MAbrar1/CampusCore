import 'dart:convert';
import 'dart:typed_data';

import 'package:campuscore_app/features/fees/print/receipt_number.dart';
import 'package:campuscore_app/features/fees/print/workspace_receipt_number.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// The print-time check against the real workspace schema: a stored block is
/// verified again with the pinned ed25519 key before any number is spent.
void _applySchema(Database db) {
  final code = kWorkspaceSchemaSql
      .split('\n')
      .where((line) => !line.trim().startsWith('--'))
      .join('\n');
  for (final chunk in code.split(';')) {
    final statement = chunk.trim();
    if (statement.isEmpty) continue;
    db.execute(statement);
  }
}

const _tenant = 'tenant-1';
const _branch = 'branch-1';
const _device = 'device-1';
const _keyId = 'key-1';

String _message({int first = 1, int last = 1000, String keyId = _keyId}) =>
    'ccb1|$_tenant|$_branch|$_device|$first|$last|$keyId';

class _Fixture {
  _Fixture(this.db);

  final Database db;
  late final SimpleKeyPair keyPair;
  late final Uint8List publicKey;

  Future<void> setUp({int first = 1, int last = 1000, String? signature}) async {
    _applySchema(db);
    keyPair = await Ed25519().newKeyPair();
    publicKey = Uint8List.fromList((await keyPair.extractPublicKey()).bytes);
    // The signature always covers 1..1000, so a test can store a different
    // range and see the mismatch a tampered block produces.
    final sign = signature ??
        base64Encode((await Ed25519().sign(
          utf8.encode(_message(first: first)),
          keyPair: keyPair,
        )).bytes);
    db.execute(
      'INSERT INTO device_identity (device_id, tenant_id, device_kind, '
      "public_key_fingerprint, registered_at) VALUES (?, ?, 'counter', ?, ?)",
      [_device, _tenant, List<String>.filled(64, 'f').join(), DateTime.utc(2026).toIso8601String()],
    );
    db.execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?)',
      ['receipt_block.key_id', _keyId, DateTime.utc(2026).toIso8601String()],
    );
    db.execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?)',
      ['receipt_block.public_key', base64Encode(publicKey), DateTime.utc(2026).toIso8601String()],
    );
    db.execute(
      'INSERT INTO receipt_blocks (block_id, branch_id, first_number, last_number, '
      'next_number, signature, valid_from, valid_until) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        'block-1',
        _branch,
        first,
        last,
        first,
        base64Decode(sign),
        DateTime.utc(2026).toIso8601String(),
        DateTime.utc(2027).toIso8601String(),
      ],
    );
  }

  WorkspaceReceiptNumberIssuer issuer() =>
      WorkspaceReceiptNumberIssuer(execute: db.execute, select: db.select, branchId: _branch);
}

void main() {
  test('issues in order from a verified block', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final fixture = _Fixture(db);
    await fixture.setUp();
    final issuer = fixture.issuer();

    expect(await issuer.issue(receiptReference: 'RC-1'), 1);
    expect(await issuer.issue(receiptReference: 'RC-2'), 2);
    expect(db.select('SELECT next_number FROM receipt_blocks').single['next_number'], 3);
  });

  test('a reprint keeps its number instead of spending a second one', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final fixture = _Fixture(db);
    await fixture.setUp();
    final issuer = fixture.issuer();

    expect(await issuer.issue(receiptReference: 'RC-1'), 1);
    expect(await issuer.issue(receiptReference: 'RC-1'), 1);
    expect(db.select('SELECT next_number FROM receipt_blocks').single['next_number'], 2);
  });

  test('a block whose range was changed after signing is refused', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final fixture = _Fixture(db);
    // Signed for 1..1000, stored as 1..9000.
    await fixture.setUp(last: 9000);
    final issuer = fixture.issuer();

    await expectLater(
      issuer.issue(receiptReference: 'RC-1'),
      throwsA(isA<ReceiptNumberUnavailable>()
          .having((e) => e.message, 'message', contains('does not match its signature'))),
    );
    expect(db.select('SELECT next_number FROM receipt_blocks').single['next_number'], 1);
    expect(db.select('SELECT COUNT(*) AS total FROM receipt_number_issue'), hasLength(1));
  });

  test('a block saved before ed25519 is refused', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final fixture = _Fixture(db);
    await fixture.setUp();
    // An old HMAC tag: the device cannot check it.
    db.execute(
      "UPDATE receipt_blocks SET signature = ?",
      [base64Decode(base64Encode(List<int>.filled(32, 7)))],
    );
    final issuer = fixture.issuer();

    await expectLater(
      issuer.issue(receiptReference: 'RC-1'),
      throwsA(isA<ReceiptNumberUnavailable>()
          .having((e) => e.message, 'message', contains('cannot be verified'))),
    );
  });

  test('reads the saved receipt pattern stored with the block', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final fixture = _Fixture(db);
    await fixture.setUp();
    db.execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?)',
      [
        'receipt_block.number_pattern.$_branch',
        'RCP-{year}-{seq}',
        DateTime.utc(2026).toIso8601String(),
      ],
    );
    expect(fixture.issuer().receiptNumberPattern, 'RCP-{year}-{seq}');
  });

  test('reads the saved receipt header stored with the block', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final fixture = _Fixture(db);
    await fixture.setUp();
    db.execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?)',
      [
        'receipt_block.receipt_header.$_branch',
        jsonEncode(<String, String>{
          'nameLatin': 'Al Noor School',
          'nameUrdu': 'النور اسکول',
          'address': 'Main Road',
          'footer': 'Thank you',
        }),
        DateTime.utc(2026).toIso8601String(),
      ],
    );
    final header = fixture.issuer().receiptHeaderOverride;
    expect(header, isNotNull);
    expect(header!.nameLatin, 'Al Noor School');
    expect(header.address, 'Main Road');
  });

  test('a device with no pinned key refuses to spend a number', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    final fixture = _Fixture(db);
    await fixture.setUp();
    db.execute("DELETE FROM workspace_meta WHERE key = 'receipt_block.public_key'");
    final issuer = fixture.issuer();

    await expectLater(
      issuer.issue(receiptReference: 'RC-1'),
      throwsA(isA<ReceiptNumberUnavailable>()
          .having((e) => e.message, 'message', contains('no receipt block key'))),
    );
    expect(db.select('SELECT next_number FROM receipt_blocks').single['next_number'], 1);
  });
}
