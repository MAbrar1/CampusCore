import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../fees/print/receipt_document.dart';
import 'academics_models.dart';

/// Printable report card page. The same widget is shown in the preview and
/// captured as pixels for the PDF, so desktop, mobile and PDF share one layout.
///
/// Urdu templates use right-to-left direction and the bundled Noto Nastaliq
/// Urdu font. School identity comes from runtime tenant data; nothing is
/// hard-coded.
class ReportCardDocument extends StatelessWidget {
  const ReportCardDocument({
    super.key,
    required this.card,
    this.tenant,
    this.forceUrdu,
  });

  final ReportCard card;
  final TenantIdentity? tenant;
  final bool? forceUrdu;

  bool _urdu(BuildContext context) =>
      forceUrdu ??
      card.template == 'ur' ||
          (Localizations.maybeLocaleOf(context)?.languageCode == 'ur' && card.template != 'en');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  Color _brandColor(BuildContext context) {
    final brand = TenantBrandScope.maybeOf(context);
    final raw = (brand?.primaryColor ?? '').trim().replaceFirst('#', '');
    if (raw.length == 6) {
      final value = int.tryParse(raw, radix: 16);
      if (value != null) return Color(0xFF000000 | value);
    }
    return Theme.of(context).colorScheme.primary;
  }

