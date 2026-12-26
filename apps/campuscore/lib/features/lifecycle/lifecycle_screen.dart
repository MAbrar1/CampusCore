import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'lifecycle_models.dart';
import 'lifecycle_repository.dart';

/// The lifecycle workspace (FAM-18): people states, graduation, certificates,
/// alumni donations, retention rules and owner-approved purges.
///
/// States: loading, empty, error with retry, permission denied, offline saved
/// snapshot and ready. Writes are queued offline with a stable operation id and
/// replayed in order; a rule conflict is shown as a banner, never hidden.
class LifecycleScreen extends StatefulWidget {
  const LifecycleScreen({
    super.key,
    required this.repository,
    this.canRead = true,
    this.canWrite = false,
    this.canApprove = false,
  });

  final LifecycleRepository repository;
  final bool canRead;
  final bool canWrite;
  final bool canApprove;

  @override
  State<LifecycleScreen> createState() => _LifecycleScreenState();
}

class _LifecycleScreenState extends State<LifecycleScreen> {
  final Map<String, TextEditingController> _controls =
      <String, TextEditingController>{};
  final Map<String, String> _ops = <String, String>{};
  final Map<String, bool> _flags = <String, bool>{
    'pHold': false,
    'psExport': true,
  };

  LifecycleOverview _overview = const LifecycleOverview();
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  LifecycleRepositoryException? _error;
  LifecycleRepositoryException? _actionError;
  bool _conflict = false;
  String? _notice;
  String? _dryRunText;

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

  /// Keeps a machine value (id, serial, date, timestamp) left to right inside
  /// right-to-left Urdu text, so the bidi algorithm does not reorder it.
  String _ltr(Object? value) => '\u2066${value ?? ''}\u2069';

  String _yesNo(bool value) => value ? _l10n.lifecycleYes : _l10n.lifecycleNo;

  /// Known server codes get localized labels; unknown codes stay visible LTR.
  String _serverLabel(String value) {
    if (value.trim().isEmpty) return '';
    final label = switch (value.trim().toLowerCase()) {
      'student' => _l10n.lifecycleKindStudent,
      'staff' => _l10n.lifecycleKindStaff,
      'active' => _l10n.lifecycleStateActive,
      'graduating' => _l10n.lifecycleStateGraduating,
      'passed_out' => _l10n.lifecycleStatePassedOut,
      'grace' => _l10n.lifecycleStateGrace,
      'deactivated' => _l10n.lifecycleStateDeactivated,
      'archived' => _l10n.lifecycleStateArchived,
      'verification_only' => _l10n.lifecycleStateVerificationOnly,
      'withdrawn' => _l10n.lifecycleStateWithdrawn,
      'transferred' => _l10n.lifecycleStateTransferred,
      'committed' => _l10n.lifecycleGradStatusCommitted,
      'undone' => _l10n.lifecycleGradStatusUndone,
      'leaving' => _l10n.lifecycleCertTypeLeaving,
      'character' => _l10n.lifecycleCertTypeCharacter,
      'graduation' => _l10n.lifecycleCertTypeGraduation,
      'bonafide' => _l10n.lifecycleCertTypeBonafide,
      'fee_clearance' => _l10n.lifecycleCertTypeFeeClearance,
      'transfer' => _l10n.lifecycleCertTypeTransfer,
      'valid' => _l10n.lifecycleCertStatusValid,
      'revoked' => _l10n.lifecycleCertStatusRevoked,
      'invited' => _l10n.lifecycleAlumniStatusInvited,
      'scheduled' => _l10n.lifecyclePurgeStatusScheduled,
      'approved' => _l10n.lifecyclePurgeStatusApproved,
      'executed' => _l10n.lifecyclePurgeStatusExecuted,
      'certificates' => _l10n.lifecycleDataClassCertificates,
      'graduation_previews' => _l10n.lifecycleDataClassGraduationPreviews,
      'alumni_records' => _l10n.lifecycleDataClassAlumniRecords,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  String _errorText(LifecycleRepositoryException error) {
    final urdu = Localizations.maybeLocaleOf(context)?.languageCode == 'ur';
    if (!urdu && error.message.trim().isNotEmpty) return error.message;
    if (error.isOffline) return _l10n.lifecycleErrorOffline;
    if (error.code == 'permission_missing' ||
        error.code == 'permission_denied' ||
        error.code == 'branch_scope') {
      return _l10n.lifecycleErrorPermission;
    }
    if (error.code == 'not_found') return _l10n.lifecycleErrorNotFound;
    if (error.isRuleConflict) return _l10n.lifecycleErrorConflict;
    return _l10n.lifecycleErrorGeneric;
  }

  TextEditingController _ctl(String key) =>
      _controls.putIfAbsent(key, () => TextEditingController());

  String _opId(String key) => _ops.putIfAbsent(
    key,
    () => '$key-${DateTime.now().microsecondsSinceEpoch}-${_controls.length}',
  );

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
    } on LifecycleRepositoryException catch (error) {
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
    } on LifecycleRepositoryException catch (_) {
      // The accepted change is already recorded; keep the visible overview.
    }
  }

