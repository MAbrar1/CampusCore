import 'dart:convert';

import 'package:campuscore_app/features/fees/print/receipt_block_client.dart';
import 'package:cryptography/cryptography.dart';

/// Ids and record text shared by the enrolment tests.
const String enrolTenantId = '11111111-1111-4111-8111-111111111111';
const String enrolBranchId = '22222222-2222-4222-8222-222222222222';
const String enrolDeviceId = '33333333-3333-4333-8333-333333333333';
const String enrolFingerprint =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

/// The Super Admin console's device body, with the server address added.
String enrolmentRecord({
  String apiBase = 'https://api.school.example/',
  String fingerprint = enrolFingerprint,
}) =>
    jsonEncode(<String, Object?>{
      'id': enrolDeviceId,
      'tenantId': enrolTenantId,
      'branchId': enrolBranchId,
      'kind': 'windows_desktop',
      'fingerprint': fingerprint,
      'apiBase': apiBase,
      'registeredAt': '2026-04-01T09:00:00Z',
    });

/// Statement-level double for `device_identity`, `workspace_meta` and
/// `receipt_blocks`. It keeps what was written so a read returns it.
class FakeDeviceWorkspace {
  Map<String, Object?>? device;
  final Map<String, String> meta = <String, String>{};
  final List<Map<String, Object?>> blocks = <Map<String, Object?>>[];
  final List<String> writes = <String>[];

  void execute(String sql, [List<Object?> params = const []]) {
    writes.add(sql);
    if (sql.startsWith('INSERT INTO device_identity')) {
      device = <String, Object?>{
        'device_id': params[0],
        'tenant_id': params[1],
        'device_kind': params[2],
        'public_key_fingerprint': params[3],
        'registered_at': params[4],
      };
    } else if (sql.startsWith('INSERT INTO workspace_meta')) {
      meta['${params[0]}'] = '${params[1]}';
    } else if (sql.startsWith('DELETE FROM workspace_meta')) {
      meta.remove('${params[0]}');
    } else if (sql.startsWith('INSERT INTO receipt_blocks')) {
      blocks.add(<String, Object?>{
        'block_id': params[0],
        'branch_id': params[1],
        'first': params[2],
        'last': params[3],
        'next': params[4],
        'signature': params[5],
      });
    }
  }

  List<Map<String, Object?>> select(String sql, [List<Object?> params = const []]) {
    if (sql.startsWith('SELECT device_id')) {
      return device == null ? <Map<String, Object?>>[] : <Map<String, Object?>>[device!];
    }
    if (sql.startsWith('SELECT key, value FROM workspace_meta')) {
      return <Map<String, Object?>>[
        for (final key in params)
          if (meta.containsKey('$key'))
            <String, Object?>{'key': '$key', 'value': meta['$key']},
      ];
    }
    if (sql.startsWith('SELECT COUNT(*) AS total FROM receipt_blocks')) {
      return <Map<String, Object?>>[
        <String, Object?>{'total': blocks.length},
      ];
    }
    if (sql.startsWith('SELECT MIN(first_number)')) {
      if (blocks.isEmpty) return <Map<String, Object?>>[];
      final first = blocks.map((b) => b['first']! as int).reduce((a, b) => a < b ? a : b);
      final last = blocks.map((b) => b['last']! as int).reduce((a, b) => a > b ? a : b);
      return <Map<String, Object?>>[
        <String, Object?>{'first': first, 'last': last},
      ];
    }
    return <Map<String, Object?>>[];
  }
}

/// Answers the block request without a socket. Set [error] to refuse it.
///
/// The block is signed with a real ed25519 key, because the device now verifies
/// the signature before it stores one number.
class FakeBlockTransport implements ReceiptBlockTransport {
  FakeBlockTransport({this.error});

  Object? error;
  int calls = 0;
  Uri? url;
  Map<String, Object?>? body;

  static SimpleKeyPair? _pair;

  static Future<SimpleKeyPair> _key() async => _pair ??= await Ed25519().newKeyPair();

  @override
  Future<Map<String, Object?>> postReceiptBlock({
    required Uri url,
    required Map<String, Object?> body,
    String? bearerToken,
  }) async {
    calls++;
    this.url = url;
    this.body = body;
    if (error != null) throw error!;
    final pair = await _key();
    final public = await pair.extractPublicKey();
    final first = 1;
    final last = (body['count'] as num?)?.toInt() ?? 1000;
    const keyId = 'receipt-block-v1';
    final message = 'ccb1|${body['tenantId']}|${body['branchId']}|'
        '${body['deviceId']}|$first|$last|$keyId';
    final signature = await Ed25519().sign(utf8.encode(message), keyPair: pair);
    return <String, Object?>{
      'blockId': 'block-1',
      'tenantId': '${body['tenantId']}',
      'branchId': '${body['branchId']}',
      'deviceId': '${body['deviceId']}',
      'firstNumber': first,
      'lastNumber': last,
      'keyId': keyId,
      'algorithm': 'ed25519',
      'signature': base64Encode(signature.bytes),
      'publicKey': base64Encode(public.bytes),
      'issuedAt': '2026-04-01T09:00:00Z',
    };
  }
}