  TextStyle _style(BuildContext context, TextStyle? base) {
    final urdu = _urdu(context);
    return (base ?? const TextStyle()).copyWith(
      fontFamily: urdu ? 'Noto Nastaliq Urdu' : null,
      height: urdu ? 1.8 : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final theme = Theme.of(context);
    final brandColor = _brandColor(context);
    final nameLatin = (tenant?.name.trim().isNotEmpty ?? false) ? tenant!.name.trim() : '';
    final nameUrdu = (tenant?.nameUr?.trim().isNotEmpty ?? false) ? tenant!.nameUr!.trim() : '';
    final brandName = urdu && nameUrdu.isNotEmpty ? nameUrdu : (nameLatin.isNotEmpty ? nameLatin : nameUrdu);
    final title = _t(context, 'Report card', 'رپورٹ کارڈ');
    final total = '${formatX100(card.totalMarksX100)} / ${formatX100(card.maxMarksX100)}';

    return Directionality(
      textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
      child: Container(
        key: const Key('academics-report-document'),
        width: 720,
        color: Colors.white,
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (tenant?.logoPng != null)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 12),
                    child: Image.memory(
                      tenant!.logoPng!,
                      height: 64,
                      width: 64,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => Icon(Icons.school_outlined, color: brandColor),
                    ),
                  )
                else
                  Container(
                    width: 56,
                    height: 56,
                    margin: const EdgeInsetsDirectional.only(end: 12),
                    decoration: BoxDecoration(
                      color: brandColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: brandColor),
                    ),
                    child: Icon(Icons.school_outlined, color: brandColor),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (brandName.isNotEmpty)
                        Text(
                          brandName,
                          key: const Key('academics-report-brand'),
                          style: _style(context, theme.textTheme.titleLarge?.copyWith(
                            color: brandColor,
                            fontWeight: FontWeight.w700,
                          )),
                        ),
                      if (nameLatin.isNotEmpty && nameUrdu.isNotEmpty && brandName == nameUrdu)
                        Text(nameLatin, style: _style(context, theme.textTheme.bodySmall)),
                      if (tenant?.branchName?.trim().isNotEmpty == true)
                        Text(tenant!.branchName!.trim(), style: _style(context, theme.textTheme.bodySmall)),
                      for (final line in tenant?.addressLines ?? const <String>[])
                        if (line.trim().isNotEmpty)
                          Text(line.trim(), style: _style(context, theme.textTheme.bodySmall)),
                      if (tenant?.phone?.trim().isNotEmpty == true)
                        Text(tenant!.phone!.trim(), style: _style(context, theme.textTheme.bodySmall)),
                    ],
                  ),
                ),
                if (card.qrPayload.isNotEmpty)
                  QrImageView(
                    key: const Key('academics-report-qr'),
                    data: card.qrPayload,
                    size: 96,
                    backgroundColor: Colors.white,
                    errorCorrectionLevel: QrErrorCorrectLevel.M,
                    semanticsLabel: '$title ${card.qrPayload}',
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Container(height: 3, color: brandColor),
            const SizedBox(height: 14),
            Text(
              title,
              key: const Key('academics-report-title'),
              textAlign: TextAlign.center,
              style: _style(context, theme.textTheme.headlineSmall?.copyWith(
                color: brandColor,
                fontWeight: FontWeight.w700,
              )),
            ),
            const SizedBox(height: 8),
            _infoRow(context, _t(context, 'Student', 'طالب علم'), card.studentName),
            if (card.rollNumber.isNotEmpty)
              _infoRow(context, _t(context, 'Roll number', 'رول نمبر'), card.rollNumber),
            _infoRow(context, _t(context, 'Class', 'کلاس'), card.classLabel),
            _infoRow(context, _t(context, 'Term', 'مدت'), card.term),
            const SizedBox(height: 10),
            Table(
              border: TableBorder.all(color: theme.colorScheme.outlineVariant),
              columnWidths: const <int, TableColumnWidth>{
                0: FlexColumnWidth(2.4),
                1: FlexColumnWidth(1.4),
                2: FlexColumnWidth(1.1),
                3: FlexColumnWidth(1.0),
              },
              children: [
                TableRow(
                  decoration: BoxDecoration(color: brandColor.withValues(alpha: 0.10)),
                  children: [
                    _cell(context, _t(context, 'Subject', 'مضمون'), bold: true),
                    _cell(context, _t(context, 'Marks', 'نمبر'), bold: true),
                    _cell(context, _t(context, 'Percent', 'فیصد'), bold: true),
                    _cell(context, _t(context, 'Grade', 'گریڈ'), bold: true),
                  ],
                ),
                for (final subject in card.subjects)
                  TableRow(
                    children: [
                      _cell(
                        context,
                        subject.status == 'present'
                            ? subject.name
                            : '${subject.name}\n${_statusLabel(context, subject.status)}: ${subject.reason}',
                      ),
                      _cell(
                        context,
                        subject.status == 'present'
                            ? formatX100(subject.marksX100)
                            : _statusLabel(context, subject.status),
                      ),
                      _cell(
                        context,
                        subject.status == 'present' ? '${formatX100(subject.percentageX100)}%' : '—',
                      ),
                      _cell(context, subject.status == 'present' ? subject.grade : '—'),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              key: const Key('academics-report-totals'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                border: Border.all(color: brandColor),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Wrap(
                spacing: 18,
                runSpacing: 6,
                children: [
                  Text('${_t(context, 'Total', 'کل')}: $total', style: _style(context, theme.textTheme.bodyMedium)),
                  Text('${_t(context, 'Percentage', 'فیصد')}: ${formatX100(card.percentageX100)}%',
                      style: _style(context, theme.textTheme.bodyMedium)),
                  Text('${_t(context, 'Grade', 'گریڈ')}: ${card.grade}',
                      style: _style(context, theme.textTheme.bodyMedium)),
                  Text('${_t(context, 'GPA', 'GPA')}: ${formatX100(card.gpaX100)}',
                      style: _style(context, theme.textTheme.bodyMedium)),
                  Text('${_t(context, 'Position', 'پوزیشن')}: ${card.rank}',
                      style: _style(context, theme.textTheme.bodyMedium)),
                ],
              ),
            ),
            const SizedBox(height: 8),
            _infoRow(
              context,
              _t(context, 'Attendance', 'حاضری'),
              '${card.attendancePresent}/${card.attendanceTotal}',
            ),
            if (card.remarks.isNotEmpty)
              _infoRow(context, _t(context, 'Remarks', 'تبصرے'), card.remarks),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_t(context, 'Verification token', 'تصدیقی ٹوکن')}: ${card.verificationToken}',
                    style: _style(context, theme.textTheme.labelSmall),
                  ),
                ),
                Text(
                  card.issuedAt == null
                      ? ''
                      : '${_t(context, 'Issued', 'جاری')}: ${card.issuedAt!.toIso8601String().split('T').first}',
                  style: _style(context, theme.textTheme.labelSmall),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _statusLabel(BuildContext context, String status) => status == 'exempt'
      ? _t(context, 'Exempt', 'مستثنیٰ')
      : _t(context, 'Absent', 'غیر حاضر');

  Widget _infoRow(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 140, child: Text(label, style: _style(context, theme.textTheme.bodySmall))),
          Expanded(child: Text(value, style: _style(context, theme.textTheme.bodyMedium))),
        ],
      ),
    );
  }

  Widget _cell(BuildContext context, String text, {bool bold = false}) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Text(
        text,
        style: _style(context, bold ? theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700) : theme.textTheme.bodySmall),
      ),
    );
  }
}
