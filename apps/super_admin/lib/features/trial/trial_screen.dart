import 'dart:async';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'trial_repository.dart';

enum _ScreenStatus { loading, ready, notFound, error, denied }

const _actionLabels = <String, String>{
  'start': 'Start trial',
  'extend': 'Extend',
  'pause': 'Pause',
  'resume': 'Resume',
  'end': 'End now',
  'revoke': 'Revoke',
  'restore': 'Restore',
  'convert': 'Convert to paid',
  'schedule_purge': 'Schedule purge',
  'cancel_purge': 'Cancel purge',
  'purge': 'Purge data',
};

class _ActionInput {
  const _ActionInput({
    required this.reason,
    this.days,
    this.retentionHours,
    this.exportOffered = false,
  });

  final String reason;
  final int? days;
  final int? retentionHours;
  final bool exportOffered;
}

/// Super Admin console: one school's trial lifecycle with its audit trail.
/// The state machine decides what is allowed; the buttons only mirror it.
class TrialScreen extends StatefulWidget {
  const TrialScreen({
    super.key,
    required this.repository,
    required this.tenantId,
    this.canChange = true,
    this.now,
    this.embedded = false,
  });

  final TrialRepository repository;
  final String tenantId;
  final bool canChange;
  final DateTime Function()? now;

  /// When embedded in a tenant detail screen, the tab provides the frame and app bar.
  final bool embedded;

  @override
  State<TrialScreen> createState() => _TrialScreenState();
}

