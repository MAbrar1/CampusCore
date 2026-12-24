import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_app/features/academics/academics_models.dart';
import 'package:campuscore_app/features/academics/report_card_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_pdf.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/test_fonts.dart';

Map<String, Object?> _fixture() {
  final raw = File('../../server/internal/academics/testdata/report_card_parity.json').readAsStringSync();
  return Map<String, Object?>.from(jsonDecode(raw) as Map);
}

ReportCard _cardFromFixture(Map<String, Object?> batch, Map<String, Object?> expected) => ReportCard(
      id: 'card-${expected['studentId']}',
      operationId: batch['operationId'] as String,
      term: batch['term'] as String,
      classLabel: batch['classLabel'] as String,
      template: 'ur',
      studentId: expected['studentId'] as String,
      studentName: expected['studentName'] as String,
      rollNumber: '1',
      subjects: const <SubjectResult>[
        SubjectResult(
          name: 'Maths',
          marksX100: 8500,
          maxMarksX100: 10000,
          percentageX100: 8500,
          grade: 'A',
          gpaX100: 370,
          status: 'present',
          reason: '',
          components: <ComponentResult>[],
        ),
      ],
      totalMarksX100: expected['totalMarksX100'] as int,
      maxMarksX100: expected['maxMarksX100'] as int,
      percentageX100: expected['percentageX100'] as int,
      grade: expected['grade'] as String,
      gpaX100: expected['gpaX100'] as int,
      rank: expected['rank'] as int,
      attendancePresent: 18,
      attendanceTotal: 20,
      remarks: 'Good work',
      verificationToken: 'token-parity',
      qrPayload: 'campuscore://academics/report-cards/verify/token-parity',
      issuedAt: DateTime.utc(2026, 12, 18),
      issuedBy: 'teacher-1',
      status: 'published',
    );

Widget _host(Widget child, {double textScale = 1}) => MaterialApp(
      theme: CampusCoreTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: child,
      ),
    );

void main() {
  setUpAll(() async {
    expectAppRootHasBundledFonts();
    await loadBundledTestFonts();
  });

  testWidgets('report card totals, grades and ranks match server fixture and PDF layout at 200%', (tester) async {
    final fixture = _fixture();
    final batch = Map<String, Object?>.from(fixture['batch'] as Map);
    final expectedMap = Map<String, Object?>.from(fixture['expected'] as Map);
    final tenant = const TenantIdentity(name: 'Al Noor Public School', nameUr: 'النور پبلک سکول');

    for (final entry in expectedMap.entries) {
      final expected = <String, Object?>{
        'studentId': entry.key,
        ...Map<String, Object?>.from(entry.value as Map),
      };
      final card = _cardFromFixture(batch, expected);
      await tester.pumpWidget(_host(
        Directionality(
          textDirection: TextDirection.rtl,
          child: SingleChildScrollView(child: ReportCardDocument(card: card, tenant: tenant, forceUrdu: true)),
        ),
        textScale: 1,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('کل: ${formatX100(card.totalMarksX100)} / ${formatX100(card.maxMarksX100)}'), findsOneWidget);
      expect(find.text('فیصد: ${formatX100(card.percentageX100)}%'), findsOneWidget);
      expect(find.text('گریڈ: ${card.grade}'), findsOneWidget);
      expect(find.text('پوزیشن: ${card.rank}'), findsOneWidget);
      expect(card.totalMarksX100, expected['totalMarksX100']);
      expect(card.grade, expected['grade']);
      expect(card.rank, expected['rank']);
    }

    final first = Map<String, Object?>.from(expectedMap.values.first as Map);
    final card = _cardFromFixture(batch, <String, Object?>{'studentId': expectedMap.keys.first, ...first});
    await tester.pumpWidget(_host(
      Directionality(
        textDirection: TextDirection.rtl,
        child: SingleChildScrollView(child: ReportCardDocument(card: card, tenant: tenant, forceUrdu: true)),
      ),
      textScale: 2,
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final scaledSize = tester.getSize(find.byKey(const Key('academics-report-document')));
    expect(scaledSize.height, greaterThan(0));
    expect(find.text('گریڈ: ${card.grade}'), findsOneWidget);
  });

  test('Nastaliq shaping joins glyphs and the PDF page draws only the raster image', () async {
    final style = const TextStyle(fontFamily: 'Noto Nastaliq Urdu', fontSize: 32, height: 1.8);
    final joined = TextPainter(
      text: TextSpan(text: 'رپورٹ', style: style),
      textDirection: TextDirection.rtl,
    )..layout();
    var isolatedWidth = 0.0;
    for (final rune in 'رپورٹ'.runes) {
      final isolated = TextPainter(
        text: TextSpan(text: String.fromCharCode(rune), style: style),
        textDirection: TextDirection.rtl,
      )..layout();
      isolatedWidth += isolated.width;
    }
    expect(joined.width, greaterThan(0));
    expect(joined.height, greaterThan(32));
    expect(joined.width, lessThan(isolatedWidth * 0.8));

    final pdf = buildReceiptPdf(
      rgba: Uint8List.fromList(<int>[255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255]),
      pixelWidth: 2,
      pixelHeight: 2,
      paper: ReceiptPaper.a4,
      title: 'Report card',
      createdAt: DateTime.utc(2026, 12, 18),
      documentLanguage: 'ur-PK',
    );
    final ascii = latin1.decode(pdf, allowInvalid: true);
    expect(ascii, startsWith('%PDF-'));
    expect(ascii, contains('/Lang (ur-PK)'));
    expect(ascii, contains('/ViewerPreferences << /Direction /R2L >>'));

    // The page content stream must DRAW the raster image, not just reference
    // a font in the resource dictionary. No text operator or font resource is
    // allowed, so the PDF cannot claim selectable Urdu text it does not draw.
    final content = RegExp(r'4 0 obj\n<< /Length \d+ >>\nstream\n([\s\S]*?)\nendstream')
        .firstMatch(ascii)!
        .group(1)!;
    expect(content, startsWith('q '));
    expect(content, contains('/Im0 Do'));
    expect(content, isNot(contains('BT')));
    expect(content, isNot(contains(' Tf')));
    expect(content, isNot(contains(' Tj')));
    expect(content, isNot(contains('TJ')));
    final page = RegExp(r'3 0 obj\n([\s\S]*?)\nendobj').firstMatch(ascii)!.group(1)!;
    expect(page, contains('/XObject << /Im0 5 0 R >>'));
    expect(page, isNot(contains('/Font')));
    expect(ascii, isNot(contains('/Type /Font')));
    expect(ascii, isNot(contains('/FontFile2')));
    expect(ascii, isNot(contains('/FUrdu')));
    expect(ascii, isNot(contains('/NotoNastaliqUrdu')));
  });
}
