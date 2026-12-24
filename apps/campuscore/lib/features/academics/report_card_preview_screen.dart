import 'package:material_ui/material_ui.dart';

import '../fees/print/receipt_document.dart';
import '../fees/print/receipt_printer.dart';
import 'academics_models.dart';
import 'report_card_document.dart';

/// Full-page report card preview with a branded PDF/print action.
///
/// When no print service is injected the screen hides the print button and
/// still shows the report card, so no fake print success is possible.
class ReportCardPreviewScreen extends StatefulWidget {
  const ReportCardPreviewScreen({
    super.key,
    required this.card,
    this.tenant,
    this.printService,
    this.forceUrdu,
  });

  final ReportCard card;
  final TenantIdentity? tenant;
  final ReceiptPrintService? printService;
  final bool? forceUrdu;

  @override
  State<ReportCardPreviewScreen> createState() => _ReportCardPreviewScreenState();
}

class _ReportCardPreviewScreenState extends State<ReportCardPreviewScreen> {
  final GlobalKey _captureKey = GlobalKey();
  bool _printing = false;
  String? _printStatus;

  bool _urdu(BuildContext context) =>
      widget.forceUrdu ??
      widget.card.template == 'ur' ||
          (Localizations.maybeLocaleOf(context)?.languageCode == 'ur' && widget.card.template != 'en');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  Future<void> _print() async {
    final service = widget.printService;
    if (service == null || _printing) return;
    setState(() {
      _printing = true;
      _printStatus = null;
    });
    try {
      await service.printPreview(
        boundaryKey: _captureKey,
        paper: ReceiptPaper.a4,
        documentName: 'report_card_${widget.card.studentId}',
        title: 'Report card',
        documentLanguage: _urdu(context) ? 'ur-PK' : 'en-PK',
      );
      if (!mounted) return;
      setState(() {
        _printing = false;
        _printStatus = _t(context, 'Report card PDF sent to the printer.', 'رپورٹ کارڈ PDF پرنٹر کو بھیج دیا گیا۔');
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _printing = false;
        _printStatus = '${_t(context, 'Print failed', 'پرنٹ ناکام')}: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final content = Scaffold(
      appBar: AppBar(
        title: Text(_t(context, 'Report card preview', 'رپورٹ کارڈ پیش نظارہ')),
        actions: [
          if (widget.printService != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: FilledButton.icon(
                key: const Key('academics-report-print'),
                onPressed: _printing ? null : _print,
                icon: _printing
                    ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.print_outlined),
                label: Text(_t(context, 'Print / PDF', 'پرنٹ / PDF')),
              ),
            ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: RepaintBoundary(
                key: _captureKey,
                child: ReportCardDocument(
                  card: widget.card,
                  tenant: widget.tenant,
                  forceUrdu: urdu,
                ),
              ),
            ),
            if (_printStatus != null) ...[
              const SizedBox(height: 12),
              Text(_printStatus!, key: const Key('academics-report-print-status')),
            ],
          ],
        ),
      ),
    );
    return Directionality(
      textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
      child: content,
    );
  }
}
