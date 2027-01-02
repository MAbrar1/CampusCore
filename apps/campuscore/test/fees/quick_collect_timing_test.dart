import 'package:campuscore_app/features/fees/fees_models.dart';
import 'package:campuscore_app/features/fees/fees_repository.dart';
import 'package:campuscore_app/features/fees/quick/quick_counter_screen.dart';
import 'package:campuscore_app/features/fees/quick/void_models.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

StudentFees _student() => StudentFees(
      id: 'student-1',
      name: 'Ayesha Khan',
      className: 'Grade 7-B',
      vouchers: [
        DueVoucher(
          id: 'voucher-tuition',
          label: 'Tuition · November',
          dueOn: DateTime.utc(2026, 11, 30),
          outstandingMinor: 950000,
        ),
        DueVoucher(
          id: 'voucher-transport',
          label: 'Transport · November',
          dueOn: DateTime.utc(2026, 11, 30),
          outstandingMinor: 250000,
        ),
      ],
    );

class _TimingFeeRepository implements FeeCounterRepository {
  final List<CollectRequest> collects = <CollectRequest>[];

  @override
  Future<List<StudentFees>> search(String query) async {
    final student = _student();
    if (query.trim().isEmpty || student.name.toLowerCase().contains(query.trim().toLowerCase())) {
      return [student];
    }
    return const <StudentFees>[];
  }

  @override
  Future<Receipt?> findReceipt(String idempotencyKey) async => null;

  @override
  Future<Receipt> collect(CollectRequest request) async {
    collects.add(request);
    final allocation = allocateFees(
      vouchers: request.vouchers,
      amountMinor: request.amountMinor,
      allowAdvance: request.allowAdvance,
    );
    return Receipt(
      reference: 'RC-TIMING-1',
      studentId: request.studentId,
      amountMinor: request.amountMinor,
      currency: request.currency,
      method: request.method,
      lines: allocation.lines,
      advanceMinor: allocation.advanceMinor,
      collectedAt: DateTime.utc(2026, 8, 14, 9),
      idempotencyKey: request.idempotencyKey,
      tenders: request.tenders,
    );
  }

  @override
  Future<ReceiptReversal> reverse(ReverseRequest request) async =>
      throw const FeeCollectException('unused', 'not used');
}

void main() {
  testWidgets('MON-08 timing: keyboard-only quick collect finishes under 10 seconds', (tester) async {
    tester.view.physicalSize = const Size(1400, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repo = _TimingFeeRepository();
    await tester.pumpWidget(MaterialApp(
      theme: CampusCoreTheme.light(),
      home: Scaffold(
        body: QuickCounterScreen(
          repository: repo,
          approver: const VoidApproverIdentity(userId: 'cashier-1', roles: ['fee_cashier']),
          now: DateTime.utc(2026, 8, 14, 9),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // The measured path starts with the counter ready and uses no pointer:
    // F focuses search, the cashier types a name, Enter picks the only student
    // and applies the full-balance chip, then Enter collects.
    final watch = Stopwatch()..start();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.pump();
    await tester.enterText(find.byKey(const Key('quick-search')), 'Ayesha');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    watch.stop();

    expect(repo.collects, hasLength(1));
    expect(repo.collects.single.amountMinor, 1200000);
    expect(find.byKey(const Key('quick-receipt')), findsOneWidget);
    final elapsedMs = watch.elapsedMilliseconds;
    // ignore: avoid_print
    print('QUICK_COUNTER_TIMING_MS=$elapsedMs');
    expect(elapsedMs, lessThan(10000),
        reason: 'the keyboard-only collect flow must finish under ten seconds');
  });
}
