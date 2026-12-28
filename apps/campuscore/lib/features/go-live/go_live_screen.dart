import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'go_live_models.dart';
import 'go_live_repository.dart';

/// Go-live readiness and parallel-run screen (FAM-22: Z-02, Z-03).
///
/// States: loading, empty, error with retry, permission denied, read-only,
/// offline saved snapshot, conflict and ready. Z-02 is T1: writes queue offline
/// with a stable operation id and replay in order with the same id.
class GoLiveScreen extends StatefulWidget {
  const GoLiveScreen({
    super.key,
    required this.repository,
    this.canRead = true,
    this.canWrite = false,
    this.canApprove = false,
  });

  final GoLiveRepository repository;
  final bool canRead;
  final bool canWrite;
  final bool canApprove;

  @override
  State<GoLiveScreen> createState() => _GoLiveScreenState();
}

class _GoLiveScreenState extends State<GoLiveScreen> {
  final Map<String, TextEditingController> _controls =
      <String, TextEditingController>{};
  final Map<String, String> _ops = <String, String>{};
  int _opSeq = 0;

  GoLiveOverview _overview = const GoLiveOverview();
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  GoLiveRepositoryException? _error;
  GoLiveRepositoryException? _actionError;
  bool _conflict = false;
  String? _notice;
  String _gateKind = 'data';
  String _gateStatus = 'green';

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

  /// Keeps a machine value (id, date, number, timestamp) left to right inside
  /// right-to-left Urdu text, so the bidi algorithm does not reorder it.
  String _ltr(Object? value) {
    final text = '${value ?? ''}';
    if (text.isEmpty || Directionality.of(context) != TextDirection.rtl) {
      return text;
    }
    return '\u2066$text\u2069';
  }

  /// Isolates free text and names in Urdu so an English sentence keeps its
  /// full stop and word order, while Urdu text still reads right to left.
  String _auto(Object? value) {
    final text = '${value ?? ''}';
    if (text.isEmpty || Directionality.of(context) != TextDirection.rtl) {
      return text;
    }
    return '\u2068$text\u2069';
  }

  String _gateKindLabel(String kind) {
    final label = switch (kind.trim()) {
      'data' => _l10n.goLiveGateData,
      'training' => _l10n.goLiveGateTraining,
      'hardware' => _l10n.goLiveGateHardware,
      'backups' => _l10n.goLiveGateBackups,
      'approvals' => _l10n.goLiveGateApprovals,
      _ => null,
    };
    return label ?? _ltr(kind);
  }

  String _gateStatusLabel(String status) {
    final label = switch (status.trim()) {
      'pending' => _l10n.goLiveStatusPending,
      'green' => _l10n.goLiveStatusGreen,
      'waived' => _l10n.goLiveStatusWaived,
      _ => null,
    };
    return label ?? _ltr(status);
  }

