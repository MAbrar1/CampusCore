import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/fees/fee_counter_screen.dart';
import 'package:campuscore_app/features/fees/fees_models.dart';
import 'package:campuscore_app/features/fees/fees_repository.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_sync_client/campuscore_sync_store.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_sync_session.dart';

const _tenant = 'tenant-fee-1';
const _branch = 'branch-fee-1';
const _actor = 'actor-fee-1';
const _device = 'device-fee-1';
final DateTime _now = DateTime.utc(2026, 4, 10, 9);

StudentFees _student() => StudentFees(
      id: 'student-1',
      name: 'Ayesha Khan',
      className: 'Grade 7-B',
      vouchers: [
        DueVoucher(
          id: 'voucher-march',
          label: 'March tuition',
          dueOn: DateTime.utc(2026, 3, 10),
          outstandingMinor: 100000,
        ),
        DueVoucher(
          id: 'voucher-april',
          label: 'April tuition',
          dueOn: DateTime.utc(2026, 4, 10),
          outstandingMinor: 200000,
        ),
      ],
    );

class _Lookup implements FeeCounterLookup {
  _Lookup(this.students);

  final List<StudentFees> students;

  @override
  Future<List<StudentFees>> search(String query) async => query.isEmpty
      ? students
      : students.where((s) => s.name.toLowerCase().contains(query.toLowerCase())).toList();
}

OutboxFeeCounterRepository _repository(FakeSyncSession session) =>
    OutboxFeeCounterRepository(
      execute: session.execute,
      select: session.select,
      context: OutboxWriteContext(
        tenantId: _tenant,
        branchId: _branch,
        actorId: _actor,
        deviceId: _device,
        schemaVersion: 1,
      ),
      lookup: _Lookup([_student()]),
      clock: () => _now,
    );

CollectRequest _request({
  int amountMinor = 150000,
  bool allowAdvance = false,
  String key = 'key-1',
}) =>
    CollectRequest(
      studentId: 'student-1',
      amountMinor: amountMinor,
      method: PaymentMethod.cash,
      idempotencyKey: key,
      allowAdvance: allowAdvance,
      vouchers: _student().oldestFirst,
    );