class _TrialScreenState extends State<TrialScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  TrialSummary? _trial;
  String? _errorMessage;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  DateTime _now() => (widget.now ?? DateTime.now).call().toUtc();

  Future<void> _load({bool showLoadingIndicator = true}) async {
    if (showLoadingIndicator && mounted) {
      setState(() {
        _status = _ScreenStatus.loading;
        _errorMessage = null;
      });
    }
    try {
      final summary = await widget.repository.fetch(widget.tenantId);
      if (!mounted) return;
      setState(() {
        _trial = summary;
        _status = _ScreenStatus.ready;
        _errorMessage = null;
      });
    } on TrialNotFoundException {
      if (!mounted) return;
      setState(() {
        _trial = null;
        _status = _ScreenStatus.notFound;
        _errorMessage = null;
      });
    } on TrialAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = 'Failed to load the trial. Please try again.';
      });
    }
  }

  Future<void> _act(String action) async {
    if (!widget.canChange || _busy) return;

    final input = await _promptAction(action);
    if (!mounted || input == null) return;

    setState(() => _busy = true);
    try {
      final result = await widget.repository.change(
        widget.tenantId,
        TrialChange(
          action: action,
          reason: input.reason,
          days: input.days,
          retentionHours: input.retentionHours,
          exportOffered: input.exportOffered,
          idempotencyKey:
              '${widget.tenantId}:$action:${_now().microsecondsSinceEpoch}',
        ),
      );
      if (!mounted) return;
      setState(() => _trial = result.summary);
      _showSnack(
        result.replayed
            ? 'Already applied — showing the original result.'
            : 'Trial ${_actionLabels[action]?.toLowerCase() ?? action} recorded.',
      );
      await _load(showLoadingIndicator: false);
    } on TrialConflictException catch (e) {
      if (!mounted) return;
      _showSnack(e.message);
      await _load(showLoadingIndicator: false);
    } on TrialAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } on TrialNotFoundException {
      if (!mounted) return;
      await _load(showLoadingIndicator: false);
    } catch (_) {
      if (!mounted) return;
      _showSnack('Could not change the trial.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<_ActionInput?> _promptAction(String action) async {
    final reasonController = TextEditingController();
    final daysController = TextEditingController(
      text: action == 'start' ? '14' : '7',
    );
    final retentionController = TextEditingController(text: '168');
    var exportOffered = false;
    var showError = false;

    final needsDays = action == 'start' || action == 'extend' || action == 'restore';
    final needsRetention = action == 'purge';
    final needsExport = action == 'schedule_purge';

    final result = await showDialog<_ActionInput>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: Text(_actionLabels[action] ?? action),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                  TextField(
                    controller: reasonController,
                    autofocus: true,
                    maxLength: 500,
                    decoration: const InputDecoration(
                      labelText: 'Reason (recorded in the audit trail)',
                    ),
                  ),
                  if (needsDays) ...[
                    const SizedBox(height: CampusCoreSpacing.x2),
                    TextField(
                      controller: daysController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Days',
                        helperText: 'Trial length is 10..15; extensions 1..60.',
                      ),
                    ),
                  ],
                  if (needsRetention) ...[
                    const SizedBox(height: CampusCoreSpacing.x2),
                    TextField(
                      controller: retentionController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Retention wait (hours)',
                        helperText: 'Purge is refused until this much time has passed.',
                      ),
                    ),
                  ],
                  if (needsExport)
                    CheckboxListTile(
                      value: exportOffered,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('An export was offered to the school'),
                      subtitle: const Text(
                        'Purge cannot be scheduled without it.',
                      ),
                      onChanged: (value) =>
                          setDialogState(() => exportOffered = value ?? false),
                    ),
                    if (showError)
                      Padding(
                        padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                        child: Text(
                          'A reason of at least 3 characters is required.',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final reason = reasonController.text.trim();
                    if (reason.length < 3) {
                      setDialogState(() => showError = true);
                      return;
                    }
                    Navigator.of(context).pop(
                      _ActionInput(
                        reason: reason,
                        days: needsDays ? int.tryParse(daysController.text.trim()) : null,
                        retentionHours: needsRetention
                            ? int.tryParse(retentionController.text.trim())
                            : null,
                        exportOffered: exportOffered,
                      ),
                    );
                  },
                  child: const Text('Confirm'),
                ),
              ],
            );
          },
        );
      },
    );
    // The controllers are owned by the closed dialog and released with it; disposing here
    // would fire during the exit animation while the fields still listen to them.
    return result;
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildBody();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Trial'),
        actions: [
          IconButton(
            onPressed: _busy ? null : () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    switch (_status) {
      case _ScreenStatus.loading:
        return const Center(child: CircularProgressIndicator());

      case _ScreenStatus.notFound:
        return _StateView(
          icon: Icons.timer_outlined,
          title: 'No trial yet',
          message: 'Start the trial to begin the clock for this school.',
          action: widget.canChange
              ? FilledButton.icon(
                  onPressed: _busy ? null : () => unawaited(_act('start')),
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Start trial'),
                )
              : null,
        );

      case _ScreenStatus.error:
        return _StateView(
          icon: Icons.error_outline,
          title: 'Unable to load the trial',
          message: _errorMessage ?? 'Something went wrong.',
          action: FilledButton.icon(
            onPressed: () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            label: const Text('Retry'),
          ),
        );

      case _ScreenStatus.denied:
        return _StateView(
          icon: Icons.lock_outline,
          title: 'Access denied',
          message: _errorMessage ?? 'Trial permission is required.',
          action: OutlinedButton.icon(
            onPressed: () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            label: const Text('Recheck access'),
          ),
        );

      case _ScreenStatus.ready:
        final trial = _trial;
        if (trial == null) {
          return const SizedBox.shrink();
        }
        return RefreshIndicator(
          onRefresh: () => _load(showLoadingIndicator: false),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(CampusCoreSpacing.x4),
            children: [
              _HeaderCard(trial: trial),
              const SizedBox(height: CampusCoreSpacing.x4),
              if (widget.canChange && trial.actions.isNotEmpty) ...[
                Text(
                  'Actions',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                Wrap(
                  spacing: CampusCoreSpacing.x2,
                  runSpacing: CampusCoreSpacing.x2,
                  children: [
                    for (final action in trial.actions)
                      OutlinedButton(
                        onPressed: _busy ? null : () => unawaited(_act(action)),
                        child: Text(_actionLabels[action] ?? action),
                      ),
                  ],
                ),
                const SizedBox(height: CampusCoreSpacing.x4),
              ],
              Text(
                'Audit trail',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              if (trial.events.isEmpty)
                Text(
                  'No events recorded yet.',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
              for (final event in trial.events.reversed) ...[
                _EventTile(event: event),
                const SizedBox(height: CampusCoreSpacing.x1),
              ],
            ],
          ),
        );
    }
  }
}

class _HeaderCard extends StatelessWidget {
  const _HeaderCard({required this.trial});

  final TrialSummary trial;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = switch (trial.state) {
      TrialState.active => theme.colorScheme.primaryContainer,
      TrialState.expiring || TrialState.grace => theme.colorScheme.tertiaryContainer,
      TrialState.converted => theme.colorScheme.secondaryContainer,
      _ => theme.colorScheme.surfaceContainerHighest,
    };

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    trial.countdownLabel,
                    style: theme.textTheme.headlineSmall,
                  ),
                ),
                Chip(
                  label: Text(_stateLabel(trial.state)),
                  side: BorderSide.none,
                  backgroundColor: accent,
                  labelStyle: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(
              'Access: ${_modeLabel(trial.mode)}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (trial.state != TrialState.invited) ...[
              const SizedBox(height: CampusCoreSpacing.x1),
              Text('Ends ${_formatDate(trial.endsAt)}'),
            ],
            if (trial.graceEndsAt != null && trial.state != TrialState.converted)
              Text(
                'Grace ends ${_formatDate(trial.graceEndsAt!)} '
                '(${trial.graceDays} days)',
              ),
            if (trial.pausedAt != null)
              Text('Paused since ${_formatDate(trial.pausedAt!)}'),
            if (trial.purgeScheduledAt != null)
              Text(
                'Purge scheduled ${_formatDate(trial.purgeScheduledAt!)}',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            if (trial.isTerminal)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  'This is history: no further action is possible.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EventTile extends StatelessWidget {
  const _EventTile({required this.event});

  final TrialEvent event;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest,
      child: ListTile(
        dense: true,
        title: Text(
          '${_actionLabels[event.action] ?? event.action} · '
          '${_stateLabel(event.from)} → ${_stateLabel(event.to)}',
        ),
        subtitle: Text(
          '${event.reason}\n${_formatDate(event.at)} · ${event.actor}',
        ),
        isThreeLine: true,
      ),
    );
  }
}

class _StateView extends StatelessWidget {
  const _StateView({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.primary),
            const SizedBox(height: CampusCoreSpacing.x4),
            Text(title, style: theme.textTheme.titleLarge),
            const SizedBox(height: CampusCoreSpacing.x2),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: CampusCoreSpacing.x4),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

String _stateLabel(TrialState state) {
  switch (state) {
    case TrialState.purgeScheduled:
      return 'purge scheduled';
    default:
      return state.name;
  }
}

String _modeLabel(TrialMode mode) {
  switch (mode) {
    case TrialMode.readWrite:
      return 'read and write';
    case TrialMode.readOnly:
      return 'read only (data stays exportable)';
    case TrialMode.noAccess:
      return 'no access';
  }
}

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _formatDate(DateTime value) {
  final utc = value.toUtc();
  final day = utc.day.toString().padLeft(2, '0');
  final hour = utc.hour.toString().padLeft(2, '0');
  final minute = utc.minute.toString().padLeft(2, '0');
  return '$day ${_months[utc.month - 1]} ${utc.year}, $hour:$minute UTC';
}
