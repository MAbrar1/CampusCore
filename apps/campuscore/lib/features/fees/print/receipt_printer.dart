/// Captures a rendered receipt and sends its PDF to the operating system's
/// print spooler (MON-04, S-06).
///
/// The spooler is injected, so a test proves the file and the command without a
/// printer. The platform runner uses `lp` on macOS and Linux, and the Windows
/// print verb through PowerShell. No printer driver is bundled.
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import 'receipt_document.dart';
import 'receipt_pdf.dart';

/// Runs one command and returns its result. Injected for tests.
typedef ProcessRunner = Future<ProcessResult> Function(String executable, List<String> arguments);

class ReceiptPrintException implements Exception {
  const ReceiptPrintException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'ReceiptPrintException($code): $message';
}

/// One rendered receipt page held as PNG bytes. The print queue stores this, so
/// a queued receipt prints without the receipt screen.
class CapturedReceiptPage {
  const CapturedReceiptPage({
    required this.png,
    required this.pixelWidth,
    required this.pixelHeight,
  });

  final Uint8List png;
  final int pixelWidth;
  final int pixelHeight;
}

/// What one print attempt produced.
class ReceiptPrintResult {
  const ReceiptPrintResult({
    required this.fileName,
    required this.pageBytes,
    required this.pageWidth,
    required this.pageHeight,
  });

  /// Temporary file name the spooler read. The file is removed afterwards.
  final String fileName;
  final int pageBytes;
  final int pageWidth;
  final int pageHeight;
}

/// Sends a PDF file to a printer.
abstract interface class ReceiptSpooler {
  Future<void> spool(String pdfPath, {String? printerName});
}

/// Uses the operating system's own print command.
class SystemReceiptSpooler implements ReceiptSpooler {
  SystemReceiptSpooler({ProcessRunner? runner, String? platform})
      : _run = runner ?? _runProcess,
        _platform = platform ?? Platform.operatingSystem;

  final ProcessRunner _run;
  final String _platform;

  static Future<ProcessResult> _runProcess(String executable, List<String> arguments) =>
      Process.run(executable, arguments);

  @override
  Future<void> spool(String pdfPath, {String? printerName}) async {
    final String executable;
    final List<String> arguments;
    switch (_platform) {
      case 'windows':
        final target = _powershellQuote(pdfPath);
        final verb = printerName == null || printerName.trim().isEmpty
            ? '-Verb Print'
            : "-Verb PrintTo -ArgumentList '${_powershellQuote(printerName.trim())}'";
        executable = 'powershell.exe';
        arguments = <String>[
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "Start-Process -FilePath '$target' $verb -Wait",
        ];
      case 'macos':
      case 'linux':
        executable = 'lp';
        arguments = <String>[
          if (printerName != null && printerName.trim().isNotEmpty) ...<String>[
            '-d',
            printerName.trim(),
          ],
          pdfPath,
        ];
      default:
        throw ReceiptPrintException(
          'unsupported_platform',
          'no print command is known for $_platform',
        );
    }

    final ProcessResult result;
    try {
      result = await _run(executable, arguments);
    } on ProcessException catch (error) {
      throw ReceiptPrintException('spool_failed', error.message);
    }
    if (result.exitCode != 0) {
      final detail = '${result.stderr}'.trim();
      throw ReceiptPrintException(
        'spool_failed',
        detail.isEmpty ? 'the print command exited ${result.exitCode}' : detail,
      );
    }
  }
}

String _powershellQuote(String value) => value.replaceAll("'", "''");

/// Captures one receipt page, writes a PDF, and hands it to the spooler.
///
/// The temporary file is deleted after the spooler returns, whether it accepted
/// the job or not. A failed print is reported, never silently assumed.
class ReceiptPrintService {
  ReceiptPrintService({
    required this.spooler,
    this.pixelRatio = 3,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final ReceiptSpooler spooler;

  /// Raster density. 3 gives about 288 dpi for the 96 dpi preview.
  final double pixelRatio;
  final DateTime Function() _clock;

  /// Captures the widget under [boundaryKey] and prints it.
  Future<ReceiptPrintResult> printPreview({
    required GlobalKey boundaryKey,
    required ReceiptPaper paper,
    String? printerName,
    String documentName = 'receipt',
    String title = 'Fee receipt',
    String? documentLanguage,
  }) async {
    final boundary = boundaryKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      throw const ReceiptPrintException(
        'not_rendered',
        'the receipt preview is not on screen',
      );
    }
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) {
        throw const ReceiptPrintException('capture_failed', 'the page had no pixels');
      }
      return await printPixels(
        rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        pixelWidth: image.width,
        pixelHeight: image.height,
        paper: paper,
        printerName: printerName,
        documentName: documentName,
        title: title,
        documentLanguage: documentLanguage,
      );
    } finally {
      image.dispose();
    }
  }

  /// Captures the widget under [boundaryKey] as PNG bytes for the print queue.
  Future<CapturedReceiptPage> capturePng({required GlobalKey boundaryKey}) async {
    final boundary = boundaryKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) {
      throw const ReceiptPrintException(
        'not_rendered',
        'the receipt preview is not on screen',
      );
    }
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw const ReceiptPrintException('capture_failed', 'the page had no pixels');
      }
      return CapturedReceiptPage(
        png: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        pixelWidth: image.width,
        pixelHeight: image.height,
      );
    } finally {
      image.dispose();
    }
  }

  /// Prints a page the queue stored as PNG.
  Future<ReceiptPrintResult> printPng({
    required Uint8List png,
    required ReceiptPaper paper,
    String? printerName,
  }) async {
    final Uint8List rgba;
    final int width;
    final int height;
    try {
      final codec = await ui.instantiateImageCodec(png);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) {
          throw const ReceiptPrintException('decode_failed', 'the queued page had no pixels');
        }
        width = image.width;
        height = image.height;
        rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } on ReceiptPrintException {
      rethrow;
    } catch (_) {
      throw const ReceiptPrintException('decode_failed', 'the queued page is not a readable image');
    }
    return printPixels(
      rgba: rgba,
      pixelWidth: width,
      pixelHeight: height,
      paper: paper,
      printerName: printerName,
    );
  }

  /// Builds the PDF from raw RGBA pixels and prints it.
  Future<ReceiptPrintResult> printPixels({
    required Uint8List rgba,
    required int pixelWidth,
    required int pixelHeight,
    required ReceiptPaper paper,
    String? printerName,
    String documentName = 'receipt',
    String title = 'Fee receipt',
    String? documentLanguage,
  }) async {
    final pdf = buildReceiptPdf(
      rgba: rgba,
      pixelWidth: pixelWidth,
      pixelHeight: pixelHeight,
      paper: paper,
      createdAt: _clock().toUtc(),
      title: title,
      documentLanguage: documentLanguage,
    );

    final directory = await Directory.systemTemp.createTemp('campuscore_receipt_');
    final file = File('${directory.path}${Platform.pathSeparator}$documentName.pdf');
    try {
      await file.writeAsBytes(pdf, flush: true);
      await spooler.spool(file.path, printerName: printerName);
      return ReceiptPrintResult(
        fileName: file.uri.pathSegments.last,
        pageBytes: pdf.length,
        pageWidth: pixelWidth,
        pageHeight: pixelHeight,
      );
    } finally {
      if (await directory.exists()) {
        await directory.delete(recursive: true);
      }
    }
  }
}
