import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/features/fees/fees_models.dart';
import 'package:campuscore_app/features/fees/fees_repository.dart';
import 'package:campuscore_app/features/students/student_models.dart';
import 'package:campuscore_app/features/students/student_repository.dart';
import 'package:campuscore_app/platform/deep_link.dart';
import 'package:campuscore_app/platform/os_support.dart';
import 'package:campuscore_sync_client/campuscore_sync_store.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_sync_session.dart';

const DeviceOs _supported = DeviceOs(
  os: SupportedOs.windows,
  version: OsVersion(10, 0, 19045),
);

class _NoStudentsLookup implements FeeCounterLookup {
  const _NoStudentsLookup();

  @override
  Future<List<StudentFees>> search(String query) async =>
      const <StudentFees>[];
}

void main() {
  test('student deep link cannot read another tenant record', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);

    final requests = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final auth = request.headers.value(HttpHeaders.authorizationHeader) ?? '';
      requests.add('${request.uri} auth=$auth');
      // The server takes the tenant from the token. Student B belongs to
      // tenant-b, so the tenant-a token gets the same 404 as an unknown id.
      final tenant = auth == 'Bearer token-tenant-a' ? 'tenant-a' : '';
      final studentTenant = request.uri.path == '/v1/students/student-b'
          ? 'tenant-b'
          : (request.uri.path == '/v1/students/student-a' ? 'tenant-a' : '');
      final allowed =
          tenant.isNotEmpty &&
          tenant == studentTenant &&
          request.uri.queryParameters['branchId'] == 'branch-a';
      request.response.statusCode = allowed ? 200 : 404;
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(
          allowed
              ? <String, Object?>{
                  'id': 'student-a',
                  'admissionNumber': 'DEMO-0001',
                  'legalName': 'Tenant A Student',
                  'profileRevision': 1,
                }
              : <String, Object?>{
                  'code': 'not_found',
                  'detail':
                      'The student or identity review does not exist in this branch.',
                },
        ),
      );
      await request.response.close();
    });

    final repository = HttpStudentRepository(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
      branchId: 'branch-a',
      token: () => 'token-tenant-a',
    );
    final resolution = DeepLinkParser.parse(
      'campuscore://students/student-b',
      deviceOs: _supported,
    );
    expect(resolution.route, '/students/student-b');
    expect(resolution.parameters['studentId'], 'student-b');

    await expectLater(
      repository.loadStudent(resolution.parameters['studentId']!),
      throwsA(
        isA<StudentRepositoryException>().having(
          (error) => error.code,
          'code',
          'not_found',
        ),
      ),
    );
    expect(requests, hasLength(1));
    expect(requests.single, contains('branchId=branch-a'));
    expect(requests.single, contains('auth=Bearer token-tenant-a'));
    expect(requests.single, isNot(contains('tenant-b')));
  });

  test('receipt deep link cannot read another tenant cached receipt', () async {
    final session = FakeSyncSession();
    final otherReceipt = Receipt(
      reference: 'RC-TENANTB',
      studentId: 'student-b',
      amountMinor: 999900,
      currency: 'PKR',
      method: PaymentMethod.cash,
      lines: const <AllocationLine>[],
      advanceMinor: 999900,
      collectedAt: DateTime.utc(2026, 1, 1, 9),
      idempotencyKey: 'receipt-b',
    );
    session.seedEntity(
      tenant: 'tenant-b',
      branch: 'branch-b',
      type: 'finance_ledger',
      id: 'fee_receipt_receipt-b',
      revision: 1,
      payloadJson: jsonEncode(otherReceipt.toJson()),
    );

    final repository = OutboxFeeCounterRepository(
      execute: session.execute,
      select: session.select,
      context: OutboxWriteContext(
        tenantId: 'tenant-a',
        branchId: 'branch-a',
        actorId: 'actor-a',
        deviceId: 'device-a',
        schemaVersion: 1,
      ),
      lookup: const _NoStudentsLookup(),
      clock: () => DateTime.utc(2026, 1, 2, 9),
    );
    final resolution = DeepLinkParser.parse(
      'campuscore://receipts/receipt-b',
      deviceOs: _supported,
    );
    expect(resolution.route, '/fees?receipt=receipt-b');
    expect(resolution.parameters['receiptId'], 'receipt-b');

    final receipt = await repository.collect(
      CollectRequest(
        studentId: 'student-a',
        amountMinor: 500,
        method: PaymentMethod.cash,
        idempotencyKey: resolution.parameters['receiptId']!,
        vouchers: const <DueVoucher>[],
        allowAdvance: true,
      ),
    );

    expect(receipt.reference, isNot(otherReceipt.reference));
    expect(receipt.studentId, 'student-a');
    expect(receipt.amountMinor, 500);
    expect(session.outbox, hasLength(1));
    expect(session.outbox.single['tenant_id'], 'tenant-a');
    expect(
      session.entities['tenant-b|finance_ledger|fee_receipt_receipt-b']!['payload_json'],
      jsonEncode(otherReceipt.toJson()),
    );
  });
}
