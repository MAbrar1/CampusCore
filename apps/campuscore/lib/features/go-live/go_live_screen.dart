import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'go_live_models.dart';
import 'go_live_repository.dart';

/// Go-live readiness and parallel-run console (FAM-22: Z-02, Z-03).
///
/// Z-02: checklist gates for data, training, hardware, backups and approvals;
/// the T-19 guided setup readiness meter owned by setup readiness; owner
/// sign-off and rollback plan; and a cut-over action that stays blocked until
/// every gate is green or waived with a reason, every setup step is resolved
/// and the sign-off and rollback plan are complete.
///
/// Z-03: daily register-versus-CampusCore comparisons with a difference per
/// metric and an explanation for every open difference.
///
/// States: loading, empty, error with retry, permission denied, read-only,
/// offline saved snapshot, conflict and ready. Z-02 and Z-03 are T1: writes
/// queue offline with a stable operation id and replay in order with the same
/// id.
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
  int _opSeq = 0;

  GoLiveOverview _overview = const GoLiveOverview();
  List<GoLiveMetricInput> _draftMetrics = <GoLiveMetricInput>[];
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  GoLiveRepositoryException? _error;
  GoLiveRepositoryException? _actionError;
  bool _conflict = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final today = '${now.year}-${two(now.month)}-${two(now.day)}';
    _ctl('fGateKey').text = 'data';
    _ctl('fGateStatus').text = 'green';
    _ctl('fDayDate').text = today;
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

  /// Keeps a machine value (id, date, number) left to right inside
  /// right-to-left Urdu text, so the bidi algorithm does not reorder it.
  String _ltr(Object? value) => '\u2066${value ?? ''}\u2069';

  /// Isolates human text so a long mixed sentence keeps one direction when it
  /// wraps inside a right-to-left paragraph.
  String _auto(Object? value) => '\u2068${value ?? ''}\u2069';

  String _errorText(GoLiveRepositoryException error) {
    if (error.code == 'validation') return error.message;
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

  String _gateLabel(String key) {
    final label = switch (key.trim()) {
      'data' => _l10n.goLiveGateData,
      'training' => _l10n.goLiveGateTraining,
      'hardware' => _l10n.goLiveGateHardware,
      'backups' => _l10n.goLiveGateBackups,
      'approvals' => _l10n.goLiveGateApprovals,
      _ => null,
    };
    return label ?? _ltr(key);
  }

  String _gateStatusLabel(String value) {
    final label = switch (value.trim()) {
      'pending' => _l10n.goLiveGatePending,
      'green' => _l10n.goLiveGateGreen,
      'waived' => _l10n.goLiveGateWaived,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  String _statusLabel(String value) {
    final label = switch (value.trim()) {
      'not_ready' => _l10n.goLiveStatusNotReady,
      'ready' => _l10n.goLiveStatusReady,
      'live' => _l10n.goLiveStatusLive,
      _ => null,
    };
    return label ?? _ltr(value);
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
    if (code.startsWith('setup_readiness_incomplete:')) {
      return _l10n.goLiveBlockerSetup(
        _setupStepLabel(code.substring('setup_readiness_incomplete:'.length)),
      );
    }
    final gate = switch (code) {
      'gate_data' => _gateLabel('data'),
      'gate_training' => _gateLabel('training'),
      'gate_hardware' => _gateLabel('hardware'),
      'gate_backups' => _gateLabel('backups'),
      'gate_approvals' => _gateLabel('approvals'),
      _ => null,
    };
    if (gate != null) return _l10n.goLiveBlockerGate(gate);
    return switch (code) {
      'owner_signoff_missing' => _l10n.goLiveBlockerSignoff,
      'rollback_plan_missing' => _l10n.goLiveBlockerRollback,
      _ => _ltr(code),
    };
  }

  String _varianceStatusLabel(String value) => value.trim() == 'resolved'
      ? _l10n.goLiveVarianceResolved
      : _l10n.goLiveVarianceOpen;

  TextEditingController _ctl(String key) =>
      _controls.putIfAbsent(key, () => TextEditingController());

  String _opId(String key) =>
      '$key-${DateTime.now().microsecondsSinceEpoch}-${_opSeq++}';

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

  void _validation(String message) {
    setState(() {
      _actionError = GoLiveRepositoryException('validation', message);
      _conflict = false;
      _notice = null;
    });
  }

  Future<void> _perform(
    Future<GoLiveCommandResult> Function() command,
    String okMessage, {
    VoidCallback? onAccepted,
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
      onAccepted?.call();
      if (result.queued) {
        setState(() {
          _notice = _l10n.goLiveNoticeOffline;
        });
      } else {
        setState(() {
          _notice = okMessage;
        });
        await _refreshQuietly();
      }
    } on GoLiveRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
        if (error.isOffline) {
          _notice = _l10n.goLiveNoticeOffline;
        }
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
        setState(() {
          _notice = _l10n.goLiveStillOffline;
        });
      } else {
        setState(() {
          _notice = _l10n.goLiveQueuedSent;
        });
        await _refreshQuietly();
      }
    } on GoLiveRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _saveGate() {
    final status = _text('fGateStatus');
    if (status == 'waived' ? !widget.canApprove : !widget.canWrite) {
      _validation(_l10n.goLiveErrorPermission);
      return;
    }
    if (_text('fGateOwner').isEmpty) {
      _validation(_l10n.goLiveGateOwnerRequired);
      return;
    }
    if (status == 'green' && _text('fGateEvidence').isEmpty) {
      _validation(_l10n.goLiveGateEvidenceRequired);
      return;
    }
    if (status == 'waived' && _text('fGateWaiver').isEmpty) {
      _validation(_l10n.goLiveGateWaiverRequired);
      return;
    }
    final key = 'gate';
    _perform(
      () => widget.repository.updateGate(
        operationId: _opId(key),
        gate: _text('fGateKey'),
        status: status,
        owner: _text('fGateOwner'),
        evidence: _text('fGateEvidence'),
        waiverReason: _text('fGateWaiver'),
      ),
      _l10n.goLiveGateSaved,
    );
  }

  void _signOff() {
    if (_text('fSignOwner').isEmpty || _text('fSignRollback').isEmpty) {
      _validation(_l10n.goLiveSignoffRequired);
      return;
    }
    final key = 'signoff';
    _perform(
      () => widget.repository.signOff(
        operationId: _opId(key),
        ownerName: _text('fSignOwner'),
        rollbackPlan: _text('fSignRollback'),
        note: _text('fSignNote'),
      ),
      _l10n.goLiveSignoffSaved,
    );
  }

  void _cutover() {
    final key = 'cutover';
    _perform(
      () => widget.repository.cutover(
        operationId: _opId(key),
        note: _text('fCutoverNote'),
      ),
      _l10n.goLiveCutoverSaved,
    );
  }

  void _addMetric() {
    final keyText = _text('fMetricKey');
    final label = _text('fMetricLabel');
    final registerValue = int.tryParse(_text('fMetricRegister'));
    final systemValue = int.tryParse(_text('fMetricSystem'));
    if (keyText.isEmpty || label.isEmpty) {
      _validation(_l10n.goLiveMetricFieldsError);
      return;
    }
    if (registerValue == null ||
        systemValue == null ||
        registerValue < 0 ||
        systemValue < 0) {
      _validation(_l10n.goLiveMetricValuesError);
      return;
    }
    final normalized = keyText.toLowerCase();
    if (_draftMetrics.any((item) => item.key.toLowerCase() == normalized)) {
      _validation(_l10n.goLiveMetricDuplicate);
      return;
    }
    setState(() {
      _draftMetrics = <GoLiveMetricInput>[
        ..._draftMetrics,
        GoLiveMetricInput(
          key: keyText,
          label: label,
          registerValue: registerValue,
          systemValue: systemValue,
        ),
      ];
      _ctl('fMetricKey').clear();
      _ctl('fMetricLabel').clear();
      _ctl('fMetricRegister').clear();
      _ctl('fMetricSystem').clear();
      _actionError = null;
      _conflict = false;
      _notice = _l10n.goLiveMetricAdded;
    });
  }

  void _removeMetric(int index) {
    if (index < 0 || index >= _draftMetrics.length) return;
    setState(() {
      _draftMetrics = <GoLiveMetricInput>[
        for (var i = 0; i < _draftMetrics.length; i++)
          if (i != index) _draftMetrics[i],
      ];
    });
  }

  void _recordDay() {
    if (_text('fDayDate').isEmpty ||
        _text('fSourceLabel').isEmpty ||
        _draftMetrics.isEmpty) {
      _validation(_l10n.goLiveDayFieldsError);
      return;
    }
    final key = 'day';
    final metrics = List<GoLiveMetricInput>.from(_draftMetrics);
    _perform(
      () => widget.repository.recordParallelDay(
        operationId: _opId(key),
        date: _text('fDayDate'),
        sourceLabel: _text('fSourceLabel'),
        note: _text('fDayNote'),
        metrics: metrics,
      ),
      _l10n.goLiveDaySaved,
      onAccepted: () => _draftMetrics = <GoLiveMetricInput>[],
    );
  }

  void _resolveVariance(GoLiveVariance variance) {
    final explanation = _text('fVar-${variance.id}');
    if (explanation.isEmpty) {
      _validation(_l10n.goLiveExplanationRequired);
      return;
    }
    final key = 'resolve-${variance.id}';
    _perform(
      () => widget.repository.resolveVariance(
        operationId: _opId(key),
        varianceId: variance.id,
        explanation: explanation,
      ),
      _l10n.goLiveVarianceSaved,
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

  Widget _field(
    String key,
    String controllerKey,
    String label, {
    required bool enabled,
  }) {
    return TextField(
      key: Key(key),
      controller: _ctl(controllerKey),
      enabled: enabled && !_busy,
      decoration: InputDecoration(labelText: label),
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

  Widget _button(
    String key,
    String label,
    VoidCallback? onPressed, {
    bool approver = false,
  }) {
    final allowed = approver ? widget.canApprove : widget.canWrite;
    return FilledButton(
      key: Key(key),
      onPressed: allowed && !_busy ? onPressed : null,
      child: Text(label),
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

  List<Widget> _gateSection() {
    final rows = <Widget>[];
    for (final gate in _overview.gates) {
      rows.add(
        Container(
          key: Key('golive-gate-${gate.key}'),
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '${_gateLabel(gate.key)} · ${_gateStatusLabel(gate.status)}',
              ),
              if (gate.owner.trim().isNotEmpty)
                Text(_l10n.goLiveOwnerLine(gate.owner)),
              if (gate.evidence.trim().isNotEmpty)
                Text(_l10n.goLiveEvidenceLine(gate.evidence)),
              if (gate.waiverReason.trim().isNotEmpty)
                Text(_l10n.goLiveWaiverLine(gate.waiverReason)),
            ],
          ),
        ),
      );
    }
    if (widget.canWrite) {
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'golive-gate-key',
            'fGateKey',
            _l10n.goLiveGateKey,
            enabled: widget.canWrite,
          ),
          _field(
            'golive-gate-status',
            'fGateStatus',
            _l10n.goLiveGateStatus,
            enabled: widget.canWrite,
          ),
          _field(
            'golive-gate-owner',
            'fGateOwner',
            _l10n.goLiveGateOwner,
            enabled: widget.canWrite,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'golive-gate-evidence',
            'fGateEvidence',
            _l10n.goLiveGateEvidence,
            enabled: widget.canWrite,
          ),
          _field(
            'golive-gate-waiver',
            'fGateWaiver',
            _l10n.goLiveGateWaiverReason,
            enabled: widget.canWrite,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton(
            key: const Key('golive-gate-save'),
            onPressed: !_busy ? _saveGate : null,
            child: Text(_l10n.goLiveSaveGate),
          ),
        ),
      );
    }
    return <Widget>[_section('golive-gates-section', _l10n.goLiveGates, rows)];
  }

  List<Widget> _setupReadinessSection() {
    final meter = _overview.setupReadiness;
    final nextStep = meter.nextStep.trim();
    final rows = <Widget>[
      Text(
        _l10n.setupReadinessPercent(meter.readinessPercent),
        key: const Key('golive-setup-percent'),
      ),
      if (meter.complete)
        Text(_l10n.setupComplete, key: const Key('golive-setup-complete'))
      else if (nextStep.isNotEmpty)
        Text(
          _l10n.setupNextStep(_setupStepLabel(nextStep)),
          key: const Key('golive-setup-next-step'),
        )
      else
        Text(_l10n.setupEmpty, key: const Key('golive-setup-empty')),
    ];
    return <Widget>[
      _section('golive-setup-section', _l10n.setupTitle, rows),
    ];
  }

  List<Widget> _signoffSection() {
    final rows = <Widget>[];
    final signoff = _overview.signoff;
    if (!signoff.signed) {
      rows.add(
        Text(_l10n.goLiveSignoffMissing, key: const Key('golive-signoff-none')),
      );
    } else {
      rows.add(
        Text(
          _l10n.goLiveSignedOffBy(
            _ltr(signoff.signedOffAt),
            _ltr(signoff.signedOffBy),
          ),
          key: const Key('golive-signoff-by'),
        ),
      );
      if (signoff.ownerName.trim().isNotEmpty)
        rows.add(Text(_l10n.goLiveOwnerNameLine(signoff.ownerName)));
      if (signoff.rollbackPlan.trim().isNotEmpty) {
        rows.add(
          Text(
            _l10n.goLiveRollbackPlan,
            style: Theme.of(context).textTheme.labelMedium,
          ),
        );
        rows.add(Text(_auto(signoff.rollbackPlan)));
      }
      if (signoff.note.trim().isNotEmpty) rows.add(Text(signoff.note));
    }
    if (widget.canApprove) {
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'golive-signoff-owner',
            'fSignOwner',
            _l10n.goLiveOwnerName,
            enabled: widget.canApprove,
          ),
          _field(
            'golive-signoff-rollback',
            'fSignRollback',
            _l10n.goLiveRollbackPlan,
            enabled: widget.canApprove,
          ),
          _field(
            'golive-signoff-note',
            'fSignNote',
            _l10n.goLiveSignoffNote,
            enabled: widget.canApprove,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: _button(
            'golive-signoff-save',
            _l10n.goLiveSignOff,
            _signOff,
            approver: true,
          ),
        ),
      );
    }
    return <Widget>[
      _section('golive-signoff-section', _l10n.goLiveSignoff, rows),
    ];
  }

  List<Widget> _cutoverSection() {
    final rows = <Widget>[];
    final cutover = _overview.cutover;
    rows.add(
      Text(
        _statusLabel(_overview.status),
        key: const Key('golive-status'),
        style: Theme.of(context).textTheme.titleSmall,
      ),
    );
    if (cutover.live) {
      rows.add(const SizedBox(height: 4));
      rows.add(
        Text(
          _l10n.goLiveLiveBy(_ltr(cutover.at), _ltr(cutover.by)),
          key: const Key('golive-live-by'),
        ),
      );
      if (cutover.note.trim().isNotEmpty) rows.add(Text(cutover.note));
    } else {
      rows.add(const SizedBox(height: 4));
      rows.add(
        Text(
          _l10n.goLiveBlockers,
          style: Theme.of(context).textTheme.labelMedium,
        ),
      );
      if (_overview.blockers.isEmpty) {
        rows.add(
          Text(_l10n.goLiveNoBlockers, key: const Key('golive-no-blockers')),
        );
      }
      for (final code in _overview.blockers) {
        rows.add(Text(_blockerLabel(code), key: Key('golive-blocker-$code')));
      }
      if (widget.canApprove) {
        rows.add(const SizedBox(height: 8));
        rows.add(
          _field(
            'golive-cutover-note',
            'fCutoverNote',
            _l10n.goLiveCutoverNote,
            enabled: widget.canApprove,
          ),
        );
        rows.add(const SizedBox(height: 8));
        rows.add(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _button(
              'golive-cutover-save',
              _l10n.goLiveCutover,
              _cutover,
              approver: true,
            ),
          ),
        );
      }
    }
    return <Widget>[
      _section('golive-cutover-section', _l10n.goLiveStatus, rows),
    ];
  }

  List<Widget> _parallelSection() {
    final rows = <Widget>[];
    if (_overview.parallelDays.isEmpty) {
      rows.add(
        Text(_l10n.goLiveNoParallelDays, key: const Key('golive-no-days')),
      );
    }
    for (final day in _overview.parallelDays) {
      final metrics = <Widget>[
        for (final metric in day.metrics)
          Text(
            _l10n.goLiveMetricLine(
              _ltr(metric.difference),
              metric.label,
              _ltr(metric.registerValue),
              _ltr(metric.systemValue),
            ),
          ),
      ];
      rows.add(
        Container(
          key: Key('golive-day-${day.id}'),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_l10n.goLiveDayLine(_ltr(day.date), day.sourceLabel)),
              if (day.note.trim().isNotEmpty) Text(day.note),
              ...metrics,
              Text(
                day.matched
                    ? _l10n.goLiveDayMatched
                    : _l10n.goLiveDayVariance(day.varianceCount),
              ),
            ],
          ),
        ),
      );
    }
    if (widget.canWrite) {
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'golive-day-date',
            'fDayDate',
            _l10n.goLiveDayDate,
            enabled: widget.canWrite,
          ),
          _field(
            'golive-day-source',
            'fSourceLabel',
            _l10n.goLiveSourceLabel,
            enabled: widget.canWrite,
          ),
          _field(
            'golive-day-note',
            'fDayNote',
            _l10n.goLiveDayNote,
            enabled: widget.canWrite,
          ),
        ]),
      );
      if (_draftMetrics.isNotEmpty) {
        rows.add(const SizedBox(height: 8));
        rows.add(
          Text(
            _l10n.goLiveMetricsReady(_draftMetrics.length),
            key: const Key('golive-metrics-ready'),
          ),
        );
        for (var i = 0; i < _draftMetrics.length; i++) {
          final metric = _draftMetrics[i];
          rows.add(
            Row(
              key: Key('golive-draft-metric-$i'),
              children: <Widget>[
                Expanded(
                  child: Text(
                    _l10n.goLiveMetricLine(
                      _ltr(metric.systemValue - metric.registerValue),
                      metric.label,
                      _ltr(metric.registerValue),
                      _ltr(metric.systemValue),
                    ),
                  ),
                ),
                TextButton(
                  key: Key('golive-metric-remove-$i'),
                  onPressed: _busy ? null : () => _removeMetric(i),
                  child: Text(_l10n.goLiveRemoveMetric),
                ),
              ],
            ),
          );
        }
      }
      rows.add(const SizedBox(height: 8));
      rows.add(
        _formRow(<Widget>[
          _field(
            'golive-metric-key',
            'fMetricKey',
            _l10n.goLiveMetricKey,
            enabled: widget.canWrite,
          ),
          _field(
            'golive-metric-label',
            'fMetricLabel',
            _l10n.goLiveMetricLabel,
            enabled: widget.canWrite,
          ),
          _field(
            'golive-metric-register',
            'fMetricRegister',
            _l10n.goLiveRegisterValue,
            enabled: widget.canWrite,
          ),
          _field(
            'golive-metric-system',
            'fMetricSystem',
            _l10n.goLiveSystemValue,
            enabled: widget.canWrite,
          ),
        ]),
      );
      rows.add(const SizedBox(height: 8));
      rows.add(
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            OutlinedButton(
              key: const Key('golive-metric-add'),
              onPressed: widget.canWrite && !_busy ? _addMetric : null,
              child: Text(_l10n.goLiveAddMetric),
            ),
            _button('golive-day-save', _l10n.goLiveRecordDay, _recordDay),
          ],
        ),
      );
    }
    return <Widget>[
      _section('golive-parallel-section', _l10n.goLiveParallelDays, rows),
    ];
  }

  List<Widget> _varianceSection() {
    final rows = <Widget>[];
    if (_overview.variances.isEmpty) {
      rows.add(
        Text(_l10n.goLiveNoVariances, key: const Key('golive-no-variances')),
      );
    }
    for (final variance in _overview.variances) {
      final children = <Widget>[
        Text(
          _l10n.goLiveMetricLine(
            _ltr(variance.difference),
            variance.metricLabel,
            _ltr(variance.registerValue),
            _ltr(variance.systemValue),
          ),
        ),
        Text(
          '${_varianceStatusLabel(variance.status)} · ${_ltr(variance.date)}',
        ),
      ];
      if (variance.explanation.trim().isNotEmpty)
        children.add(Text(variance.explanation));
      if (variance.resolvedBy.trim().isNotEmpty)
        children.add(
          Text(
            _l10n.goLiveVarianceResolvedLine(
              _ltr(variance.resolvedAt),
              _ltr(variance.resolvedBy),
            ),
            key: Key('golive-variance-resolved-${variance.id}'),
          ),
        );
      if (variance.open && widget.canApprove) {
        children.add(const SizedBox(height: 8));
        children.add(
          _field(
            'golive-variance-explanation-${variance.id}',
            'fVar-${variance.id}',
            _l10n.goLiveVarianceExplanation,
            enabled: widget.canApprove,
          ),
        );
        children.add(const SizedBox(height: 8));
        children.add(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: _button(
              'golive-variance-resolve-${variance.id}',
              _l10n.goLiveResolveVariance,
              () => _resolveVariance(variance),
              approver: true,
            ),
          ),
        );
      }
      rows.add(
        Container(
          key: Key('golive-variance-${variance.id}'),
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      );
    }
    return <Widget>[
      _section('golive-variance-section', _l10n.goLiveVariances, rows),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canRead) {
      return Center(
        key: const Key('golive-denied'),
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
            key: const Key('golive-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner('golive-cached', _l10n.goLiveCached),
          if (!widget.canWrite &&
              !widget.canApprove &&
              !_loading &&
              _error == null)
            _banner('golive-read-only', _l10n.goLiveReadOnly),
          if (_actionError != null && !_conflict)
            _banner(
              'golive-action-error',
              _errorText(_actionError!),
              error: true,
            ),
          if (_actionError != null && _conflict)
            _banner('golive-conflict', _errorText(_actionError!), error: true),
          if (queued > 0) _banner('golive-queued', _l10n.goLiveQueued(queued)),
          if (_notice != null) _banner('golive-notice', _notice!),
          if (queued > 0 && !_busy && !_loading)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const Key('golive-flush'),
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
                      key: const Key('golive-error'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('golive-retry'),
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
                key: const Key('golive-scroll'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_overview.empty)
                      Card(
                        key: const Key('golive-empty'),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_l10n.goLiveEmpty),
                        ),
                      ),
                    ..._gateSection(),
                    ..._setupReadinessSection(),
                    ..._signoffSection(),
                    ..._cutoverSection(),
                    ..._parallelSection(),
                    ..._varianceSection(),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
