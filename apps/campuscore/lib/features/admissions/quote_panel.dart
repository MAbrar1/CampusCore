import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../fees/print/receipt_document.dart';
import '../fees/print/receipt_printer.dart';
import 'admission_quote_preview.dart';
import 'admissions_models.dart';
import 'admissions_repository.dart';
import 'contact_actions.dart';

/// Fees quote panel for A-03. A successful quote is cached per class so an
/// offline desk can still read and copy the WhatsApp message. The same quote
/// prints as an Urdu PDF from the tenant letterhead.
class AdmissionsQuotePanel extends StatefulWidget {
  const AdmissionsQuotePanel({
    super.key,
    required this.repository,
    this.initialClass = '',
    this.cache,
    this.printService,
    this.contactActions,
    this.tenant,
    this.phone = '',
    this.childName = '',
    this.reference = '',
  });

  final AdmissionsRepository repository;
  final String initialClass;
  final AdmissionsQuoteCache? cache;
  final ReceiptPrintService? printService;
  final AdmissionsContactActions? contactActions;
  final TenantIdentity? tenant;
  final String phone;
  final String childName;
  final String reference;

  @override
  State<AdmissionsQuotePanel> createState() => _AdmissionsQuotePanelState();
}

class _AdmissionsQuotePanelState extends State<AdmissionsQuotePanel> {
  late final TextEditingController _classController =
      TextEditingController(text: widget.initialClass);
  late final TextEditingController _scholarshipController = TextEditingController(text: '0');
  late final AdmissionsQuoteCache _cache = widget.cache ?? AdmissionsQuoteCache();
  final GlobalKey _urduKey = GlobalKey();
  bool _sibling = false;
  bool _loading = false;
  bool _printing = false;
  bool _offlineCached = false;
  bool _copied = false;
  String? _printStatus;
  String? _error;
  AdmissionQuote? _quote;

  @override
  void dispose() {
    _classController.dispose();
    _scholarshipController.dispose();
    super.dispose();
  }

