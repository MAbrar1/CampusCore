import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'receipt_document.dart';
import 'receipt_print_queue.dart';
import 'receipt_printer.dart';

/// Receipts held on this device for a printer (MON-04, S-06).
///
/// The queue shows what is waiting, what printed and what failed, and prints or
/// removes one job at a time. A job that the spooler rejects stays in the list
/// with its reason, so a cashier can retry it instead of guessing.
class PrintQueueScreen extends StatefulWidget {
  const PrintQueueScreen({
    super.key,
    required this.queue,
    required this.service,
  });

  final ReceiptPrintQueue queue;
  final ReceiptPrintService service;

  @override
  State<PrintQueueScreen> createState() => _PrintQueueScreenState();
}

class _PrintQueueScreenState extends State<PrintQueueScreen> {
  late Future<List<ReceiptPrintJob>> _jobs = _load();
  String? _busyJob;

  /// Opening or refreshing the queue also drops printed pages that are old
  /// enough, so the captured images do not pile up on the device.
  Future<List<ReceiptPrintJob>> _load() async {
    await widget.queue.prune();
    return widget.queue.list();
  }

  void _refresh() {
    setState(() {
      _jobs = _load();
    });
  }

  Future<void> _print(ReceiptPrintJob job) async {
    if (_busyJob != null) return;
    setState(() {
      _busyJob = job.id;
    });
    String message;
    try {
      await widget.service.printPng(png: job.pagePng, paper: job.paper);
      await widget.queue.markPrinted(job.id);
      message = '${job.receiptReference} was sent to the printer.';
    } on ReceiptPrintException catch (error) {
      message = '${job.receiptReference} did not print: ${error.message}';
      await _recordFailure(job.id, error.message);
    } catch (_) {
      message = '${job.receiptReference} did not print. Try again.';
      await _recordFailure(job.id, 'the print attempt failed');
    }
    if (!mounted) return;
    setState(() {
      _busyJob = null;
      _jobs = _load();
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Records a failure, but never hides the reason the cashier just saw.
  Future<void> _recordFailure(String jobId, String reason) async {
    try {
      await widget.queue.markFailed(jobId, reason);
    } catch (_) {
      // The list below still shows the job; a retry can record it again.
    }
  }

  Future<void> _remove(ReceiptPrintJob job) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove this receipt?'),
        content: Text(
          '${job.receiptReference} will leave the print queue. '
          'The saved receipt is not changed.',
        ),
        actions: [
          TextButton(
            key: const Key('print-remove-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('print-remove-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.queue.remove(job.id);
    if (!mounted) return;
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Print queue'),
        actions: [
          IconButton(
            key: const Key('print-queue-refresh'),
            tooltip: 'Refresh',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<ReceiptPrintJob>>(
        future: _jobs,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(
              child: CircularProgressIndicator(key: Key('print-queue-loading')),
            );
          }
          if (snapshot.hasError) {
            return CampusCoreEmptyState(
              key: const Key('print-queue-error'),
              title: 'The print queue did not open',
              description: 'This device could not read its queued receipts. Try again.',
              icon: Icons.error_outline,
              action: FilledButton(
                key: const Key('print-queue-retry'),
                onPressed: _refresh,
                child: const Text('Try again'),
              ),
            );
          }
          final jobs = snapshot.data ?? const <ReceiptPrintJob>[];
          if (jobs.isEmpty) {
            return const CampusCoreEmptyState(
              key: Key('print-queue-empty'),
              title: 'Nothing waits to print',
              description: 'Add a receipt to the queue from the fee counter.',
              icon: Icons.print_outlined,
            );
          }
          return ListView(
            padding: const EdgeInsets.all(CampusCoreSpacing.x6),
            children: [
              const CampusCorePageHeader(
                title: 'Print queue',
                subtitle: 'Receipts saved on this device until a printer takes them.',
              ),
              const SizedBox(height: CampusCoreSpacing.x4),
              for (final job in jobs)
                Card(
                  key: Key('print-job-${job.id}'),
                  child: ListTile(
                    leading: Icon(switch (job.state) {
                      ReceiptPrintJobState.queued => Icons.hourglass_empty,
                      ReceiptPrintJobState.printed => Icons.check_circle_outline,
                      ReceiptPrintJobState.failed => Icons.error_outline,
                    }),
                    title: Text(job.receiptReference),
                    subtitle: Text(_subtitle(job)),
                    isThreeLine: job.lastError != null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CampusCoreStatusPill(
                          label: printJobStateLabel(job.state),
                          tone: switch (job.state) {
                            ReceiptPrintJobState.queued => CampusCoreTone.neutral,
                            ReceiptPrintJobState.printed => CampusCoreTone.success,
                            ReceiptPrintJobState.failed => CampusCoreTone.danger,
                          },
                        ),
                        IconButton(
                          key: Key('print-job-print-${job.id}'),
                          tooltip: 'Print again',
                          onPressed: _busyJob == null ? () => _print(job) : null,
                          icon: _busyJob == job.id
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.print_outlined),
                        ),
                        IconButton(
                          key: Key('print-job-remove-${job.id}'),
                          tooltip: 'Remove',
                          onPressed: () => _remove(job),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  static String _subtitle(ReceiptPrintJob job) {
    final parts = <String>[
      job.paper.label,
      job.language.label,
      '${job.attempts} ${job.attempts == 1 ? 'attempt' : 'attempts'}',
      if (job.lastError != null) job.lastError!,
    ];
    return parts.join(' · ');
  }
}
