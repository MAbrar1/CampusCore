import 'package:campuscore_app/features/idstudio/idstudio_models.dart';
import 'package:campuscore_app/features/idstudio/print/duplex.dart';
import 'package:campuscore_app/features/idstudio/print/imposition.dart';
import 'package:campuscore_app/features/idstudio/print/print_preflight.dart';
import 'package:campuscore_app/features/idstudio/print/print_sheet_preview.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('imposition', () {
    test('A4 fits 2 x 4 CR80 cards with 3 mm bleed', () {
      final result = impose(
        cardWidthMm: 85.6,
        cardHeightMm: 53.98,
        count: 10,
      );
      expect(result.cols, 2);
      expect(result.rows, 4);
      expect(result.perSheet, 8);
      expect(result.sheetCount, 2);
      expect(result.sheets[0].cards, hasLength(8));
      expect(result.sheets[1].cards, hasLength(2));
    });

    test('portrait CR80 fits 3 x 3 on A4 and Letter is supported', () {
      final portrait = impose(
        cardWidthMm: 53.98,
        cardHeightMm: 85.6,
        count: 9,
      );
      expect(portrait.cols, 3);
      expect(portrait.rows, 3);
      expect(portrait.perSheet, 9);

      final letter = impose(
        paper: 'Letter',
        cardWidthMm: 85.6,
        cardHeightMm: 53.98,
        count: 1,
      );
      expect(letter.paperWidthMm, 215.9);
      expect(letter.paperHeightMm, 279.4);
      expect(letter.sheetCount, 1);
    });

    test('splits into sheets and keeps cards inside the printable area', () {
      final result = impose(
        cardWidthMm: 85.6,
        cardHeightMm: 53.98,
        count: 17,
      );
      expect(result.sheetCount, 3);
      final indexes = <int>[];
      for (final sheet in result.sheets) {
        for (final card in sheet.cards) {
          indexes.add(card.index);
          expect(card.trimXMm - 3, greaterThanOrEqualTo(8 - 0.01));
          expect(card.trimXMm + 85.6 + 3, lessThanOrEqualTo(202 + 0.01));
          expect(card.trimYMm - 3, greaterThanOrEqualTo(8 - 0.01));
          expect(card.trimYMm + 53.98 + 3, lessThanOrEqualTo(289 + 0.01));
          expect(card.bleedRect.isInside(
            boundsLeft: result.printableLeftMm,
            boundsTop: result.printableTopMm,
            boundsRight: result.printableRightMm,
            boundsBottom: result.printableBottomMm,
          ), isTrue);
          expect(card.trimRect.isInside(
            boundsLeft: card.bleedXMm,
            boundsTop: card.bleedYMm,
            boundsRight: card.bleedXMm + card.bleedWidthMm,
            boundsBottom: card.bleedYMm + card.bleedHeightMm,
          ), isTrue);
        }
      }
      expect(indexes, List<int>.generate(17, (i) => i));
    });

    test('zero cards gives zero sheets and bad input throws', () {
      final empty = impose(cardWidthMm: 85.6, cardHeightMm: 53.98, count: 0);
      expect(empty.sheetCount, 0);
      expect(empty.sheets, isEmpty);
      expect(
        () => impose(cardWidthMm: 85.6, cardHeightMm: 53.98, count: -1),
        throwsRangeError,
      );
      expect(
        () => impose(paper: 'A0', cardWidthMm: 85.6, cardHeightMm: 53.98, count: 1),
        throwsRangeError,
      );
      expect(
        () => impose(cardWidthMm: 400, cardHeightMm: 53.98, count: 1),
        throwsRangeError,
      );
      expect(
        () => impose(cardWidthMm: 85.6, cardHeightMm: 53.98, count: 1, marginMm: 200),
        throwsRangeError,
      );
      expect(
        () => impose(cardWidthMm: 85.6, cardHeightMm: 54, count: 1, bleedMm: -1),
        throwsRangeError,
      );
      expect(
        () => impose(cardWidthMm: 85.6, cardHeightMm: 54, count: 1, gutterMm: double.nan),
        throwsRangeError,
      );
    });

    test('cards never overlap with a gutter', () {
      final result = impose(
        cardWidthMm: 85.6,
        cardHeightMm: 53.98,
        count: 8,
        gutterMm: 1,
      );
      final cards = result.sheets.first.cards;
      for (var i = 0; i < cards.length; i++) {
        for (var j = i + 1; j < cards.length; j++) {
          expect(cards[i].trimRect.overlaps(cards[j].trimRect), isFalse);
          expect(cards[i].bleedRect.overlaps(cards[j].bleedRect), isFalse);
        }
      }
    });

    test('crop marks surround each card and stay inside the default sheet', () {
      final result = impose(cardWidthMm: 85.6, cardHeightMm: 53.98, count: 2);
      final sheet = result.sheets.first;
      expect(sheet.cropMarks, hasLength(16));
      for (final mark in sheet.cropMarks) {
        expect(mark.isInsideSheet(result.paperWidthMm, result.paperHeightMm), isTrue);
        expect(mark.maxX > mark.minX || mark.maxY > mark.minY, isTrue);
      }
      final noMarks = impose(
        cardWidthMm: 85.6,
        cardHeightMm: 53.98,
        count: 2,
        includeCropMarks: false,
      );
      expect(noMarks.sheets.first.cropMarks, isEmpty);
    });
  });

  group('duplex alignment', () {
    test('long-edge and short-edge back sides mirror front cards exactly', () {
      for (final flip in DuplexFlip.values) {
        final layout = impose(cardWidthMm: 85.6, cardHeightMm: 53.98, count: 10);
        final duplex = imposeDuplex(layout, flip);
        expect(duplex.sheets, hasLength(layout.sheetCount));
        for (final sheet in duplex.sheets) {
          expect(sheet.front.cards, hasLength(sheet.back.cards.length));
          expect(sheet.back.cards, hasLength(sheet.front.cards.length));
          for (final front in sheet.front.cards) {
            final back = sheet.back.cards.firstWhere((card) => card.index == front.index);
            final mirrorBack = mirrorForFlip(
              back.trimRect,
              paperWidthMm: layout.paperWidthMm,
              paperHeightMm: layout.paperHeightMm,
              flip: flip,
            );
            expect(mirrorBack, front.trimRect);
            expect(back.trimRect.isInside(
              boundsLeft: layout.marginMm,
              boundsTop: layout.marginMm,
              boundsRight: layout.paperWidthMm - layout.marginMm,
              boundsBottom: layout.paperHeightMm - layout.marginMm,
            ), isTrue);
          }
          for (var i = 0; i < sheet.back.cards.length; i++) {
            for (var j = i + 1; j < sheet.back.cards.length; j++) {
              expect(
                sheet.back.cards[i].trimRect.overlaps(sheet.back.cards[j].trimRect),
                isFalse,
              );
              expect(
                sheet.back.cards[i].bleedRect.overlaps(sheet.back.cards[j].bleedRect),
                isFalse,
              );
            }
          }
          for (final mark in sheet.back.cropMarks) {
            expect(mark.isInsideSheet(layout.paperWidthMm, layout.paperHeightMm), isTrue);
          }
        }
      }
    });

    test('alignment test page has matching numbered front and back slots', () {
      final page = buildDuplexAlignmentTestPage();
      expect(page.slots, hasLength(8));
      expect(page.allSlotsAlign, isTrue);
      for (var i = 0; i < page.slots.length; i++) {
        final slot = page.slots[i];
        expect(slot.frontLabel, 'F${i + 1}');
        expect(slot.backLabel, 'B${i + 1}');
        expect(slot.alignedFor(
          paperWidthMm: page.paperWidthMm,
          paperHeightMm: page.paperHeightMm,
          flip: page.flip,
        ), isTrue);
        expect(slot.backTrim.left, isNot(slot.frontTrim.left));
      }
    });
  });

  group('print preflight report', () {
    test('valid batch on A4 reports sheets, crop marks and duplex alignment', () {
      final template = starterIdStudioTemplate();
      final report = buildIdStudioPrintPreflight(IdStudioPrintJob(
        template: template,
        count: 10,
      ));
      expect(report.valid, isTrue);
      expect(report.errors, isEmpty);
      expect(report.canPrint, isTrue);
      expect(report.templatePreflight.valid, isTrue);
      expect(report.sheetCount, 2);
      expect(report.perSheet, 8);
      expect(report.remainingOnLastSheet, 2);
      expect(report.cropMarkCount, 8 * 8 + 2 * 8);
      expect(report.duplexAlignmentOk, isTrue);
      expect(report.duplexLayout, isNotNull);
      expect(report.duplexLayout!.sheets.first.back.cards, hasLength(8));
    });

    test('refuses unsafe templates, zero count, unknown paper and tight margin', () {
      final base = starterIdStudioTemplate();
      final unsafe = base.withField(
        base.fields.firstWhere((f) => f.key == 'full_name' && f.side == 'front').copyWith(xMm: 80),
      );
      final unsafeReport = buildIdStudioPrintPreflight(IdStudioPrintJob(
        template: unsafe,
        count: 1,
      ));
      expect(unsafeReport.valid, isFalse);
      expect(unsafeReport.errors.any((e) => e.contains('safe area')), isTrue);
      expect(unsafeReport.canPrint, isFalse);

      final zero = buildIdStudioPrintPreflight(IdStudioPrintJob(template: base, count: 0));
      expect(zero.valid, isFalse);
      expect(zero.errors.any((e) => e.contains('count')), isTrue);

      final badPaper = buildIdStudioPrintPreflight(IdStudioPrintJob(
        template: base,
        count: 1,
        paper: 'A0',
      ));
      expect(badPaper.valid, isFalse);
      expect(badPaper.layout, isNull);

      final tight = buildIdStudioPrintPreflight(IdStudioPrintJob(
        template: base,
        count: 1,
        marginMm: 200,
      ));
      expect(tight.valid, isFalse);
      expect(tight.errors.any((e) => e.contains('printable area') || e.contains('Card does not fit')), isTrue);
    });

    test('portrait template prints with duplex long or short edge and no errors', () {
      final template = starterIdStudioTemplate(orientation: 'portrait');
      for (final flip in DuplexFlip.values) {
        final report = buildIdStudioPrintPreflight(IdStudioPrintJob(
          template: template,
          count: 9,
          duplexFlip: flip,
        ));
        expect(report.valid, isTrue, reason: '$flip: ${report.errors}');
        expect(report.sheetCount, 1);
        expect(report.perSheet, 9);
        expect(report.duplexAlignmentOk, isTrue);
        expect(report.cropMarkCount, greaterThan(0));
      }
    });

    test('PVC printer uses one card per page with bleed and no sheet crops', () {
      final template = starterIdStudioTemplate();
      final report = buildIdStudioPrintPreflight(IdStudioPrintJob(
        template: template,
        count: 3,
        paper: 'PVC',
      ));
      expect(report.valid, isTrue, reason: report.errors.join('; '));
      expect(report.sheetCount, 3);
      expect(report.perSheet, 1);
      expect(report.cropMarkCount, 0);
      expect(report.duplexAlignmentOk, isTrue);
      expect(report.layout!.paper, 'PVC');
      expect(report.layout!.paperWidthMm, 91.6);
      expect(report.layout!.paperHeightMm, 59.98);

      final direct = imposePvc(cardWidthMm: 85.6, cardHeightMm: 53.98, count: 2);
      expect(direct.sheetCount, 2);
      expect(direct.sheets.first.cards.single.trimXMm, 3);
      expect(direct.sheets.first.cards.single.trimYMm, 3);
    });

    test('single-sided print skips duplex but still checks geometry', () {
      final template = starterIdStudioTemplate();
      final report = buildIdStudioPrintPreflight(IdStudioPrintJob(
        template: template,
        count: 4,
        duplex: false,
      ));
      expect(report.valid, isTrue);
      expect(report.duplexLayout, isNull);
      expect(report.duplexAlignmentOk, isTrue);
      expect(report.sheetCount, 1);
    });
  });

  group('sheet preview', () {
    testWidgets('shows crop marks/cards and toggles duplex front to back', (tester) async {
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final layout = impose(cardWidthMm: 85.6, cardHeightMm: 53.98, count: 10);
      final duplex = imposeDuplex(layout, DuplexFlip.longEdge);
      await tester.pumpWidget(MaterialApp(
        theme: CampusCoreTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: IdStudioDuplexSheetPreview(duplex: duplex, sheetIndex: 0),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('idstudio-sheet-preview')), findsOneWidget);
      expect(find.byKey(const Key('idstudio-print-card-0')), findsOneWidget);
      expect(find.text('F1'), findsOneWidget);

      await tester.tap(find.byKey(const Key('idstudio-print-back')));
      await tester.pumpAndSettle();
      expect(find.text('B1'), findsOneWidget);
    });
  });
}
