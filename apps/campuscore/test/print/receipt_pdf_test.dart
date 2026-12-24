import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_app/features/fees/print/receipt_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_layout.dart';
import 'package:campuscore_app/features/fees/print/receipt_pdf.dart';
import 'package:campuscore_app/features/fees/print/receipt_printer.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _rgba(int width, int height, {int alpha = 255}) {
  final bytes = Uint8List(width * height * 4);
  for (var i = 0; i < width * height; i++) {
    bytes[i * 4] = 11;
    bytes[i * 4 + 1] = 107;
    bytes[i * 4 + 2] = 88;
    bytes[i * 4 + 3] = alpha;
  }
  return bytes;
}

String _text(Uint8List pdf) => latin1.decode(pdf, allowInvalid: true);

final _logo = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

ReceiptDocument _document() => ReceiptDocument(
      tenant: TenantIdentity(name: 'Al-Noor Public School', logoPng: _logo),
      number: 42,
      issuedAt: DateTime.utc(2026, 4, 10, 9),
      currency: 'PKR',
      amountMinor: 150000,
      methodLabel: 'Cash',
      lines: const [ReceiptPrintLine(label: 'March tuition', amountMinor: 150000)],
      studentName: 'Ayesha Khan',
      className: 'Grade 7-B',
    );

class _RecordingSpooler implements ReceiptSpooler {
  String? path;
  String? printerName;
  Uint8List? bytes;
  bool existed = false;
  Object? error;

  @override
  Future<void> spool(String pdfPath, {String? printerName}) async {
    path = pdfPath;
    this.printerName = printerName;
    final file = File(pdfPath);
    existed = await file.exists();
    if (existed) bytes = await file.readAsBytes();
    if (error != null) throw error!;
  }
}

