import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_app/features/fees/fee_counter_screen.dart';
import 'package:campuscore_app/features/fees/fees_models.dart';
import 'package:campuscore_app/features/fees/fees_repository.dart';
import 'package:campuscore_app/features/fees/print/fee_counter_printing.dart';
import 'package:campuscore_app/features/fees/print/print_audit.dart';
import 'package:campuscore_app/features/fees/print/print_queue_screen.dart';
import 'package:campuscore_app/features/fees/print/receipt_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_number.dart';
import 'package:campuscore_app/features/fees/print/receipt_print_dialog.dart';
import 'package:campuscore_app/features/fees/print/receipt_print_queue.dart';
import 'package:campuscore_app/features/fees/print/receipt_printer.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _now = DateTime.utc(2026, 4, 10, 9);

final Uint8List _png = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
]);

class _RecordingSpooler implements ReceiptSpooler {
  int calls = 0;

  @override
  Future<void> spool(String pdfPath, {String? printerName}) async {
    calls++;
    expect(File(pdfPath).existsSync(), isTrue);
  }
}

class _SequenceIssuer implements ReceiptNumberIssuer {
  _SequenceIssuer(this.next);

  int next;

  @override
  Future<int> issue({required String receiptReference}) async => next++;
}

class _EmptyAudit implements PrintAuditRepository {
  const _EmptyAudit();

  @override
  Future<List<PrintAuditEntry>> list() async => const <PrintAuditEntry>[];
}

TenantIdentity _tenant() => const TenantIdentity(
      name: 'Al-Noor Public School',
      branchName: 'Gulberg Campus',
    );

ReceiptDocument _document({int number = 41}) => ReceiptDocument(
      tenant: _tenant(),
      number: number,
      issuedAt: _now,
      currency: 'PKR',
      amountMinor: 150000,
      methodLabel: 'Cash',
      studentName: 'Ayesha Khan',
      className: 'Grade 7-B',
      lines: const <ReceiptPrintLine>[
        ReceiptPrintLine(label: 'March tuition', amountMinor: 150000),
      ],
    );

Future<void> _pumpDialog(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: CampusCoreTheme.light(),
    home: Scaffold(body: Builder(builder: (context) => child)),
  ));
  await tester.pumpAndSettle();
}

