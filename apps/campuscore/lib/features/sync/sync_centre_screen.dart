import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'sync_centre_models.dart';

/// Sync centre (SYN-04, W-03, OF-02).
///
/// Every queued change and every conflict is shown in plain language. A conflict is a
/// review card with both versions and two explicit choices. A choice calls
/// [SyncCentreRepository.resolveWithNewOperation], which appends a new operation: the
/// old operation and the cloud record are never edited here.
class SyncCentreScreen extends StatefulWidget {
  const SyncCentreScreen({super.key, required this.repository, this.now});

  final SyncCentreRepository repository;

  /// Fixed clock for tests; production reads the device clock.
  final DateTime? now;

  @override
  State<SyncCentreScreen> createState() => _SyncCentreScreenState();
}

class _SyncCentreScreenState extends State<SyncCentreScreen> {
  // `ignore()` marks a failed load as handled before the first build subscribes to
  // it; [FutureBuilder] still receives the error and shows the retry state.
  late Future<SyncCentreSnapshot> _future = _load()..ignore();
  final Set<String> _resolved = <String>{};
  String? _resolving;

  DateTime get _now => widget.now ?? DateTime.now();

  /// Await inside an async body so a repository that throws synchronously becomes a
  /// failed future for [FutureBuilder] instead of an unhandled error.
  Future<SyncCentreSnapshot> _load() async => widget.repository.load();

  void _reload() {
    setState(() {
      _resolved.clear();
      _future = _load()..ignore();
    });
  }

  Future<void> _resolve(SyncConflict conflict, ConflictChoice choice) async {
    setState(() => _resolving = conflict.id);
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.repository.resolveWithNewOperation(
        conflictId: conflict.id,
        choice: choice,
      );
      if (!mounted) return;
      setState(() {
        _resolved.add(conflict.id);
        _resolving = null;
      });
      messenger.showSnackBar(SnackBar(content: Text(l10n.syncResolved)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _resolving = null);
      messenger.showSnackBar(SnackBar(content: Text(l10n.syncResolveFailed)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FutureBuilder<SyncCentreSnapshot>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: CircularProgressIndicator(key: Key('sync-loading')),
          );
        }
        if (snapshot.hasError) {
          if (snapshot.error is SyncCentreDeniedException) {
            return CampusCoreEmptyState(
              title: l10n.deniedTitle,
              description: l10n.syncDeniedBody,
              icon: Icons.lock_outline,
            );
          }
          return CampusCoreEmptyState(
            key: const Key('sync-error'),
            title: l10n.errorTitle,
            description: l10n.syncErrorBody,
            icon: Icons.cloud_off_outlined,
            action: FilledButton(
              key: const Key('sync-retry'),
              onPressed: _reload,
              child: Text(l10n.actionRetry),
            ),
          );
        }
        return _Body(
          snapshot: snapshot.data ?? const SyncCentreSnapshot.unwired(),
          now: _now,
          resolved: _resolved,
          resolving: _resolving,
          onSync: _reload,
          onResolve: _resolve,
        );
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.snapshot,
    required this.now,
    required this.resolved,
    required this.resolving,
    required this.onSync,
    required this.onResolve,
  });

