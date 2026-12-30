import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../fees_models.dart';
import 'receipt_document.dart';

/// Ink and rule colours for paper, not screen chrome.
const Color _ink = Color(0xFF1A1A1A);
const Color _muted = Color(0xFF5A5F5C);
const Color _rule = Color(0xFF0B6B58);
const Color _paper = Color(0xFFFFFFFF);

Color _brandRule(ReceiptDocument document) {
  final raw = document.brandPrimaryHex;
  if (raw == null) return _rule;
  try {
    return tenantColorFromHex(raw);
  } on FormatException {
    return _rule;
  }
}

/// One receipt rendered on A4, A5 or 80 mm thermal paper (MON-04, T-02).
///
/// The same [ReceiptDocument] drives every paper and language, so a screen
/// preview and the printed sheet cannot disagree. English prints left to right;
/// Urdu prints right to left with the hand-written Urdu labels.
class ReceiptPrintPreview extends StatelessWidget {
  const ReceiptPrintPreview({
    super.key,
    required this.document,
    required this.paper,
    this.language = ReceiptLanguage.english,
    this.captureKey,
  });

  final ReceiptDocument document;
  final ReceiptPaper paper;
  final ReceiptLanguage language;

  /// Pass a [GlobalKey] to capture this page as pixels for a PDF or a printer.
  final GlobalKey? captureKey;

  @override
  Widget build(BuildContext context) {
    final labels = ReceiptLabels.of(language);
    final thermal = paper == ReceiptPaper.thermal80;
    final page = Container(
      key: const Key('receipt-page'),
      width: paper.width,
      height: paper.height,
      color: _paper,
      padding: EdgeInsets.all(paper.padding),
      child: thermal
          ? _ThermalBody(document: document, labels: labels, language: language)
          : _PageBody(
              document: document,
              labels: labels,
              language: language,
              compact: paper == ReceiptPaper.a5,
            ),
    );
    return Directionality(
      textDirection: language == ReceiptLanguage.urdu ? TextDirection.rtl : TextDirection.ltr,
      child: Material(
        color: _paper,
        child: Center(
          child: RepaintBoundary(key: captureKey, child: page),
        ),
      ),
    );
  }
}

TextStyle _text(double size, {FontWeight weight = FontWeight.w400, Color color = _ink}) =>
    TextStyle(fontSize: size, fontWeight: weight, color: color, height: 1.35);

class _PageBody extends StatelessWidget {
  const _PageBody({
    required this.document,
    required this.labels,
    required this.language,
    required this.compact,
  });

  final ReceiptDocument document;
  final ReceiptLabels labels;
  final ReceiptLanguage language;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scale = compact ? 0.85 : 1.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _Letterhead(document: document, labels: labels, language: language, scale: scale),
        SizedBox(height: 18 * scale),
        Text(
          labels.title,
          textAlign: TextAlign.center,
          style: _text(20 * scale, weight: FontWeight.w700),
        ),
        SizedBox(height: 8 * scale),
        Container(height: 2, color: _brandRule(document)),
        SizedBox(height: 14 * scale),
        _MetaGrid(document: document, labels: labels, scale: scale),
        SizedBox(height: 18 * scale),
        _AmountTable(document: document, labels: labels, scale: scale),
        SizedBox(height: 12 * scale),
        Container(height: 1, color: _brandRule(document)),
        SizedBox(height: 8 * scale),
        _TotalRow(
          document: document,
          labels: labels,
          scale: scale,
          keyName: 'receipt-total',
        ),
        if (document.advanceMinor > 0) ...[
          SizedBox(height: 6 * scale),
          _LabelValue(
            label: labels.advance,
            value: formatMinor(document.advanceMinor, currency: document.currency),
            scale: scale,
          ),
        ],
        SizedBox(height: 28 * scale),
        Text(labels.thanks, style: _text(11 * scale, color: _muted)),
        if (document.brandFooter.isNotEmpty) ...[
          SizedBox(height: 4 * scale),
          Text(
            document.brandFooter,
            key: const Key('receipt-brand-footer'),
            style: _text(9 * scale, color: _muted),
          ),
        ],
        SizedBox(height: 4 * scale),
        Text(
          labels.poweredBy,
          key: const Key('receipt-powered-by'),
          style: _text(9 * scale, color: _muted),
        ),
      ],
    );
  }
}

class _Letterhead extends StatelessWidget {
  const _Letterhead({
    required this.document,
    required this.labels,
    required this.language,
    required this.scale,
  });

  final ReceiptDocument document;
  final ReceiptLabels labels;
  final ReceiptLanguage language;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final tenant = document.tenant;
    final logo = tenant.logoPng;
    final details = <String>[
      if ((tenant.branchName ?? '').trim().isNotEmpty) tenant.branchName!.trim(),
      ...document.addressLines.where((line) => line.trim().isNotEmpty),
      if ((tenant.phone ?? '').trim().isNotEmpty) tenant.phone!.trim(),
    ];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (logo != null) ...[
          SizedBox(
            key: const Key('receipt-tenant-logo'),
            width: 52 * scale,
            height: 52 * scale,
            child: Image.memory(logo, fit: BoxFit.contain, gaplessPlayback: true),
          ),
          SizedBox(width: 12 * scale),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                document.displayTenantName(language),
                key: const Key('receipt-tenant-name'),
                style: _text(17 * scale, weight: FontWeight.w700),
              ),
              for (final line in details)
                Text(line, style: _text(10 * scale, color: _muted)),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('${labels.number} ${document.numberText}', style: _text(11 * scale, weight: FontWeight.w600)),
            Text('${labels.date} ${document.formattedDate}', style: _text(10 * scale, color: _muted)),
          ],
        ),
      ],
    );
  }
}

