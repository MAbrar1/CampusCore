import 'dart:convert';
import 'dart:typed_data';

import 'package:campuscore_app/features/fees/print/receipt_block_client.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeSql {
  /// [signatures] holds the byte length of each stored block signature.
  _FakeSql({List<int>? signatures, this.hasKey = true})
      : signatures = signatures ?? <int>[];

  final List<int> signatures;
  final bool hasKey;
  final List<String> writes = <String>[];
  final List<List<Object?>> parameters = <List<Object?>>[];

  void execute(String sql, [List<Object?> params = const []]) {
    writes.add(sql);
    parameters.add(params);
    if (sql.startsWith('INSERT INTO receipt_blocks')) signatures.add(64);
  }

  List<Map<String, Object?>> select(String sql, [List<Object?> params = const []]) {
    if (sql.contains('FROM workspace_meta')) {
      return hasKey ? <Map<String, Object?>>[<String, Object?>{'value': 'pinned'}] : <Map<String, Object?>>[];
    }
    if (sql.contains('signature FROM receipt_blocks')) {
      return <Map<String, Object?>>[
        for (final length in signatures) <String, Object?>{'signature': Uint8List(length)},
      ];
    }
    return <Map<String, Object?>>[];
  }
}

/// A real ed25519 key pair, so every test checks a signature the way the device
/// does and never a placeholder.
class _Signer {
  _Signer(this.keyPair, this.publicKey);

  static Future<_Signer> create() async {
    final pair = await Ed25519().newKeyPair();
    final public = await pair.extractPublicKey();
    return _Signer(pair, Uint8List.fromList(public.bytes));
  }

  final SimpleKeyPair keyPair;
  final Uint8List publicKey;

  Future<Uint8List> sign(String message) async {
    final signature = await Ed25519().sign(utf8.encode(message), keyPair: keyPair);
    return Uint8List.fromList(signature.bytes);
  }
}

const String _tenant = 'tenant-1';
const String _branch = 'branch-1';
const String _device = 'device-1';
const String _keyId = 'ed-receipt-1';

String _message({
  String tenant = _tenant,
  String branch = _branch,
  String device = _device,
  int first = 1,
  int last = 1000,
  String keyId = _keyId,
}) =>
    'ccb1|$tenant|$branch|$device|$first|$last|$keyId';

Future<Map<String, Object?>> _block(
  _Signer signer, {
  String tenant = _tenant,
  String branch = _branch,
  String device = _device,
  int first = 1,
  int last = 1000,
  String keyId = _keyId,
  Uint8List? signature,
  String algorithm = 'ed25519',
  Uint8List? publicKey,
  String? signedMessage,
  Map<String, Object?>? receiptHeader,
}) async {
  // By default the signature covers the fields in the response. A test that
  // changes a field after signing passes `signedMessage` to keep the original.
  final bytes = signature ?? await signer.sign(signedMessage ?? _message());
  final response = <String, Object?>{
    'blockId': 'block-1',
    'tenantId': tenant,
    'branchId': branch,
    'deviceId': device,
    'firstNumber': first,
    'lastNumber': last,
    'keyId': keyId,
    'algorithm': algorithm,
    'signature': base64Encode(bytes),
    'publicKey': base64Encode(publicKey ?? signer.publicKey),
    'issuedAt': '2026-04-01T09:00:00Z',
    'numberPattern': 'RCP-{year}-{seq}',
  };
  if (receiptHeader != null) response['receiptHeader'] = receiptHeader;
  return response;
}

class _FakeTransport implements ReceiptBlockTransport {
  _FakeTransport(this.response, {this.error});

  final Map<String, Object?> response;
  final Object? error;
  int calls = 0;
  Uri? url;
  Map<String, Object?>? body;
  String? token;

  @override
  Future<Map<String, Object?>> postReceiptBlock({
    required Uri url,
    required Map<String, Object?> body,
    String? bearerToken,
  }) async {
    calls++;
    this.url = url;
    this.body = body;
    token = bearerToken;
    if (error != null) throw error!;
    return response;
  }
}

Future<SignedReceiptBlock?> _ensure(_FakeSql sql, _FakeTransport transport) =>
    ReceiptBlockBootstrap(
      execute: sql.execute,
      select: sql.select,
      transport: transport,
      apiBase: Uri.parse('https://api.example.invalid'),
    ).ensureBlock(
      tenantId: _tenant,
      deviceId: _device,
      branchId: _branch,
      bearerToken: 'token-1',
    );