void main() {
  group('PDF page', () {
    test('an A4 page embeds the image and declares A4 points', () {
      final pdf = buildReceiptPdf(
        rgba: _rgba(4, 6),
        pixelWidth: 4,
        pixelHeight: 6,
        paper: ReceiptPaper.a4,
        createdAt: DateTime.utc(2026, 4, 10, 9),
      );
      final text = _text(pdf);
      expect(text.startsWith('%PDF-1.4'), isTrue);
      expect(text.trimRight().endsWith('%%EOF'), isTrue);
      expect(text, contains('/MediaBox [0 0 595.28 841.89]'));
      expect(text, contains('/Subtype /Image'));
      expect(text, contains('/Width 4'));
      expect(text, contains('/Filter /FlateDecode'));
      expect(text, isNot(contains('/SMask')));
      expect(text, contains('/CreationDate (D:20260410090000Z)'));
    });

    test('A5 and thermal pages take their own sizes', () {
      final a5 = _text(buildReceiptPdf(
        rgba: _rgba(2, 2), pixelWidth: 2, pixelHeight: 2, paper: ReceiptPaper.a5,
      ));
      expect(a5, contains('/MediaBox [0 0 419.53 595.28]'));
      final thermal = _text(buildReceiptPdf(
        rgba: _rgba(2, 4), pixelWidth: 2, pixelHeight: 4, paper: ReceiptPaper.thermal80,
      ));
      expect(thermal, contains('/MediaBox [0 0 226.77 453.54]'));
    });

    test('a transparent pixel adds an alpha mask', () {
      final pdf = _text(buildReceiptPdf(
        rgba: _rgba(2, 2, alpha: 128), pixelWidth: 2, pixelHeight: 2, paper: ReceiptPaper.a4,
      ));
      expect(pdf, contains('/SMask 6 0 R'));
      expect(pdf, contains('/ColorSpace /DeviceGray'));
    });

    test('document language sets RTL metadata and the page draws no text', () {
      final pdf = _text(buildReceiptPdf(
        rgba: _rgba(2, 2),
        pixelWidth: 2,
        pixelHeight: 2,
        paper: ReceiptPaper.a4,
        documentLanguage: 'ur-PK',
      ));
      expect(pdf, contains('/Lang (ur-PK)'));
      expect(pdf, contains('/ViewerPreferences << /Direction /R2L >>'));
      final content = RegExp(r'4 0 obj\n<< /Length \d+ >>\nstream\n([\s\S]*?)\nendstream')
          .firstMatch(pdf)!
          .group(1)!;
      expect(content, contains('/Im0 Do'));
      expect(content, isNot(contains('BT')));
      expect(content, isNot(contains('Tj')));
      expect(pdf, isNot(contains('/Font')));
      expect(pdf, isNot(contains('/FontFile2')));
    });

    test('a wrong pixel buffer is refused', () {
      expect(
        () => buildReceiptPdf(
          rgba: Uint8List(3), pixelWidth: 2, pixelHeight: 2, paper: ReceiptPaper.a4,
        ),
        throwsArgumentError,
      );
    });
  });

  group('print service', () {
    test('writes a PDF, spools it and removes the temporary file', () async {
      final spooler = _RecordingSpooler();
      final service = ReceiptPrintService(
        spooler: spooler,
        clock: () => DateTime.utc(2026, 4, 10, 9),
      );

      final result = await service.printPixels(
        rgba: _rgba(8, 10),
        pixelWidth: 8,
        pixelHeight: 10,
        paper: ReceiptPaper.a5,
        printerName: 'Front desk',
      );

      expect(spooler.existed, isTrue);
      expect(spooler.printerName, 'Front desk');
      expect(_text(spooler.bytes!).startsWith('%PDF-1.4'), isTrue);
      expect(result.fileName, 'receipt.pdf');
      expect(result.pageBytes, spooler.bytes!.length);
      expect(File(spooler.path!).existsSync(), isFalse);
    });

    test('a spool failure is reported and leaves no file behind', () async {
      final spooler = _RecordingSpooler()
        ..error = const ReceiptPrintException('spool_failed', 'no printer');
      final service = ReceiptPrintService(spooler: spooler);

      await expectLater(
        service.printPixels(
          rgba: _rgba(2, 2), pixelWidth: 2, pixelHeight: 2, paper: ReceiptPaper.thermal80,
        ),
        throwsA(isA<ReceiptPrintException>()),
      );
      expect(File(spooler.path!).existsSync(), isFalse);
    });
  });

  group('system spooler', () {
    test('Linux asks lp for the named queue', () async {
      String? executable;
      List<String>? arguments;
      final spooler = SystemReceiptSpooler(
        platform: 'linux',
        runner: (name, args) async {
          executable = name;
          arguments = args;
          return ProcessResult(1, 0, '', '');
        },
      );
      await spooler.spool('/tmp/receipt.pdf', printerName: 'front');
      expect(executable, 'lp');
      expect(arguments, ['-d', 'front', '/tmp/receipt.pdf']);
    });

    test('Windows uses the PowerShell print verb and escapes the path', () async {
      String? executable;
      List<String>? arguments;
      final spooler = SystemReceiptSpooler(
        platform: 'windows',
        runner: (name, args) async {
          executable = name;
          arguments = args;
          return ProcessResult(1, 0, '', '');
        },
      );
      await spooler.spool(r"C:\Temp\Bob's receipt.pdf");
      expect(executable, 'powershell.exe');
      expect(arguments!.last, contains("Bob''s receipt.pdf"));
      expect(arguments!.last, contains('-Verb Print'));
    });

    test('a non-zero exit becomes ReceiptPrintException', () async {
      final spooler = SystemReceiptSpooler(
        platform: 'linux',
        runner: (name, args) async => ProcessResult(1, 2, '', 'printer offline'),
      );
      await expectLater(
        spooler.spool('/tmp/receipt.pdf'),
        throwsA(isA<ReceiptPrintException>()),
      );
    });
  });

  testWidgets('the real preview captures into a printable PDF', (tester) async {
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final boundaryKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ReceiptPrintPreview(
              document: _document(),
              paper: ReceiptPaper.a4,
              captureKey: boundaryKey,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final spooler = _RecordingSpooler();
    final service = ReceiptPrintService(spooler: spooler, pixelRatio: 2);
    await tester.runAsync(() async {
      await service.printPreview(boundaryKey: boundaryKey, paper: ReceiptPaper.a4);
    });

    expect(spooler.bytes, isNotNull);
    final text = _text(spooler.bytes!);
    expect(text.startsWith('%PDF-1.4'), isTrue);
    expect(text, contains('/MediaBox [0 0 595.28 841.89]'));
    expect(spooler.bytes!.length, greaterThan(1000));
    expect(File(spooler.path!).existsSync(), isFalse);
  });
}
