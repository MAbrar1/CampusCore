import 'dart:async';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'workspace_models.dart';
import 'workspace_prefetch.dart';
import 'workspace_relocation.dart';
import 'workspace_repository.dart';

/// SLC-002 desktop workspace screen: DW-04 resumable role-aware sign-in and
/// download plan, DW-05 local storage budget and prefetch policy, and DW-14
/// verified workspace relocation. Server calls are read/manage gated; the
/// storage budget stays on the device and works offline.
class DesktopWorkspaceScreen extends StatefulWidget {
  const DesktopWorkspaceScreen({
    super.key,
    required this.repository,
    required this.prefetchStore,
    this.relocationService,
    this.deviceId = '',
    this.workspaceId = 'workspace',
    this.workspaceRoot = '',
    this.roleKey = 'general',
    this.canRead = true,
    this.canManage = false,
    this.prefetchItems = const <PrefetchItem>[],
  });

  final DesktopWorkspaceRepository repository;
  final PrefetchBudgetStore prefetchStore;
  final WorkspaceRelocationService? relocationService;
  final String deviceId;
  final String workspaceId;
  final String workspaceRoot;
  final String roleKey;
  final bool canRead;
  final bool canManage;
  final List<PrefetchItem> prefetchItems;

  @override
  State<DesktopWorkspaceScreen> createState() => _DesktopWorkspaceScreenState();
}

class _DesktopWorkspaceScreenState extends State<DesktopWorkspaceScreen> {
  final TextEditingController _budgetController = TextEditingController();
  final TextEditingController _targetController = TextEditingController();
  WorkspaceSignInSession? _session;
  List<WorkspaceRelocationReport> _reports = const <WorkspaceRelocationReport>[];
  PrefetchSettings _settings = const PrefetchSettings();
  DesktopWorkspaceException? _loadError;
  String? _notice;
  String? _errorText;
  String? _relocationMessage;
  bool _loading = true;
  bool _busy = false;
  bool _offline = false;
  bool _relocating = false;

  AppLocalizations get _l10n => AppLocalizations.of(context);