void main() {
  late _Signer signer;

  setUp(() async {
    signer = await _Signer.create();
  });

  test('stores a block only after its ed25519 signature verifies', () async {
    final sql = _FakeSql();
    final transport = _FakeTransport(await _block(signer));

    final block = await _ensure(sql, transport);

    expect(block, isNotNull);
    expect(transport.url.toString(), 'https://api.example.invalid/v1/sync/receipt-blocks');
    expect(transport.body, <String, Object?>{
      'tenantId': _tenant,
      'branchId': _branch,
      'deviceId': _device,
      'count': 1000,
    });
    expect(transport.token, 'token-1');

    final insert = sql.parameters[sql.writes.indexWhere(
      (sql) => sql.startsWith('INSERT INTO receipt_blocks'),
    )];
    expect(insert[0], 'block-1');
    expect(insert[1], _branch);
    expect(insert[2], 1);
    expect(insert[3], 1000);
    expect(insert[4], 1, reason: 'the next number starts at the first number');
    expect((insert[5] as Uint8List).length, 64);
    expect(insert[6], '2026-04-01T09:00:00.000Z');
    expect(insert[7], '2027-04-01T09:00:00.000Z');

    // The verified key and saved numbering pattern are pinned for a later
    // offline check and print of the stored block.
    expect(sql.writes.where((sql) => sql.contains('workspace_meta')), hasLength(3));
    expect(
      sql.parameters.firstWhere((params) => params[0] == 'receipt_block.key_id')[1],
      _keyId,
    );
    expect(
      sql.parameters.firstWhere((params) => params[0] == 'receipt_block.public_key')[1],
      base64Encode(signer.publicKey),
    );
    expect(
      sql.parameters.firstWhere((params) => params[0] == 'receipt_block.number_pattern.$_branch')[1],
      'RCP-{year}-{seq}',
    );
  });

  test('does nothing when this branch already has a block it can verify', () async {
    final sql = _FakeSql(signatures: [64]);
    final transport = _FakeTransport(await _block(signer));

    expect(await _ensure(sql, transport), isNull);
    expect(transport.calls, 0);
    expect(sql.writes, isEmpty);
  });

  test('replaces a block saved before ed25519 instead of keeping it', () async {
    final sql = _FakeSql(signatures: [32]);
    final transport = _FakeTransport(await _block(signer));

    expect(await _ensure(sql, transport), isNotNull);
    expect(transport.calls, 1);
    expect(
      sql.writes.firstWhere((sql) => sql.startsWith('DELETE FROM receipt_blocks')),
      contains('length(signature) <> 64'),
    );
  });

  test('asks again when the key pin is missing', () async {
    final sql = _FakeSql(signatures: [64], hasKey: false);
    final transport = _FakeTransport(await _block(signer));

    expect(await _ensure(sql, transport), isNotNull);
    expect(transport.calls, 1);
  });

  test('refuses a block whose numbers were changed after signing', () async {
    final sql = _FakeSql();
    final transport = _FakeTransport(await _block(
      signer,
      last: 2000,
      signature: await signer.sign(_message()),
    ));

    await expectLater(
      _ensure(sql, transport),
      throwsA(isA<ReceiptBlockException>().having((e) => e.code, 'code', 'signature_mismatch')),
    );
    expect(sql.writes, isEmpty);
  });

  test('refuses a signature made by another key', () async {
    final other = await _Signer.create();
    final sql = _FakeSql();
    // Another key signed the block, but the published key is the good one.
    final transport = _FakeTransport(await _block(
      other,
      publicKey: signer.publicKey,
    ));

    await expectLater(
      _ensure(sql, transport),
      throwsA(isA<ReceiptBlockException>().having((e) => e.code, 'code', 'signature_mismatch')),
    );
    expect(sql.writes, isEmpty);
  });

  test('refuses a symmetric block it cannot verify', () async {
    final sql = _FakeSql();
    final transport = _FakeTransport(await _block(signer, algorithm: 'hmac-sha256'));

    await expectLater(
      _ensure(sql, transport),
      throwsA(isA<ReceiptBlockException>().having((e) => e.code, 'code', 'unverifiable_block')),
    );
    expect(sql.writes, isEmpty);
  });

  test('refuses a block without a real signature', () async {
    final sql = _FakeSql();
    final transport = _FakeTransport(await _block(signer, signature: Uint8List(8)));

    await expectLater(
      _ensure(sql, transport),
      throwsA(isA<ReceiptBlockException>().having((e) => e.code, 'code', 'bad_signature')),
    );
    expect(sql.writes, isEmpty);
  });

  test('refuses a block for another device or tenant', () async {
    final sql = _FakeSql();
    final transport = _FakeTransport(await _block(signer, device: 'device-9'));

    await expectLater(
      _ensure(sql, transport),
      throwsA(isA<ReceiptBlockException>().having((e) => e.code, 'code', 'wrong_scope')),
    );
    expect(sql.writes, isEmpty);
  });

  test('refuses a range that runs backwards', () async {
    final sql = _FakeSql();
    final transport = _FakeTransport(await _block(signer, first: 50, last: 10));

    await expectLater(
      _ensure(sql, transport),
      throwsA(isA<ReceiptBlockException>().having((e) => e.code, 'code', 'bad_range')),
    );
    expect(sql.writes, isEmpty);
  });

  test('a network failure reaches the caller and writes nothing', () async {
    final sql = _FakeSql();
    final transport = _FakeTransport(
      <String, Object?>{},
      error: const ReceiptBlockException('timeout', 'the server did not answer in time'),
    );

    await expectLater(
      _ensure(sql, transport),
      throwsA(isA<ReceiptBlockException>().having((e) => e.code, 'code', 'timeout')),
    );
    expect(sql.writes, isEmpty);
  });

  test('pins the saved receipt header for offline printing', () async {
    final sql = _FakeSql();
    final signer = await _Signer.create();
    final transport = _FakeTransport(
      await _block(
        signer,
        receiptHeader: <String, Object?>{
          'nameLatin': 'Al Noor School',
          'nameUrdu': 'النور اسکول',
          'address': 'Main Road',
          'footer': 'Thank you',
        },
      ),
    );
    final block = await _ensure(sql, transport);
    expect(block!.receiptHeader.nameLatin, 'Al Noor School');
    expect(block.receiptHeader.footer, 'Thank you');
    final saved = sql.parameters.firstWhere(
      (params) => params[0] == 'receipt_block.receipt_header.$_branch',
    );
    expect(saved[1], contains('Al Noor School'));
  });
}
