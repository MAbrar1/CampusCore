import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'print_audit.dart';

/// Lists the numbers this device spent and the pages it queued or printed.
///
/// The screen is read-only: an audit that could edit itself is not an audit.
class PrintAuditScreen extends StatefulWidget {
  const PrintAuditScreen({super.key, required this.repository});

  final PrintAuditRepository repository;

  @override
  State<PrintAuditScreen> createState() => _PrintAuditScreenState();
}

class _PrintAuditScreenState extends State<PrintAuditScreen> {
  late Future<List<PrintAuditEntry>> _future = widget.repository.list()..ignore();

  void _reload() {
    final next = widget.repository.list()..ignore();
    setState(() {
      _future = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.printAuditTitle)),
      body: FutureBuilder<List<PrintAuditEntry>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator(key: Key('audit-loading')));
          }
          if (snapshot.hasError) {
            return CampusCoreEmptyState(
              key: const Key('audit-error'),
              title: l10n.printAuditErrorTitle,
              description: l10n.printAuditErrorBody,
              icon: Icons.error_outline,
              action: FilledButton(
                key: const Key('audit-retry'),
                onPressed: _reload,
                child: Text(l10n.printAuditRetry),
              ),
            );
          }
          final entries = snapshot.data ?? const <PrintAuditEntry>[];
          if (entries.isEmpty) {
            return CampusCoreEmptyState(
              key: const Key('audit-empty'),
              title: l10n.printAuditEmptyTitle,
              description: l10n.printAuditEmptyBody,
              icon: Icons.receipt_long_outlined,
            );
          }
          return ListView(
            padding: const EdgeInsets.all(CampusCoreSpacing.x6),
            children: [
              CampusCorePageHeader(
                title: l10n.printAuditTitle,
                subtitle: l10n.printAuditSubtitle,
              ),
              const SizedBox(height: CampusCoreSpacing.x4),
              for (final entry in entries)
                Card(
                  key: Key('audit-${entry.kind.name}-${entry.reference}-${entry.at.millisecondsSinceEpoch}'),
                  child: ListTile(
                    leading: Icon(_icon(entry.kind)),
                    title: Text(
                      entry.number == null
                          ? entry.reference
                          : '${l10n.printAuditNumber} ${entry.number} · ${entry.reference}',
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_summary(entry, l10n)),
                        if (entry.detail != null)
                          Text(
                            entry.detail!,
                            style: TextStyle(color: Theme.of(context).colorScheme.error),
                          ),
                      ],
                    ),
                    trailing: Text(_time(entry.at)),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  static IconData _icon(PrintAuditKind kind) => switch (kind) {
        PrintAuditKind.numberIssued => Icons.confirmation_number_outlined,
        PrintAuditKind.queued => Icons.print_outlined,
        PrintAuditKind.printed => Icons.check_circle_outline,
        PrintAuditKind.failed => Icons.error_outline,
      };

  static String _summary(PrintAuditEntry entry, AppLocalizations l10n) {
    final kind = switch (entry.kind) {
      PrintAuditKind.numberIssued => l10n.printAuditNumberIssued,
      PrintAuditKind.queued => l10n.printAuditQueued,
      PrintAuditKind.printed => l10n.printAuditPrinted,
      PrintAuditKind.failed => l10n.printAuditFailed,
    };
    if (entry.kind == PrintAuditKind.numberIssued) return kind;
    final page = '${entry.paper ?? ''} · ${entry.language ?? ''}';
    return '$kind · $page · ${l10n.printAuditAttempts(entry.attempts)}';
  }
}

/// "2026-08-14 09:05 UTC". Stored times are UTC, so the label says so.
String _time(DateTime value) {
  final utc = value.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)} UTC';
}
