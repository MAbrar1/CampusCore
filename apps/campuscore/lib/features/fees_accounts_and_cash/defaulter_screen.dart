import 'dart:async';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import '../fees/fees_models.dart';
import 'defaulter_models.dart';
import 'defaulter_repository.dart';

/// C-09: family-wise fee ageing with a dignity-safe reminder ladder and
/// promise-to-pay follow-up. Read access shows the ageing and history; manage
/// access adds stage, call/meeting and promise actions. T1 offline changes are
/// queued and replayed with the same operation id.
class DefaulterScreen extends StatefulWidget {
  const DefaulterScreen({
    super.key,
    required this.repository,
    this.canManage = false,
  });

  final DefaulterRepository repository;
  final bool canManage;

  @override
  State<DefaulterScreen> createState() => _DefaulterScreenState();
}

class _DefaulterScreenState extends State<DefaulterScreen> {
  DefaulterOverview? _overview;
  DefaulterRepositoryException? _loadError;
  DefaulterRepositoryException? _actionError;
  String? _notice;
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  int _queued = 0;
  int _operationCounter = 0;

  AppLocalizations get _l10n => AppLocalizations.of(context);

  @override
  void initState() {
    super.initState();
    _queued = widget.repository.queuedCount;
    unawaited(_load());
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = _overview == null;
        _loadError = null;
      });
    }
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _loading = false;
        _loadError = null;
        _cached = widget.repository.servedFromCache;
        _queued = widget.repository.queuedCount;
      });
    } on DefaulterRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error;
        _queued = widget.repository.queuedCount;
      });
    }
  }

  String _nextOperationId(String kind) {
    _operationCounter += 1;
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    return 'defaulter-$kind-$stamp-$_operationCounter';
  }

  Future<void> _runCommand(
    Future<DefaulterCommandResult> Function() command, {
    required String success,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _notice = null;
    });
    try {
      final result = await command();
      if (!mounted) return;
      setState(() {
        _notice = result.queued ? _l10n.defaulterQueuedNotice : success;
      });
      await _load(silent: true);
    } on DefaulterRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _actionError = error);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _queued = widget.repository.queuedCount;
          _cached = widget.repository.servedFromCache;
        });
      }
    }
  }

  Future<void> _flush() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _notice = null;
    });
    try {
      final result = await widget.repository.flushQueued();
      if (!mounted) return;
      setState(() {
        _notice = result.queued
            ? _l10n.defaulterQueuedNotice
            : _l10n.defaulterFlushDone;
      });
      await _load(silent: true);
    } on DefaulterRepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _actionError = error);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _queued = widget.repository.queuedCount;
          _cached = widget.repository.servedFromCache;
        });
      }
    }
  }

  String _stageLabel(String stage) {
    final l10n = _l10n;
    return switch (stage) {
      'reminder' => l10n.defaulterStageReminder,
      'call' => l10n.defaulterStageCall,
      'meeting' => l10n.defaulterStageMeeting,
      _ => l10n.defaulterStageNone,
    };
  }

  String _bucketLabel(String bucket) {
    final l10n = _l10n;
    return switch (bucket) {
      '1_7' => l10n.defaulterBucket1to7,
      '8_30' => l10n.defaulterBucket8to30,
      '31_60' => l10n.defaulterBucket31to60,
      '61_plus' => l10n.defaulterBucket61plus,
      _ => l10n.defaulterBucketCurrent,
    };
  }

  String _promiseStateLabel(String state) {
    final l10n = _l10n;
    return switch (state) {
      'kept' => l10n.defaulterPromiseKept,
      'broken' => l10n.defaulterPromiseBroken,
      'cancelled' => l10n.defaulterPromiseCancelled,
      _ => l10n.defaulterPromiseOpen,
    };
  }

  String _actionLabel(String stage) {
    final l10n = _l10n;
    return switch (stage) {
      'reminder' => l10n.defaulterActionReminder,
      'call' => l10n.defaulterActionCall,
      'meeting' => l10n.defaulterActionMeeting,
      _ => l10n.defaulterStageNone,
    };
  }

  String _defaultStageMessage(String stage) {
    final l10n = _l10n;
    return switch (stage) {
      'call' => l10n.defaulterDefaultMessageCall,
      'meeting' => l10n.defaulterDefaultMessageMeeting,
      _ => l10n.defaulterDefaultMessageReminder,
    };
  }

  CampusCoreTone _bucketTone(String bucket) => switch (bucket) {
    '61_plus' => CampusCoreTone.danger,
    '31_60' => CampusCoreTone.warning,
    '8_30' => CampusCoreTone.info,
    '1_7' => CampusCoreTone.neutral,
    _ => CampusCoreTone.success,
  };

  bool _isPermissionError(DefaulterRepositoryException error) =>
      const <String>{
        'permission_denied',
        'permission_missing',
        'branch_scope',
        'tenant_scope',
        'forbidden',
        'unauthorized',
      }.contains(error.code);

  String _errorText(DefaulterRepositoryException error) {
    final l10n = _l10n;
    if (_isPermissionError(error)) return l10n.defaulterErrorPermission;
    if (error.isOffline) return l10n.defaulterErrorOffline;
    if (error.code == 'not_found') return l10n.defaulterErrorNotFound;
    if (error.isRuleConflict) return l10n.defaulterErrorConflict;
    return l10n.defaulterErrorGeneric;
  }

  Future<void> _recordStage(DefaulterStudent student, String stage) async {
    final l10n = _l10n;
    final messageController = TextEditingController(
      text: _defaultStageMessage(stage),
    );
    String? validation;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          key: const Key('defaulter-stage-dialog'),
          title: Text(l10n.defaulterRecordStageTitle(_stageLabel(stage))),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(l10n.defaulterStageToneHint),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('defaulter-stage-message'),
                  controller: messageController,
                  maxLines: 4,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: l10n.defaulterStageMessageLabel,
                    errorText: validation,
                  ),
                ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.actionCancel),
            ),
            FilledButton(
              key: const Key('defaulter-stage-save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(44, 44),
              ),
              onPressed: () {
                final message = messageController.text.trim();
                if (message.isEmpty) {
                  setDialogState(() => validation = l10n.defaulterStageMessageRequired);
                  return;
                }
                Navigator.of(dialogContext).pop(message);
              },
              child: Text(l10n.actionConfirm),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _runCommand(
      () => widget.repository.recordStage(
        operationId: _nextOperationId('stage'),
        studentId: student.studentId,
        stage: stage,
        message: result,
      ),
      success: l10n.defaulterSavedStage(_stageLabel(stage)),
    );
  }

  Future<void> _createPromise(DefaulterStudent student, String currency) async {
    final l10n = _l10n;
    final amountController = TextEditingController(
      text: (student.amountMinor / 100).toStringAsFixed(2),
    );
    final due = DateTime.now().toUtc().add(const Duration(days: 7));
    final dateController = TextEditingController(
      text:
          '${due.year.toString().padLeft(4, '0')}-${due.month.toString().padLeft(2, '0')}-${due.day.toString().padLeft(2, '0')}',
    );
    final noteController = TextEditingController();
    String? validation;
    final result = await showDialog<_PromiseDraft>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          key: const Key('defaulter-promise-dialog'),
          title: Text(l10n.defaulterCreatePromise),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextField(
                    key: const Key('defaulter-promise-amount'),
                    controller: amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: l10n.defaulterPromiseAmountLabel,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('defaulter-promise-date'),
                    controller: dateController,
                    decoration: InputDecoration(
                      labelText: l10n.defaulterPromiseDateLabel,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('defaulter-promise-note'),
                    controller: noteController,
                    maxLines: 2,
                    maxLength: 240,
                    decoration: InputDecoration(
                      labelText: l10n.defaulterPromiseNoteLabel,
                    ),
                  ),
                  if (validation != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        validation!,
                        key: const Key('defaulter-promise-validation'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.actionCancel),
            ),
            FilledButton(
              key: const Key('defaulter-promise-save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(44, 44),
              ),
              onPressed: () {
                final amount = _parseMinor(amountController.text);
                if (amount == null) {
                  setDialogState(
                    () => validation = l10n.defaulterPromiseInvalidAmount,
                  );
                  return;
                }
                final date = dateController.text.trim();
                if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
                  setDialogState(
                    () => validation = l10n.defaulterPromiseInvalidDate,
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(
                  _PromiseDraft(
                    amountMinor: amount,
                    promisedOn: date,
                    note: noteController.text.trim(),
                  ),
                );
              },
              child: Text(l10n.actionSave),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _runCommand(
      () => widget.repository.createPromise(
        operationId: _nextOperationId('promise'),
        studentId: student.studentId,
        amountMinor: result.amountMinor,
        currency: currency,
        promisedOn: result.promisedOn,
        note: result.note,
      ),
      success: l10n.defaulterSavedPromise,
    );
  }

  Future<void> _decidePromise(DefaulterPromise promise, String decision) async {
    final l10n = _l10n;
    final noteController = TextEditingController();
    String? validation;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          key: const Key('defaulter-decision-dialog'),
          title: Text(
            l10n.defaulterDecisionTitle(_promiseStateLabel(decision)),
          ),
          content: SizedBox(
            width: 420,
            child: TextField(
              key: const Key('defaulter-decision-note'),
              controller: noteController,
              maxLines: 3,
              maxLength: 240,
              decoration: InputDecoration(
                labelText: l10n.defaulterDecisionNoteLabel,
                errorText: validation,
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n.actionCancel),
            ),
            FilledButton(
              key: const Key('defaulter-decision-save'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(44, 44),
              ),
              onPressed: () {
                final note = noteController.text.trim();
                if (decision == 'broken' && note.isEmpty) {
                  setDialogState(
                    () => validation = l10n.defaulterPromiseNoteRequired,
                  );
                  return;
                }
                Navigator.of(dialogContext).pop(note);
              },
              child: Text(l10n.actionConfirm),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _runCommand(
      () => widget.repository.decidePromise(
        operationId: _nextOperationId('promise-decision'),
        promiseId: promise.promiseId,
        decision: decision,
        note: result,
      ),
      success: l10n.defaulterSavedDecision(_promiseStateLabel(decision)),
    );
  }

  int? _parseMinor(String raw) {
    final cleaned = raw.replaceAll(',', '').trim();
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(cleaned)) return null;
    final parts = cleaned.split('.');
    final major = int.tryParse(parts[0]);
    if (major == null) return null;
    final fraction = parts.length > 1 ? parts[1].padRight(2, '0') : '00';
    final minor = int.tryParse(fraction);
    if (minor == null) return null;
    final total = major * 100 + minor;
    return total > 0 ? total : null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    if (_loading && _overview == null) {
      return const Center(
        child: CircularProgressIndicator(key: Key('defaulter-loading')),
      );
    }
    if (_loadError != null && _overview == null) {
      final error = _loadError!;
      if (_isPermissionError(error)) {
        return CampusCoreEmptyState(
          key: const Key('defaulter-denied'),
          icon: Icons.lock_outline,
          title: l10n.defaulterErrorPermission,
          description: l10n.defaulterTitle,
        );
      }
      if (error.isOffline) {
        return CampusCoreEmptyState(
          key: const Key('defaulter-offline-empty'),
          icon: Icons.cloud_off_outlined,
          title: l10n.defaulterErrorTitle,
          description: l10n.defaulterErrorOffline,
          action: OutlinedButton(
            key: const Key('defaulter-retry'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
            onPressed: _busy ? null : _load,
            child: Text(l10n.actionRetry),
          ),
        );
      }
      return CampusCoreEmptyState(
        key: const Key('defaulter-error'),
        icon: Icons.error_outline,
        title: l10n.defaulterErrorTitle,
        description: _errorText(error),
        action: OutlinedButton(
          key: const Key('defaulter-retry'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
          onPressed: _busy ? null : _load,
          child: Text(l10n.actionRetry),
        ),
      );
    }
    final overview = _overview!;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: <Widget>[
        CampusCorePageHeader(
          title: l10n.defaulterTitle,
          subtitle: l10n.defaulterSubtitle,
          actions: <Widget>[
            OutlinedButton.icon(
              key: const Key('defaulter-refresh'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(44, 44),
              ),
              onPressed: _busy ? null : () => _load(silent: true),
              icon: const Icon(Icons.refresh),
              label: Text(l10n.defaulterRefresh),
            ),
          ],
        ),
        if (_loading) const LinearProgressIndicator(),
        if (_cached)
          _banner(
            'defaulter-cached',
            l10n.defaulterOfflineBanner,
            icon: Icons.cloud_off_outlined,
          ),
        if (!widget.canManage)
          _banner(
            'defaulter-read-only',
            l10n.defaulterReadOnly,
            icon: Icons.visibility_outlined,
          ),
        if (_queued > 0)
          _banner(
            'defaulter-queued',
            l10n.defaulterQueuedBanner(_queued),
            icon: Icons.sync_outlined,
            action: OutlinedButton(
              key: const Key('defaulter-flush'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(44, 44)),
              onPressed: _busy ? null : _flush,
              child: Text(l10n.defaulterFlush),
            ),
          ),
        if (_notice != null)
          _banner('defaulter-notice', _notice!, icon: Icons.check_circle_outline),
        if (_actionError != null)
          _banner(
            'defaulter-action-error',
            _errorText(_actionError!),
            icon: Icons.error_outline,
            error: true,
          ),
        if (_loadError != null && overview.families.isNotEmpty)
          _banner(
            'defaulter-refresh-error',
            _errorText(_loadError!),
            icon: Icons.error_outline,
            error: true,
          ),
        if (overview.families.isEmpty)
          CampusCoreEmptyState(
            key: const Key('defaulter-empty'),
            icon: Icons.receipt_long_outlined,
            title: l10n.defaulterEmptyTitle,
            description: l10n.defaulterEmptyBody,
          )
        else ...<Widget>[
          Text(
            l10n.defaulterSummary(
              overview.families.length,
              overview.openTaskCount,
            ),
            key: const Key('defaulter-summary'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 8),
          for (final family in overview.families) _familyCard(family),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _banner(
    String keyName,
    String text, {
    IconData? icon,
    bool error = false,
    Widget? action,
  }) {
    final theme = Theme.of(context);
    final foreground = error ? theme.colorScheme.error : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        key: Key(keyName),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(icon, size: 20, color: foreground),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  text,
                  style: theme.textTheme.bodyMedium?.copyWith(color: foreground),
                ),
              ),
              if (action != null) ...<Widget>[const SizedBox(width: 8), action],
            ],
          ),
        ),
      ),
    );
  }

  Widget _familyCard(DefaulterFamily family) {
    final l10n = _l10n;
    final theme = Theme.of(context);
    final guardian = family.guardianName.isNotEmpty
        ? family.guardianName
        : l10n.defaulterFamilyFallback;
    return Card(
      key: Key('defaulter-family-${family.familyId}'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(
                  _bidi(guardian),
                  style: theme.textTheme.titleMedium,
                ),
                CampusCoreStatusPill(
                  label: _bucketLabel(family.ageingBucket),
                  tone: _bucketTone(family.ageingBucket),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${l10n.defaulterTotalLabel}: ${_bidi(formatMinor(family.totalOutstandingMinor, currency: family.currency))}',
              style: theme.textTheme.titleSmall,
            ),
            if (family.oldestDueOn.isNotEmpty)
              Text(l10n.defaulterOldestDue(_bidi(family.oldestDueOn))),
            if (family.callTasks.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                l10n.defaulterCallTasksTitle,
                style: theme.textTheme.labelLarge,
              ),
              for (final task in family.callTasks)
                Padding(
                  key: Key('defaulter-task-${task.taskId}'),
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.phone_callback_outlined,
                        size: 18,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _bidi(
                            l10n.defaulterCallTaskItem(
                              _stageLabel(task.stage),
                              task.studentName,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const Divider(height: 20),
            for (var i = 0; i < family.students.length; i++) ...<Widget>[
              if (i > 0) const Divider(height: 16),
              _studentRow(family, family.students[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _studentRow(DefaulterFamily family, DefaulterStudent student) {
    final l10n = _l10n;
    final theme = Theme.of(context);
    final promise = student.openPromise;
    final label = student.classLabel.isEmpty
        ? student.studentName
        : '${student.studentName} · ${student.classLabel}';
    return Container(
      key: Key('defaulter-student-${student.studentId}'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            _bidi(label),
            style: theme.textTheme.bodyLarge?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${_bidi(formatMinor(student.amountMinor, currency: family.currency))} · '
            '${l10n.defaulterDaysOverdue(student.daysOverdue)} · '
            '${_bucketLabel(student.ageingBucket)}',
          ),
          if (student.currentStage.isNotEmpty)
            Text(
              l10n.defaulterCurrentStage(_stageLabel(student.currentStage)),
            ),
          if (promise != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              l10n.defaulterPromiseLabel(
                _bidi(
                  formatMinor(promise.amountMinor, currency: promise.currency),
                ),
                _bidi(promise.promisedOn),
              ),
              key: Key('defaulter-open-promise-${student.studentId}'),
            ),
            Text(_promiseStateLabel(promise.state)),
            if (promise.note.isNotEmpty) Text(_bidi(promise.note)),
            if (widget.canManage) ...<Widget>[
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: <Widget>[
                  OutlinedButton(
                    key: Key('defaulter-promise-kept-${student.studentId}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: _busy
                        ? null
                        : () => _decidePromise(promise, 'kept'),
                    child: Text(l10n.defaulterMarkKept),
                  ),
                  OutlinedButton(
                    key: Key('defaulter-promise-broken-${student.studentId}'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: _busy
                        ? null
                        : () => _decidePromise(promise, 'broken'),
                    child: Text(l10n.defaulterMarkBroken),
                  ),
                  TextButton(
                    key: Key('defaulter-promise-cancel-${student.studentId}'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: _busy
                        ? null
                        : () => _decidePromise(promise, 'cancelled'),
                    child: Text(l10n.defaulterCancelPromise),
                  ),
                ],
              ),
            ],
          ] else ...<Widget>[
            if (student.nextStage.isNotEmpty)
              Text(
                l10n.defaulterNextStage(_stageLabel(student.nextStage)),
                key: Key('defaulter-next-stage-${student.studentId}'),
              ),
            if (widget.canManage) ...<Widget>[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: <Widget>[
                  if (student.nextStage.isNotEmpty)
                    FilledButton(
                      key: Key('defaulter-stage-${student.studentId}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(44, 44),
                      ),
                      onPressed: _busy
                          ? null
                          : () => _recordStage(student, student.nextStage),
                      child: Text(_actionLabel(student.nextStage)),
                    ),
                  if (student.amountMinor > 0 && student.daysOverdue > 0)
                    OutlinedButton(
                      key: Key('defaulter-promise-${student.studentId}'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(44, 44),
                      ),
                      onPressed: _busy
                          ? null
                          : () => _createPromise(student, family.currency),
                      child: Text(l10n.defaulterCreatePromise),
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }

  String _bidi(String value) => '\u2066$value\u2069';
}

class _PromiseDraft {
  const _PromiseDraft({
    required this.amountMinor,
    required this.promisedOn,
    required this.note,
  });

  final int amountMinor;
  final String promisedOn;
  final String note;
}
