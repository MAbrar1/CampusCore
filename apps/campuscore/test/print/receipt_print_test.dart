import 'dart:convert';

import 'package:campuscore_app/features/customisation_studio/setup_readiness_models.dart';
import 'package:campuscore_app/features/fees/fees_models.dart';
import 'package:campuscore_app/features/fees/print/receipt_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_layout.dart';
import 'package:campuscore_app/features/fees/print/receipt_number.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

/// A 1x1 PNG. The golden proves the logo slot renders; the bytes are not a brand.
final _logo = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

TenantIdentity _tenant() => TenantIdentity(
      name: 'Al-Noor Public School',
      nameUr: 'النور پبلک اسکول',
      branchName: 'Gulberg Campus',
      addressLines: const ['12-A Main Road', 'Lahore'],
      phone: '+92 42 0000 0000',
      logoPng: _logo,
    );

Receipt _receipt() => Receipt(
      reference: 'RC-00001234',
      studentId: 'student-1',
      amountMinor: 150000,
      currency: 'PKR',
      method: PaymentMethod.cash,
      lines: const [
        AllocationLine(voucherId: 'voucher-march', amountMinor: 100000),
        AllocationLine(voucherId: 'voucher-april', amountMinor: 50000),
      ],
      advanceMinor: 0,
      collectedAt: DateTime.utc(2026, 4, 10, 9),
      idempotencyKey: '0123456789abcdef',
    );

ReceiptDocument _document() => ReceiptDocument.fromReceipt(
      receipt: _receipt(),
      tenant: _tenant(),
      number: 1234,
      studentName: 'Ayesha Khan',
      className: 'Grade 7-B',
      voucherLabels: const {
        'voucher-march': 'March tuition',
        'voucher-april': 'April tuition',
      },
    );

