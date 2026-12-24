import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

/// Reads the late-entry evidence from the local outbox (SYN-07, W-11).
///
/// A late entry is a normal operation whose payload carries a `backfill` object.
/// This screen only reads; it never edits the outbox.
abstract interface class LateEntriesRepository {
  Future<LateEntryReport> report();
}

/// Used when no workspace is open. It fails honestly instead of showing an
/// empty list that would look like "no late entries".
class UnavailableLateEntriesRepository implements LateEntriesRepository {
  const UnavailableLateEntriesRepository();

  @override
  Future<LateEntryReport> report() async =>
      throw StateError('the local sync workspace is not open');
}

/// Reads `outbox` rows and keeps those with backfill evidence.
class WorkspaceLateEntriesRepository implements LateEntriesRepository {
  WorkspaceLateEntriesRepository({required OutboxSelect select}) : _select = select;

  final OutboxSelect _select;

  @override
  Future<LateEntryReport> report() async {
    final rows = _select(
      'SELECT operation_id, entity_type, entity_id, payload_json FROM outbox '
      'ORDER BY created_at, operation_id',
    );
    return LateEntryReport.fromOutboxRows(rows);
  }
}

/// Lists late entries by their real original time, with the entry time kept
/// separate. A person reviewing the day sees both, so a record entered after the
/// fact can never look like it was entered on time.
class LateEntriesScreen extends StatefulWidget {
  const LateEntriesScreen({super.key, required this.repository});

  final LateEntriesRepository repository;

  @override
  State<LateEntriesScreen> createState() => _LateEntriesScreenState();
}

class _LateEntriesScreenState extends State<LateEntriesScreen> {
  late Future<LateEntryReport> _future = widget.repository.report()..ignore();

  void _reload() {
    final next = widget.repository.report()..ignore();
    setState(() {
      _future = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FutureBuilder<LateEntryReport>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator(key: Key('late-loading')));
        }
        if (snapshot.hasError) {
          return CampusCoreEmptyState(
            key: const Key('late-error'),
            title: l10n.lateEntriesErrorTitle,
            description: l10n.lateEntriesErrorBody,
            icon: Icons.error_outline,
            action: FilledButton(
              key: const Key('late-retry'),
              onPressed: _reload,
              child: Text(l10n.lateEntriesRetry),
            ),
          );
        }
        final report = snapshot.data ?? const LateEntryReport(<LateEntry>[]);
        return ListView(
          padding: const EdgeInsets.all(CampusCoreSpacing.x6),
          children: [
            CampusCorePageHeader(
              title: l10n.lateEntriesTitle,
              subtitle: l10n.lateEntriesSubtitle,
            ),
            const SizedBox(height: CampusCoreSpacing.x4),
            if (report.isEmpty)
              CampusCoreEmptyState(
                key: const Key('late-empty'),
                title: l10n.lateEntriesEmptyTitle,
                description: l10n.lateEntriesEmptyBody,
                icon: Icons.event_available_outlined,
              )
            else ...report.entries.map(
              (entry) => Card(
                key: Key('late-entry-${entry.operationId}'),
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.schedule_outlined, size: 18),
                          const SizedBox(width: CampusCoreSpacing.x2),
                          Expanded(
                            child: Text(
                              '${entry.entityType} · ${entry.entityId}',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: CampusCoreSpacing.x2),
                      Text(entry.record.reason),
                      const SizedBox(height: CampusCoreSpacing.x2),
                      Wrap(
                        spacing: CampusCoreSpacing.x4,
                        runSpacing: CampusCoreSpacing.x1,
                        children: [
                          Text(
                            '${l10n.lateEntriesOriginalTime}: '
                            '${_format(entry.record.originalOccurredAt)}',
                            key: Key('late-original-${entry.operationId}'),
                          ),
                          Text(
                            '${l10n.lateEntriesEnteredTime}: '
                            '${_format(entry.record.enteredAt)}',
                            key: Key('late-entered-${entry.operationId}'),
                          ),
                          Text(
                            '${l10n.lateEntriesEnteredBy}: ${entry.record.enteredBy}',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// "2026-04-10 09:05 UTC". The date is the device's local time, labelled UTC so
/// a reader in another zone is not misled.
String _format(DateTime value) {
  final utc = value.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${utc.year}-${two(utc.month)}-${two(utc.day)} '
      '${two(utc.hour)}:${two(utc.minute)} UTC';
}
