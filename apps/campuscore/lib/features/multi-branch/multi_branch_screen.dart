import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'multi_branch_models.dart';
import 'multi_branch_repository.dart';

/// The multi-branch group workspace (FAM-20): group dashboard and branch
/// comparison, student transfers with two approvals and a reversal window,
/// inter-branch ledger with consolidated books, and group fee structures with
/// controlled branch overrides.
///
/// States: loading, empty, error with retry, permission denied, offline saved
/// snapshot and ready. Writes are queued offline with a stable operation id and
/// replayed in order; a rule conflict is shown as a banner, never hidden.
class MultiBranchScreen extends StatefulWidget {
  const MultiBranchScreen({
    super.key,
    required this.repository,
    this.canRead = true,
    this.canWrite = false,
    this.canApprove = false,
  });

  final MultiBranchRepository repository;
  final bool canRead;
  final bool canWrite;
  final bool canApprove;

  @override
  State<MultiBranchScreen> createState() => _MultiBranchScreenState();
}

class _MultiBranchScreenState extends State<MultiBranchScreen> {
  final Map<String, TextEditingController> _controls =
      <String, TextEditingController>{};
  final Map<String, String> _ops = <String, String>{};
  final Map<String, bool> _flags = <String, bool>{
    'fLocked': false,
    'fPublish': false,
  };

  MultiBranchOverview _overview = const MultiBranchOverview();
  bool _loading = true;
  bool _busy = false;
  bool _cached = false;
  MultiBranchRepositoryException? _error;
  MultiBranchRepositoryException? _actionError;
  bool _conflict = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    _controls['bAsOf'] = TextEditingController(
      text: '${now.year}-${two(now.month)}-${two(now.day)}',
    );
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

  /// Keeps a machine value (id, date, timestamp) left to right inside
  /// right-to-left Urdu text, so the bidi algorithm does not reorder it.
  String _ltr(Object? value) => '\u2066${value ?? ''}\u2069';

  String _statusLabel(String value) {
    final label = switch (value.trim().toLowerCase()) {
      'pending' => _l10n.multiBranchStatusPending,
      'approved' => _l10n.multiBranchStatusApproved,
      'reversed' => _l10n.multiBranchStatusReversed,
      'posted' => _l10n.multiBranchStatusPosted,
      'draft' => _l10n.multiBranchStatusDraft,
      'published' => _l10n.multiBranchStatusPublished,
      _ => null,
    };
    return label ?? _ltr(value);
  }

  String _riskLabel(String code) {
    return switch (code.trim()) {
      'stale' => _l10n.multiBranchRiskStale(_overview.settings.staleAfterHours),
      'low_collection' => _l10n.multiBranchRiskLowCollection,
      'low_attendance' => _l10n.multiBranchRiskLowAttendance,
      'stale_branch' => _l10n.multiBranchRiskStale(
        _overview.settings.staleAfterHours,
      ),
      'pending_transfer' ||
      'pending_inter_branch' => _l10n.multiBranchPendingApproval,
      _ => _ltr(code),
    };
  }

  String _errorText(MultiBranchRepositoryException error) {
    final urdu = Localizations.maybeLocaleOf(context)?.languageCode == 'ur';
    if (!urdu && error.message.trim().isNotEmpty) return error.message;
    if (error.isOffline) return _l10n.multiBranchErrorOffline;
    if (error.code == 'permission_missing' ||
        error.code == 'permission_denied' ||
        error.code == 'branch_scope' ||
        error.code == 'tenant_scope') {
      return _l10n.multiBranchErrorPermission;
    }
    if (error.code == 'not_found') return _l10n.multiBranchErrorNotFound;
    if (error.isRuleConflict) return _l10n.multiBranchErrorConflict;
    return _l10n.multiBranchErrorGeneric;
  }

  String _branchName(String branchId) {
    for (final branch in _overview.branches) {
      if (branch.branchId == branchId) return branch.branchName;
    }
    return _ltr(branchId);
  }

