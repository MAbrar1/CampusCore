import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'receipt_document.dart';
import 'receipt_layout.dart';
import 'receipt_print_queue.dart';
import 'receipt_printer.dart';

/// Previews one receipt and either prints it now or adds it to the print queue
/// (MON-04, S-06).
///
/// The preview, the PDF and the queued page all come from the same
/// [ReceiptPrintPreview], so the paper the cashier chooses is the paper that
/// prints. A failure keeps the dialog open with its reason; nothing is reported
/// as printed that the spooler rejected.
class ReceiptPrintDialog extends StatefulWidget {
  const ReceiptPrintDialog({
    super.key,
    required this.document,
    required this.service,
    required this.queue,
  });

  final ReceiptDocument document;
  final ReceiptPrintService service;
  final ReceiptPrintQueue queue;

  @override
  State<ReceiptPrintDialog> createState() => _ReceiptPrintDialogState();
}

class _ReceiptPrintDialogState extends State<ReceiptPrintDialog> {
  final GlobalKey _captureKey = GlobalKey();
  ReceiptPaper _paper = ReceiptPaper.a4;
  ReceiptLanguage _language = ReceiptLanguage.english;
  bool _busy = false;
  String? _error;

  Future<void> _printNow() => _run(
        done: 'Receipt sent to the printer.',
        fallback: 'The printer did not accept the receipt.',
        action: () => widget.service.printPreview(
          boundaryKey: _captureKey,
          paper: _paper,
        ),
      );

  Future<void> _addToQueue() => _run(
        done: 'Receipt added to the print queue.',
        fallback: 'The receipt was not added to the queue.',
        action: () async {
          final page = await widget.service.capturePng(boundaryKey: _captureKey);
          await widget.queue.add(
            receiptReference: 'Receipt ${widget.document.numberText}',
            paper: _paper,
            language: _language,
            pagePng: page.png,
            pixelWidth: page.pixelWidth,
            pixelHeight: page.pixelHeight,
          );
        },
      );

  /// Runs one print action, keeping the dialog open with its reason on failure.
  Future<void> _run({
    required String done,
    required String fallback,
    required Future<void> Function() action,
  }) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on ReceiptPrintException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _printMessage(error);
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = fallback;
      });
      return;
    }
    if (!mounted) return;
    _close(done);
  }

  void _close(String message) {
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final width = size.width < 920 ? size.width - 48 : 860.0;
    final height = size.height < 800 ? size.height - 48 : 720.0;
    return Dialog(
      insetPadding: const EdgeInsets.all(CampusCoreSpacing.x4),
      child: SizedBox(
        width: width.clamp(280.0, 920.0),
        height: height.clamp(320.0, 900.0),
        child: Padding(
          padding: const EdgeInsets.all(CampusCoreSpacing.x4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Print receipt ${widget.document.numberText}',
                      key: const Key('print-dialog-title'),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    key: const Key('print-dialog-close'),
                    tooltip: 'Close',
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              Wrap(
                spacing: CampusCoreSpacing.x2,
                runSpacing: CampusCoreSpacing.x2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Paper', style: theme.textTheme.labelLarge),
                  for (final paper in ReceiptPaper.values)
                    ChoiceChip(
                      key: Key('print-paper-${paper.name}'),
                      label: Text(paper.label),
                      selected: _paper == paper,
                      onSelected: _busy ? null : (_) => setState(() => _paper = paper),
                    ),
                  const SizedBox(width: CampusCoreSpacing.x3),
                  Text('Language', style: theme.textTheme.labelLarge),
                  for (final language in ReceiptLanguage.values)
                    ChoiceChip(
                      key: Key('print-language-${language.name}'),
                      label: Text(language.label),
                      selected: _language == language,
                      onSelected:
                          _busy ? null : (_) => setState(() => _language = language),
                    ),
                ],
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8ECE9),
                    borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(CampusCoreSpacing.x2),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ReceiptPrintPreview(
                        document: widget.document,
                        paper: _paper,
                        language: _language,
                        captureKey: _captureKey,
                      ),
                    ),
                  ),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                Text(
                  _error!,
                  key: const Key('print-dialog-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: CampusCoreSemantic.of(context).dangerFg,
                  ),
                ),
              ],
              const SizedBox(height: CampusCoreSpacing.x3),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: CampusCoreSpacing.x2,
                runSpacing: CampusCoreSpacing.x2,
                children: [
                  OutlinedButton.icon(
                    key: const Key('print-add-queue'),
                    onPressed: _busy ? null : _addToQueue,
                    icon: const Icon(Icons.queue_outlined, size: 18),
                    label: const Text('Add to queue'),
                  ),
                  FilledButton.icon(
                    key: const Key('print-now'),
                    onPressed: _busy ? null : _printNow,
                    icon: const Icon(Icons.print_outlined, size: 18),
                    label: Text(_busy ? 'Working…' : 'Print now'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _printMessage(ReceiptPrintException error) => switch (error.code) {
      'not_rendered' => 'The receipt preview is not on screen. Open the receipt again.',
      'unsupported_platform' => 'This computer has no known print command.',
      'spool_failed' => 'The printer refused the receipt: ${error.message}',
      'decode_failed' => 'The saved receipt page cannot be read.',
      _ => 'The receipt did not print. Try again.',
    };
