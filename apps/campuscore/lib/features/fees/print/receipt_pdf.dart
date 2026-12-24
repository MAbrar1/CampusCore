/// Builds a PDF from the pixels of one rendered receipt or report card page
/// (MON-04, S-06).
///
/// The page is embedded as one image, not as text. The preview and the PDF
/// therefore share one layout, and Urdu is shaped by Flutter before it becomes
/// pixels. The PDF writes no font resource and no text operator, so it is a
/// printable raster page, not selectable text. The file is a normal PDF 1.4
/// page that any print spooler can open.
library;

import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:typed_data';

import 'receipt_document.dart';

/// A4, A5 and 80 mm paper sizes in PDF points (1/72 inch).
extension ReceiptPaperPoints on ReceiptPaper {
  double get widthPt => switch (this) {
        ReceiptPaper.a4 => 595.28,
        ReceiptPaper.a5 => 419.53,
        ReceiptPaper.thermal80 => 226.77,
      };

  /// Sheet height. Thermal paper has no fixed length, so it is null.
  double? get heightPt => switch (this) {
        ReceiptPaper.a4 => 841.89,
        ReceiptPaper.a5 => 595.28,
        ReceiptPaper.thermal80 => null,
      };
}

/// Page height in points. Sheets keep their real size; thermal paper follows the
/// captured content, so a short receipt does not waste a long roll.
double receiptPageHeightPt({
  required ReceiptPaper paper,
  required int pixelWidth,
  required int pixelHeight,
}) {
  if (pixelWidth <= 0 || pixelHeight <= 0) {
    throw ArgumentError('the page needs a positive pixel size');
  }
  return paper.heightPt ?? paper.widthPt * pixelHeight / pixelWidth;
}

/// Builds a one-page PDF from raw RGBA pixels.
///
/// [rgba] holds [pixelWidth] × [pixelHeight] pixels, four bytes each (red,
/// green, blue, alpha), the format `ui.ImageByteFormat.rawRgba` returns. The
/// alpha channel becomes a soft mask only when a pixel is not fully opaque.
Uint8List buildReceiptPdf({
  required Uint8List rgba,
  required int pixelWidth,
  required int pixelHeight,
  required ReceiptPaper paper,
  DateTime? createdAt,
  String title = 'Fee receipt',
  String? documentLanguage,
}) {
  final expected = pixelWidth * pixelHeight * 4;
  if (pixelWidth <= 0 || pixelHeight <= 0 || rgba.length != expected) {
    throw ArgumentError('RGBA size does not match $pixelWidth × $pixelHeight');
  }

  final rgb = Uint8List(pixelWidth * pixelHeight * 3);
  final alpha = Uint8List(pixelWidth * pixelHeight);
  var opaque = true;
  for (var pixel = 0; pixel < pixelWidth * pixelHeight; pixel++) {
    final from = pixel * 4;
    final to = pixel * 3;
    rgb[to] = rgba[from];
    rgb[to + 1] = rgba[from + 1];
    rgb[to + 2] = rgba[from + 2];
    final a = rgba[from + 3];
    alpha[pixel] = a;
    if (a != 255) opaque = false;
  }

  final codec = ZLibCodec(level: 6);
  final rgbStream = codec.encode(rgb);
  final alphaStream = opaque ? null : codec.encode(alpha);

  final pageWidth = paper.widthPt;
  final pageHeight = receiptPageHeightPt(
    paper: paper,
    pixelWidth: pixelWidth,
    pixelHeight: pixelHeight,
  );
  final content = ascii.encode(
    'q ${_num(pageWidth)} 0 0 ${_num(pageHeight)} 0 0 cm /Im0 Do Q',
  );

  // Fixed objects: 1 catalogue, 2 page tree, 3 page, 4 content, 5 image.
  // The alpha mask, when present, is object 6.
  final smaskRef = alphaStream != null ? ' /SMask 6 0 R' : '';
  final catalog = documentLanguage == null
      ? '<< /Type /Catalog /Pages 2 0 R >>'
      : '<< /Type /Catalog /Pages 2 0 R /Lang (${_pdfLiteral(documentLanguage)}) '
          '/ViewerPreferences << /Direction /R2L >> >>';

  final objects = <List<int>>[];
  objects.add(ascii.encode(catalog));
  objects.add(ascii.encode('<< /Type /Pages /Kids [3 0 R] /Count 1 >>'));
  objects.add(ascii.encode(
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${_num(pageWidth)} ${_num(pageHeight)}] '
    '/Resources << /XObject << /Im0 5 0 R >> >> /Contents 4 0 R >>',
  ));
  objects.add(_streamObject(
    '<< /Length ${content.length} >>',
    content,
  ));
  objects.add(_streamObject(
    '<< /Type /XObject /Subtype /Image /Width $pixelWidth /Height $pixelHeight '
    '/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode '
    '/Length ${rgbStream.length}$smaskRef >>',
    rgbStream,
  ));
  if (alphaStream != null) {
    objects.add(_streamObject(
      '<< /Type /XObject /Subtype /Image /Width $pixelWidth /Height $pixelHeight '
      '/ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode '
      '/Length ${alphaStream.length} >>',
      alphaStream,
    ));
  }

  final infoNumber = objects.length + 1;
  final stamp = _pdfDate(createdAt ?? DateTime.now().toUtc());
  objects.add(ascii.encode(
    '<< /Producer (CampusCore) /Title (${_pdfLiteral(title)}) /CreationDate ($stamp) >>',
  ));

  final out = BytesBuilder(copy: false);
  out.add(ascii.encode('%PDF-1.4\n'));
  out.add(const <int>[0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    out.add(ascii.encode('${i + 1} 0 obj\n'));
    out.add(objects[i]);
    out.add(ascii.encode('\nendobj\n'));
  }
  final xrefStart = out.length;
  out.add(ascii.encode('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n'));
  for (final offset in offsets) {
    out.add(ascii.encode('${offset.toString().padLeft(10, '0')} 00000 n \n'));
  }
  out.add(ascii.encode(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R /Info $infoNumber 0 R >>\n'
    'startxref\n$xrefStart\n%%EOF\n',
  ));
  return out.takeBytes();
}

List<int> _streamObject(String dictionary, List<int> stream) {
  final out = BytesBuilder(copy: false);
  out.add(ascii.encode('$dictionary\nstream\n'));
  out.add(stream);
  out.add(ascii.encode('\nendstream'));
  return out.takeBytes();
}

String _num(double value) => value.toStringAsFixed(2);

String _pdfDate(DateTime utc) {
  String two(int value) => value.toString().padLeft(2, '0');
  return 'D:${utc.year}${two(utc.month)}${two(utc.day)}'
      '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
}

String _pdfLiteral(String value) {
  final bs = String.fromCharCode(92);
  return value
      .replaceAll(bs, bs + bs)
      .replaceAll('(', '$bs(')
      .replaceAll(')', '$bs)');
}