  @override
  void initState() {
    super.initState();
    _settings = widget.prefetchStore.read();
    _budgetController.text = '${(_settings.budgetBytes / (1024 * 1024)).round()}';
    if (widget.canRead) {
      unawaited(_load());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _budgetController.dispose();
    _targetController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!widget.canRead) return;
    setState(() {
      _loading = _session == null;
      _loadError = null;
      _errorText = null;
    });
    if (widget.deviceId.trim().isEmpty) {
      setState(() {
        _loading = false;
        _session = null;
        _offline = false;
      });
      return;
    }
    try {
      WorkspaceSignInSession? session;
      try {
        session = await widget.repository.getSignIn(widget.deviceId.trim());
      } on DesktopWorkspaceException catch (error) {
        if (!error.isNotFound) rethrow;
      }
      List<WorkspaceRelocationReport> reports = const <WorkspaceRelocationReport>[];
      try {
        reports = await widget.repository.listRelocations();
      } on DesktopWorkspaceException catch (error) {
        if (!error.isNotFound) {
          if (!error.isOffline) rethrow;
        }
      }
      if (!mounted) return;
      setState(() {
        _session = session;
        _reports = reports;
        _loading = false;
        _loadError = null;
        _offline = false;
      });
    } on DesktopWorkspaceException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error;
        _offline = error.isOffline;
      });
    }
  }

  Future<void> _startOrResume() async {
    if (_busy || !widget.canManage || widget.deviceId.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _errorText = null;
      _notice = null;
    });
    try {
      final result = await widget.repository.startSignIn(widget.deviceId.trim());
      if (!mounted) return;
      setState(() {
        _session = result.session;
        _busy = false;
        _loadError = null;
        _offline = false;
        _notice = _l10n.workspaceResumed;
      });
    } on DesktopWorkspaceException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _offline = error.isOffline;
        _errorText = error.isOffline
            ? _l10n.workspaceOfflineBody
            : _l10n.workspaceErrorBody;
      });
    }
  }

  void _saveBudget() {
    final mb = int.tryParse(_budgetController.text.trim());
    if (mb == null || mb <= 0) {
      setState(() {
        _errorText = _l10n.workspaceBudgetInvalid;
        _notice = null;
      });
      return;
    }
    final stored = widget.prefetchStore.writeBudget(mb * 1024 * 1024);
    setState(() {
      _settings = PrefetchSettings(
        budgetBytes: stored,
        usage: _settings.usage,
      );
      _budgetController.text = '${(stored / (1024 * 1024)).round()}';
      _errorText = null;
      _notice = _l10n.workspaceBudgetSaved;
    });
  }

  Future<void> _runRelocation() async {
    if (_relocating || !widget.canManage) return;
    final service = widget.relocationService;
    if (service == null) return;
    final target = _targetController.text.trim();
    if (widget.workspaceRoot.trim().isEmpty || target.isEmpty) {
      setState(() {
        _errorText = _l10n.workspaceTargetMissing;
        _relocationMessage = null;
      });
      return;
    }
    setState(() {
      _relocating = true;
      _errorText = null;
      _relocationMessage = null;
      _notice = null;
    });
    try {
      final result = await service.relocate(
        sourceRoot: widget.workspaceRoot.trim(),
        targetRoot: target,
      );
      var message = _l10n.workspaceRelocationDone;
      try {
        await widget.repository.recordRelocation(
          operationId: 'reloc-${DateTime.now().toUtc().microsecondsSinceEpoch}',
          workspaceId: widget.workspaceId,
          deviceId: widget.deviceId.trim(),
          manifestSha256: result.manifestSha256,
          state: 'switched',
          note: '',
        );
      } on DesktopWorkspaceException catch (error) {
        if (error.isOffline || error.isDenied) {
          message = _l10n.workspaceRelocationReportOffline;
        }
      }
      if (!mounted) return;
      setState(() {
        _relocating = false;
        _relocationMessage = message;
      });
      unawaited(_load());
    } on WorkspaceRelocationException catch (error) {
      if (!mounted) return;
      setState(() {
        _relocating = false;
        _errorText = error.code == 'target_not_empty' || error.code == 'same_folder'
            ? _l10n.workspaceTargetMissing
            : _l10n.workspaceRelocationFailed;
      });
    }
  }

  String _stageLabel(String key) {
    final l10n = _l10n;
    return switch (key) {
      'today_classes' => l10n.workspaceStageTodayClasses,
      'people' => l10n.workspaceStagePeople,
      'fees' => l10n.workspaceStageFees,
      'history' => l10n.workspaceStageHistory,
      _ => key,
    };
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  String _reportLabel(WorkspaceRelocationReport report) =>
      report.state == 'switched'
      ? _l10n.workspaceReportSwitched
      : _l10n.workspaceReportRolledBack;

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    if (!widget.canRead) {
      return CampusCoreEmptyState(
        key: const Key('workspace-denied'),
        icon: Icons.lock_outline,
        title: l10n.workspaceDenied,
        description: l10n.workspaceTitle,
      );
    }
    if (_loading && _session == null) {
      return const Center(
        child: CircularProgressIndicator(key: Key('workspace-loading')),
      );
    }
    if (_loadError != null && _session == null) {
      if (_loadError!.isDenied) {
        return CampusCoreEmptyState(
          key: const Key('workspace-denied'),
          icon: Icons.lock_outline,
          title: l10n.workspaceDenied,
          description: l10n.workspaceTitle,
        );
      }
      if (_offline) {
        return CampusCoreEmptyState(
          key: const Key('workspace-offline-empty'),
          icon: Icons.cloud_off_outlined,
          title: l10n.workspaceOfflineTitle,
          description: l10n.workspaceOfflineBody,
          action: OutlinedButton(
            key: const Key('workspace-retry'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: _busy ? null : _load,
            child: Text(l10n.workspaceRetry),
          ),
        );
      }
      return CampusCoreEmptyState(
        key: const Key('workspace-error'),
        icon: Icons.error_outline,
        title: l10n.workspaceErrorTitle,
        description: l10n.workspaceErrorBody,
        action: OutlinedButton(
          key: const Key('workspace-retry'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: _busy ? null : _load,
          child: Text(l10n.workspaceRetry),
        ),
      );
    }
    final session = _session;
    final plan = PrefetchPlanner.plan(
      roleKey: widget.roleKey,
      budgetBytes: _settings.budgetBytes,
      items: widget.prefetchItems,
      usage: _settings.usage,
    );
    return ListView(
      key: const Key('workspace-screen'),
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        Text(l10n.workspaceTitle, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(l10n.workspaceSubtitle),
        if (!widget.canManage) ...<Widget>[
          const SizedBox(height: 8),
          Text(l10n.workspaceReadOnly, key: const Key('workspace-readonly')),
        ],
        if (_offline) ...<Widget>[
          const SizedBox(height: 8),
          Text(l10n.workspaceOfflineBody, key: const Key('workspace-offline-banner')),
        ],
        if (_notice != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(_notice!, key: const Key('workspace-notice')),
        ],
        if (_errorText != null) ...<Widget>[
          const SizedBox(height: 8),
          Text(
            _errorText!,
            key: const Key('workspace-error-banner'),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(l10n.workspaceSignInTitle, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (session == null)
                  Text(l10n.workspaceNoSession, key: const Key('workspace-empty'))
                else ...<Widget>[
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: <Widget>[
                      Text('${l10n.workspaceRole}: ${session.roleKey}'),
                      Text(
                        '${l10n.workspaceStageProgress}: ${session.stageIndex}/${session.stages.length}',
                      ),
                      Text(
                        '${l10n.workspaceProgress}: ${_formatBytes(session.bytesDone)} / ${_formatBytes(session.bytesTotal)}',
                      ),
                      Text(
                        session.isComplete
                            ? l10n.workspaceCompleted
                            : l10n.workspaceActive,
                        key: const Key('workspace-status'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: session.bytesTotal <= 0
                        ? (session.isComplete ? 1 : 0)
                        : (session.bytesDone / session.bytesTotal).clamp(0, 1),
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < session.stages.length; i++)
                    ListTile(
                      dense: true,
                      leading: Icon(
                        i < session.stageIndex
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(_stageLabel(session.stages[i].key)),
                      subtitle: Text(
                        '${l10n.workspaceEstimated}: ${_formatBytes(session.stages[i].estimatedBytes)}',
                      ),
                    ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    if (widget.canManage && widget.deviceId.trim().isNotEmpty)
                      FilledButton(
                        key: const Key('workspace-start-resume'),
                        style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
                        onPressed: _busy ? null : _startOrResume,
                        child: Text(
                          session == null
                              ? l10n.workspaceStart
                              : l10n.workspaceResume,
                        ),
                      ),
                    OutlinedButton(
                      key: const Key('workspace-refresh'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
                      onPressed: _busy ? null : _load,
                      child: Text(l10n.workspaceRefresh),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(l10n.workspaceBudgetTitle, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(l10n.workspaceBudgetBody),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('workspace-budget-field'),
                        controller: _budgetController,
                        enabled: widget.canManage,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: l10n.workspaceBudgetField,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('workspace-budget-save'),
                      style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
                      onPressed: widget.canManage ? _saveBudget : null,
                      child: Text(l10n.workspaceBudgetSave),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${l10n.workspaceBudgetUsed}: ${_formatBytes(plan.usedBytes)} / ${_formatBytes(plan.budgetBytes)}',
                  key: const Key('workspace-budget-used'),
                ),
                if (plan.overBudget)
                  Text(
                    l10n.workspaceBudgetOver,
                    key: const Key('workspace-budget-over'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                Text(
                  '${l10n.workspaceBudgetProtected}: ${_formatBytes(plan.protectedBytes)}',
                ),
                if (widget.prefetchItems.isEmpty)
                  Text(l10n.workspaceNoItems, key: const Key('workspace-no-items'))
                else ...<Widget>[
                  Text(
                    '${l10n.workspacePrefetchOrder}: ${plan.prefetchOrder.join(', ')}',
                    key: const Key('workspace-prefetch-order'),
                  ),
                  if (plan.evictIds.isNotEmpty)
                    Text(
                      '${l10n.workspaceEvictCandidates}: ${plan.evictIds.join(', ')}',
                      key: const Key('workspace-evict-candidates'),
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(l10n.workspaceRelocationTitle, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(l10n.workspaceRelocationBody),
                const SizedBox(height: 8),
                if (widget.relocationService == null)
                  Text(
                    l10n.workspaceRelocationUnavailable,
                    key: const Key('workspace-relocation-unavailable'),
                  )
                else ...<Widget>[
                  TextField(
                    key: const Key('workspace-target-field'),
                    controller: _targetController,
                    enabled: widget.canManage,
                    decoration: InputDecoration(
                      labelText: l10n.workspaceTargetFolder,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: const Key('workspace-relocate'),
                    style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
                    onPressed: widget.canManage && !_relocating
                        ? _runRelocation
                        : null,
                    child: Text(l10n.workspaceRelocationRun),
                  ),
                ],
                if (_relocating)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(key: Key('workspace-relocating')),
                  ),
                if (_relocationMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _relocationMessage!,
                      key: const Key('workspace-relocation-result'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(l10n.workspaceReportsTitle, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 4),
                if (_reports.isEmpty)
                  Text(l10n.workspaceReportsEmpty, key: const Key('workspace-reports-empty'))
                else
                  for (final report in _reports)
                    ListTile(
                      dense: true,
                      title: Text(_reportLabel(report)),
                      subtitle: Text(
                        '${report.manifestSha256.length > 12 ? report.manifestSha256.substring(0, 12) : report.manifestSha256} · ${report.note}',
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