  /// Localized "from to" route with both branch names bidi-isolated.
  String _fromTo(String fromId, String toId) => _l10n.multiBranchFromTo(
    _ltr(_branchName(fromId)),
    _ltr(_branchName(toId)),
  );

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
    } on MultiBranchRepositoryException catch (error) {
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
    } on MultiBranchRepositoryException catch (_) {
      // The accepted change is already recorded; keep the visible overview.
    }
  }

  Future<void> _perform(
    Future<MultiBranchCommandResult> Function() command,
    String okMessage,
  ) async {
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
          _notice = _l10n.multiBranchNoticeOffline;
        });
      } else {
        setState(() => _notice ??= okMessage);
        await _refreshQuietly();
      }
    } on MultiBranchRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _actionError = error;
        _conflict = error.isRuleConflict;
        if (error.isOffline) {
          _notice = _l10n.multiBranchNoticeOffline;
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
          _notice = _l10n.multiBranchStillOffline;
        });
      } else {
        setState(() => _notice = _l10n.multiBranchQueuedSent);
        await _refreshQuietly();
      }
    } on MultiBranchRepositoryException catch (error) {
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

  /// Lays form fields in one row on desktop and stacks them on narrow screens,
  /// so long English or Urdu labels stay readable and controls stay usable.
  Widget _formRow(List<Widget> children, {List<int>? flex}) {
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
              Expanded(
                flex: flex != null && i < flex.length ? flex[i] : 1,
                child: children[i],
              ),
            ],
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.canRead) {
      return Center(
        key: const Key('multi-branch-denied'),
        child: Text(_l10n.multiBranchDenied),
      );
    }
    final queued = widget.repository.queuedCount;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            _l10n.multiBranchTitle,
            key: const Key('multi-branch-title'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 8),
          if (_cached && !_loading && _error == null)
            _banner('multi-branch-cached', _l10n.multiBranchCached),
          if (!widget.canWrite && !_loading && _error == null)
            _banner('multi-branch-read-only', _l10n.multiBranchReadOnly),
          if (_actionError != null && !_conflict)
            _banner(
              'multi-branch-action-error',
              _errorText(_actionError!),
              error: true,
            ),
          if (_actionError != null && _conflict)
            _banner(
              'multi-branch-conflict',
              _errorText(_actionError!),
              error: true,
            ),
          if (queued > 0)
            _banner('multi-branch-queued', _l10n.multiBranchQueued(queued)),
          if (_notice != null) _banner('multi-branch-notice', _notice!),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      _errorText(_error!),
                      key: const Key('multi-branch-error'),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const Key('multi-branch-retry'),
                      onPressed: _busy ? null : _load,
                      child: Text(_l10n.multiBranchRetry),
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
                          key: const Key('multi-branch-flush'),
                          onPressed: _busy ? null : _flush,
                          child: Text(_l10n.multiBranchFlush),
                        ),
                      ),
                    if (_overview.isEmpty)
                      Card(
                        key: const Key('multi-branch-empty'),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(_l10n.multiBranchEmpty),
                        ),
                      ),
                    _dashboardSection(),
                    _delegationSection(),
                    _transfersSection(),
                    _ledgerSection(),
                    _feesSection(),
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

  Widget _dashboardSection() {
    final totals = _overview.liveTotals;
    final percent = (int bps) => '${(bps / 100).toStringAsFixed(1)}%';
    return _section(_l10n.multiBranchDashboard, <Widget>[
      Text(
        _l10n.multiBranchLiveTotals,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(
        key: const Key('multi-branch-totals'),
        '${_l10n.multiBranchFreshBranches(totals.freshBranches)} · '
        '${_l10n.multiBranchStaleBranches(totals.staleBranches)} · '
        '${_l10n.multiBranchActiveStudents}: ${_ltr(totals.activeStudents)} · '
        '${_l10n.multiBranchCollected}: ${_ltr(totals.feeCollectedMinor)} · '
        '${_l10n.multiBranchPerStudent}: ${_ltr(totals.collectedPerStudentMinor)} · '
        '${_l10n.multiBranchAttendance}: ${_ltr(percent(totals.attendanceRateBps))} · '
        '${_l10n.multiBranchExpenses}: ${_ltr(totals.expensesMinor)}',
      ),
      if (_overview.brief.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        Text(
          _l10n.multiBranchBrief,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        for (var i = 0; i < _overview.brief.length; i++)
          Text(
            key: Key('multi-branch-brief-$i'),
            _l10n.multiBranchBriefLine(
              _overview.brief[i].ref.isEmpty
                  ? _ltr(_branchName(_overview.brief[i].branchId))
                  : _ltr(_overview.brief[i].ref),
              _riskLabel(_overview.brief[i].code),
            ),
          ),
      ],
      const SizedBox(height: 8),
      if (_overview.branches.isEmpty) Text(_l10n.multiBranchNoBranches),
      for (final branch in _overview.branches)
        Card(
          key: Key('multi-branch-branch-${branch.branchId}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_ltr(branch.branchName)}${branch.stale ? ' · ${_ltr(_l10n.multiBranchStaleBadge)}' : ''}'
                  '${branch.rank > 0 ? ' · ${_ltr(_l10n.multiBranchRank(branch.rank))}' : ''}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  '${_l10n.multiBranchHealth}: ${_ltr(branch.healthScore)} · '
                  '${_l10n.multiBranchCollected}: ${_ltr(branch.feeCollectedMinor)} · '
                  '${_l10n.multiBranchPerStudent}: ${_ltr(branch.collectedPerStudentMinor)} · '
                  '${_l10n.multiBranchAttendance}: ${_ltr(percent(branch.attendanceRateBps))}',
                ),
                if (branch.risks.isNotEmpty)
                  Text(
                    branch.risks.map(_riskLabel).join(' · '),
                    key: Key('multi-branch-risks-${branch.branchId}'),
                  ),
              ],
            ),
          ),
        ),
      const Divider(),
      Text(
        _l10n.multiBranchRecordBranch,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(
        _l10n.multiBranchMinorUnits,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      _formRow(<Widget>[
        _field('mb-branch-id', 'bId', _l10n.multiBranchBranchId),
        _field('mb-branch-name', 'bName', _l10n.multiBranchBranchName),
        _field('mb-branch-asof', 'bAsOf', _l10n.multiBranchAsOfDate),
      ]),
      _formRow(<Widget>[
        _field(
          'mb-branch-students',
          'bStudents',
          _l10n.multiBranchActiveStudents,
        ),
        _field(
          'mb-branch-collected',
          'bCollected',
          _l10n.multiBranchFeeCollected,
        ),
        _field('mb-branch-expected', 'bExpected', _l10n.multiBranchFeeExpected),
      ]),
      _formRow(<Widget>[
        _field(
          'mb-branch-present',
          'bPresent',
          _l10n.multiBranchAttendancePresent,
        ),
        _field('mb-branch-total', 'bTotal', _l10n.multiBranchAttendanceTotal),
        _field('mb-branch-cashin', 'bCashIn', _l10n.multiBranchCashIn),
        _field('mb-branch-expenses', 'bExpenses', _l10n.multiBranchExpenses),
      ]),
      const SizedBox(height: 8),
      _button('mb-branch-save', _l10n.multiBranchSaveBranch, () {
        final op = _opId('mb-branch-save');
        _perform(
          () => widget.repository.recordBranch(
            operationId: op,
            branchId: _ctl('bId').text,
            branchName: _ctl('bName').text,
            asOfDate: _ctl('bAsOf').text,
            activeStudents: int.tryParse(_ctl('bStudents').text.trim()) ?? 0,
            feeCollectedMinor:
                int.tryParse(_ctl('bCollected').text.trim()) ?? 0,
            feeExpectedMinor: int.tryParse(_ctl('bExpected').text.trim()) ?? 0,
            attendancePresent: int.tryParse(_ctl('bPresent').text.trim()) ?? 0,
            attendanceTotal: int.tryParse(_ctl('bTotal').text.trim()) ?? 0,
            cashInMinor: int.tryParse(_ctl('bCashIn').text.trim()) ?? 0,
            expensesMinor: int.tryParse(_ctl('bExpenses').text.trim()) ?? 0,
          ),
          _l10n.multiBranchBranchSaved,
        ).then((_) {
          if (_actionError == null) _ops.remove('mb-branch-save');
        });
      }),
    ]);
  }

  String _areaLabel(String area) {
    return switch (area) {
      'branding' => _l10n.multiBranchAreaBranding,
      'staff' => _l10n.multiBranchAreaStaff,
      'fees' => _l10n.multiBranchAreaFees,
      'admissions' => _l10n.multiBranchAreaAdmissions,
      'academics' => _l10n.multiBranchAreaAcademics,
      'attendance' => _l10n.multiBranchAreaAttendance,
      'communication' => _l10n.multiBranchAreaCommunication,
      'transport' => _l10n.multiBranchAreaTransport,
      'hostel' => _l10n.multiBranchAreaHostel,
      'policies' => _l10n.multiBranchAreaPolicies,
      _ => _ltr(area),
    };
  }

  Future<void> _setDelegation(DelegationRow row, String mode) async {
    if (_busy || !widget.canWrite || row.locked) return;
    final key = 'mb-delegation-${row.area}';
    final op = _opId(key);
    await _perform(
      () => widget.repository.setDelegation(
        operationId: op,
        area: row.area,
        mode: mode,
      ),
      _l10n.multiBranchDelegationSaved,
    );
    if (_actionError == null) _ops.remove(key);
  }

  Widget _delegationSection() {
    final rows = _overview.delegationMatrix;
    return _section(_l10n.multiBranchDelegationTitle, <Widget>[
      Text(_l10n.multiBranchDelegationHelp),
      if (rows.isEmpty) Text(_l10n.multiBranchDelegationEmpty),
      for (final row in rows)
        Card(
          key: Key('mb-delegation-${row.area}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  _areaLabel(row.area),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  _l10n.multiBranchDelegationMode(
                    row.isDelegable
                        ? _l10n.multiBranchDelegationDelegable
                        : _l10n.multiBranchDelegationAdminOnly,
                  ),
                  key: Key('mb-delegation-mode-${row.area}'),
                ),
                if (row.locked) ...<Widget>[
                  Text(
                    _l10n.multiBranchDelegationLocked,
                    key: Key('mb-delegation-locked-${row.area}'),
                  ),
                  if (row.lockedBy.isNotEmpty)
                    Text(
                      _l10n.multiBranchDelegationLockedBy(_ltr(row.lockedBy)),
                    ),
                ],
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    FilledButton(
                      key: Key('mb-delegation-admin-${row.area}'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed:
                          widget.canWrite &&
                              !_busy &&
                              !row.locked &&
                              row.isDelegable
                          ? () => _setDelegation(row, 'admin_only')
                          : null,
                      child: Text(_l10n.multiBranchDelegationAdminOnly),
                    ),
                    OutlinedButton(
                      key: Key('mb-delegation-delegable-${row.area}'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed:
                          widget.canWrite &&
                              !_busy &&
                              !row.locked &&
                              !row.isDelegable
                          ? () => _setDelegation(row, 'delegable')
                          : null,
                      child: Text(_l10n.multiBranchDelegationDelegable),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
    ]);
  }

  Widget _transfersSection() {
    return _section(_l10n.multiBranchTransfers, <Widget>[
      if (_overview.transfers.isEmpty) Text(_l10n.multiBranchNoTransfers),
      for (final transfer in _overview.transfers)
        Card(
          key: Key('mb-transfer-${transfer.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_ltr(transfer.studentReference)} · ${_ltr(_statusLabel(transfer.status))} · '
                  '${_fromTo(transfer.fromBranchId, transfer.toBranchId)}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(
                  '${_l10n.multiBranchBalance}: ${_ltr('${transfer.balanceMinor} ${transfer.currency}')}'
                  '${transfer.reversibleUntil.isEmpty ? '' : ' · ${_l10n.multiBranchReversibleUntil(_ltr(transfer.reversibleUntil))}'}',
                ),
                if (transfer.studentHistory.isNotEmpty)
                  Text(
                    '${_l10n.multiBranchHistory}: '
                    '${transfer.studentHistory.map((e) => _ltr('${e.action} — ${_branchName(e.branchId)}')).join(' | ')}',
                  ),
                Row(
                  children: <Widget>[
                    if (transfer.status == 'pending' && widget.canApprove)
                      TextButton(
                        key: Key('mb-transfer-approve-${transfer.id}'),
                        onPressed: _busy
                            ? null
                            : () {
                                final op = _opId(
                                  'mb-transfer-approve-${transfer.id}',
                                );
                                _perform(
                                  () => widget.repository.approveTransfer(
                                    operationId: op,
                                    transferId: transfer.id,
                                  ),
                                  _l10n.multiBranchTransferApproved,
                                ).then((_) {
                                  if (_actionError == null)
                                    _ops.remove(
                                      'mb-transfer-approve-${transfer.id}',
                                    );
                                });
                              },
                        child: Text(_l10n.multiBranchApproveTransfer),
                      ),
                    if (transfer.status == 'approved' && widget.canApprove)
                      TextButton(
                        key: Key('mb-transfer-reverse-${transfer.id}'),
                        onPressed: _busy
                            ? null
                            : () {
                                final op = _opId(
                                  'mb-transfer-reverse-${transfer.id}',
                                );
                                _perform(
                                  () => widget.repository.reverseTransfer(
                                    operationId: op,
                                    transferId: transfer.id,
                                    reason: _ctl('revReason').text,
                                  ),
                                  _l10n.multiBranchTransferReversed,
                                ).then((_) {
                                  if (_actionError == null)
                                    _ops.remove(
                                      'mb-transfer-reverse-${transfer.id}',
                                    );
                                });
                              },
                        child: Text(_l10n.multiBranchReverseTransfer),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      if (_overview.transfers.any((transfer) => transfer.status == 'approved'))
        _field(
          'mb-reverse-reason',
          'revReason',
          _l10n.multiBranchReverseReason,
        ),
      const Divider(),
      Text(
        _l10n.multiBranchRequestTransfer,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(
        _l10n.multiBranchMinorUnits,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      _formRow(<Widget>[
        _field('mb-tr-student', 'tStudent', _l10n.multiBranchStudentId),
        _field('mb-tr-ref', 'tRef', _l10n.multiBranchStudentRef),
      ]),
      _formRow(<Widget>[
        _field('mb-tr-from', 'tFrom', _l10n.multiBranchFromBranch),
        _field('mb-tr-to', 'tTo', _l10n.multiBranchToBranch),
      ]),
      _formRow(<Widget>[
        _field('mb-tr-balance', 'tBalance', _l10n.multiBranchBalance),
        _field('mb-tr-reason', 'tReason', _l10n.multiBranchReason),
        _button('mb-tr-save', _l10n.multiBranchSubmitTransfer, () {
          final op = _opId('mb-tr-save');
          _perform(
            () => widget.repository.requestTransfer(
              operationId: op,
              studentId: _ctl('tStudent').text,
              studentReference: _ctl('tRef').text,
              fromBranchId: _ctl('tFrom').text,
              toBranchId: _ctl('tTo').text,
              balanceMinor: int.tryParse(_ctl('tBalance').text.trim()) ?? 0,
              reason: _ctl('tReason').text,
            ),
            _l10n.multiBranchTransferRequested,
          ).then((_) {
            if (_actionError == null) _ops.remove('mb-tr-save');
          });
        }),
      ]),
    ]);
  }

  Widget _ledgerSection() {
    final books = _overview.consolidated;
    return _section(_l10n.multiBranchLedger, <Widget>[
      if (_overview.interBranch.isEmpty) Text(_l10n.multiBranchNoInterBranch),
      for (final entry in _overview.interBranch)
        Card(
          key: Key('mb-ib-${entry.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_fromTo(entry.fromBranchId, entry.toBranchId)} · '
                  '${_ltr('${entry.amountMinor} ${entry.currency}')} · ${_ltr(_statusLabel(entry.status))}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(entry.description),
                if (entry.status == 'pending' && widget.canApprove)
                  TextButton(
                    key: Key('mb-ib-approve-${entry.id}'),
                    onPressed: _busy
                        ? null
                        : () {
                            final op = _opId('mb-ib-approve-${entry.id}');
                            _perform(
                              () => widget.repository.approveInterBranch(
                                operationId: op,
                                entryId: entry.id,
                              ),
                              _l10n.multiBranchInterBranchApproved,
                            ).then((_) {
                              if (_actionError == null)
                                _ops.remove('mb-ib-approve-${entry.id}');
                            });
                          },
                    child: Text(_l10n.multiBranchApproveInterBranch),
                  ),
              ],
            ),
          ),
        ),
      const Divider(),
      Text(
        _l10n.multiBranchConsolidated,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(
        key: const Key('mb-consolidated'),
        '${_l10n.multiBranchEliminations}: ${_ltr(books.eliminationsMinor)} · '
        '${_l10n.multiBranchGroupNet}: ${_ltr(books.netGroupMinor)}',
      ),
      if (books.netted.isEmpty) Text(_l10n.multiBranchNoNetted),
      for (final pair in books.netted)
        Text(
          key: Key('mb-netted-${pair.fromBranchId}-${pair.toBranchId}'),
          '${_fromTo(pair.fromBranchId, pair.toBranchId)}: ${_ltr(pair.netMinor)}',
        ),
      for (final position in books.positions)
        Text(
          key: Key('mb-position-${position.branchId}'),
          '${_ltr(_branchName(position.branchId))} · ${_l10n.multiBranchNetPosition}: ${_ltr(position.netMinor)}',
        ),
      const Divider(),
      Text(
        _l10n.multiBranchPostInterBranch,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(
        _l10n.multiBranchMinorUnits,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      _formRow(<Widget>[
        _field('mb-ib-from', 'iFrom', _l10n.multiBranchFromBranch),
        _field('mb-ib-to', 'iTo', _l10n.multiBranchToBranch),
      ]),
      _formRow(
        <Widget>[
          _field('mb-ib-amount', 'iAmount', _l10n.multiBranchAmount),
          _field('mb-ib-desc', 'iDesc', _l10n.multiBranchDescription),
          _button('mb-ib-save', _l10n.multiBranchSubmitInterBranch, () {
            final op = _opId('mb-ib-save');
            _perform(
              () => widget.repository.requestInterBranch(
                operationId: op,
                fromBranchId: _ctl('iFrom').text,
                toBranchId: _ctl('iTo').text,
                amountMinor: int.tryParse(_ctl('iAmount').text.trim()) ?? 0,
                description: _ctl('iDesc').text,
              ),
              _l10n.multiBranchInterBranchRequested,
            ).then((_) {
              if (_actionError == null) _ops.remove('mb-ib-save');
            });
          }),
        ],
        flex: <int>[1, 2, 1],
      ),
    ]);
  }

  Widget _feesSection() {
    return _section(_l10n.multiBranchFeeStructures, <Widget>[
      if (_overview.feeStructures.isEmpty) Text(_l10n.multiBranchNoFees),
      for (final structure in _overview.feeStructures)
        Card(
          key: Key('mb-fee-${structure.id}'),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${_ltr(structure.name)} · ${_ltr(_l10n.multiBranchVersion(structure.version))} · '
                  '${_ltr(_statusLabel(structure.status))} · ${_ltr(structure.effectiveFrom)}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                for (final head in structure.heads)
                  Text(
                    '${_ltr('${head.code} ${head.label}: ${head.amountMinor}')}'
                    '${head.locked ? ' (${_l10n.multiBranchLockedHead})' : ''}',
                  ),
                if (structure.overrides.isNotEmpty) ...<Widget>[
                  Text('${_l10n.multiBranchOverrides}:'),
                  for (final override in structure.overrides)
                    Text(
                      _ltr(
                        '${_branchName(override.branchId)} ${override.effectiveFrom} '
                        '${override.heads.map((h) => '${h.code}=${h.amountMinor}').join(',')}',
                      ),
                    ),
                ],
                if (structure.status == 'draft' && widget.canWrite)
                  TextButton(
                    key: Key('mb-fee-publish-${structure.id}'),
                    onPressed: _busy
                        ? null
                        : () {
                            final op = _opId('mb-fee-publish-${structure.id}');
                            _perform(
                              () => widget.repository.publishFeeStructure(
                                operationId: op,
                                structureId: structure.id,
                              ),
                              _l10n.multiBranchStructurePublished,
                            ).then((_) {
                              if (_actionError == null)
                                _ops.remove('mb-fee-publish-${structure.id}');
                            });
                          },
                    child: Text(_l10n.multiBranchPublishStructure),
                  ),
              ],
            ),
          ),
        ),
      const Divider(),
      Text(
        _l10n.multiBranchCreateStructure,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      Text(
        _l10n.multiBranchMinorUnits,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      _formRow(<Widget>[
        _field('mb-fee-name', 'fName', _l10n.multiBranchStructureName),
        _field('mb-fee-from', 'fFrom', _l10n.multiBranchEffectiveFrom),
      ]),
      _formRow(<Widget>[
        _field('mb-fee-code', 'fCode', _l10n.multiBranchHeadCode),
        _field('mb-fee-label', 'fLabel', _l10n.multiBranchHeadLabel),
        _field('mb-fee-amount', 'fAmount', _l10n.multiBranchHeadAmount),
      ]),
      _formRow(<Widget>[
        CheckboxListTile(
          key: const Key('mb-fee-locked'),
          value: _flags['fLocked'] ?? false,
          onChanged: widget.canWrite && !_busy
              ? (value) => setState(() => _flags['fLocked'] = value ?? false)
              : null,
          title: Text(_l10n.multiBranchHeadLocked),
          dense: true,
        ),
        CheckboxListTile(
          key: const Key('mb-fee-publish'),
          value: _flags['fPublish'] ?? false,
          onChanged: widget.canWrite && !_busy
              ? (value) => setState(() => _flags['fPublish'] = value ?? false)
              : null,
          title: Text(_l10n.multiBranchPublishNow),
          dense: true,
        ),
        _button('mb-fee-create', _l10n.multiBranchCreateStructureAction, () {
          final op = _opId('mb-fee-create');
          _perform(
            () => widget.repository.createFeeStructure(
              operationId: op,
              name: _ctl('fName').text,
              effectiveFrom: _ctl('fFrom').text,
              heads: <Map<String, Object?>>[
                <String, Object?>{
                  'code': _ctl('fCode').text.trim(),
                  'label': _ctl('fLabel').text.trim(),
                  'amountMinor': int.tryParse(_ctl('fAmount').text.trim()) ?? 0,
                  'locked': _flags['fLocked'] ?? false,
                },
              ],
              publish: _flags['fPublish'] ?? false,
            ),
            _l10n.multiBranchStructureCreated,
          ).then((_) {
            if (_actionError == null) _ops.remove('mb-fee-create');
          });
        }),
      ]),
      const Divider(),
      Text(
        _l10n.multiBranchAddOverride,
        style: Theme.of(context).textTheme.titleSmall,
      ),
      _formRow(<Widget>[
        _field('mb-ov-structure', 'oStructure', _l10n.multiBranchFeeStructures),
        _field('mb-ov-branch', 'oBranch', _l10n.multiBranchOverrideBranch),
        _field('mb-ov-from', 'oFrom', _l10n.multiBranchEffectiveFrom),
      ]),
      _formRow(<Widget>[
        _field('mb-ov-code', 'oCode', _l10n.multiBranchHeadCode),
        _field('mb-ov-amount', 'oAmount', _l10n.multiBranchOverrideAmount),
        _field('mb-ov-reason', 'oReason', _l10n.multiBranchOverrideReason),
        _button('mb-ov-save', _l10n.multiBranchSaveOverride, () {
          final op = _opId('mb-ov-save');
          _perform(
            () => widget.repository.setFeeOverride(
              operationId: op,
              structureId: _ctl('oStructure').text,
              branchId: _ctl('oBranch').text,
              effectiveFrom: _ctl('oFrom').text,
              reason: _ctl('oReason').text,
              heads: <Map<String, Object?>>[
                <String, Object?>{
                  'code': _ctl('oCode').text.trim(),
                  'amountMinor': int.tryParse(_ctl('oAmount').text.trim()) ?? 0,
                },
              ],
            ),
            _l10n.multiBranchOverrideSaved,
          ).then((_) {
            if (_actionError == null) _ops.remove('mb-ov-save');
          });
        }),
      ]),
    ]);
  }
}