  Future<void> _perform(
    Future<LifecycleCommandResult> Function() command,
    String okMessage, {
    void Function(LifecycleCommandResult result)? onResult,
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
      if (result.queued) {
        setState(() {
          _notice = _l10n.lifecycleNoticeQueued;
        });
      } else {
        onResult?.call(result);
        setState(() => _notice ??= okMessage);
        await _refreshQuietly();
      }
    } on LifecycleRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
        if (error.isOffline) {
          _notice = _l10n.lifecycleNoticeOffline;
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
          _notice = _l10n.lifecycleNoticeStillOffline;
        });
      } else {
        setState(() => _notice = _l10n.lifecycleNoticeQueuedSent);
        await _refreshQuietly();
      }
    } on LifecycleRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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

  Widget _field(String key, String controllerKey, String label) {
    return TextField(
      key: Key(key),
      controller: _ctl(controllerKey),
      enabled: widget.canWrite && !_busy,
      decoration: InputDecoration(labelText: label, isDense: true),
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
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

  Widget _button(String key, String label, VoidCallback? onPressed) {
    return FilledButton(
      key: Key(key),
      onPressed: widget.canWrite && !_busy ? onPressed : null,
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canRead) {
      return Center(
        key: const Key('lifecycle-denied'),
        child: Text(_l10n.lifecycleDenied),
      );
    }
    final queued = widget.repository.queuedCount;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _l10n.lifecycleTitle,
            key: const Key('lifecycle-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner(
              'lifecycle-cached',
              _overview.generatedAt.isEmpty
                  ? _l10n.lifecycleCached
                  : _l10n.lifecycleCachedFrom(_ltr(_overview.generatedAt)),
            ),
          if (!widget.canWrite && !_loading && _error == null)
            _banner('lifecycle-read-only', _l10n.lifecycleReadOnly),
          if (_actionError != null)
            _banner(
              'lifecycle-action-error',
              _errorText(_actionError!),
              error: true,
            ),
          if (_conflict)
            _banner('lifecycle-conflict', _l10n.lifecycleConflict, error: true),
          if (queued > 0)
            _banner('lifecycle-queued', _l10n.lifecycleQueued(queued)),
          if (_notice != null) _banner('lifecycle-notice', _notice!),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      _errorText(_error!),
                      key: const Key('lifecycle-error'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('lifecycle-retry'),
                      onPressed: _busy ? null : _load,
                      child: Text(_l10n.lifecycleRetry),
                    ),
                  ],
                ),
              ),
            )
          else if (!_loading)
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (queued > 0)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton(
                          key: const Key('lifecycle-flush'),
                          onPressed: _busy ? null : _flush,
                          child: Text(_l10n.lifecycleFlush),
                        ),
                      ),
                    if (_overview.isEmpty)
                      Card(
                        key: const Key('lifecycle-empty'),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_l10n.lifecycleEmpty),
                        ),
                      ),
                    _settingsSection(),
                    _peopleSection(),
                    _graduationSection(),
                    _certificatesSection(),
                    _alumniSection(),
                    _retentionSection(),
                    _purgesSection(),
                  ],
                ),
              ),
            )
          else
            const Expanded(child: SizedBox.shrink()),
        ],
      ),
    );
  }

  Widget _settingsSection() {
    final settings = _overview.settings;
    return _section(_l10n.lifecycleWindows, <Widget>[
      Text(
        _l10n.lifecycleWindowsSummary(settings.graceDays, settings.undoDays),
        key: const Key('lifecycle-settings-summary'),
      ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-set-grace',
              'setGrace',
              _l10n.lifecycleGraceDays,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-set-undo',
              'setUndo',
              _l10n.lifecycleUndoDays,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-set-save', _l10n.lifecycleSaveWindows, () {
            final op = _opId('lifecycle-set-save');
            _perform(
              () => widget.repository.configureSettings(
                operationId: op,
                graceDays:
                    int.tryParse(_ctl('setGrace').text.trim()) ??
                    settings.graceDays,
                undoDays:
                    int.tryParse(_ctl('setUndo').text.trim()) ??
                    settings.undoDays,
              ),
              _l10n.lifecycleSettingsSaved,
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-set-save');
            });
          }),
        ],
      ),
    ]);
  }

  Widget _peopleSection() {
    return _section(_l10n.lifecyclePeople, <Widget>[
      if (_overview.people.isEmpty) Text(_l10n.lifecycleNoPeople),
      for (final person in _overview.people)
        Card(
          key: Key('lifecycle-person-${person.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_ltr(person.reference)} · ${_serverLabel(person.kind)} · ${_serverLabel(person.state)}',
                ),
                Text(
                  '${_l10n.lifecycleCohort}: ${_ltr(person.cohort)} · ${_l10n.lifecycleEffective}: ${_ltr(person.effectiveDate)}'
                  '${person.graceUntil.isEmpty ? '' : ' · ${_l10n.lifecycleGraceUntil}: ${_ltr(person.graceUntil)}'}',
                ),
                if (person.accessBanned) Text(_l10n.lifecycleLoginBanned),
                if (person.identifierRetired)
                  Text(_l10n.lifecycleIdentifierRetired),
                if (person.parentAccessEnded)
                  Text(_l10n.lifecycleParentAccessEnded),
                if (person.duesOutstandingMinor > 0 || person.clearanceHold)
                  Text(
                    '${_l10n.lifecycleClearance}: '
                    '${person.duesOutstandingMinor > 0 ? _l10n.lifecycleDuesPending : ''}'
                    '${person.duesOutstandingMinor > 0 && person.clearanceHold ? ', ' : ''}'
                    '${person.clearanceHold ? _l10n.lifecycleHold : ''}',
                  ),
                if (person.history.isNotEmpty)
                  Text(
                    '${_l10n.lifecycleHistory}: '
                    '${person.history.map((item) => '${_serverLabel(item.from)}→${_serverLabel(item.to)} (${item.reason})').join(' | ')}',
                  ),
              ],
            ),
          ),
        ),
      const Divider(),
      Text(
        _l10n.lifecycleRegisterPerson,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Row(
        children: <Widget>[
          Expanded(
            child: _field('lifecycle-p-kind', 'pKind', _l10n.lifecycleKind),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field('lifecycle-p-ref', 'pRef', _l10n.lifecycleReference),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-p-cohort',
              'pCohort',
              _l10n.lifecycleCohort,
            ),
          ),
        ],
      ),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-p-dues',
              'pDues',
              _l10n.lifecycleDuesOutstanding,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: CheckboxListTile(
              key: const Key('lifecycle-p-hold'),
              value: _flags['pHold'] ?? false,
              onChanged: widget.canWrite && !_busy
                  ? (value) => setState(() => _flags['pHold'] = value ?? false)
                  : null,
              title: Text(_l10n.lifecycleClearanceHold),
              dense: true,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-p-save', _l10n.lifecycleRegister, () {
            final op = _opId('lifecycle-p-save');
            _perform(
              () => widget.repository.registerPerson(
                operationId: op,
                kind: _ctl('pKind').text.trim().isEmpty
                    ? 'student'
                    : _ctl('pKind').text,
                reference: _ctl('pRef').text,
                cohort: _ctl('pCohort').text,
                duesOutstandingMinor:
                    int.tryParse(_ctl('pDues').text.trim()) ?? 0,
                clearanceHold: _flags['pHold'] ?? false,
              ),
              _l10n.lifecyclePersonRegistered,
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-p-save');
            });
          }),
        ],
      ),
      const Divider(),
      Text(
        _l10n.lifecycleApplyTransitionHeading,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-t-person',
              'tPerson',
              _l10n.lifecyclePersonId,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-t-state',
              'tState',
              _l10n.lifecycleToState,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-t-date',
              'tDate',
              _l10n.lifecycleEffectiveDate,
            ),
          ),
        ],
      ),
      Row(
        children: <Widget>[
          Expanded(
            flex: 2,
            child: _field(
              'lifecycle-t-reason',
              'tReason',
              _l10n.lifecycleReason,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-t-save', _l10n.lifecycleApplyTransition, () {
            final op = _opId('lifecycle-t-save');
            _perform(
              () => widget.repository.transitionPerson(
                operationId: op,
                personId: _ctl('tPerson').text,
                toState: _ctl('tState').text,
                reason: _ctl('tReason').text,
                effectiveDate: _ctl('tDate').text,
              ),
              _l10n.lifecycleTransitionApplied,
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-t-save');
            });
          }),
        ],
      ),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-u-transition',
              'uTransition',
              _l10n.lifecycleTransitionId,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: _field(
              'lifecycle-u-reason',
              'uReason',
              _l10n.lifecycleUndoReason,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-u-save', _l10n.lifecycleUndoTransition, () {
            final op = _opId('lifecycle-u-save');
            _perform(
              () => widget.repository.undoTransition(
                operationId: op,
                personId: _ctl('tPerson').text,
                transitionId: _ctl('uTransition').text,
                reason: _ctl('uReason').text,
              ),
              _l10n.lifecycleTransitionUndone,
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-u-save');
            });
          }),
        ],
      ),
    ]);
  }

  Widget _graduationSection() {
    return _section(_l10n.lifecycleGraduation, <Widget>[
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-g-cohort',
              'gCohort',
              _l10n.lifecycleCohort,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-g-date',
              'gDate',
              _l10n.lifecycleEffectiveDate,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-g-preview', _l10n.lifecyclePreviewDryRun, () {
            final op = _opId('lifecycle-g-preview');
            _perform(
              () => widget.repository.previewGraduation(
                operationId: op,
                cohort: _ctl('gCohort').text,
                effectiveDate: _ctl('gDate').text,
              ),
              _l10n.lifecycleDryRunSaved,
              onResult: (result) {
                final dry = LifecycleDryRun.fromJson(result.data);
                _ctl('gDryRun').text = dry.id;
                _dryRunText = _l10n.lifecycleDryRunResult(
                  _ltr(dry.id),
                  dry.ready,
                  dry.blocked,
                );
              },
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-g-preview');
            });
          }),
        ],
      ),
      if (_dryRunText != null)
        Text(_dryRunText!, key: const Key('lifecycle-g-result')),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-g-dryrun',
              'gDryRun',
              _l10n.lifecycleDryRunId,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-g-reason',
              'gReason',
              _l10n.lifecycleCommitReason,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-g-commit', _l10n.lifecycleCommitGraduation, () {
            final op = _opId('lifecycle-g-commit');
            _perform(
              () => widget.repository.commitGraduation(
                operationId: op,
                dryRunId: _ctl('gDryRun').text,
                reason: _ctl('gReason').text,
              ),
              _l10n.lifecycleGraduationCommitted,
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-g-commit');
            });
          }),
        ],
      ),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-g-override-by',
              'gOverrideBy',
              _l10n.lifecycleOverrideBy,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-g-override-reason',
              'gOverrideReason',
              _l10n.lifecycleOverrideReason,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      if (_overview.graduationRuns.isNotEmpty)
        for (final run in _overview.graduationRuns)
          Text(
            key: Key('lifecycle-gradrun-${run.id}'),
            '${_ltr(run.cohort)} · ${_serverLabel(run.status)} · ${run.personIds.length} ${_l10n.lifecyclePeopleUnit} · '
            '${_l10n.lifecycleUndoUntil}: ${_ltr(run.undoUntil)}'
            '${run.clearanceOverride ? ' · ${_l10n.lifecycleClearanceOverride}' : ''}',
          ),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-g-undorun',
              'gUndoRun',
              _l10n.lifecycleGraduationRunId,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-g-undo-reason',
              'gUndoReason',
              _l10n.lifecycleUndoReason,
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            key: const Key('lifecycle-g-undo'),
            onPressed: widget.canWrite && !_busy
                ? () {
                    final op = _opId('lifecycle-g-undo');
                    _perform(
                      () => widget.repository.undoGraduation(
                        operationId: op,
                        runId: _ctl('gUndoRun').text,
                        reason: _ctl('gUndoReason').text,
                      ),
                      _l10n.lifecycleGraduationUndone,
                    ).then((_) {
                      if (_actionError == null) _ops.remove('lifecycle-g-undo');
                    });
                  }
                : null,
            child: Text(_l10n.lifecycleUndoGraduation),
          ),
        ],
      ),
    ]);
  }

  Widget _certificatesSection() {
    return _section(_l10n.lifecycleCertificates, <Widget>[
      if (_overview.certificateSerialGaps.isNotEmpty)
        _banner(
          'lifecycle-cert-gaps',
          _l10n.lifecycleCertificateGaps(
            _ltr(_overview.certificateSerialGaps.join(', ')),
          ),
          error: true,
        ),
      if (_overview.certificateDuplicateSerials.isNotEmpty)
        _banner(
          'lifecycle-cert-duplicates',
          _l10n.lifecycleCertificateDuplicates(
            _ltr(_overview.certificateDuplicateSerials.join(', ')),
          ),
          error: true,
        ),
      if (_overview.certificates.isEmpty) Text(_l10n.lifecycleNoCertificates),
      if (_overview.certificates.any((cert) => cert.status != 'revoked'))
        _field(
          'lifecycle-c-revoke-reason',
          'cRevokeReason',
          _l10n.lifecycleRevokeReason,
        ),
      const SizedBox(height: 8),
      for (final cert in _overview.certificates)
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                key: Key('lifecycle-cert-${cert.serial}'),
                '${_ltr(cert.serial)} · ${_ltr(cert.personId)} · ${_serverLabel(cert.type)} · ${_serverLabel(cert.status)}'
                '${cert.duplicate ? ' · ${_l10n.lifecycleDuplicate} (${_ltr(cert.watermark)})' : ''}',
              ),
            ),
            if (cert.status != 'revoked')
              TextButton(
                key: Key('lifecycle-cert-revoke-${cert.serial}'),
                onPressed: widget.canWrite && !_busy
                    ? () {
                        final op = _opId(
                          'lifecycle-cert-revoke-${cert.serial}',
                        );
                        _perform(
                          () => widget.repository.revokeCertificate(
                            operationId: op,
                            serial: cert.serial,
                            reason: _ctl('cRevokeReason').text,
                          ),
                          _l10n.lifecycleCertificateRevoked,
                        ).then((_) {
                          if (_actionError == null)
                            _ops.remove('lifecycle-cert-revoke-${cert.serial}');
                        });
                      }
                    : null,
                child: Text(_l10n.lifecycleRevokeCertificate),
              ),
          ],
        ),
      const Divider(),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-c-person',
              'cPerson',
              _l10n.lifecyclePersonId,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-c-type',
              'cType',
              _l10n.lifecycleCertificateType,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-c-reason',
              'cReason',
              _l10n.lifecycleReason,
            ),
          ),
        ],
      ),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-c-dup-by',
              'cDupBy',
              _l10n.lifecycleDuplicateApprovedBy,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-c-dup-reason',
              'cDupReason',
              _l10n.lifecycleDuplicateReason,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-c-issue', _l10n.lifecycleIssueCertificate, () {
            final op = _opId('lifecycle-c-issue');
            _perform(
              () => widget.repository.issueCertificate(
                operationId: op,
                personId: _ctl('cPerson').text,
                type: _ctl('cType').text,
                reason: _ctl('cReason').text,
                duplicateApprovedBy: _ctl('cDupBy').text,
                duplicateReason: _ctl('cDupReason').text,
              ),
              _l10n.lifecycleCertificateIssued,
              onResult: (result) {
                final cert = LifecycleCertificate.fromJson(result.data);
                if (cert.verifyToken.isNotEmpty) {
                  _notice = _l10n.lifecycleVerifyToken(
                    _ltr(cert.verifyToken),
                    _ltr(cert.qrPayload),
                  );
                }
              },
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-c-issue');
            });
          }),
        ],
      ),
    ]);
  }

  Widget _alumniSection() {
    return _section(_l10n.lifecycleAlumni, <Widget>[
      if (_overview.alumni.isEmpty) Text(_l10n.lifecycleNoAlumni),
      for (final alumni in _overview.alumni)
        Text(
          key: Key('lifecycle-alumni-${alumni.id}'),
          '${_ltr(alumni.reference)} · ${_ltr(alumni.cohort)} · ${_serverLabel(alumni.status)}',
        ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-d-alumni',
              'dAlumni',
              _l10n.lifecycleAlumniId,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-d-amount',
              'dAmount',
              _l10n.lifecycleAmountMinor,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-d-currency',
              'dCurrency',
              _l10n.lifecycleCurrency,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-d-reason',
              'dReason',
              _l10n.lifecycleReason,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-d-save', _l10n.lifecycleRecordDonation, () {
            final op = _opId('lifecycle-d-save');
            _perform(
              () => widget.repository.recordDonation(
                operationId: op,
                alumniId: _ctl('dAlumni').text,
                amountMinor: int.tryParse(_ctl('dAmount').text.trim()) ?? 0,
                currency: _ctl('dCurrency').text.trim().isEmpty
                    ? 'PKR'
                    : _ctl('dCurrency').text,
                reason: _ctl('dReason').text,
              ),
              _l10n.lifecycleDonationRecorded,
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-d-save');
            });
          }),
        ],
      ),
      if (_overview.donations.isNotEmpty)
        for (final donation in _overview.donations)
          Text(
            key: Key('lifecycle-donation-${donation.receiptNo}'),
            '${_ltr(donation.receiptNo)} · ${_ltr('${donation.amountMinor} ${donation.currency}')} · '
            '${_l10n.lifecycleFeeTotalsExcluded}: ${_yesNo(donation.feeTotalsExcluded)} · '
            '${_l10n.lifecycleJournal}: ${_ltr(donation.journalId)}',
          ),
    ]);
  }

  Widget _retentionSection() {
    return _section(_l10n.lifecycleRetentionRules, <Widget>[
      if (_overview.retention.isEmpty) Text(_l10n.lifecycleNoRetention),
      for (final rule in _overview.retention)
        Text(
          '${_serverLabel(rule.dataClass)}: ${rule.retentionDays} ${_l10n.lifecycleDays}',
        ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-r-class',
              'rClass',
              _l10n.lifecycleDataClass,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _field(
              'lifecycle-r-days',
              'rDays',
              _l10n.lifecycleRetentionDays,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-r-save', _l10n.lifecycleSaveRetention, () {
            final op = _opId('lifecycle-r-save');
            _perform(
              () => widget.repository.configureRetention(
                operationId: op,
                dataClass: _ctl('rClass').text.trim().isEmpty
                    ? 'certificates'
                    : _ctl('rClass').text,
                retentionDays: int.tryParse(_ctl('rDays').text.trim()) ?? 365,
              ),
              _l10n.lifecycleRetentionSaved,
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-r-save');
            });
          }),
        ],
      ),
    ]);
  }

  Widget _purgesSection() {
    return _section(_l10n.lifecyclePurges, <Widget>[
      if (_overview.purges.isEmpty) Text(_l10n.lifecycleNoPurges),
      for (final purge in _overview.purges)
        Card(
          key: Key('lifecycle-purge-${purge.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_serverLabel(purge.dataClass)} · ${_serverLabel(purge.status)} · ${purge.reason}',
                ),
                Text(
                  '${_l10n.lifecycleScheduledFor}: ${_ltr(purge.scheduledFor)}'
                  '${purge.exportOffered ? ' · ${_l10n.lifecycleExportOffered}' : ''}'
                  '${purge.proofHash.isEmpty ? '' : ' · ${_l10n.lifecycleProof}: ${_ltr(purge.proofHash)}'}',
                ),
                Row(
                  children: <Widget>[
                    if (purge.status == 'scheduled' && widget.canApprove)
                      TextButton(
                        key: Key('lifecycle-purge-approve-${purge.id}'),
                        onPressed: _busy
                            ? null
                            : () {
                                final op = _opId(
                                  'lifecycle-purge-approve-${purge.id}',
                                );
                                _perform(
                                  () => widget.repository.approvePurge(
                                    operationId: op,
                                    purgeId: purge.id,
                                  ),
                                  _l10n.lifecyclePurgeApproved,
                                ).then((_) {
                                  if (_actionError == null)
                                    _ops.remove(
                                      'lifecycle-purge-approve-${purge.id}',
                                    );
                                });
                              },
                        child: Text(_l10n.lifecycleApprovePurge),
                      ),
                    if (purge.status == 'approved')
                      TextButton(
                        key: Key('lifecycle-purge-execute-${purge.id}'),
                        onPressed: widget.canWrite && !_busy
                            ? () {
                                final op = _opId(
                                  'lifecycle-purge-execute-${purge.id}',
                                );
                                _perform(
                                  () => widget.repository.executePurge(
                                    operationId: op,
                                    purgeId: purge.id,
                                  ),
                                  _l10n.lifecyclePurgeExecuted,
                                ).then((_) {
                                  if (_actionError == null)
                                    _ops.remove(
                                      'lifecycle-purge-execute-${purge.id}',
                                    );
                                });
                              }
                            : null,
                        child: Text(_l10n.lifecycleExecutePurge),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          Expanded(
            child: _field(
              'lifecycle-ps-class',
              'psClass',
              _l10n.lifecycleDataClass,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: _field(
              'lifecycle-ps-reason',
              'psReason',
              _l10n.lifecycleReason,
            ),
          ),
        ],
      ),
      Row(
        children: <Widget>[
          Expanded(
            child: CheckboxListTile(
              key: const Key('lifecycle-ps-export'),
              value: _flags['psExport'] ?? true,
              onChanged: widget.canWrite && !_busy
                  ? (value) =>
                        setState(() => _flags['psExport'] = value ?? false)
                  : null,
              title: Text(_l10n.lifecycleExportBeforePurge),
              dense: true,
            ),
          ),
          const SizedBox(width: 8),
          _button('lifecycle-ps-save', _l10n.lifecycleSchedulePurge, () {
            final op = _opId('lifecycle-ps-save');
            _perform(
              () => widget.repository.schedulePurge(
                operationId: op,
                dataClass: _ctl('psClass').text.trim().isEmpty
                    ? 'certificates'
                    : _ctl('psClass').text,
                reason: _ctl('psReason').text,
                exportOffered: _flags['psExport'] ?? true,
              ),
              _l10n.lifecyclePurgeScheduled,
            ).then((_) {
              if (_actionError == null) _ops.remove('lifecycle-ps-save');
            });
          }),
        ],
      ),
    ]);
  }
}