  final SyncCentreSnapshot snapshot;
  final DateTime now;
  final Set<String> resolved;
  final String? resolving;
  final VoidCallback onSync;
  final Future<void> Function(SyncConflict conflict, ConflictChoice choice) onResolve;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final conflicts = snapshot.conflicts
        .where((conflict) => !resolved.contains(conflict.id))
        .toList(growable: false);
    final empty = snapshot.outbox.isEmpty && conflicts.isEmpty && snapshot.queuedCount == 0;

    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        CampusCorePageHeader(
          title: l10n.syncCentreTitle,
          subtitle: l10n.syncCentreSubtitle,
          actions: [
            FilledButton.icon(
              key: const Key('sync-now'),
              onPressed: onSync,
              icon: const Icon(Icons.sync, size: 18),
              label: Text(l10n.syncNow),
            ),
          ],
        ),
        if (snapshot.connectivity == SyncConnectivity.offline) ...[
          _Notice(
            key: const Key('sync-offline-banner'),
            icon: Icons.cloud_off_outlined,
            tone: CampusCoreTone.warning,
            title: l10n.syncOfflineTitle,
            body: l10n.syncOfflineBody,
          ),
          const SizedBox(height: CampusCoreSpacing.x4),
        ],
        if (snapshot.isReadOnly) ...[
          _Notice(
            key: const Key('sync-readonly-banner'),
            icon: Icons.lock_clock_outlined,
            tone: CampusCoreTone.restricted,
            title: l10n.syncReadOnlyTitle,
            body: l10n.syncReadOnlyBody,
          ),
          const SizedBox(height: CampusCoreSpacing.x4),
        ],
        Wrap(
          spacing: CampusCoreSpacing.x4,
          runSpacing: CampusCoreSpacing.x4,
          children: [
            SizedBox(
              width: 240,
              child: CampusCoreMetricCard(
                key: const Key('sync-metric-queued'),
                label: l10n.syncQueued,
                value: '${snapshot.queuedCount}',
                helper: snapshot.queuedCount == 0
                    ? null
                    : l10n.syncOldest(_relative(l10n, snapshot.oldestAge)),
                icon: Icons.cloud_upload_outlined,
                tone: CampusCoreTone.warning,
              ),
            ),
            SizedBox(
              width: 240,
              child: CampusCoreMetricCard(
                key: const Key('sync-metric-last'),
                label: l10n.syncLastSync,
                value: snapshot.lastSyncAt == null
                    ? l10n.syncNever
                    : _relative(l10n, now.difference(snapshot.lastSyncAt!)),
                helper: snapshot.connectivity == SyncConnectivity.online
                    ? l10n.syncCloudReachable
                    : l10n.syncOfflineTitle,
                icon: Icons.sync,
                tone: snapshot.connectivity == SyncConnectivity.online
                    ? CampusCoreTone.success
                    : CampusCoreTone.warning,
              ),
            ),
            SizedBox(
              width: 240,
              child: CampusCoreMetricCard(
                key: const Key('sync-metric-conflicts'),
                label: l10n.syncConflicts,
                value: '${conflicts.length}',
                helper: conflicts.isEmpty ? null : l10n.syncNeedsPerson,
                icon: Icons.rule_folder_outlined,
                tone: conflicts.isEmpty ? CampusCoreTone.neutral : CampusCoreTone.danger,
              ),
            ),
            SizedBox(
              width: 240,
              child: CampusCoreMetricCard(
                key: const Key('sync-metric-lease'),
                label: l10n.syncDeviceLease,
                value: _leaseLabel(l10n, snapshot.leaseState),
                helper: snapshot.leaseExpiresIn == null
                    ? null
                    : l10n.syncLeaseRenewsIn(_relative(l10n, snapshot.leaseExpiresIn!)),
                icon: Icons.key_outlined,
                tone: snapshot.isReadOnly ? CampusCoreTone.danger : CampusCoreTone.success,
              ),
            ),
          ],
        ),
        const SizedBox(height: CampusCoreSpacing.x6),
        if (empty)
          CampusCoreEmptyState(
            key: const Key('sync-empty'),
            title: l10n.syncEmptyTitle,
            description: l10n.syncEmptyBody,
            icon: Icons.cloud_done_outlined,
          )
        else ...[
          if (conflicts.isNotEmpty) ...[
            _SectionTitle(title: l10n.syncReviewNeeded, count: conflicts.length),
            for (final conflict in conflicts)
              Padding(
                padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x3),
                child: _ConflictCard(
                  conflict: conflict,
                  age: _relative(l10n, conflict.age),
                  busy: resolving == conflict.id,
                  onResolve: onResolve,
                ),
              ),
            const SizedBox(height: CampusCoreSpacing.x3),
          ],
          if (snapshot.outbox.isNotEmpty) ...[
            _SectionTitle(title: l10n.syncOutboxTitle, count: snapshot.outbox.length),
            _OutboxList(entries: snapshot.outbox),
          ],
        ],
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
      child: Row(
        children: [
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(width: CampusCoreSpacing.x2),
          CampusCoreStatusPill(label: '$count', tone: CampusCoreTone.neutral),
        ],
      ),
    );
  }
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({
    required this.conflict,
    required this.age,
    required this.busy,
    required this.onResolve,
  });

  final SyncConflict conflict;
  final String age;
  final bool busy;
  final Future<void> Function(SyncConflict conflict, ConflictChoice choice) onResolve;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Card(
      key: Key('sync-conflict-${conflict.id}'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.rule_folder_outlined, size: 20),
                const SizedBox(width: CampusCoreSpacing.x2),
                Expanded(child: Text(conflict.recordLabel, style: theme.textTheme.titleMedium)),
                Text(age, style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            _VersionRow(
              label: l10n.syncThisDevice,
              value: conflict.localSummary,
              revision: conflict.localRevision,
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            _VersionRow(
              label: l10n.syncCloud,
              value: conflict.cloudSummary,
              revision: conflict.cloudRevision,
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text(l10n.syncNewOperationNote, style: theme.textTheme.bodySmall),
            const SizedBox(height: CampusCoreSpacing.x3),
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x2,
              children: [
                FilledButton(
                  key: Key('sync-keep-local-${conflict.id}'),
                  onPressed: busy ? null : () => onResolve(conflict, ConflictChoice.keepLocal),
                  child: Text(l10n.syncKeepLocal),
                ),
                OutlinedButton(
                  key: Key('sync-keep-server-${conflict.id}'),
                  onPressed: busy ? null : () => onResolve(conflict, ConflictChoice.keepServer),
                  child: Text(l10n.syncKeepServer),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _VersionRow extends StatelessWidget {
  const _VersionRow({required this.label, required this.value, required this.revision});

  final String label;
  final String value;
  final int revision;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(CampusCoreSpacing.x3),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelSmall),
          const SizedBox(height: CampusCoreSpacing.x1),
          Text(value, style: theme.textTheme.bodyLarge),
          // The cloud revision is not stored on the conflict row, so it is omitted
          // rather than shown as a misleading r0.
          if (revision > 0) Text('r$revision', style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _OutboxList extends StatelessWidget {
  const _OutboxList({required this.entries});

  final List<SyncOutboxEntry> entries;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Card(
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            Padding(
              key: Key('sync-outbox-${entries[i].operationId}'),
              padding: const EdgeInsets.all(CampusCoreSpacing.x4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(entries[i].label, style: theme.textTheme.titleSmall),
                        const SizedBox(height: CampusCoreSpacing.x1),
                        Text(entries[i].kind, style: theme.textTheme.bodySmall),
                        if (entries[i].attempts > 0)
                          Text(
                            l10n.syncAttemptCount(entries[i].attempts),
                            style: theme.textTheme.labelSmall,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: CampusCoreSpacing.x3),
                  CampusCoreStatusPill(
                    label: _entryStateLabel(l10n, entries[i].state),
                    tone: switch (entries[i].state) {
                      OutboxEntryState.queued => CampusCoreTone.warning,
                      OutboxEntryState.sending => CampusCoreTone.info,
                      OutboxEntryState.rejected => CampusCoreTone.danger,
                      OutboxEntryState.conflict => CampusCoreTone.restricted,
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({
    super.key,
    required this.icon,
    required this.tone,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final CampusCoreTone tone;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (foreground, background) = _toneColors(CampusCoreSemantic.of(context), tone);
    return Card(
      color: background,
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: foreground, size: 20),
            const SizedBox(width: CampusCoreSpacing.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(color: foreground),
                  ),
                  const SizedBox(height: CampusCoreSpacing.x1),
                  Text(
                    body,
                    style: theme.textTheme.bodySmall?.copyWith(color: foreground),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The ui_kit `tone` helper is private to its library, so the screen maps the same
/// semantic tokens itself. No literal colour appears here (token guard).
(Color, Color) _toneColors(CampusCoreSemantic semantic, CampusCoreTone tone) =>
    switch (tone) {
      CampusCoreTone.neutral => (semantic.neutralFg, semantic.neutralBg),
      CampusCoreTone.success => (semantic.successFg, semantic.successBg),
      CampusCoreTone.warning => (semantic.warningFg, semantic.warningBg),
      CampusCoreTone.danger => (semantic.dangerFg, semantic.dangerBg),
      CampusCoreTone.info => (semantic.infoFg, semantic.infoBg),
      CampusCoreTone.restricted => (semantic.restrictedFg, semantic.restrictedBg),
    };

String _leaseLabel(AppLocalizations l10n, DeviceLeaseState state) => switch (state) {
      DeviceLeaseState.valid => l10n.syncLeaseValid,
      DeviceLeaseState.expiringSoon => l10n.syncLeaseExpiring,
      DeviceLeaseState.readOnly => l10n.syncLeaseReadOnly,
      DeviceLeaseState.expired => l10n.syncLeaseExpired,
    };

String _entryStateLabel(AppLocalizations l10n, OutboxEntryState state) => switch (state) {
      OutboxEntryState.queued => l10n.syncEntryStateQueued,
      OutboxEntryState.sending => l10n.syncEntryStateSending,
      OutboxEntryState.rejected => l10n.syncEntryStateRejected,
      OutboxEntryState.conflict => l10n.syncEntryStateConflict,
    };

/// Human age. Negative durations (a future timestamp on a skewed clock) read as now.
String _relative(AppLocalizations l10n, Duration age) {
  final value = age.isNegative ? Duration.zero : age;
  if (value.inMinutes < 1) return l10n.syncJustNow;
  if (value.inHours < 1) return l10n.syncMinutesAgo(value.inMinutes);
  if (value.inDays < 1) return l10n.syncHoursAgo(value.inHours);
  return l10n.syncDaysAgo(value.inDays);
}
