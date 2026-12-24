import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../fees_models.dart';
import 'reversal_history.dart';

/// Lists the reversals this device saved and opens the corrected receipt.
///
/// The list is read-only. A reversal stands on its own record, and the original
/// receipt remains readable beside it.
class ReversalHistoryScreen extends StatefulWidget {
  const ReversalHistoryScreen({super.key, required this.history});

  final ReversalHistory history;

  @override
  State<ReversalHistoryScreen> createState() => _ReversalHistoryScreenState();
}

class _ReversalHistoryScreenState extends State<ReversalHistoryScreen> {
  late Future<List<ReversalHistoryEntry>> _future = widget.history.list()..ignore();

  void _reload() {
    final next = widget.history.list()..ignore();
    setState(() {
      _future = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.reversalsTitle)),
      body: FutureBuilder<List<ReversalHistoryEntry>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(
              child: CircularProgressIndicator(key: Key('reversals-loading')),
            );
          }
          if (snapshot.hasError) {
            return CampusCoreEmptyState(
              key: const Key('reversals-error'),
              title: l10n.reversalsErrorTitle,
              description: l10n.reversalsErrorBody,
              icon: Icons.error_outline,
              action: FilledButton(
                key: const Key('reversals-retry'),
                onPressed: _reload,
                child: Text(l10n.actionRetry),
              ),
            );
          }
          final entries = snapshot.data ?? const <ReversalHistoryEntry>[];
          if (entries.isEmpty) {
            return CampusCoreEmptyState(
              key: const Key('reversals-empty'),
              title: l10n.reversalsEmptyTitle,
              description: l10n.reversalsEmptyBody,
              icon: Icons.undo_outlined,
            );
          }
          return ListView(
            padding: const EdgeInsets.all(CampusCoreSpacing.x6),
            children: [
              CampusCorePageHeader(
                title: l10n.reversalsTitle,
                subtitle: l10n.reversalsSubtitle,
              ),
              const SizedBox(height: CampusCoreSpacing.x4),
              for (final entry in entries)
                Card(
                  key: Key('reversal-${entry.reversal.reference}'),
                  child: ListTile(
                    leading: const Icon(Icons.undo_outlined),
                    title: Text(entry.reversal.reference),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${formatMinor(entry.reversal.amountMinor, currency: entry.reversal.currency)} '
                          '· ${entry.reversal.reason}',
                        ),
                        if (entry.reversal.approvedBy.isNotEmpty)
                          Text(l10n.reversalsApprovedBy(entry.reversal.approvedBy)),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            key: Key('reversal-original-${entry.reversal.reference}'),
                            onPressed: () => _openOriginal(entry, l10n),
                            child: Text(
                              l10n.reversalsOriginalReceipt(entry.reversal.receiptReference),
                            ),
                          ),
                        ),
                      ],
                    ),
                    trailing: Text(_date(entry.reversal.reversedAt)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  void _openOriginal(ReversalHistoryEntry entry, AppLocalizations l10n) {
    final original = entry.original;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('reversal-original-dialog'),
        title: Text(l10n.reversalsOriginalTitle(entry.reversal.receiptReference)),
        content: original == null
            ? Text(l10n.reversalsOriginalMissing)
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${formatMinor(original.amountMinor, currency: original.currency)} '
                    '· ${original.method.label}',
                  ),
                  const SizedBox(height: CampusCoreSpacing.x2),
                  for (final line in original.lines)
                    Text(
                      '${line.voucherId} · '
                      '${formatMinor(line.amountMinor, currency: original.currency)}',
                    ),
                  if (original.advanceMinor > 0)
                    Text(l10n.reversalsAdvanceKept(
                      formatMinor(original.advanceMinor, currency: original.currency),
                    )),
                  const SizedBox(height: CampusCoreSpacing.x2),
                  Text(l10n.reversalsUnchanged(_date(original.collectedAt))),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.actionClose),
          ),
        ],
      ),
    );
  }
}

/// "2026-08-14 09:05 UTC".
String _date(DateTime value) {
  final utc = value.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)} UTC';
}