/// Lets a capture finish. Rendering a page to an image and encoding PNG needs
/// the real event loop, which the fake test clock does not run.
Future<void> _settleCapture(WidgetTester tester, {Future<bool> Function()? until}) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (DateTime.now().isBefore(deadline)) {
      if (until != null && await until()) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  group('print dialog', () {
    testWidgets('shows the page for the chosen paper and adds it to the queue',
        (tester) async {
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      final service = ReceiptPrintService(spooler: _RecordingSpooler(), pixelRatio: 1);
      await _pumpDialog(
        tester,
        Builder(
          builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => ReceiptPrintDialog(
                document: _document(),
                service: service,
                queue: queue,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('print-dialog-title')), findsOneWidget);
      expect(find.text('Print receipt 41'), findsOneWidget);
      expect(find.byKey(const Key('receipt-page')), findsOneWidget);

      await tester.tap(find.byKey(const Key('print-paper-a5')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-language-urdu')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('print-add-queue')));
      await tester.pump();
      await _settleCapture(tester, until: () async => (await queue.list()).isNotEmpty);

      final job = (await queue.list()).single;
      expect(job.paper, ReceiptPaper.a5);
      expect(job.language, ReceiptLanguage.urdu);
      expect(job.receiptReference, 'Receipt 41');
      expect(job.pixelWidth, 559);
      expect(find.byType(ReceiptPrintDialog), findsNothing);
      expect(find.text('Receipt added to the print queue.'), findsOneWidget);
    });

    testWidgets('prints the page and reports the printer result', (tester) async {
      final spooler = _RecordingSpooler();
      final service = ReceiptPrintService(spooler: spooler, pixelRatio: 1);
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      await _pumpDialog(
        tester,
        Builder(
          builder: (context) => TextButton(
            key: const Key('open'),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => ReceiptPrintDialog(
                document: _document(),
                service: service,
                queue: queue,
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      // Printing writes a real temporary file, so the action needs the real event
      // loop; the fake clock cannot complete file IO.
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('print-now')));
        await tester.pump();
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while (find.byType(ReceiptPrintDialog).evaluate().isNotEmpty &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();

      final errorFinder = find.byKey(const Key('print-dialog-error'));
      final reason = errorFinder.evaluate().isEmpty
          ? 'the dialog showed no error'
          : 'the dialog said: ${tester.widget<Text>(errorFinder).data}';
      expect(spooler.calls, 1, reason: reason);
      expect(find.byType(ReceiptPrintDialog), findsNothing);
      expect(find.text('Receipt sent to the printer.'), findsOneWidget);
      expect(await queue.list(), isEmpty);
    });
  });

  group('print queue screen', () {
    testWidgets('an empty queue says so', (tester) async {
      await _pumpDialog(
        tester,
        PrintQueueScreen(
          queue: InMemoryReceiptPrintQueue(clock: () => _now),
          service: ReceiptPrintService(spooler: _RecordingSpooler(), pixelRatio: 1),
        ),
      );
      expect(find.byKey(const Key('print-queue-empty')), findsOneWidget);
    });

    testWidgets('a queued job shows its paper and can be removed', (tester) async {
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      final job = await queue.add(
        receiptReference: 'Receipt 55',
        paper: ReceiptPaper.thermal80,
        language: ReceiptLanguage.english,
        pagePng: _png,
        pixelWidth: 302,
        pixelHeight: 420,
      );
      await _pumpDialog(
        tester,
        PrintQueueScreen(
          queue: queue,
          service: ReceiptPrintService(spooler: _RecordingSpooler(), pixelRatio: 1),
        ),
      );

      expect(find.byKey(Key('print-job-${job.id}')), findsOneWidget);
      expect(find.text('Receipt 55'), findsOneWidget);
      expect(find.textContaining('80 mm'), findsOneWidget);
      expect(find.text('Waiting'), findsOneWidget);

      await tester.tap(find.byKey(Key('print-job-remove-${job.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('print-remove-confirm')));
      await _settleCapture(tester);

      expect(await queue.list(), isEmpty);
      expect(find.byKey(const Key('print-queue-empty')), findsOneWidget);
    });

    testWidgets('a failed job keeps its reason in the queue', (tester) async {
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      final job = await queue.add(
        receiptReference: 'Receipt 56',
        paper: ReceiptPaper.a4,
        language: ReceiptLanguage.english,
        pagePng: _png,
        pixelWidth: 794,
        pixelHeight: 1123,
      );
      await queue.markFailed(job.id, 'no printer is connected');

      await _pumpDialog(
        tester,
        PrintQueueScreen(
          queue: queue,
          service: ReceiptPrintService(spooler: _RecordingSpooler(), pixelRatio: 1),
        ),
      );

      expect(find.text('Failed'), findsOneWidget);
      expect(find.textContaining('no printer is connected'), findsOneWidget);
    });
  });

  group('fee counter print entry', () {
    testWidgets('a saved receipt offers printing and the queue', (tester) async {
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      final printing = FeeCounterPrinting(
        tenant: _tenant(),
        service: ReceiptPrintService(spooler: _RecordingSpooler(), pixelRatio: 1),
        queue: queue,
        numbers: _SequenceIssuer(41),
        audit: const _EmptyAudit(),
      );
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: CampusCoreTheme.light(),
        home: Scaffold(
          body: FeeCounterScreen(
            repository: _FakeFeeRepository(),
            printing: printing,
            now: _now,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fee-print-queue')), findsOneWidget);
      expect(find.byKey(const Key('fee-print-audit')), findsOneWidget);

      await tester.tap(find.byKey(const Key('fee-student-student-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fee-collect')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fee-print-receipt')), findsOneWidget);
      await tester.tap(find.byKey(const Key('fee-print-receipt')));
      await tester.pumpAndSettle();

      expect(find.text('Print receipt 41'), findsOneWidget);
      expect(find.byKey(const Key('receipt-page')), findsOneWidget);
    });

    testWidgets('without a printer service the counter hides print', (tester) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: CampusCoreTheme.light(),
        home: Scaffold(
          body: FeeCounterScreen(repository: _FakeFeeRepository(), now: _now),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('fee-print-queue')), findsNothing);
      await tester.tap(find.byKey(const Key('fee-student-student-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fee-collect')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fee-print-receipt')), findsNothing);
    });
  });
}

class _FakeFeeRepository implements FeeCounterRepository {
  static final StudentFees _student = StudentFees(
    id: 'student-1',
    name: 'Ayesha Khan',
    className: 'Grade 7-B',
    vouchers: <DueVoucher>[
      DueVoucher(
        id: 'voucher-march',
        label: 'March tuition',
        dueOn: DateTime.utc(2026, 3, 10),
        outstandingMinor: 150000,
      ),
    ],
  );

  @override
  Future<List<StudentFees>> search(String query) async => <StudentFees>[_student];

  @override
  Future<Receipt?> findReceipt(String idempotencyKey) async => null;

  @override
  Future<Receipt> collect(CollectRequest request) async => Receipt(
        reference: 'RC-0000041',
        studentId: request.studentId,
        amountMinor: request.amountMinor,
        currency: request.currency,
        method: request.method,
        lines: const <AllocationLine>[
          AllocationLine(voucherId: 'voucher-march', amountMinor: 150000),
        ],
        advanceMinor: 0,
        collectedAt: _now,
        idempotencyKey: request.idempotencyKey,
      );

  @override
  Future<ReceiptReversal> reverse(ReverseRequest request) async => ReceiptReversal(
        reference: 'RV-0000041',
        receiptReference: request.receipt.reference,
        studentId: request.receipt.studentId,
        amountMinor: -request.receipt.amountMinor,
        currency: request.receipt.currency,
        reason: request.reason,
        approvedBy: request.approvedBy,
        reversedAt: _now,
      );
}
