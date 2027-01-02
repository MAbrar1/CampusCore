import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'desktop_workspace_repository.dart';
import 'prioritized_sync.dart';
import 'storage_budget.dart';
import 'workspace_relocation.dart';

/// Desktop workspace settings (DW-04, DW-05, DW-14): verified workspace
/// relocation, the storage budget and first-sync progress.
class DesktopWorkspaceScreen extends StatefulWidget {
  const DesktopWorkspaceScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
  });

  final DesktopWorkspaceRepository repository;

  /// Relocation, eviction and old-copy cleanup change this device. They are
  /// shown only when the role holds `settings.write`.
  final bool canWrite;

  @override
  State<DesktopWorkspaceScreen> createState() => _DesktopWorkspaceScreenState();
}

class _DesktopWorkspaceScreenState extends State<DesktopWorkspaceScreen> {
  late Future<DesktopWorkspaceSnapshot> _future = widget.repository.load();
  final TextEditingController _target = TextEditingController();
  bool _busy = false;
  String? _actionError;
  bool _relocated = false;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _actionError = null;
      _future = widget.repository.load();
    });
  }

  Future<void> _run(
    Future<DesktopWorkspaceSnapshot> Function() action, {
    bool relocation = false,
  }) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      final snapshot = await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _relocated = relocation;
        _future = Future<DesktopWorkspaceSnapshot>.value(snapshot);
      });
    } on WorkspaceRelocationException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = l10n.workspaceActionFailed(error.code);
      });
    } on StorageBudgetException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = l10n.workspaceActionFailed(error.code);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = l10n.workspaceActionFailed('local_error');
      });
    }
  }

  Future<void> _relocate() async {
    final l10n = AppLocalizations.of(context);
    final target = _target.text.trim();
    if (target.isEmpty) {
      setState(() => _actionError = l10n.workspaceTargetRequired);
      return;
    }
    await _run(
      () => widget.repository.relocate(target),
      relocation: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<DesktopWorkspaceSnapshot>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: CircularProgressIndicator(key: Key('desktop-workspace-loading')),
          );
        }
        if (snapshot.hasError) {
          final l10n = AppLocalizations.of(context);
          return CampusCoreEmptyState(
            key: const Key('desktop-workspace-error'),
            title: l10n.workspaceLoadErrorTitle,
            description: l10n.workspaceLoadErrorBody,
            icon: Icons.folder_off_outlined,
            action: FilledButton(
              key: const Key('desktop-workspace-retry'),
              onPressed: _reload,
              child: Text(l10n.actionRetry),
            ),
          );
        }
        final data = snapshot.data!;
        final l10n = AppLocalizations.of(context);
        return ListView(
          key: const Key('desktop-workspace-content'),
          padding: const EdgeInsets.all(CampusCoreSpacing.x6),
          children: [
            CampusCorePageHeader(
              title: l10n.workspaceTitle,
              subtitle: l10n.workspaceSubtitle,
            ),
            const SizedBox(height: CampusCoreSpacing.x4),
            if (!widget.canWrite) ...[
              Card(
                key: const Key('workspace-readonly-note'),
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                  child: Row(
                    children: [
                      const Icon(Icons.lock_outline, size: 18),
                      const SizedBox(width: CampusCoreSpacing.x2),
                      Expanded(child: Text(l10n.workspaceReadOnlyNote)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x4),
            ],
            if (_actionError != null) ...[
              Card(
                key: const Key('workspace-action-error'),
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline, size: 18),
                      const SizedBox(width: CampusCoreSpacing.x2),
                      Expanded(child: Text(_actionError!)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x4),
            ],
            if (_relocated) ...[
              Card(
                key: const Key('workspace-relocation-success'),
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                  child: Text(l10n.workspaceRelocationSuccess),
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x4),
            ],
            _relocationCard(context, l10n, data),
            const SizedBox(height: CampusCoreSpacing.x4),
            _storageCard(context, l10n, data),
            const SizedBox(height: CampusCoreSpacing.x4),
            _firstSyncCard(context, l10n, data),
            if (data.restartRequired) ...[
              const SizedBox(height: CampusCoreSpacing.x4),
              Card(
                key: const Key('workspace-restart-card'),
                child: Padding(
                  padding: const EdgeInsets.all(CampusCoreSpacing.x4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.workspaceRestartTitle,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: CampusCoreSpacing.x2),
                      Text(l10n.workspaceRestartBody),
                      const SizedBox(height: CampusCoreSpacing.x3),
                      FilledButton.icon(
                        key: const Key('workspace-restart'),
                        onPressed: _busy
                            ? null
                            : () => widget.repository.restartWorkspace(),
                        icon: const Icon(Icons.restart_alt),
                        label: Text(l10n.workspaceRestartAction),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: CampusCoreSpacing.x4),
              const Center(
                child: CircularProgressIndicator(key: Key('workspace-busy')),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _relocationCard(
    BuildContext context,
    AppLocalizations l10n,
    DesktopWorkspaceSnapshot data,
  ) {
    final pending = data.pendingMigration;
    return Card(
      key: const Key('workspace-relocation-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.workspaceRelocationTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(l10n.workspaceRelocationBody),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text(
              '${l10n.workspaceCurrentPath}: ${data.currentRoot}',
              key: const Key('workspace-current-path'),
            ),
            if (pending != null) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                l10n.workspacePendingCopy(pending.fromPath),
                key: const Key('workspace-pending-migration'),
              ),
              if (widget.canWrite && !data.restartRequired) ...[
                const SizedBox(height: CampusCoreSpacing.x2),
                OutlinedButton.icon(
                  key: const Key('workspace-finalize'),
                  onPressed: _busy
                      ? null
                      : () => _run(widget.repository.finalizeRelocation),
                  icon: const Icon(Icons.delete_outline),
                  label: Text(l10n.workspaceFinalizeOldCopy),
                ),
              ],
            ],
            if (widget.canWrite) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              TextField(
                key: const Key('workspace-target-path'),
                controller: _target,
                enabled: !_busy && !data.restartRequired,
                decoration: InputDecoration(
                  labelText: l10n.workspaceTargetLabel,
                  hintText: l10n.workspaceTargetHint,
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x3),
              FilledButton.icon(
                key: const Key('workspace-relocate'),
                onPressed: _busy || data.restartRequired ? null : _relocate,
                icon: const Icon(Icons.drive_file_move_outline),
                label: Text(l10n.workspaceRelocateAction),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _storageCard(
    BuildContext context,
    AppLocalizations l10n,
    DesktopWorkspaceSnapshot data,
  ) {
    final budget = data.storageBudget;
    final order = budget.prefetchOrder
        .map((priority) => _priorityLabel(l10n, priority))
        .join(' · ');
    return Card(
      key: const Key('workspace-storage-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.workspaceStorageTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(l10n.workspaceStorageBody),
            const SizedBox(height: CampusCoreSpacing.x3),
            Text(
              l10n.workspaceStorageSummary(
                _formatBytes(budget.totalBytes),
                _formatBytes(budget.budgetBytes),
              ),
              key: const Key('workspace-storage-summary'),
            ),
            const SizedBox(height: CampusCoreSpacing.x1),
            Text(
              l10n.workspaceStorageProtected(
                _formatBytes(budget.protectedBytes),
                _formatBytes(budget.reclaimableBytes),
              ),
              key: const Key('workspace-storage-protected'),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(
              '${l10n.workspacePrefetchOrder}: $order',
              key: const Key('workspace-prefetch-order'),
            ),
            if (!budget.withinBudget) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                l10n.workspaceStorageShortfall(
                  _formatBytes(budget.shortfallBytes),
                ),
                key: const Key('workspace-storage-shortfall'),
              ),
            ],
            if (widget.canWrite) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              OutlinedButton.icon(
                key: const Key('workspace-enforce-storage'),
                onPressed: _busy || data.restartRequired
                    ? null
                    : () => _run(widget.repository.enforceStorage),
                icon: const Icon(Icons.cleaning_services_outlined),
                label: Text(l10n.workspaceEnforceStorageAction),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _firstSyncCard(
    BuildContext context,
    AppLocalizations l10n,
    DesktopWorkspaceSnapshot data,
  ) {
    final progress = data.firstSyncProgress;
    return Card(
      key: const Key('workspace-first-sync-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.workspaceFirstSyncTitle,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(l10n.workspaceFirstSyncBody),
            const SizedBox(height: CampusCoreSpacing.x3),
            if (progress == null)
              Text(
                l10n.workspaceFirstSyncEmpty,
                key: const Key('workspace-first-sync-empty'),
              )
            else ...[
              Text(
                progress.completed
                    ? l10n.workspaceFirstSyncComplete
                    : l10n.workspaceFirstSyncInProgress,
                key: const Key('workspace-first-sync-progress'),
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                l10n.workspaceFirstSyncCursor(
                  progress.cursor.toString(),
                  progress.applied.toString(),
                  progress.skipped.toString(),
                ),
                key: const Key('workspace-first-sync-counts'),
              ),
              const SizedBox(height: CampusCoreSpacing.x1),
              Text(
                l10n.workspaceFirstSyncSize(
                  _formatBytes(progress.estimatedBytes),
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              Wrap(
                spacing: CampusCoreSpacing.x3,
                runSpacing: CampusCoreSpacing.x1,
                children: [
                  for (final priority in kFirstSyncPriorityOrder)
                    Text(
                      '${_priorityLabel(l10n, priority)}: '
                      '${progress.counts[priority] ?? 0}',
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _priorityLabel(AppLocalizations l10n, FirstSyncPriority priority) =>
    switch (priority) {
      FirstSyncPriority.today => l10n.workspacePriorityToday,
      FirstSyncPriority.fees => l10n.workspacePriorityFees,
      FirstSyncPriority.people => l10n.workspacePriorityPeople,
      FirstSyncPriority.history => l10n.workspacePriorityHistory,
    };

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}