void main() {
  group('allocation', () {
    test('applies the amount oldest first and allows a partial payment', () {
      final result = allocateFees(
        vouchers: _student().vouchers,
        amountMinor: 150000,
      );
      expect(result.lines.map((l) => l.voucherId), ['voucher-march', 'voucher-april']);
      expect(result.lines[0].amountMinor, 100000);
      expect(result.lines[1].amountMinor, 50000);
      expect(result.appliedMinor, 150000);
      expect(result.advanceMinor, 0);
    });

    test('keeps the rest as an advance when the counter accepts one', () {
      final result = allocateFees(
        vouchers: _student().vouchers,
        amountMinor: 350000,
        allowAdvance: true,
      );
      expect(result.appliedMinor, 300000);
      expect(result.advanceMinor, 50000);
      expect(result.totalMinor, 350000);
    });

    test('refuses an excess payment without an advance', () {
      expect(
        () => allocateFees(vouchers: _student().vouchers, amountMinor: 350000),
        throwsA(isA<FeeAllocationException>().having((e) => e.code, 'code', 'excess_payment')),
      );
      expect(
        () => allocateFees(vouchers: const <DueVoucher>[], amountMinor: 100),
        throwsA(isA<FeeAllocationException>().having((e) => e.code, 'code', 'nothing_to_pay')),
      );
    });

    test('refuses a zero or negative amount', () {
      expect(
        () => allocateFees(vouchers: _student().vouchers, amountMinor: 0),
        throwsA(isA<FeeAllocationException>()),
      );
    });
  });

  group('offline receipt', () {
    test('ten collections with one key write one receipt and one operation', () async {
      final session = FakeSyncSession();
      final repository = _repository(session);

      Receipt? last;
      for (var i = 0; i < 10; i++) {
        last = await repository.collect(_request());
      }

      expect(session.outbox, hasLength(1));
      expect(session.entities, hasLength(1));
      expect(session.outbox.single['operation_id'], 'key-1');
      expect(session.outbox.single['idempotency_key'], 'key-1');
      expect(session.outbox.single['entity_type'], 'finance_ledger');
      expect(last!.reference, 'RC-KEY1');
      expect(last.amountMinor, 150000);
      expect(last.lines.map((l) => l.voucherId), ['voucher-march', 'voucher-april']);
    });

    test('a restarted repository returns the saved receipt, not a new one', () async {
      final session = FakeSyncSession();
      await _repository(session).collect(_request());

      final restarted = _repository(session);
      final again = await restarted.collect(_request());

      expect(session.outbox, hasLength(1));
      expect(again.idempotencyKey, 'key-1');
      expect(again.collectedAt, _now);
    });

    test('an advance is stored on the receipt', () async {
      final session = FakeSyncSession();
      final receipt = await _repository(session).collect(
        _request(amountMinor: 350000, allowAdvance: true),
      );
      expect(receipt.advanceMinor, 50000);
      expect(session.entities.values.single['payload_json'], contains('"advanceMinor":50000'));
    });

    test('an excess payment is refused before any write', () async {
      final session = FakeSyncSession();
      expect(
        () => _repository(session).collect(_request(amountMinor: 350000)),
        throwsA(isA<FeeCollectException>()),
      );
      expect(session.outbox, isEmpty);
      expect(session.commitCount, 0);
    });
  });

  group('reversal', () {
    test('refuses an approver who is the cashier', () async {
      final session = FakeSyncSession();
      final repository = _repository(session);
      final receipt = await repository.collect(_request());

      await expectLater(
        repository.reverse(ReverseRequest(
          receipt: receipt,
          reason: 'wrong class charged',
          approvedBy: _actor,
        )),
        throwsA(isA<FeeCollectException>()
            .having((e) => e.code, 'code', 'approver_is_cashier')),
      );
      expect(session.outbox, hasLength(1), reason: 'only the receipt is written');
    });

    test('appends one negative entry and never edits the receipt', () async {
      final session = FakeSyncSession();
      final repository = _repository(session);
      final receipt = await repository.collect(_request());

      final reversal = await repository.reverse(ReverseRequest(
        receipt: receipt,
        reason: 'wrong class charged',
        approvedBy: 'manager-1',
      ));

      expect(session.outbox, hasLength(2));
      final row = session.outbox.last;
      expect(row['entity_type'], 'finance_ledger');
      expect(row['operation_type'], 'append');
      expect(row['entity_id'], 'fee_reversal_key-1');
      expect(reversal.reference, 'RV-KEY1');
      expect(reversal.amountMinor, -150000);
      expect(reversal.receiptReference, 'RC-KEY1');
      expect(reversal.reason, 'wrong class charged');

      // The collection is still there, unchanged: a reversal is a new entry.
      expect(session.outbox.first['operation_id'], 'key-1');
      expect(session.entities['$_tenant|finance_ledger|fee_receipt_key-1']!['revision'], 1);
      expect(session.entities['$_tenant|finance_ledger|fee_reversal_key-1']!['revision'], 1);
    });

    test('a second request returns the saved reversal, not a second entry', () async {
      final session = FakeSyncSession();
      final repository = _repository(session);
      final receipt = await repository.collect(_request());

      final first = await repository.reverse(
        ReverseRequest(receipt: receipt, reason: 'wrong class charged'),
      );
      final again = await repository.reverse(
        ReverseRequest(receipt: receipt, reason: 'wrong class charged'),
      );

      expect(session.outbox, hasLength(2));
      expect(again.reference, first.reference);
      expect(again.amountMinor, first.amountMinor);
    });

    test('a reversal without a reason is refused before any write', () async {
      final session = FakeSyncSession();
      final repository = _repository(session);
      final receipt = await repository.collect(_request());

      expect(
        () => repository.reverse(ReverseRequest(receipt: receipt, reason: '  ')),
        throwsA(isA<FeeCollectException>().having((e) => e.code, 'code', 'reason_required')),
      );
      expect(session.outbox, hasLength(1));
    });
  });

  group('screen', () {
    Future<void> pump(
      WidgetTester tester,
      FeeCounterRepository repository, {
      String initialReceiptKey = '',
    }) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: CampusCoreTheme.light(),
        home: Scaffold(
          body: FeeCounterScreen(
            repository: repository,
            now: _now,
            initialReceiptKey: initialReceiptKey,
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('a receipt deep link shows the saved local receipt and error states',
        (tester) async {
      final saved = Receipt(
        reference: 'RC-LINKED',
        studentId: 'student-1',
        amountMinor: 50000,
        currency: 'PKR',
        method: PaymentMethod.cash,
        lines: const <AllocationLine>[],
        advanceMinor: 0,
        collectedAt: _now,
        idempotencyKey: 'receipt-link-1',
      );
      final repository = _FakeRepository(
        const <StudentFees>[],
        savedReceipt: saved,
      );
      await pump(tester, repository, initialReceiptKey: 'receipt-link-1');
      expect(find.byKey(const Key('fee-linked-receipt')), findsOneWidget);
      expect(find.textContaining('RC-LINKED'), findsOneWidget);

      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        theme: CampusCoreTheme.light(),
        home: Scaffold(
          body: FeeCounterScreen(
            repository: repository,
            now: _now,
            initialReceiptKey: 'receipt-missing',
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fee-linked-receipt')), findsNothing);
      expect(find.byKey(const Key('fee-linked-receipt-error')), findsOneWidget);
    });

    testWidgets('a changed receipt deep link loads the new linked receipt', (tester) async {
      final saved = Receipt(
        reference: 'RC-LINKED',
        studentId: 'student-1',
        amountMinor: 50000,
        currency: 'PKR',
        method: PaymentMethod.cash,
        lines: const <AllocationLine>[],
        advanceMinor: 0,
        collectedAt: _now,
        idempotencyKey: 'receipt-link-1',
      );
      final repository = _FakeRepository(
        const <StudentFees>[],
        savedReceipt: saved,
      );
      await pump(tester, repository, initialReceiptKey: 'receipt-link-1');
      expect(find.textContaining('RC-LINKED'), findsOneWidget);

      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: CampusCoreTheme.light(),
        home: Scaffold(
          body: FeeCounterScreen(
            repository: repository,
            now: _now,
            initialReceiptKey: 'receipt-missing',
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fee-linked-receipt')), findsNothing);
      expect(find.byKey(const Key('fee-linked-receipt-error')), findsOneWidget);
    });

    testWidgets('shows a student, collects a partial payment and prints the receipt',
        (tester) async {
      final session = FakeSyncSession();
      final repository = _repository(session);
      await pump(tester, repository);

      expect(find.byKey(const Key('fee-student-student-1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('fee-student-student-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fee-due-voucher-march')), findsOneWidget);
      expect(find.byKey(const Key('fee-due-voucher-april')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('fee-amount')), '1500');
      await tester.tap(find.byKey(const Key('fee-collect')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fee-receipt')), findsOneWidget);
      expect(find.textContaining('RC-'), findsOneWidget);
      expect(session.outbox, hasLength(1));
    });

    testWidgets('reverses a saved receipt with a reason', (tester) async {
      final session = FakeSyncSession();
      final repository = _repository(session);
      await pump(tester, repository);

      await tester.tap(find.byKey(const Key('fee-student-student-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('fee-amount')), '1500');
      await tester.tap(find.byKey(const Key('fee-collect')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('fee-reverse-open')));
      await tester.tap(find.byKey(const Key('fee-reverse-open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fee-reverse-reason')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('fee-reverse-reason')), 'wrong class charged');
      await tester.tap(find.byKey(const Key('fee-reverse-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fee-reversed')), findsOneWidget);
      expect(session.outbox, hasLength(2));
      expect(session.outbox.last['operation_type'], 'append');
    });

    testWidgets('keeps the reversal dialog open without a reason', (tester) async {
      final session = FakeSyncSession();
      await pump(tester, _repository(session));

      await tester.tap(find.byKey(const Key('fee-student-student-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fee-collect')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('fee-reverse-open')));
      await tester.tap(find.byKey(const Key('fee-reverse-open')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('fee-reverse-confirm')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fee-reverse-dialog-error')), findsOneWidget);
      expect(session.outbox, hasLength(1));
    });

    testWidgets('shows the empty state', (tester) async {
      await pump(tester, _FakeRepository(const <StudentFees>[]));
      expect(find.byKey(const Key('fee-empty')), findsOneWidget);
    });

    testWidgets('shows the error state with retry', (tester) async {
      await pump(tester, _FakeRepository(const <StudentFees>[], fail: true));
      expect(find.byKey(const Key('fee-error')), findsOneWidget);
      expect(find.byKey(const Key('fee-retry')), findsOneWidget);
    });

    testWidgets('shows the denied state', (tester) async {
      await pump(tester, _FakeRepository(const <StudentFees>[], denied: true));
      expect(find.byKey(const Key('fee-denied')), findsOneWidget);
      expect(find.text('No permission to collect fees'), findsOneWidget);
    });

    Future<void> pumpShell(WidgetTester tester, Locale locale) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(CampusCoreApp(
        localeOverride: locale,
        initialLocation: '/fees',
        roles: const {TenantRole.tenantAdmin},
        feeCounterRepository: _repository(FakeSyncSession()),
      ));
      await tester.pumpAndSettle();
    }

    for (final locale in const [Locale('en'), Locale('ur')]) {
      testWidgets('the shell reaches the fee counter at 360 px in ${locale.languageCode}',
          (tester) async {
        await pumpShell(tester, locale);

        expect(find.byKey(const Key('fee-search')), findsOneWidget);
        expect(find.byKey(const Key('fee-student-student-1')), findsOneWidget);
        final direction = Directionality.of(tester.element(find.byKey(const Key('fee-search'))));
        expect(direction, locale.languageCode == 'ur' ? TextDirection.rtl : TextDirection.ltr);

        // The collect panel must fit the same narrow window.
        await tester.tap(find.byKey(const Key('fee-student-student-1')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('fee-amount')), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

class _FakeRepository implements FeeCounterRepository {
  _FakeRepository(
    this.students, {
    this.fail = false,
    this.denied = false,
    this.savedReceipt,
  });

  final List<StudentFees> students;
  final bool fail;
  final bool denied;
  final Receipt? savedReceipt;

  @override
  Future<Receipt?> findReceipt(String idempotencyKey) async {
    final receipt = savedReceipt;
    if (receipt == null || receipt.idempotencyKey != idempotencyKey) return null;
    return receipt;
  }

  @override
  Future<List<StudentFees>> search(String query) async {
    if (denied) throw const FeeCounterDeniedException();
    if (fail) throw StateError('local read failed');
    return students;
  }

  @override
  Future<ReceiptReversal> reverse(ReverseRequest request) async => ReceiptReversal(
        reference: 'RV-TEST',
        receiptReference: request.receipt.reference,
        studentId: request.receipt.studentId,
        amountMinor: -request.receipt.amountMinor,
        currency: request.receipt.currency,
        reason: request.reason,
        approvedBy: request.approvedBy,
        reversedAt: DateTime.utc(2026, 4, 10),
      );

  @override
  Future<Receipt> collect(CollectRequest request) async {
    final allocation = allocateFees(
      vouchers: request.vouchers,
      amountMinor: request.amountMinor,
      allowAdvance: request.allowAdvance,
    );
    return Receipt(
      reference: 'RC-TEST',
      studentId: request.studentId,
      amountMinor: request.amountMinor,
      currency: request.currency,
      method: request.method,
      lines: allocation.lines,
      advanceMinor: allocation.advanceMinor,
      collectedAt: DateTime.utc(2026, 4, 10),
      idempotencyKey: request.idempotencyKey,
    );
  }
}
