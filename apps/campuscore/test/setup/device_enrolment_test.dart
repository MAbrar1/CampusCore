import 'dart:convert';
import 'dart:typed_data';

import 'package:campuscore_app/features/fees/print/receipt_block_client.dart';
import 'package:campuscore_app/setup/device_enrolment.dart';
import 'package:campuscore_app/setup/device_revocation_transport.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_device_workspace.dart';

class _FakeRevocationTransport implements DeviceRevocationTransport {
  _FakeRevocationTransport({this.error});

  Object? error;
  int calls = 0;

  @override
  Future<void> checkActive({
    required Uri baseUri,
    required String tenantId,
    required String deviceId,
    String? bearerToken,
  }) async {
    calls++;
    if (error != null) throw error!;
  }
}

DeviceEnrolmentService _service(
  FakeDeviceWorkspace sql,
  FakeBlockTransport transport, {
  DeviceRevocationTransport? revocationTransport,
  Future<void> Function()? onRemoteRevoke,
}) =>
    DeviceEnrolmentService(
      store: DeviceEnrolmentStore(
        execute: sql.execute,
        select: sql.select,
        clock: () => DateTime.utc(2026, 4, 1),
      ),
      execute: sql.execute,
      select: sql.select,
      transport: transport,
      revocationTransport: revocationTransport,
      onRemoteRevoke: onRemoteRevoke,
    );