class _MetaGrid extends StatelessWidget {
  const _MetaGrid({required this.document, required this.labels, required this.scale});

  final ReceiptDocument document;
  final ReceiptLabels labels;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        if ((document.studentName ?? '').trim().isNotEmpty)
          _LabelValue(label: labels.student, value: document.studentName!.trim(), scale: scale),
        if ((document.className ?? '').trim().isNotEmpty)
          _LabelValue(label: labels.studentClass, value: document.className!.trim(), scale: scale),
        _LabelValue(label: labels.method, value: document.methodLabel, scale: scale),
      ],
    );
  }
}

class _AmountTable extends StatelessWidget {
  const _AmountTable({required this.document, required this.labels, required this.scale});

  final ReceiptDocument document;
  final ReceiptLabels labels;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _TableRow(
          label: labels.description,
          value: labels.amountReceived,
          scale: scale,
          header: true,
        ),
        for (final line in document.lines)
          _TableRow(
            label: line.label,
            value: formatMinor(line.amountMinor, currency: document.currency),
            scale: scale,
          ),
      ],
    );
  }
}

class _TableRow extends StatelessWidget {
  const _TableRow({
    required this.label,
    required this.value,
    required this.scale,
    this.header = false,
  });

  final String label;
  final String value;
  final double scale;
  final bool header;

  @override
  Widget build(BuildContext context) {
    final style = _text(10.5 * scale, weight: header ? FontWeight.w700 : FontWeight.w400,
        color: header ? _muted : _ink);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 5 * scale),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 12),
          Text(value, style: style, textAlign: TextAlign.end),
        ],
      ),
    );
  }
}

class _TotalRow extends StatelessWidget {
  const _TotalRow({
    required this.document,
    required this.labels,
    required this.scale,
    required this.keyName,
  });

  final ReceiptDocument document;
  final ReceiptLabels labels;
  final double scale;
  final String keyName;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text(labels.total, style: _text(13 * scale, weight: FontWeight.w700))),
        Text(
          formatMinor(document.amountMinor, currency: document.currency),
          key: Key(keyName),
          style: _text(13 * scale, weight: FontWeight.w700),
        ),
      ],
    );
  }
}

class _LabelValue extends StatelessWidget {
  const _LabelValue({required this.label, required this.value, required this.scale});

  final String label;
  final String value;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 2.5 * scale),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92 * scale,
            child: Text(label, style: _text(10.5 * scale, color: _muted)),
          ),
          Expanded(child: Text(value, style: _text(10.5 * scale))),
        ],
      ),
    );
  }
}

class _ThermalBody extends StatelessWidget {
  const _ThermalBody({required this.document, required this.labels, required this.language});

  final ReceiptDocument document;
  final ReceiptLabels labels;
  final ReceiptLanguage language;

  @override
  Widget build(BuildContext context) {
    final tenant = document.tenant;
    final logo = tenant.logoPng;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (logo != null)
          Center(
            child: SizedBox(
              key: const Key('receipt-tenant-logo'),
              width: 34,
              height: 34,
              child: Image.memory(logo, fit: BoxFit.contain, gaplessPlayback: true),
            ),
          ),
        Text(
          document.displayTenantName(language),
          key: const Key('receipt-tenant-name'),
          textAlign: TextAlign.center,
          style: _text(12, weight: FontWeight.w700),
        ),
        if ((tenant.branchName ?? '').trim().isNotEmpty)
          Text(
            tenant.branchName!.trim(),
            textAlign: TextAlign.center,
            style: _text(9, color: _muted),
          ),
        const SizedBox(height: 6),
        Text(labels.title, textAlign: TextAlign.center, style: _text(12, weight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text('${labels.number} ${document.numberText}', textAlign: TextAlign.center, style: _text(9)),
        Text('${labels.date} ${document.formattedDate}', textAlign: TextAlign.center,
            style: _text(9, color: _muted)),
        Divider(color: _brandRule(document), height: 12, thickness: 1),
        if ((document.studentName ?? '').trim().isNotEmpty)
          Text(document.studentName!.trim(), style: _text(9)),
        if ((document.className ?? '').trim().isNotEmpty)
          Text(document.className!.trim(), style: _text(9, color: _muted)),
        const SizedBox(height: 4),
        for (final line in document.lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 1.5),
            child: Row(
              children: [
                Expanded(child: Text(line.label, style: _text(9))),
                Text(formatMinor(line.amountMinor, currency: document.currency),
                    style: _text(9, weight: FontWeight.w600)),
              ],
            ),
          ),
        Divider(color: _brandRule(document), height: 12, thickness: 1),
        Row(
          children: [
            Expanded(child: Text(labels.total, style: _text(11, weight: FontWeight.w700))),
            Text(
              formatMinor(document.amountMinor, currency: document.currency),
              key: const Key('receipt-total'),
              style: _text(11, weight: FontWeight.w700),
            ),
          ],
        ),
        if (document.advanceMinor > 0)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(
              children: [
                Expanded(child: Text(labels.advance, style: _text(9, color: _muted))),
                Text(formatMinor(document.advanceMinor, currency: document.currency),
                    style: _text(9, color: _muted)),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Text(labels.thanks, textAlign: TextAlign.center, style: _text(9, color: _muted)),
        if (document.brandFooter.isNotEmpty)
          Text(document.brandFooter, key: const Key('receipt-brand-footer'),
              textAlign: TextAlign.center, style: _text(8, color: _muted)),
        Text(labels.poweredBy, textAlign: TextAlign.center,
            style: _text(8, color: _muted)),
      ],
    );
  }
}
