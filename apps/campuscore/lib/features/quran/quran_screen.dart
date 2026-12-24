import 'package:material_ui/material_ui.dart';

import 'quran_models.dart';
import 'quran_repository.dart';

/// Quran and Hifz progress screen (FAM-06: F-01 progress logs, F-02 Qari
/// assignment and workload, F-03 parent progress view, F-05 Murajaat scheduler).
///
/// Covers loading, empty, error/retry, offline/pending, conflict/refusal and
/// permission states, with English and Urdu labels and right-to-left layout.
class QuranScreen extends StatefulWidget {
  const QuranScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.forceUrdu,
  });

  final QuranRepository repository;
  final bool canWrite;
  final bool? forceUrdu;

  @override
  State<QuranScreen> createState() => _QuranScreenState();
}

class _QuranScreenState extends State<QuranScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _tab = 0;
  int _pendingCount = 0;
  QuranOverview _overview = const QuranOverview();
  StudentProgress? _progress;

  final Map<String, String> _ops = <String, String>{};

  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'student', 'qari', 'track', 'kind', 'portion', 'para', 'ruku', 'arabic', 'remark', 'date',
    'assignStudent', 'assignQari', 'assignReason',
    'planStudent', 'planPortion', 'planArabic', 'planCycle', 'reviewReason',
    'progressStudent', 'policyVisibility',
  ];

  static const Map<String, String> _defaults = <String, String>{
    'track': 'hifz',
    'kind': 'sabaq',
    'para': '0',
    'ruku': '0',
    'planCycle': '4',
    'policyVisibility': 'summary',
  };

  @override
  void initState() {
    super.initState();
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: _defaults[name] ?? ''),
    };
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
    } on QuranRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _permissionDenied = error.isPermissionDenied;
        _error = error.isOffline
            ? _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _t(context, 'Quran progress did not load. Check the connection and try again.', 'قرآن کی پیش رفت لوڈ نہیں ہوئی۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _sync() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
    });
    // Retrying sensitive writes with the same operation id replays on the server.
    var sent = 0;
    final queue = widget.repository.pending();
    for (final item in List<QuranQueuedOperation>.from(queue.items)) {
      try {
        await widget.repository.queueOperation(
          operationId: item.operationId,
          kind: item.kind,
          payload: item.payload,
        );
      } catch (_) {
        break;
      }
      sent++;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingCount = widget.repository.pending().pendingCount;
    });
    if (sent > 0) {
      await _load(silent: true);
      if (!mounted) return;
      setState(() => _notice = _t(context, 'Queued Quran changes synced.', 'قطار میں موجود قرآنی تبدیلیاں مطابقت پذیر ہو گئیں۔'));
    } else if (_pendingCount > 0) {
      setState(() => _actionError = _t(context, 'Queued changes did not sync. Retry with the same operation id.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ دوبارہ کوشش کریں۔'));
    }
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final quranError = error is QuranRepositoryException ? error : null;
    setState(() {
      _actionError = quranError?.message ?? _t(context, 'The Quran action failed. Try again.', 'قرآنی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      _conflict = quranError?.isRuleConflict ?? false;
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

  Widget _tabChip(int index, String key, String label, IconData icon) => ChoiceChip(
        key: Key(key),
        selected: _tab == index,
        avatar: Icon(icon, size: 18),
        label: Text(label),
        onSelected: (_) => setState(() => _tab = index),
      );

  Widget _field(String key, String controllerName, String label, {int maxLines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          maxLines: maxLines,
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

  Widget _progressTab(BuildContext context) {
    return Column(
      key: const Key('quran-progress-tab'),
      children: <Widget>[
        if (widget.canWrite)
          _section(_t(context, 'Record sabaq, sabqi or manzil', 'سبق، سبقی یا منزل درج کریں'), <Widget>[
            Row(children: <Widget>[
              Expanded(child: _field('quran-log-student', 'student', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
              const SizedBox(width: 8),
              Expanded(child: _field('quran-log-qari', 'qari', _t(context, 'Qari id (optional)', 'قاری آئی ڈی'))),
            ]),
            Row(children: <Widget>[
              Expanded(child: _field('quran-log-track', 'track', _t(context, 'Track: hifz or nazra', 'شعبہ: حفظ یا ناظرہ'))),
              const SizedBox(width: 8),
              Expanded(child: _field('quran-log-kind', 'kind', _t(context, 'Kind: sabaq, sabqi or manzil', 'قسم: سبق، سبقی، منزل'))),
            ]),
            Row(children: <Widget>[
              Expanded(child: _field('quran-log-portion', 'portion', _t(context, 'Portion (surah / ruku)', 'حصہ (سورہ / رکوع)'))),
              const SizedBox(width: 8),
              Expanded(child: _field('quran-log-para', 'para', _t(context, 'Para', 'پارہ'))),
              const SizedBox(width: 8),
              Expanded(child: _field('quran-log-ruku', 'ruku', _t(context, 'Ruku', 'رکوع'))),
            ]),
            _field('quran-log-arabic', 'arabic', _t(context, 'Arabic text (diacritics kept)', 'عربی متن (اعراب محفوظ)'), maxLines: 3),
            _field('quran-log-remark', 'remark', _t(context, 'Tajweed remark', 'تجویدی تبصرہ')),
            _field('quran-log-date', 'date', _t(context, 'Date (YYYY-MM-DD)', 'تاریخ')),
            FilledButton(
              key: const Key('quran-log-save'),
              onPressed: _busy
                  ? null
                  : () => _run(
                        () async {
                          final student = _ctl('student').text.trim();
                          final portion = _ctl('portion').text.trim();
                          if (student.isEmpty || portion.isEmpty) {
                            throw const QuranRepositoryException('invalid_request', 'Fill the student id and portion.');
                          }
                          final op = _opId('quran-log');
                          await widget.repository.recordLog(QuranLogDraft(
                            operationId: op,
                            studentId: student,
                            track: _ctl('track').text.trim(),
                            kind: _ctl('kind').text.trim(),
                            portion: portion,
                            para: int.tryParse(_ctl('para').text.trim()) ?? 0,
                            ruku: int.tryParse(_ctl('ruku').text.trim()) ?? 0,
                            arabicText: _ctl('arabic').text,
                            tajweedRemark: _ctl('remark').text.trim(),
                            qariId: _ctl('qari').text.trim(),
                            entryDate: _ctl('date').text.trim(),
                          ));
                          _ops.remove('quran-log');
                        },
                        'Daily entry recorded.',
                        'روزانہ اندراج درج ہو گیا۔',
                      ),
              child: Text(_t(context, 'Record entry', 'اندراج کریں')),
            ),
          ]),
        _section(_t(context, 'Student progress', 'طالب علم کی پیش رفت'), <Widget>[
          Row(children: <Widget>[
            Expanded(child: _field('quran-progress-student', 'progressStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
            const SizedBox(width: 8),
            OutlinedButton(
              key: const Key('quran-progress-load'),
              onPressed: () async {
                final id = _ctl('progressStudent').text.trim();
                if (id.isEmpty) return;
                try {
                  final progress = await widget.repository.loadProgress(id);
                  if (!mounted) return;
                  setState(() => _progress = progress);
                } catch (error) {
                  if (!mounted) return;
                  _setError(error);
                }
              },
              child: Text(_t(context, 'Show', 'دیکھیں')),
            ),
          ]),
          if (_progress != null) ...<Widget>[
            Text(
              '${_t(context, 'Sabaq', 'سبق')} ${_progress!.sabaqCount} • ${_t(context, 'Sabqi', 'سبقی')} ${_progress!.sabqiCount} • '
              '${_t(context, 'Manzil', 'منزل')} ${_progress!.manzilCount} • ${_t(context, 'Revision debt', 'دہرائی کا باقی')} ${_progress!.revisionDebt} • '
              '${_t(context, 'Due today', 'آج کی دہرائی')} ${_progress!.revisionDue} • ${_t(context, 'Streak', 'تسلسل')} ${_progress!.streakDays}',
              key: const Key('quran-progress-summary'),
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(value: _progress!.progressPercent / 100),
            if (_progress!.weakPassages.isNotEmpty)
              Text('${_t(context, 'Weak passages', 'کمزور حصے')}: ${_progress!.weakPassages.join(', ')}'),
            for (final portion in _progress!.portions)
              ListTile(
                key: Key('quran-portion-${portion.portion}'),
                dense: true,
                title: Text('${portion.portion} • ${portion.lastKind}${portion.needsSabqi ? ' • ${_t(context, 'needs sabqi', 'سبقی باقی')}' : ''}'),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    if (portion.arabicText.isNotEmpty) SelectableText(portion.arabicText),
                    if (portion.tajweedRemark.isNotEmpty) Text(portion.tajweedRemark),
                  ],
                ),
              ),
          ],
        ]),
        if (_overview.logs.isEmpty)
          Padding(
            key: const Key('quran-empty-logs'),
            padding: const EdgeInsets.all(12),
            child: Text(_t(context, 'No Quran entries yet. Record a sabaq to start.', 'ابھی کوئی قرآنی اندراج نہیں۔ سبق درج کر کے شروع کریں۔')),
          ),
      ],
    );
  }

  Widget _qariTab(BuildContext context) {
    return Column(
      key: const Key('quran-qari-tab'),
      children: <Widget>[
        if (widget.canWrite)
          _section(_t(context, 'Assign student to a Qari', 'طالب علم کو قاری مقرر کریں'), <Widget>[
            _field('quran-assign-student', 'assignStudent', _t(context, 'Student id', 'طالب علم آئی ڈی')),
            Row(children: <Widget>[
              Expanded(child: _field('quran-assign-qari', 'assignQari', _t(context, 'Qari id (blank balances load)', 'قاری آئی ڈی'))),
              const SizedBox(width: 8),
              Expanded(child: _field('quran-assign-reason', 'assignReason', _t(context, 'Reason', 'وجہ'))),
            ]),
            FilledButton(
              key: const Key('quran-assign-save'),
              onPressed: _busy
                  ? null
                  : () => _run(
                        () async {
                          final student = _ctl('assignStudent').text.trim();
                          if (student.isEmpty) {
                            throw const QuranRepositoryException('invalid_request', 'Enter the student id.');
                          }
                          final op = _opId('quran-assign');
                          await widget.repository.assignQari(QuranAssignDraft(
                            operationId: op,
                            studentId: student,
                            qariId: _ctl('assignQari').text.trim(),
                            reason: _ctl('assignReason').text.trim(),
                          ));
                          _ops.remove('quran-assign');
                        },
                        'Qari assignment saved with history.',
                        'قاری کی تقرری تاریخ کے ساتھ محفوظ ہو گئی۔',
                      ),
              child: Text(_t(context, 'Assign Qari', 'قاری مقرر کریں')),
            ),
          ]),
        _section(_t(context, 'Qari workload', 'قاری کا بوجھ'), <Widget>[
          if (_overview.workloads.isEmpty)
            Text(_t(context, 'No Qari has active students yet.', 'ابھی کسی قاری کے پاس طالب علم نہیں۔'), key: const Key('quran-empty-workloads'))
          else
            for (final load in _overview.workloads)
              Text('${load.qariId}: ${load.activeStudents} ${_t(context, 'students', 'طلبہ')}', key: Key('quran-load-${load.qariId}')),
        ]),
        _section(_t(context, 'Assignment history', 'تقرری کی تاریخ'), <Widget>[
          if (_overview.assignments.isEmpty)
            Text(_t(context, 'No assignments yet.', 'ابھی کوئی تقرری نہیں۔'))
          else
            for (final item in _overview.assignments)
              Text(
                '${item.studentId} → ${item.qariId} • ${item.fromDate}${item.toDate.isNotEmpty ? '–${item.toDate}' : ''} • '
                '${item.active ? _t(context, 'active', 'فعال') : _t(context, 'closed', 'بند')}',
                key: Key('quran-assignment-${item.id}'),
              ),
        ]),
      ],
    );
  }

  Widget _revisionTab(BuildContext context) {
    return Column(
      key: const Key('quran-revision-tab'),
      children: <Widget>[
        if (widget.canWrite)
          _section(_t(context, 'Murajaat revision plan', 'مراجعت کا منصوبہ'), <Widget>[
            Row(children: <Widget>[
              Expanded(child: _field('quran-plan-student', 'planStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
              const SizedBox(width: 8),
              Expanded(child: _field('quran-plan-portion', 'planPortion', _t(context, 'Portion', 'حصہ'))),
            ]),
            Row(children: <Widget>[
              Expanded(child: _field('quran-plan-cycle', 'planCycle', _t(context, 'Cycle days (1-60)', 'دنوں کا دورانیہ'))),
              const SizedBox(width: 8),
              Expanded(child: _field('quran-plan-arabic', 'planArabic', _t(context, 'Arabic text', 'عربی متن'))),
            ]),
            FilledButton(
              key: const Key('quran-plan-save'),
              onPressed: _busy
                  ? null
                  : () => _run(
                        () async {
                          final student = _ctl('planStudent').text.trim();
                          final portion = _ctl('planPortion').text.trim();
                          if (student.isEmpty || portion.isEmpty) {
                            throw const QuranRepositoryException('invalid_request', 'Fill the student id and portion.');
                          }
                          final op = _opId('quran-plan');
                          await widget.repository.saveRevision(QuranRevisionDraft(
                            operationId: op,
                            studentId: student,
                            portion: portion,
                            arabicText: _ctl('planArabic').text,
                            cycleDays: int.tryParse(_ctl('planCycle').text.trim()) ?? 4,
                          ));
                          _ops.remove('quran-plan');
                        },
                        'Revision plan saved.',
                        'دہرائی کا منصوبہ محفوظ ہو گیا۔',
                      ),
              child: Text(_t(context, 'Save revision plan', 'منصوبہ محفوظ کریں')),
            ),
          ]),
        _section(_t(context, 'Revision cycles', 'دہرائی کے چکر'), <Widget>[
          if (_overview.revisions.isEmpty)
            Text(_t(context, 'No revision plans yet.', 'ابھی کوئی دہرائی منصوبہ نہیں۔'), key: const Key('quran-empty-revisions'))
          else
            for (final item in _overview.revisions)
              Card(
                key: Key('quran-revision-${item.id}'),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('${item.studentId} • ${item.portion} • ${item.status} • ${_t(context, 'due', 'تاریخ')} ${item.dueDate} • '
                          '${_t(context, 'every', 'ہر')} ${item.cycleDays} ${_t(context, 'days', 'دن')}${item.weakCount > 0 ? ' • ${_t(context, 'weak', 'کمزور')} ${item.weakCount}' : ''}'),
                      if (item.arabicText.isNotEmpty) SelectableText(item.arabicText),
                      if (widget.canWrite && item.status != 'mastered')
                        Row(children: <Widget>[
                          OutlinedButton(
                            key: Key('quran-review-strong-${item.id}'),
                            onPressed: _busy
                                ? null
                                : () => _run(
                                      () async {
                                        final op = _opId('quran-review-${item.id}');
                                        await widget.repository.reviewRevision(
                                          item.id,
                                          QuranReviewDraft(operationId: op, result: 'strong', reason: _ctl('reviewReason').text.trim()),
                                        );
                                        _ops.remove('quran-review-${item.id}');
                                      },
                                      'Revision marked strong.',
                                      'دہرائی مضبوط درج ہو گئی۔',
                                    ),
                            child: Text(_t(context, 'Strong', 'مضبوط')),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton(
                            key: Key('quran-review-weak-${item.id}'),
                            onPressed: _busy
                                ? null
                                : () => _run(
                                      () async {
                                        final op = _opId('quran-review-${item.id}');
                                        await widget.repository.reviewRevision(
                                          item.id,
                                          QuranReviewDraft(operationId: op, result: 'weak', reason: _ctl('reviewReason').text.trim()),
                                        );
                                        _ops.remove('quran-review-${item.id}');
                                      },
                                      'Weak passage gets a shorter revision cycle.',
                                      'کمزور حصے کا دہرائی دورانیہ کم ہو گیا۔',
                                    ),
                            child: Text(_t(context, 'Weak', 'کمزور')),
                          ),
                        ]),
                    ],
                  ),
                ),
              ),
        ]),
        if (widget.canWrite)
          _section(_t(context, 'Review note', 'دہرائی کا نوٹ'), <Widget>[
            _field('quran-review-reason', 'reviewReason', _t(context, 'Note (optional)', 'نوٹ')),
          ]),
      ],
    );
  }

  Widget _parentTab(BuildContext context) {
    return Column(
      key: const Key('quran-parent-tab'),
      children: <Widget>[
        if (widget.canWrite)
          _section(_t(context, 'Approved parent visibility', 'والدین کے لیے منظور شدہ سطح'), <Widget>[
            _field('quran-policy-visibility', 'policyVisibility', _t(context, 'Level: off, summary or detailed', 'سطح: بند، خلاصہ یا تفصیل')),
            FilledButton(
              key: const Key('quran-policy-save'),
              onPressed: _busy
                  ? null
                  : () => _run(
                        () async {
                          final op = _opId('quran-policy');
                          await widget.repository.saveParentPolicy(
                            ParentPolicy(visibility: _ctl('policyVisibility').text.trim(), showRemarks: true),
                            operationId: op,
                          );
                          _ops.remove('quran-policy');
                        },
                        'Parent visibility saved.',
                        'والدین کی رسائی محفوظ ہو گئی۔',
                      ),
              child: Text(_t(context, 'Save visibility', 'رسائی محفوظ کریں')),
            ),
          ]),
        _section(_t(context, 'Parent progress view', 'والدین کے لیے پیش رفت'), <Widget>[
          Text(
            _t(
              context,
              'Parents see only the summary the school approved in the parent app. The parent session is checked on the server.',
              'والدین ایپ میں صرف وہی خلاصہ نظر آتا ہے جو اسکول نے منظور کیا۔ سرور والدین کے سیشن کی تصدیق کرتا ہے۔',
            ),
            key: const Key('quran-parent-note'),
          ),
        ]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final body = <Widget>[
      Wrap(
        spacing: 8,
        children: <Widget>[
          _tabChip(0, 'quran-tab-progress', _t(context, 'Progress', 'پیش رفت'), Icons.menu_book_outlined),
          _tabChip(1, 'quran-tab-qaris', _t(context, 'Qaris', 'قراء'), Icons.person_outline),
          _tabChip(2, 'quran-tab-revision', _t(context, 'Murajaat', 'مراجعت'), Icons.repeat_outlined),
          _tabChip(3, 'quran-tab-parent', _t(context, 'Parent view', 'والدین'), Icons.family_restroom_outlined),
        ],
      ),
      const SizedBox(height: 10),
      if (!widget.canWrite)
        _banner('quran-readonly', _t(context, 'Read-only: your role can view Quran progress but not change it.', 'صرف مطالعہ: آپ کا کردار پیش رفت دیکھ سکتا ہے، بدل نہیں سکتا۔')),
      if (_pendingCount > 0)
        _banner('quran-pending-banner', _t(context, '$_pendingCount Quran change(s) queued offline. Retry uses the same operation id.', '$_pendingCount قرآنی تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
      if (_notice != null) _banner('quran-notice', _notice!),
      if (_actionError != null) _banner('quran-action-error', _actionError!, error: true),
      if (_conflict)
        _banner('quran-conflict-banner', _t(context, 'Server refused the change. Review the latest state before retrying.', 'سرور نے تبدیلی مسترد کر دی۔ دوبارہ کوشش سے پہلے تازہ حالت دیکھیں۔'), error: true),
      if (_loading)
        const Expanded(child: Center(key: Key('quran-loading'), child: CircularProgressIndicator()))
      else if (_permissionDenied)
        Expanded(child: Center(key: const Key('quran-permission-denied'), child: Text(_t(context, 'You do not have permission to open Quran progress.', 'آپ کو قرآنی پیش رفت کھولنے کی اجازت نہیں۔'))))
      else if (_error != null)
        Expanded(
          child: Column(
            key: const Key('quran-load-error'),
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(_error!),
              const SizedBox(height: 8),
              OutlinedButton(key: const Key('quran-retry'), onPressed: _load, child: Text(_t(context, 'Retry', 'دوبارہ کوشش'))),
            ],
          ),
        )
      else
        Expanded(
          child: SingleChildScrollView(
            child: switch (_tab) {
              0 => _progressTab(context),
              1 => _qariTab(context),
              2 => _revisionTab(context),
              _ => _parentTab(context),
            },
          ),
        ),
    ];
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
                      _t(context, 'Quran and Hifz progress', 'قرآن اور حفظ کی پیش رفت'),
                      key: const Key('quran-title'),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('quran-sync'),
                    onPressed: _busy || _pendingCount == 0 ? null : _sync,
                    child: Text(_t(context, 'Sync', 'مطابقت')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ...body,
            ],
          ),
        ),
      ),
    );
  }
}