  String _setupStepLabel(String kind) {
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

  String _blockerLabel(String code) {
    if (code == 'rollback_plan_missing') return _l10n.goLiveBlockedRollback;
    if (code.startsWith('setup_readiness_incomplete:')) {
      return _l10n.goLiveBlockedSetup(
        _setupStepLabel(code.substring('setup_readiness_incomplete:'.length)),
      );
    }
    for (final prefix in <String>[
      'gate_pending:',
      'gate_not_ready:',
      'gate_waiver_reason_missing:',
      'unresolved_variance:',
    ]) {
      if (!code.startsWith(prefix)) continue;
      final value = code.substring(prefix.length);
      return switch (prefix) {
        'gate_pending:' => _l10n.goLiveBlockedGatePending(
          _gateKindLabel(value),
        ),
        'gate_not_ready:' => _l10n.goLiveBlockedGateNotReady(
          _gateKindLabel(value),
        ),
        'gate_waiver_reason_missing:' => _l10n.goLiveBlockedWaiverReason(
          _gateKindLabel(value),
        ),
        _ => _l10n.goLiveBlockedVariance(_ltr(value)),
      };
    }
    return _ltr(code);
  }

  String _errorText(GoLiveRepositoryException error) {
    final urdu = Localizations.maybeLocaleOf(context)?.languageCode == 'ur';
    if (!urdu && error.message.trim().isNotEmpty) return error.message;
    if (error.isOffline) return _l10n.goLiveErrorOffline;
    if (error.code == 'permission_missing' ||
        error.code == 'permission_denied' ||
        error.code == 'branch_scope' ||
        error.code == 'tenant_scope') {
      return _l10n.goLiveErrorPermission;
    }
    if (error.code == 'not_found') return _l10n.goLiveErrorNotFound;
    if (error.isRuleConflict) return _l10n.goLiveErrorConflict;
    return _l10n.goLiveErrorGeneric;
  }

  TextEditingController _ctl(String key) =>
      _controls.putIfAbsent(key, () => TextEditingController());

  String _opId(String key) => _ops.putIfAbsent(
    key,
    () => '$key-${DateTime.now().microsecondsSinceEpoch}-${_opSeq++}',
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
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
        _loading = false;
      });
    } on GoLiveRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  Future<void> _refreshQuietly() async {
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _cached = widget.repository.servedFromCache;
      });
    } on GoLiveRepositoryException catch (_) {
      // The accepted change is already recorded; keep the visible overview.
    }
  }

  Future<void> _perform(
    Future<GoLiveCommandResult> Function() command,
    String okMessage, {
    String opKey = '',
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final result = await command();
      if (!mounted) return;
      if (opKey.isNotEmpty) _ops.remove(opKey);
      if (result.queued) {
        setState(() => _notice = _l10n.goLiveNoticeOffline);
      } else {
        setState(() => _notice = okMessage);
        await _refreshQuietly();
      }
    } on GoLiveRepositoryException catch (error) {
      if (!mounted) return;
      // Keep the operation id so a retry of the same payload replays the same
      // command. Only rotate it when the server already stored that id for
      // another payload, or a queued entry would duplicate work.
      if (error.code == 'operation_conflict' && opKey.isNotEmpty) {
        _ops.remove(opKey);
      }
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
        if (error.isOffline) _notice = _l10n.goLiveNoticeOffline;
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
        setState(() => _notice = _l10n.goLiveStillOffline);
      } else {
        setState(() {
          _notice = _l10n.goLiveQueuedSent;
          _ops.clear();
        });
        await _refreshQuietly();
      }
    } on GoLiveRepositoryException catch (error) {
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

  void _saveGate() {
    const key = 'gate';
    _perform(
      () => widget.repository.saveGate(
        operationId: _opId(key),
        kind: _gateKind,
        status: _gateStatus,
        owner: _text('fGateOwner'),
        note: _text('fGateNote'),
        waiverReason: _text('fGateWaiver'),
      ),
      _l10n.goLiveGateSaved,
      opKey: key,
    );
  }

  void _saveRollback() {
    const key = 'rollback';
    _perform(
      () => widget.repository.saveRollbackPlan(
        operationId: _opId(key),
        plan: _text('fRollbackPlan'),
        owner: _text('fRollbackOwner'),
      ),
      _l10n.goLiveRollbackSaved,
      opKey: key,
    );
  }

  void _approve() {
    const key = 'approve';
    _perform(
      () => widget.repository.approveGoLive(operationId: _opId(key)),
      _l10n.goLiveApproved,
      opKey: key,
    );
  }

  void _recordDay() {
    const key = 'day';
    final register = int.tryParse(_text('fRegisterCount'));
    final campus = int.tryParse(_text('fCampusCount'));
    if (register == null || campus == null || register < 0 || campus < 0) {
      setState(() {
        _actionError = GoLiveRepositoryException(
          'invalid_request',
          _l10n.goLiveCountInvalid,
        );
        _conflict = false;
        _notice = null;
      });
      return;
    }
    _perform(
      () => widget.repository.recordParallelDay(
        operationId: _opId(key),
        date: _text('fParallelDate'),
        registerCount: register,
        campusCount: campus,
        note: _text('fParallelNote'),
      ),
      _l10n.goLiveDayRecorded,
      opKey: key,
    );
  }

  void _resolveDay(String dayId) {
    final key = 'resolve-$dayId';
    final explanation = _text('fExplain-$dayId');
    if (explanation.isEmpty) {
      setState(() {
        _actionError = GoLiveRepositoryException(
          'invalid_request',
          _l10n.goLiveExplanationRequired,
        );
        _conflict = false;
        _notice = null;
      });
      return;
    }
    _perform(
      () => widget.repository.resolveVariance(
        operationId: _opId(key),
        dayId: dayId,
        explanation: explanation,
      ),
      _l10n.goLiveDifferenceExplained,
      opKey: key,
    );
  }

  Widget _banner(String key, String text, {bool error = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: Key(key),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      color: error ? scheme.errorContainer : scheme.secondaryContainer,
      child: Text(text),
    );
  }

  Widget _section(String key, String title, List<Widget> children) {
    return Card(
      key: Key(key),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _field(String key, String controllerKey, String label) {
    return TextField(
      key: Key(key),
      controller: _ctl(controllerKey),
      enabled: widget.canWrite && !_busy,
      decoration: InputDecoration(labelText: label, isDense: true),
    );
  }

  /// Lays form fields in one row on desktop and stacks them on narrow screens,
  /// so long English or Urdu labels stay readable and controls stay usable.
  Widget _formRow(List<Widget> children) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 700) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              for (var i = 0; i < children.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: 8),
                children[i],
              ],
            ],
          );
        }
        return Row(
          children: <Widget>[
            for (var i = 0; i < children.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: children[i]),
            ],
          ],
        );
      },
    );
  }

  Widget _statusChip(String status) {
    final scheme = Theme.of(context).colorScheme;
    final background = switch (status.trim()) {
      'green' => scheme.primaryContainer,
      'waived' => scheme.tertiaryContainer,
      _ => scheme.surfaceContainerHighest,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(_gateStatusLabel(status)),
    );
  }

  List<Widget> _gateSection() {
    final theme = Theme.of(context);
    final children = <Widget>[];
    if (widget.canWrite) {
      children.addAll(<Widget>[
        _formRow(<Widget>[
          DropdownButtonFormField<String>(
            key: const Key('go-live-gate-kind'),
            initialValue: _gateKind,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: _l10n.goLiveGateKind,
              isDense: true,
            ),
            items: <DropdownMenuItem<String>>[
              for (final kind in goLiveGateKinds)
                DropdownMenuItem<String>(
                  value: kind,
                  child: Text(_gateKindLabel(kind)),
                ),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() => _gateKind = value ?? 'data'),
          ),
          DropdownButtonFormField<String>(
            key: const Key('go-live-gate-status'),
            initialValue: _gateStatus,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: _l10n.goLiveGateStatus,
              isDense: true,
            ),
            items: <DropdownMenuItem<String>>[
              DropdownMenuItem<String>(
                value: 'green',
                child: Text(_l10n.goLiveStatusGreen),
              ),
              DropdownMenuItem<String>(
                value: 'waived',
                child: Text(_l10n.goLiveStatusWaived),
              ),
            ],
            onChanged: _busy
                ? null
                : (value) => setState(() => _gateStatus = value ?? 'green'),
          ),
        ]),
        const SizedBox(height: 8),
        _formRow(<Widget>[
          _field('go-live-gate-owner', 'fGateOwner', _l10n.goLiveGateOwner),
          _field('go-live-gate-note', 'fGateNote', _l10n.goLiveGateNote),
        ]),
        const SizedBox(height: 8),
        _field(
          'go-live-gate-waiver',
          'fGateWaiver',
          _l10n.goLiveGateWaiverReason,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(
            key: const Key('go-live-gate-save'),
            onPressed: _busy ? null : _saveGate,
            child: Text(_l10n.goLiveGateSave),
          ),
        ),
      ]);
    }
    for (final gate in _overview.gates) {
      children.add(
        Container(
          key: Key('go-live-gate-${gate.kind}'),
          margin: const EdgeInsets.only(top: 12),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(
                    _gateKindLabel(gate.kind),
                    style: theme.textTheme.titleSmall,
                  ),
                  _statusChip(gate.status),
                  if (gate.owner.trim().isNotEmpty)
                    Text(
                      '${_l10n.goLiveGateOwner}: ${_auto(gate.owner)}',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
              if (gate.note.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _auto(gate.note),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (gate.waiverReason.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _l10n.goLiveWaiver(_auto(gate.waiverReason)),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (gate.signedOffBy.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    _l10n.goLiveGateSignedOff(
                      _auto(gate.signedOffBy),
                      _ltr(gate.signedOffAt),
                    ),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return <Widget>[_section('go-live-gates', _l10n.goLiveGates, children)];
  }

  List<Widget> _rollbackSection() {
    final theme = Theme.of(context);
    final plan = _overview.rollbackPlan;
    final children = <Widget>[];
    if (plan.present) {
      children.addAll(<Widget>[
        Text(_auto(plan.plan), style: theme.textTheme.bodyMedium),
        const SizedBox(height: 4),
        Text(
          _l10n.goLiveRollbackBy(_auto(plan.owner)),
          style: theme.textTheme.bodySmall,
        ),
      ]);
    } else {
      children.add(
        Text(
          _l10n.goLiveRollbackMissing,
          key: const Key('go-live-rollback-missing'),
        ),
      );
    }
    if (widget.canWrite) {
      children.addAll(<Widget>[
        const SizedBox(height: 10),
        _field(
          'go-live-rollback-plan',
          'fRollbackPlan',
          _l10n.goLiveRollbackField,
        ),
        const SizedBox(height: 8),
        _field(
          'go-live-rollback-owner',
          'fRollbackOwner',
          _l10n.goLiveRollbackOwner,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(
            key: const Key('go-live-rollback-save'),
            onPressed: _busy ? null : _saveRollback,
            child: Text(_l10n.goLiveSaveRollback),
          ),
        ),
      ]);
    }
    return <Widget>[
      _section('go-live-rollback', _l10n.goLiveRollback, children),
    ];
  }

  List<Widget> _parallelSection() {
    final theme = Theme.of(context);
    final children = <Widget>[];
    if (widget.canWrite) {
      children.addAll(<Widget>[
        _formRow(<Widget>[
          _field(
            'go-live-parallel-date',
            'fParallelDate',
            _l10n.goLiveParallelDate,
          ),
          _field(
            'go-live-parallel-register',
            'fRegisterCount',
            _l10n.goLiveRegisterCount,
          ),
          _field(
            'go-live-parallel-campus',
            'fCampusCount',
            _l10n.goLiveCampusCount,
          ),
        ]),
        const SizedBox(height: 8),
        _field(
          'go-live-parallel-note',
          'fParallelNote',
          _l10n.goLiveParallelNote,
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(
            key: const Key('go-live-parallel-save'),
            onPressed: _busy ? null : _recordDay,
            child: Text(_l10n.goLiveRecordDay),
          ),
        ),
      ]);
    }
    if (_overview.parallelDays.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            _l10n.goLiveNoParallelDays,
            key: const Key('go-live-no-parallel-days'),
          ),
        ),
      );
    }
    for (final day in _overview.parallelDays) {
      children.add(
        Container(
          key: Key('go-live-day-${day.id}'),
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            border: Border.all(color: theme.colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                _l10n.goLiveDaySummary(
                  _ltr(day.date),
                  day.registerCount,
                  day.campusCount,
                ),
                style: theme.textTheme.bodyMedium,
              ),
              Text(
                day.hasVariance
                    ? _l10n.goLiveVariance(
                        _ltr(
                          day.variance > 0
                              ? '+${day.variance}'
                              : '${day.variance}',
                        ),
                      )
                    : _l10n.goLiveNoVariance,
                style: theme.textTheme.bodySmall,
              ),
              if (day.note.trim().isNotEmpty)
                Text(_auto(day.note), style: theme.textTheme.bodySmall),
              if (day.hasVariance && day.resolved) ...<Widget>[
                const SizedBox(height: 4),
                Text(_auto(day.explanation), style: theme.textTheme.bodySmall),
                Text(
                  _l10n.goLiveExplainedBy(_auto(day.resolvedBy)),
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (day.hasVariance && !day.resolved) ...<Widget>[
                const SizedBox(height: 4),
                if (widget.canWrite) ...<Widget>[
                  _field(
                    'go-live-day-explain-${day.id}',
                    'fExplain-${day.id}',
                    _l10n.goLiveExplainDifference,
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: OutlinedButton(
                      key: Key('go-live-day-resolve-${day.id}'),
                      onPressed: _busy ? null : () => _resolveDay(day.id),
                      child: Text(_l10n.goLiveResolveDifference),
                    ),
                  ),
                ] else
                  Text(
                    _l10n.goLiveVarianceOpen,
                    key: Key('go-live-day-open-${day.id}'),
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ],
          ),
        ),
      );
    }
    return <Widget>[
      _section('go-live-parallel', _l10n.goLiveParallelRun, children),
    ];
  }

  Widget _readinessSection() {
    final theme = Theme.of(context);
    final overview = _overview;
    if (overview.isLive) {
      return Card(
        key: const Key('go-live-live'),
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_l10n.goLiveLive, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                _l10n.goLiveLiveBy(
                  _auto(overview.cutover.approvedBy),
                  _ltr(overview.cutover.approvedAt),
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }
    return Card(
      key: const Key('go-live-readiness'),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              _l10n.goLiveReadiness(overview.readinessPercent),
              key: const Key('go-live-ready-percent'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              key: const Key('go-live-meter'),
              value: (overview.readinessPercent.clamp(0, 100)) / 100,
            ),
            const SizedBox(height: 10),
            Text(
              _l10n.goLiveSetupReadiness(
                overview.setupReadiness.readinessPercent,
              ),
              key: const Key('go-live-setup-percent'),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            LinearProgressIndicator(
              key: const Key('go-live-setup-meter'),
              value:
                  (overview.setupReadiness.readinessPercent.clamp(0, 100)) /
                  100,
            ),
            const SizedBox(height: 4),
            if (overview.setupReadiness.complete)
              Text(
                _l10n.setupComplete,
                key: const Key('go-live-setup-complete'),
                style: theme.textTheme.bodySmall,
              )
            else
              Text(
                _l10n.setupNextStep(
                  _setupStepLabel(overview.setupReadiness.nextStep),
                ),
                key: const Key('go-live-setup-next-step'),
                style: theme.textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
            if (overview.ready)
              Text(
                _l10n.goLiveReadyNow,
                key: const Key('go-live-ready'),
                style: theme.textTheme.bodyMedium,
              )
            else ...<Widget>[
              Text(_l10n.goLiveBlockedTitle, style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              for (final code in overview.blocking)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '• ${_blockerLabel(code)}',
                    key: Key('go-live-blocker-$code'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
            if (widget.canApprove) ...<Widget>[
              const SizedBox(height: 10),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton(
                  key: const Key('go-live-approve'),
                  onPressed: _busy ? null : _approve,
                  child: Text(_l10n.goLiveApprove),
                ),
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
        key: const Key('go-live-denied'),
        child: Text(_l10n.goLiveDenied),
      );
    }
    final queued = widget.repository.queuedCount;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _l10n.goLiveTitle,
            key: const Key('go-live-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner('go-live-cached', _l10n.goLiveCached),
          if (!widget.canWrite &&
              !widget.canApprove &&
              !_loading &&
              _error == null)
            _banner('go-live-read-only', _l10n.goLiveReadOnly),
          if (_actionError != null && !_conflict)
            _banner(
              'go-live-action-error',
              _errorText(_actionError!),
              error: true,
            ),
          if (_actionError != null && _conflict)
            _banner('go-live-conflict', _errorText(_actionError!), error: true),
          if (queued > 0) _banner('go-live-queued', _l10n.goLiveQueued(queued)),
          if (_notice != null) _banner('go-live-notice', _notice!),
          if (queued > 0 && !_busy && !_loading)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('go-live-flush'),
                onPressed: _flush,
                child: Text(_l10n.goLiveFlush),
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
                      key: const Key('go-live-error'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('go-live-retry'),
                      onPressed: _load,
                      child: Text(_l10n.goLiveRetry),
                    ),
                  ],
                ),
              ),
            )
          else if (!_loading)
            Expanded(
              child: SingleChildScrollView(
                key: const Key('go-live-scroll'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_overview.empty)
                      Card(
                        key: const Key('go-live-empty'),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_l10n.goLiveEmpty),
                        ),
                      ),
                    _readinessSection(),
                    ..._gateSection(),
                    ..._rollbackSection(),
                    ..._parallelSection(),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