void main() {
  test('reads the console device record and keeps the server address', () {
    final record = DeviceEnrolment.parse(enrolmentRecord());

    expect(record.tenantId, enrolTenantId);
    expect(record.branchId, enrolBranchId);
    expect(record.deviceId, enrolDeviceId);
    expect(record.deviceKind, 'windows_desktop');
    expect(record.publicKeyFingerprint, enrolFingerprint);
    expect(record.apiBase, 'https://api.school.example');
  });

  test('refuses a record without a branch, a fingerprint or an address', () {
    expect(
      () => DeviceEnrolment.parse(jsonEncode(<String, Object?>{
        'id': enrolDeviceId,
        'tenantId': enrolTenantId,
        'kind': 'windows_desktop',
        'fingerprint': enrolFingerprint,
        'apiBase': 'https://api.school.example',
      })),
      throwsA(isA<EnrolmentException>().having((e) => e.code, 'code', 'missing_branch')),
    );
    expect(
      () => DeviceEnrolment.parse(enrolmentRecord(fingerprint: 'abc')),
      throwsA(isA<EnrolmentException>().having((e) => e.code, 'code', 'bad_fingerprint')),
    );
    expect(
      () => DeviceEnrolment.parse(enrolmentRecord(apiBase: 'api.school.example')),
      throwsA(isA<EnrolmentException>().having((e) => e.code, 'code', 'bad_api_base')),
    );
    expect(
      () => DeviceEnrolment.parse('not json'),
      throwsA(isA<EnrolmentException>().having((e) => e.code, 'code', 'not_json')),
    );
  });

  test('enrolment writes device_identity and stores the signed block', () async {
    final sql = FakeDeviceWorkspace();
    final transport = FakeBlockTransport();

    final result = await _service(sql, transport).enrol(enrolmentRecord());

    expect(result.hasBlock, isTrue);
    expect(result.blockError, isNull);
    expect(sql.device!['device_id'], enrolDeviceId);
    expect(sql.device!['tenant_id'], enrolTenantId);
    expect(sql.device!['device_kind'], 'windows_desktop');
    expect(sql.device!['public_key_fingerprint'], enrolFingerprint);
    expect(sql.meta[DeviceEnrolmentStore.branchKey], enrolBranchId);
    expect(sql.meta[DeviceEnrolmentStore.apiBaseKey], 'https://api.school.example');
    expect(transport.url.toString(), 'https://api.school.example/v1/sync/receipt-blocks');
    expect(transport.body!['tenantId'], enrolTenantId);
    expect(transport.body!['branchId'], enrolBranchId);
    expect(transport.body!['deviceId'], enrolDeviceId);
    expect(sql.blocks.single['branch_id'], enrolBranchId);
    expect((sql.blocks.single['signature']! as Uint8List).length, 64);
    expect(sql.meta['receipt_block.key_id'], 'receipt-block-v1');
    expect(sql.meta['receipt_block.public_key'], isNotEmpty);
    expect(_service(sql, transport).blockRange()!.label, '1–1000');
  });

  test('a second enrolment is refused and writes nothing', () async {
    final sql = FakeDeviceWorkspace();
    final transport = FakeBlockTransport();
    final service = _service(sql, transport);
    await service.enrol(enrolmentRecord());
    final writesAfterFirst = sql.writes.length;

    await expectLater(
      service.enrol(enrolmentRecord()),
      throwsA(isA<EnrolmentException>().having((e) => e.code, 'code', 'already_enrolled')),
    );
    expect(sql.writes.length, writesAfterFirst);
  });

  test('an unreachable server keeps the identity and reports why', () async {
    final sql = FakeDeviceWorkspace();
    final transport = FakeBlockTransport(
      error: const ReceiptBlockException('timeout', 'the server did not answer in time'),
    );

    final result = await _service(sql, transport).enrol(enrolmentRecord());

    expect(result.hasBlock, isFalse);
    expect(result.blockError, 'the server did not answer in time');
    expect(sql.device, isNotNull);
    expect(sql.blocks, isEmpty);
    expect(_service(sql, transport).blockRange(), isNull);
  });

  test('a block request before enrolment is refused', () async {
    final sql = FakeDeviceWorkspace();

    await expectLater(
      _service(sql, FakeBlockTransport()).issueBlock(),
      throwsA(isA<EnrolmentException>().having((e) => e.code, 'code', 'not_enrolled')),
    );
    expect(sql.blocks, isEmpty);
  });

  test('a server error body becomes a readable sentence, not raw JSON', () {
    expect(
      receiptBlockErrorDetail(
        '{"type":"https://campuscore.invalid/problems/device_not_active",'
        '"title":"device_not_active","status":403,'
        '"detail":"this device is not active in the tenant."}',
      ),
      'this device is not active in the tenant.',
    );
    expect(receiptBlockErrorDetail('{"status":500}'), '');
    expect(receiptBlockErrorDetail('<html><body>bad gateway</body></html>'), '');
    expect(receiptBlockErrorDetail('the server is busy'), 'the server is busy');
    expect(receiptBlockErrorDetail('   '), '');
  });

  test('a revoked device block answer calls the remote revoke wipe once', () async {
    final sql = FakeDeviceWorkspace();
    final transport = FakeBlockTransport(
      error: const ReceiptBlockException(
        ReceiptBlockException.deviceRevokedCode,
        'this device is not active in the tenant.',
      ),
    );
    var revokes = 0;
    final result = await _service(
      sql,
      transport,
      onRemoteRevoke: () async => revokes++,
    ).enrol(enrolmentRecord());
    expect(result.revoked, isTrue);
    expect(result.blockError, 'this device is not active in the tenant.');
    expect(revokes, 1);
  });

  test('startup device status check wipes on revoke and ignores offline errors', () async {
    final sql = FakeDeviceWorkspace();
    await _service(sql, FakeBlockTransport()).enrol(enrolmentRecord());
    var revokes = 0;
    final revoked = _FakeRevocationTransport(
      error: const ReceiptBlockException(
        ReceiptBlockException.deviceRevokedCode,
        'this device is not active in the tenant.',
      ),
    );
    final service = _service(
      sql,
      FakeBlockTransport(),
      revocationTransport: revoked,
      onRemoteRevoke: () async => revokes++,
    );
    expect(await service.checkRemoteRevoke(), isTrue);
    expect(await service.checkRemoteRevoke(), isTrue);
    expect(revokes, 1, reason: 'the wipe is not repeated');
    expect(revoked.calls, 2);

    var offlineRevokes = 0;
    final offline = _service(
      sql,
      FakeBlockTransport(),
      revocationTransport: _FakeRevocationTransport(
        error: const ReceiptBlockException('network', 'offline'),
      ),
      onRemoteRevoke: () async => offlineRevokes++,
    );
    expect(await offline.checkRemoteRevoke(), isFalse);
    expect(offlineRevokes, 0);
  });

  test('reads the machine code from receipt block problem bodies', () {
    expect(
      receiptBlockProblemCode(
        '{"title":"device_not_active","code":"device_not_active","status":403}',
      ),
      'device_not_active',
    );
    expect(receiptBlockProblemCode('{"title":"device_not_active"}'), 'device_not_active');
    expect(receiptBlockProblemCode('<html>oops</html>'), '');
  });
}
