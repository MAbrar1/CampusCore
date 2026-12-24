import 'package:material_ui/material_ui.dart';

import 'workload_models.dart';
import 'workload_repository.dart';

/// Workload, substitution and duty roster screen (FAM-08: J-04, J-05, J-08).
///
/// Covers loading, empty, error/retry, offline/pending, conflict/refusal and
/// read-only permission states, with English and Urdu labels and RTL layout.
class WorkloadScreen extends StatefulWidget {
  const WorkloadScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.forceUrdu,
  });

  final WorkloadRepository repository;
  final bool canWrite;
  final bool? forceUrdu;

  @override
  State<WorkloadScreen> createState() => _WorkloadScreenState();
}

class _WorkloadScreenState extends State<WorkloadScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _pendingCount = 0;
  WorkloadOverview _overview = const WorkloadOverview();

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'slotStaff', 'slotSubject', 'slotDay', 'slotPeriod',
    'subAbsent', 'subDate', 'subDay', 'subPeriod', 'subSubject', 'subReason',
    'dutyStaff', 'dutyKind', 'dutyDate', 'dutyNote',
    'swapDuty', 'swapTo', 'swapReason', 'decisionReason',
  ];

  static const Map<String, String> _defaults = <String, String>{
    'slotDay': 'mon',
    'slotPeriod': '1',
    'subDay': 'mon',
    'subPeriod': '1',
    'dutyKind': 'gate',
  };

  @override
  void initState() {
    super.initState();
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: _defaults[name] ?? ''),
    };
    _pendingCount = widget.repository.pending().pendingCount;
    _load();
  }

  @override
  void dispose() {
    for (final controller in _f.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(String name) => _f[name]!;

  bool _urdu(BuildContext context) => widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  String _opId(String kind) => _ops.putIfAbsent(kind, () => '$kind-${DateTime.now().microsecondsSinceEpoch}');

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
        _permissionDenied = false;
        _actionError = null;
        _conflict = false;
      });
    }
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _pendingCount = widget.repository.pending().pendingCount;
        _loading = false;
        _error = null;
        _permissionDenied = false;
      });
    } on WorkloadRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _permissionDenied = error.isPermissionDenied;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = error.isOffline
            ? _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = _t(context, 'Workload records did not load. Check the connection and try again.', 'نظامِ اوقات کا ریکارڈ لوڈ نہیں ہوا۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _sync() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    WorkloadFlushResult result;
    try {
      result = await widget.repository.flush();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setError(error);
      return;
    }
    if (result.sent > 0) await _load(silent: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingCount = result.pending;
      _conflict = result.hasConflict;
      _actionError = result.lastErrorCode == 'offline'
          ? _t(context, 'Queued changes did not sync. Check the connection and retry.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ دوبارہ کوشش کریں۔')
          : result.lastError;
      if (result.lastError == null && result.sent > 0) {
        _notice = _t(context, 'Queued workload changes synced.', 'قطار میں موجود تبدیلیاں مطابقت پذیر ہو گئیں۔');
      } else if (result.lastError != null && result.sent > 0) {
        _notice = _t(context, '${result.sent} queued change(s) synced. Some changes need review.', '${result.sent} تبدیلیاں مطابقت پذیر ہوئیں۔ کچھ کا جائزہ ضروری ہے۔');
      }
    });
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final workloadError = error is WorkloadRepositoryException ? error : null;
    setState(() {
      if (workloadError?.isOffline ?? false) {
        _actionError = _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = workloadError?.message ?? _t(context, 'The workload action failed. Try again.', 'کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = workloadError?.isRuleConflict ?? false;
      _pendingCount = widget.repository.pending().pendingCount;
    });
  }

  Future<void> _run(Future<void> Function() action, String successEn, String successUr) async {
    if (!widget.canWrite || _busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setNotice(_t(context, successEn, successUr));
      await _load(silent: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  Widget _field(String key, String controllerName, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _section(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _banner(String key, String text, {bool error = false}) => Container(
        key: Key(key),
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: error ? Theme.of(context).colorScheme.errorContainer : Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text),
      );

  Widget _workloadSection(BuildContext context) {
    return _section(_t(context, 'Workload and timetable', 'نظامِ اوقات اور ورک لوڈ'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        Row(children: <Widget>[
          Expanded(child: _field('workload-slot-staff', 'slotStaff', _t(context, 'Staff id', 'عملے کی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('workload-slot-subject', 'slotSubject', _t(context, 'Subject', 'مضمون'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('workload-slot-day', 'slotDay', _t(context, 'Day: mon..sat', 'دن'))),
          const SizedBox(width: 8),
          Expanded(child: _field('workload-slot-period', 'slotPeriod', _t(context, 'Period 1..8', 'پیریڈ'))),
        ]),
        FilledButton(
          key: const Key('workload-slot-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final staffId = _ctl('slotStaff').text.trim();
                      final subject = _ctl('slotSubject').text.trim();
                      final period = int.tryParse(_ctl('slotPeriod').text.trim()) ?? 0;
                      if (staffId.isEmpty || subject.isEmpty || period < 1) {
                        throw const WorkloadRepositoryException('invalid_request', 'Enter the staff id, subject and period.');
                      }
                      final op = _opId('workload-slot');
                      await widget.repository.addSlot(WorkloadSlotDraft(
                        operationId: op,
                        staffId: staffId,
                        subject: subject,
                        day: _ctl('slotDay').text.trim(),
                        period: period,
                      ));
                      _ops.remove('workload-slot');
                    },
                    'Timetable period saved.',
                    'ٹائم ٹیبل کا پیریڈ محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Add period', 'پیریڈ شامل کریں')),
        ),
        const SizedBox(height: 8),
      ],
      if (_overview.loads.isEmpty)
        Text(_t(context, 'No teacher load yet.', 'ابھی کسی استاد کا لوڈ نہیں۔'), key: const Key('workload-empty-loads'))
      else
        for (final load in _overview.loads)
          ListTile(
            key: Key('workload-load-${load.staffId}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${load.staffId} · ${load.subjects.join(', ')}'),
            subtitle: Text(_t(
              context,
              '${load.periodsPerWeek}/${load.maxPeriods} periods · ${load.freePeriods} free',
              '${load.periodsPerWeek}/${load.maxPeriods} پیریڈ · ${load.freePeriods} خالی',
            )),
            trailing: load.overloaded
                ? Text(
                    _t(context, 'Over policy limit', 'حد سے زیادہ'),
                    key: Key('workload-overload-${load.staffId}'),
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  )
                : null,
          ),
    ]);
  }

  Widget _substitutionSection(BuildContext context) {
    return _section(_t(context, 'Substitution manager', 'متبادل کا انتظام'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        Row(children: <Widget>[
          Expanded(child: _field('workload-sub-absent', 'subAbsent', _t(context, 'Absent staff id', 'غیر حاضر آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('workload-sub-date', 'subDate', _t(context, 'Date (YYYY-MM-DD)', 'تاریخ'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('workload-sub-day', 'subDay', _t(context, 'Day: mon..sat', 'دن'))),
          const SizedBox(width: 8),
          Expanded(child: _field('workload-sub-period', 'subPeriod', _t(context, 'Period 1..8', 'پیریڈ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('workload-sub-subject', 'subSubject', _t(context, 'Subject', 'مضمون'))),
        ]),
        _field('workload-sub-reason', 'subReason', _t(context, 'Reason', 'وجہ')),
        FilledButton(
          key: const Key('workload-sub-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final absent = _ctl('subAbsent').text.trim();
                      final date = _ctl('subDate').text.trim();
                      final subject = _ctl('subSubject').text.trim();
                      final period = int.tryParse(_ctl('subPeriod').text.trim()) ?? 0;
                      if (absent.isEmpty || date.isEmpty || subject.isEmpty || period < 1) {
                        throw const WorkloadRepositoryException('invalid_request', 'Fill the absent staff id, date, subject and period.');
                      }
                      final op = _opId('workload-sub');
                      await widget.repository.createSubstitution(WorkloadSubstitutionDraft(
                        operationId: op,
                        absentStaffId: absent,
                        date: date,
                        day: _ctl('subDay').text.trim(),
                        period: period,
                        subject: subject,
                        reason: _ctl('subReason').text.trim(),
                      ));
                      _ops.remove('workload-sub');
                    },
                    'Substitute suggested and requested.',
                    'متبادل تجویز کر کے درخواست بھیج دی گئی۔',
                  ),
          child: Text(_t(context, 'Suggest substitute', 'متبادل تجویز کریں')),
        ),
        const SizedBox(height: 8),
      ],
      if (_overview.substitutions.isEmpty)
        Text(_t(context, 'No substitution requests yet.', 'ابھی متبادل کی کوئی درخواست نہیں۔'), key: const Key('workload-empty-substitutions'))
      else
        for (final sub in _overview.substitutions)
          Card(
            key: Key('workload-sub-${sub.id}'),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('${sub.date} · ${sub.day} · p${sub.period} · ${sub.subject} · ${sub.absentStaffId} → ${sub.suggestedStaffId} · ${sub.status}'),
                  if (widget.canWrite && sub.status == 'requested')
                    Row(children: <Widget>[
                      OutlinedButton(
                        key: Key('workload-sub-accept-${sub.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  () async {
                                    final op = _opId('workload-sub-decide-${sub.id}');
                                    await widget.repository.decideSubstitution(
                                      sub.id,
                                      WorkloadDecisionDraft(operationId: op, decision: 'accept', reason: _ctl('decisionReason').text.trim()),
                                    );
                                    _ops.remove('workload-sub-decide-${sub.id}');
                                  },
                                  'Substitution accepted.',
                                  'متبادل منظور ہو گیا۔',
                                ),
                        child: Text(_t(context, 'Accept', 'قبول کریں')),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        key: Key('workload-sub-decline-${sub.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  () async {
                                    final op = _opId('workload-sub-decide-${sub.id}');
                                    await widget.repository.decideSubstitution(
                                      sub.id,
                                      WorkloadDecisionDraft(operationId: op, decision: 'decline', reason: _ctl('decisionReason').text.trim()),
                                    );
                                    _ops.remove('workload-sub-decide-${sub.id}');
                                  },
                                  'Substitution declined.',
                                  'متبادل مسترد ہو گیا۔',
                                ),
                        child: Text(_t(context, 'Decline', 'مسترد کریں')),
                      ),
                    ]),
                ],
              ),
            ),
          ),
      if (_overview.alerts.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        Text(_t(context, 'Teacher alerts', 'اساتذہ کے پیغامات'), style: Theme.of(context).textTheme.titleSmall),
        for (final alert in _overview.alerts)
          Text(
            '${alert.staffId} · ${alert.message}',
            key: Key('workload-alert-${alert.id}'),
          ),
      ],
    ]);
  }

  Widget _dutySection(BuildContext context) {
    return _section(_t(context, 'Duty roster', 'ڈیوٹی روسٹر'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        Row(children: <Widget>[
          Expanded(child: _field('workload-duty-staff', 'dutyStaff', _t(context, 'Staff id', 'عملے کی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('workload-duty-kind', 'dutyKind', _t(context, 'Kind: assembly, gate, break, exam', 'قسم'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('workload-duty-date', 'dutyDate', _t(context, 'Date (YYYY-MM-DD)', 'تاریخ'))),
          const SizedBox(width: 8),
          Expanded(child: _field('workload-duty-note', 'dutyNote', _t(context, 'Note (optional)', 'نوٹ'))),
        ]),
        FilledButton(
          key: const Key('workload-duty-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final staffId = _ctl('dutyStaff').text.trim();
                      final date = _ctl('dutyDate').text.trim();
                      if (staffId.isEmpty || date.isEmpty) {
                        throw const WorkloadRepositoryException('invalid_request', 'Enter the staff id and duty date.');
                      }
                      final op = _opId('workload-duty');
                      await widget.repository.addDuty(WorkloadDutyDraft(
                        operationId: op,
                        staffId: staffId,
                        kind: _ctl('dutyKind').text.trim(),
                        date: date,
                        note: _ctl('dutyNote').text.trim(),
                      ));
                      _ops.remove('workload-duty');
                    },
                    'Duty assigned.',
                    'ڈیوٹی تفویض ہو گئی۔',
                  ),
          child: Text(_t(context, 'Assign duty', 'ڈیوٹی دیں')),
        ),
        const SizedBox(height: 8),
      ],
      if (_overview.fairness.dutyCounts.isNotEmpty)
        Text(
          _t(
            context,
            'Duty fairness: min ${_overview.fairness.min}, max ${_overview.fairness.max}, spread ${_overview.fairness.range}',
            'ڈیوٹی توازن: کم از کم ${_overview.fairness.min}، زیادہ سے زیادہ ${_overview.fairness.max}، فرق ${_overview.fairness.range}',
          ),
          key: const Key('workload-fairness'),
        ),
      if (_overview.duties.isEmpty)
        Text(_t(context, 'No duty assigned yet.', 'ابھی کوئی ڈیوٹی نہیں۔'), key: const Key('workload-empty-duties'))
      else
        for (final duty in _overview.duties)
          Text('${duty.id} · ${duty.staffId} · ${duty.kind} · ${duty.date}${duty.note.isNotEmpty ? ' · ${duty.note}' : ''}',
              key: Key('workload-duty-${duty.id}')),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Text(_t(context, 'Request a duty swap', 'ڈیوٹی کے تبادلے کی درخواست'), style: Theme.of(context).textTheme.titleSmall),
        Row(children: <Widget>[
          Expanded(child: _field('workload-swap-duty', 'swapDuty', _t(context, 'Duty id', 'ڈیوٹی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('workload-swap-to', 'swapTo', _t(context, 'To staff id', 'دوسرے عملے کی آئی ڈی'))),
        ]),
        _field('workload-swap-reason', 'swapReason', _t(context, 'Reason', 'وجہ')),
        OutlinedButton(
          key: const Key('workload-swap-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final dutyId = _ctl('swapDuty').text.trim();
                      final toStaff = _ctl('swapTo').text.trim();
                      if (dutyId.isEmpty || toStaff.isEmpty) {
                        throw const WorkloadRepositoryException('invalid_request', 'Enter the duty id and the teacher who will take it.');
                      }
                      final op = _opId('workload-swap');
                      await widget.repository.requestSwap(WorkloadSwapDraft(
                        operationId: op,
                        dutyId: dutyId,
                        toStaffId: toStaff,
                        reason: _ctl('swapReason').text.trim(),
                      ));
                      _ops.remove('workload-swap');
                    },
                    'Swap requested.',
                    'تبادلے کی درخواست بھیج دی گئی۔',
                  ),
          child: Text(_t(context, 'Request swap', 'تبادلہ طلب کریں')),
        ),
      ],
      for (final swap in _overview.swaps)
        Card(
          key: Key('workload-swap-${swap.id}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${swap.dutyId} · ${swap.fromStaffId} → ${swap.toStaffId} · ${swap.status}'),
                if (widget.canWrite && swap.status == 'pending')
                  Row(children: <Widget>[
                    OutlinedButton(
                      key: Key('workload-swap-approve-${swap.id}'),
                      onPressed: _busy
                          ? null
                          : () => _run(
                                () async {
                                  final op = _opId('workload-swap-decide-${swap.id}');
                                  await widget.repository.decideSwap(
                                    swap.id,
                                    WorkloadDecisionDraft(operationId: op, decision: 'approve', reason: _ctl('decisionReason').text.trim()),
                                  );
                                  _ops.remove('workload-swap-decide-${swap.id}');
                                },
                                'Swap approved.',
                                'تبادلہ منظور ہو گیا۔',
                              ),
                      child: Text(_t(context, 'Approve', 'منظور کریں')),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(
                      key: Key('workload-swap-reject-${swap.id}'),
                      onPressed: _busy
                          ? null
                          : () => _run(
                                () async {
                                  final op = _opId('workload-swap-decide-${swap.id}');
                                  await widget.repository.decideSwap(
                                    swap.id,
                                    WorkloadDecisionDraft(operationId: op, decision: 'reject', reason: _ctl('decisionReason').text.trim()),
                                  );
                                  _ops.remove('workload-swap-decide-${swap.id}');
                                },
                                'Swap rejected.',
                                'تبادلہ مسترد ہو گیا۔',
                              ),
                      child: Text(_t(context, 'Reject', 'مسترد کریں')),
                    ),
                  ]),
              ],
            ),
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _permissionDenied
            ? Center(
                child: Text(
                  _t(context, 'You do not have access to workload records.', 'آپ کو ورک لوڈ کے ریکارڈ تک رسائی نہیں۔'),
                  key: const Key('workload-denied'),
                ),
              )
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(_error!, key: const Key('workload-error')),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('workload-retry'),
                          onPressed: () => _load(),
                          child: Text(_t(context, 'Try again', 'دوبارہ کوشش کریں')),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _workloadSection(context),
                        _substitutionSection(context),
                        _dutySection(context),
                      ],
                    ),
                  );
    return Material(
      type: MaterialType.transparency,
      child: Directionality(
        textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _t(context, 'Workload, substitution and duty roster', 'ورک لوڈ، متبادل اور ڈیوٹی روسٹر'),
                      key: const Key('workload-title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('workload-sync'),
                    onPressed: _busy || _pendingCount == 0 ? null : _sync,
                    child: Text(_t(context, 'Sync ($_pendingCount)', 'ہم وقت ($_pendingCount)')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!widget.canWrite)
                _banner('workload-read-only', _t(context, 'Read-only: your role can view the roster but not change it.', 'صرف پڑھنے کے لیے: آپ کا کردار روسٹر دیکھ سکتا ہے، بدل نہیں سکتا۔')),
              if (_pendingCount > 0)
                _banner('workload-pending-banner', _t(context, '$_pendingCount workload change(s) queued offline. Retry uses the same operation id.', '$_pendingCount ورک لوڈ کی تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
              if (_notice != null) _banner('workload-notice', _notice!),
              if (_actionError != null) _banner('workload-action-error', _actionError!, error: true),
              if (_conflict) _banner('workload-conflict', _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'), error: true),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}