  Future<void> _getQuote() async {
    final l10n = AppLocalizations.of(context);
    final classLabel = _classController.text.trim();
    final percent = int.tryParse(_scholarshipController.text.trim().isEmpty
        ? '0'
        : _scholarshipController.text.trim());
    if (classLabel.isEmpty) {
      setState(() => _error = l10n.admissionsChildRequired);
      return;
    }
    if (percent == null || percent < 0 || percent > 100) {
      setState(() => _error = '0-100');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _copied = false;
      _printStatus = null;
    });
    try {
      final quote = await widget.repository.quote(
        classLabel: classLabel,
        sibling: _sibling,
        scholarshipPercent: percent,
      );
      _cache.write(quote);
      if (!mounted) return;
      setState(() {
        _quote = quote;
        _offlineCached = false;
        _loading = false;
      });
    } on AdmissionsRepositoryException catch (error) {
      if (!mounted) return;
      if (error.isOffline) {
        final cached = _cache.read(classLabel);
        if (cached != null) {
          setState(() {
            _quote = cached;
            _offlineCached = true;
            _loading = false;
            _error = null;
          });
          return;
        }
      }
      setState(() {
        _loading = false;
        _error = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _copy() async {
    final quote = _quote;
    if (quote == null) return;
    await Clipboard.setData(ClipboardData(text: quote.whatsAppText));
    if (!mounted) return;
    setState(() => _copied = true);
  }

  Future<void> _shareWhatsApp() async {
    final quote = _quote;
    final actions = widget.contactActions;
    if (quote == null || actions == null || widget.phone.trim().isEmpty) return;
    try {
      await actions.whatsApp(widget.phone, quote.whatsAppText);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = '$error');
    }
  }

  Future<void> _printUrdu() async {
    final service = widget.printService;
    final quote = _quote;
    if (service == null || quote == null || _printing) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _printing = true;
      _printStatus = null;
    });
    try {
      await service.printPreview(
        boundaryKey: _urduKey,
        paper: ReceiptPaper.a4,
        documentName: 'fee_quote',
        title: 'Fee quote',
      );
      if (!mounted) return;
      setState(() {
        _printing = false;
        _printStatus = l10n.admissionsPdfDone;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _printing = false;
        _printStatus = '${l10n.admissionsPdfFailed}: $error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final quote = _quote;
    return Padding(
      padding: EdgeInsets.only(
        left: CampusCoreSpacing.x4,
        right: CampusCoreSpacing.x4,
        top: CampusCoreSpacing.x4,
        bottom: MediaQuery.of(context).viewInsets.bottom + CampusCoreSpacing.x4,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.admissionsQuoteTitle, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: CampusCoreSpacing.x3),
            TextField(
              key: const ValueKey('admissions-quote-class'),
              controller: _classController,
              decoration: InputDecoration(labelText: l10n.admissionsQuoteClass),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.admissionsQuoteSibling),
              value: _sibling,
              onChanged: (value) => setState(() => _sibling = value),
            ),
            TextField(
              key: const ValueKey('admissions-quote-scholarship'),
              controller: _scholarshipController,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: l10n.admissionsQuoteScholarship),
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            FilledButton(
              key: const ValueKey('admissions-quote-get'),
              onPressed: _loading ? null : _getQuote,
              child: _loading
                  ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(l10n.admissionsQuoteGet),
            ),
            if (_error != null) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
            if (_offlineCached) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(l10n.admissionsQuoteOfflineCached),
            ],
            if (quote != null) ...[
              const SizedBox(height: CampusCoreSpacing.x4),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x3),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('${quote.classLabel} · ${quote.currency}',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: CampusCoreSpacing.x2),
                      for (final line in quote.lines)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Expanded(child: Text('${line.name} (${line.frequency})')),
                              Text(formatAdmissionMinor(line.amountMinor, currency: quote.currency)),
                            ],
                          ),
                        ),
                      const Divider(),
                      _amountRow(context, l10n.admissionsQuoteMonthly,
                          formatAdmissionMinor(quote.monthlyMinor, currency: quote.currency)),
                      _amountRow(
                        context,
                        l10n.admissionsQuoteDiscount,
                        '${quote.discountPercent}% · ${formatAdmissionMinor(quote.discountMinor, currency: quote.currency)}',
                      ),
                      _amountRow(
                        context,
                        '${l10n.admissionsQuoteMonthly} · ${l10n.admissionsQuoteDiscount}',
                        formatAdmissionMinor(quote.payableMonthlyMinor, currency: quote.currency),
                      ),
                      _amountRow(context, l10n.admissionsQuoteOneTime,
                          formatAdmissionMinor(quote.payableOneTimeMinor, currency: quote.currency)),
                      const SizedBox(height: CampusCoreSpacing.x3),
                      Text(l10n.admissionsQuoteWhatsApp, style: Theme.of(context).textTheme.labelLarge),
                      const SizedBox(height: CampusCoreSpacing.x1),
                      SelectableText(
                        quote.whatsAppText,
                        key: const ValueKey('admissions-quote-text'),
                      ),
                      const SizedBox(height: CampusCoreSpacing.x2),
                      Wrap(
                        spacing: CampusCoreSpacing.x2,
                        runSpacing: CampusCoreSpacing.x1,
                        children: [
                          OutlinedButton.icon(
                            key: const ValueKey('admissions-quote-copy'),
                            onPressed: _copy,
                            icon: const Icon(Icons.copy_outlined),
                            label: Text(l10n.admissionsQuoteCopy),
                          ),
                          if (widget.contactActions != null && widget.phone.trim().isNotEmpty)
                            OutlinedButton.icon(
                              key: const ValueKey('admissions-quote-whatsapp'),
                              onPressed: _shareWhatsApp,
                              icon: const Icon(Icons.chat_outlined),
                              label: Text(l10n.admissionsQuoteShareWhatsApp),
                            ),
                        ],
                      ),
                      if (_copied)
                        Padding(
                          padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                          child: Text(l10n.admissionsQuoteCopied),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
              Text(l10n.admissionsQuoteUrduPdf, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: CampusCoreSpacing.x2),
              LayoutBuilder(
                builder: (context, constraints) => FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: AdmissionQuoteUrduPreview(
                    quote: quote,
                    tenant: widget.tenant,
                    reference: widget.reference,
                    childName: widget.childName,
                    captureKey: _urduKey,
                  ),
                ),
              ),
              if (widget.printService != null) ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                FilledButton.icon(
                  key: const ValueKey('admissions-quote-print'),
                  onPressed: _printing ? null : _printUrdu,
                  icon: _printing
                      ? const SizedBox(height: 16, width: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.print_outlined),
                  label: Text(l10n.admissionsQuotePrintPdf),
                ),
              ],
              if (_printStatus != null)
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                  child: Text(_printStatus!, key: const ValueKey('admissions-quote-print-status')),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _amountRow(BuildContext context, String label, String amount) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            Text(amount, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        ),
      );
}
