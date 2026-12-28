import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'setup_readiness_models.dart';
import 'setup_readiness_repository.dart';

/// Guided setup readiness meter screen (T-19).
///
/// States: loading, empty, error with retry, permission denied, read-only,
/// offline saved snapshot, conflict and complete. T1: step changes queue
/// offline with a stable operation id and replay in order with the same id.
class SetupReadinessScreen extends StatefulWidget {
  const SetupReadinessScreen({
    super.key,
    required this.repository,
    this.canRead = true,
    this.canWrite = false,
  });

  final SetupReadinessRepository repository;
  final bool canRead;
  final bool canWrite;

  @override
  State<SetupReadinessScreen> createState() => _SetupReadinessScreenState();
}

class _SetupReadinessScreenState extends State<SetupReadinessScreen> {
  final Map<String, TextEditingController> _controls =
      <String, TextEditingController>{};
  final Map<String, String> _ops = <String, String>{};
  int _opSeq = 0;

  SetupMeter? _meter;
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  SetupReadinessRepositoryException? _error;
  SetupReadinessRepositoryException? _actionError;
  bool _conflict = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in _controls.values) {
      controller.dispose();
    }
    super.dispose();
  }

  AppLocalizations get _l10n => AppLocalizations.of(context);

  String _ltr(Object? value) {
    final text = '${value ?? ''}';
    if (text.isEmpty || Directionality.of(context) != TextDirection.rtl) {
      return text;
    }
    return '\u2066$text\u2069';
  }

  String _auto(Object? value) {
    final text = '${value ?? ''}';
    if (text.isEmpty || Directionality.of(context) != TextDirection.rtl) {
      return text;
    }
    return '\u2068$text\u2069';
  }

  String _stepLabel(String kind) {
    final label = switch (kind.trim()) {
      'campus' => _l10n.setupStepCampus,
      'classes' => _l10n.setupStepClasses,
      'subjects' => _l10n.setupStepSubjects,
      'teachers' => _l10n.setupStepTeachers,
      'fee_plans' => _l10n.setupStepFeePlans,
      'students' => _l10n.setupStepStudents,
      'id_cards' => _l10n.setupStepIDCards,
      'attendance' => _l10n.setupStepAttendance,
      'communication' => _l10n.setupStepCommunication,
      _ => null,
    };
    return label ?? _ltr(kind);
  }

  String _stepsText(List<String> kinds) {
    final separator = Localizations.maybeLocaleOf(context)?.languageCode == 'ur'
        ? '، '
        : ', ';
    return kinds.map(_stepLabel).join(separator);
  }

  String _statusLabel(String status) {
    final label = switch (status.trim()) {
      'done' => _l10n.setupStatusDone,
      'skipped' => _l10n.setupStatusSkipped,
      _ => _l10n.setupStatusTodo,
    };
    return label;
  }

  String _errorText(SetupReadinessRepositoryException error) {
    final urdu = Localizations.maybeLocaleOf(context)?.languageCode == 'ur';
    if (!urdu && error.message.trim().isNotEmpty) return error.message;
    if (error.isOffline) return _l10n.setupErrorOffline;
    if (error.code == 'permission_missing' ||
        error.code == 'permission_denied' ||
        error.code == 'branch_scope' ||
        error.code == 'tenant_scope') {
      return _l10n.setupErrorPermission;
    }
    if (error.code == 'not_found') return _l10n.setupErrorNotFound;
    if (error.isRuleConflict) return _l10n.setupErrorConflict;
    return _l10n.setupErrorGeneric;
  }

  TextEditingController _ctl(String key) =>
      _controls.putIfAbsent(key, () => TextEditingController());

  String _opId(String key) => _ops.putIfAbsent(
    key,
    () => 'setup-$key-${DateTime.now().microsecondsSinceEpoch}-${_opSeq++}',
  );

  String _text(String key) => _ctl(key).text.trim();

  Future<void> _load() async {
    if (!widget.canRead) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final meter = await widget.repository.loadMeter();
      if (!mounted) return;
      setState(() {
        _meter = meter;
        _cached = widget.repository.servedFromCache;
        _loading = false;
      });
    } on SetupReadinessRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _refreshQuietly() async {
    try {
      final meter = await widget.repository.loadMeter();
      if (!mounted) return;
      setState(() {
        _meter = meter;
        _cached = widget.repository.servedFromCache;
      });
    } on SetupReadinessRepositoryException catch (_) {
      // The accepted change is already recorded; keep the visible meter.
    }
  }

  Future<void> _setStep(SetupStep step, String status, String okMessage) async {
    if (_busy) return;
    final opKey = '${step.kind}:$status';
    final note = _text('note-${step.kind}');
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await widget.repository.saveStep(
        operationId: _opId(opKey),
        step: step.kind,
        status: status,
        note: note,
      );
      if (!mounted) return;
      _ops.remove(opKey);
      if (result.queued) {
        setState(() => _notice = _l10n.setupNoticeOffline);
      } else {
        setState(() => _notice = okMessage);
        await _refreshQuietly();
      }
    } on SetupReadinessRepositoryException catch (error) {
      if (!mounted) return;
      if (error.code == 'operation_conflict') _ops.remove(opKey);
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
        if (error.isOffline) _notice = _l10n.setupNoticeOffline;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _flush() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await widget.repository.flushQueued();
      if (!mounted) return;
      if (result.queued) {
        setState(() => _notice = _l10n.setupStillOffline);
      } else {
        setState(() {
          _notice = _l10n.setupQueuedSent;
          _ops.clear();
        });
        await _refreshQuietly();
      }
    } on SetupReadinessRepositoryException catch (error) {
      if (!mounted) return;
      if (error.code == 'operation_conflict') _ops.clear();
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _banner(String key, String text, {bool error = false}) {
    final theme = Theme.of(context);
    return Container(
      key: Key(key),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: error
            ? theme.colorScheme.errorContainer
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: theme.textTheme.bodySmall),
    );
  }

  Widget _meterSection(SetupMeter meter, ThemeData theme) {
    return Card(
      key: const Key('setup-meter-card'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              _l10n.setupReadinessPercent(meter.readinessPercent),
              key: const Key('setup-percent'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              key: const Key('setup-meter'),
              value: (meter.readinessPercent.clamp(0, 100)) / 100,
            ),
            const SizedBox(height: 8),
            if (meter.complete)
              Text(
                _l10n.setupComplete,
                key: const Key('setup-complete'),
                style: theme.textTheme.bodyMedium,
              )
            else
              Text(
                _l10n.setupNextStep(_stepLabel(meter.nextStep)),
                key: const Key('setup-next-step'),
                style: theme.textTheme.bodyMedium,
              ),
          ],
        ),
      ),
    );
  }

  Widget _stepCard(SetupStep step, ThemeData theme) {
    final noteKey = 'note-${step.kind}';
    return Card(
      key: Key('setup-step-${step.kind}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    _stepLabel(step.kind),
                    key: Key('setup-step-label-${step.kind}'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _statusLabel(step.status),
                  key: Key('setup-status-${step.kind}'),
                  style: theme.textTheme.labelMedium,
                ),
              ],
            ),
            if (step.dependsOn.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Text(
                _l10n.setupDependsOn(_stepsText(step.dependsOn)),
                key: Key('setup-depends-${step.kind}'),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (step.unlocks.isNotEmpty) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                _l10n.setupUnlocks(_stepsText(step.unlocks)),
                key: Key('setup-unlocks-${step.kind}'),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (step.note.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(_auto(step.note), style: theme.textTheme.bodySmall),
            ],
            if (step.updatedBy.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 2),
              Text(
                _l10n.setupUpdatedBy(
                  _auto(step.updatedBy),
                  _ltr(step.updatedAt),
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (widget.canWrite) ...<Widget>[
              const SizedBox(height: 8),
              TextField(
                key: Key('setup-note-${step.kind}'),
                controller: _ctl(noteKey),
                enabled: !_busy,
                maxLength: 500,
                decoration: InputDecoration(labelText: _l10n.setupNote),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  if (!step.isResolved) ...<Widget>[
                    FilledButton(
                      key: Key('setup-done-${step.kind}'),
                      onPressed: _busy
                          ? null
                          : () => _setStep(step, 'done', _l10n.setupSaved),
                      child: Text(_l10n.setupMarkDone),
                    ),
                    OutlinedButton(
                      key: Key('setup-skip-${step.kind}'),
                      onPressed: _busy
                          ? null
                          : () => _setStep(step, 'skipped', _l10n.setupSkipped),
                      child: Text(_l10n.setupSkip),
                    ),
                  ] else
                    OutlinedButton(
                      key: Key('setup-reopen-${step.kind}'),
                      onPressed: _busy
                          ? null
                          : () => _setStep(step, 'todo', _l10n.setupReopened),
                      child: Text(_l10n.setupReopen),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canRead) {
      return Center(
        key: const Key('setup-denied'),
        child: Text(_l10n.setupDenied),
      );
    }
    final theme = Theme.of(context);
    final queued = widget.repository.queuedCount;
    final meter = _meter;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _l10n.setupTitle,
            key: const Key('setup-title'),
            style: theme.textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner('setup-cached', _l10n.setupCached),
          if (!widget.canWrite && !_loading && _error == null)
            _banner('setup-read-only', _l10n.setupReadOnly),
          if (_actionError != null && !_conflict)
            _banner(
              'setup-action-error',
              _errorText(_actionError!),
              error: true,
            ),
          if (_actionError != null && _conflict)
            _banner('setup-conflict', _errorText(_actionError!), error: true),
          if (queued > 0) _banner('setup-queued', _l10n.setupQueued(queued)),
          if (_notice != null) _banner('setup-notice', _notice!),
          if (queued > 0 && !_busy && !_loading)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('setup-flush'),
                onPressed: _flush,
                child: Text(_l10n.setupFlush),
              ),
            ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      _errorText(_error!),
                      key: const Key('setup-error'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('setup-retry'),
                      onPressed: _load,
                      child: Text(_l10n.setupRetry),
                    ),
                  ],
                ),
              ),
            )
          else if (!_loading)
            Expanded(
              child: SingleChildScrollView(
                key: const Key('setup-scroll'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (meter != null && !meter.started)
                      Card(
                        key: const Key('setup-empty'),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_l10n.setupEmpty),
                        ),
                      ),
                    if (meter != null) _meterSection(meter, theme),
                    if (meter != null)
                      for (final step in meter.steps) _stepCard(step, theme),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