Future<void> _pump(
  WidgetTester tester,
  Widget child,
  Size size, {
  bool urdu = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final base = CampusCoreTheme.light();
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: urdu
          ? CampusCoreTheme.forLocale(base, const Locale('ur'))
          : base,
      home: Scaffold(
        backgroundColor: const Color(0xFFE8ECE9),
        body: SingleChildScrollView(child: child),
      ),
    ),
  );
  // Image.memory decodes off the UI isolate. Precache it so every golden paints
  // the logo, not only the ones that happen to run after the first decode.
  await tester.runAsync(() async {
    await precacheImage(MemoryImage(_logo), tester.element(find.byType(Scaffold)));
  });
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    expectAppRootHasBundledFonts();
    await loadBundledTestFonts();
  });

  group('receipt numbers', () {
    test('a device block issues numbers in order and never repeats', () {
      final allocator = ReceiptNumberAllocator(
        ReceiptNumberBlock(
          branchId: 'branch-1',
          deviceId: 'device-1',
          first: 100,
          last: 102,
          next: 100,
        ),
      );
      expect(allocator.allocate(), 100);
      expect(allocator.allocate(), 101);
      expect(allocator.allocate(), 102);
      expect(allocator.allocate, throwsA(isA<ReceiptNumberExhausted>()));
    });

    test('two devices get blocks that can never overlap', () {
      final first = ReceiptNumberBlock(
        branchId: 'branch-1', deviceId: 'device-1', first: 1, last: 500, next: 1,
      );
      final second = ReceiptNumberBlock(
        branchId: 'branch-1', deviceId: 'device-2', first: 501, last: 1000, next: 501,
      );
      expect(first.isDisjointFrom(second), isTrue);
      expect(second.isDisjointFrom(first), isTrue);
    });

    test('only one branch can own a block', () {
      expect(
        () => ReceiptNumberBlock(
          branchId: ' ', deviceId: 'device-1', first: 1, last: 10, next: 1,
        ),
        throwsArgumentError,
      );
    });

    test('a restart continues after the last issued number', () async {
      final store = InMemoryReceiptNumberStore();
      final first = await issueReceiptNumber(
        store: store, branchId: 'branch-1', deviceId: 'device-1',
        blockFirst: 40, blockLast: 42,
      );
      // The saved block survives a new issuer, the way a reopened app reads it.
      final second = await issueReceiptNumber(
        store: store, branchId: 'branch-1', deviceId: 'device-1',
        blockFirst: 40, blockLast: 42,
      );
      expect(first, 40);
      expect(second, 41);
      final saved = await store.read(branchId: 'branch-1', deviceId: 'device-1');
      expect(saved!.next, 42);
      expect(saved.toJson()['branchId'], 'branch-1');
    });
  });

  group('receipt document', () {
    test('a document needs a tenant name and a positive number', () {
      expect(
        () => ReceiptDocument(
          tenant: const TenantIdentity(name: ''),
          number: 1,
          issuedAt: DateTime.utc(2026, 4, 10),
          currency: 'PKR',
          amountMinor: 100,
          methodLabel: 'Cash',
          lines: const [ReceiptPrintLine(label: 'Tuition', amountMinor: 100)],
        ),
        throwsArgumentError,
      );
      expect(
        () => ReceiptDocument(
          tenant: _tenant(),
          number: 0,
          issuedAt: DateTime.utc(2026, 4, 10),
          currency: 'PKR',
          amountMinor: 100,
          methodLabel: 'Cash',
          lines: const [ReceiptPrintLine(label: 'Tuition', amountMinor: 100)],
        ),
        throwsArgumentError,
      );
    });

    test('the document shows the tenant identity and the receipt total', () {
      final document = _document();
      expect(document.tenant.displayName(ReceiptLanguage.english), 'Al-Noor Public School');
      expect(document.tenant.displayName(ReceiptLanguage.urdu), 'النور پبلک اسکول');
      expect(document.formattedDate, '2026-04-10');
      expect(document.lines.map((line) => line.label), ['March tuition', 'April tuition']);
    });

    test('the saved T-19 pattern formats the printed number with a plain fallback', () {
      expect(formatReceiptNumber(42, pattern: 'RCP-{year}-{seq}', year: 2026), 'RCP-2026-0042');
      expect(formatReceiptNumber(42, pattern: 'VCH-{seq}', year: 2026), 'VCH-0042');
      expect(formatReceiptNumber(42, pattern: 'BAD-{term}', year: 2026), '42');
      expect(formatReceiptNumber(42, year: 2026), '42');
      final patterned = ReceiptDocument(
        tenant: _tenant(),
        number: 42,
        numberPattern: 'RCP-{year}-{seq}',
        issuedAt: DateTime.utc(2026, 4, 10),
        currency: 'PKR',
        amountMinor: 100,
        methodLabel: 'Cash',
        lines: const [ReceiptPrintLine(label: 'Tuition', amountMinor: 100)],
      );
      expect(patterned.numberText, 'RCP-2026-0042');
      expect(_document().numberText, '1234');
      expect(formatReceiptNumber(42, pattern: 'X-{seq}-{seq}', year: 2026), '42');
      expect(formatReceiptNumber(42, pattern: '{year}-{year}-{seq}', year: 2026), '42');
    });

    test('the saved T-19 receipt header overrides the tenant letterhead', () {
      final document = ReceiptDocument.fromReceipt(
        receipt: _receipt(),
        tenant: _tenant(),
        number: 42,
        numberPattern: 'RCP-{seq}',
        receiptHeader: const ReceiptHeaderOverride(
          nameLatin: 'Al Noor School',
          nameUrdu: 'النور اسکول',
          address: 'Main Road\nLahore',
          footer: 'Thank you',
        ),
      );
      expect(
        document.displayTenantName(ReceiptLanguage.english),
        'Al Noor School',
      );
      expect(
        document.displayTenantName(ReceiptLanguage.urdu),
        'النور اسکول',
      );
      expect(document.addressLines, <String>['Main Road', 'Lahore']);
      expect(document.brandFooter, 'Thank you');
    });

    test('the admission pattern helper checks the 40-character limit', () {
      expect(setupAdmissionPatternFits('ADM-{year}-{seq}'), isTrue);
      expect(
        setupAdmissionPatternFits('${'A' * 28}{year}{seq}'),
        isFalse,
      );
    });
  });

  group('printed layouts', () {
    testWidgets('A4 English receipt shows the tenant name, logo and total', (tester) async {
      await _pump(
        tester,
        ReceiptPrintPreview(document: _document(), paper: ReceiptPaper.a4),
        const Size(900, 1200),
      );

      expect(find.byKey(const Key('receipt-tenant-name')), findsOneWidget);
      expect(find.byKey(const Key('receipt-tenant-logo')), findsOneWidget);
      expect(find.text('Al-Noor Public School'), findsOneWidget);
      expect(find.text('PKR 1,500.00'), findsWidgets);
      expect(find.text('Powered by CampusCore'), findsOneWidget);

      await expectLater(
        find.byType(ReceiptPrintPreview),
        matchesGoldenFile('goldens/receipt_a4_en.png'),
      );
    });

    testWidgets('A5 English receipt matches the golden', (tester) async {
      await _pump(
        tester,
        ReceiptPrintPreview(document: _document(), paper: ReceiptPaper.a5),
        const Size(650, 900),
      );
      await expectLater(
        find.byType(ReceiptPrintPreview),
        matchesGoldenFile('goldens/receipt_a5_en.png'),
      );
    });

    testWidgets('80 mm thermal receipt prints in Urdu, right to left', (tester) async {
      await _pump(
        tester,
        ReceiptPrintPreview(
          document: _document(),
          paper: ReceiptPaper.thermal80,
          language: ReceiptLanguage.urdu,
        ),
        const Size(360, 800),
        urdu: true,
      );

      expect(find.text('النور پبلک اسکول'), findsOneWidget);
      expect(find.text('فیس رسید'), findsOneWidget);
      final context = tester.element(find.byKey(const Key('receipt-page')));
      expect(Directionality.of(context), TextDirection.rtl);

      await expectLater(
        find.byType(ReceiptPrintPreview),
        matchesGoldenFile('goldens/receipt_thermal_ur.png'),
      );
    });
  });
}
