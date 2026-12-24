import 'package:material_ui/material_ui.dart';

import 'exam_models.dart';
import 'exam_repository.dart';

/// Exam operations and integrity screen (FAM-05: E-10 seating, E-11 grace and
/// moderation policy, E-14 accommodations, E-15 moderation/recheck/double-blind
/// marking, E-31 session lockdown, X-05 paper vault, X-06 chain of custody).
///
/// Covers loading, empty, error/retry, offline/pending, conflict/refusal and
/// permission states, with English and Urdu labels and right-to-left layout.
class ExamScreen extends StatefulWidget {
  const ExamScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.forceUrdu,
  });

  final ExamRepository repository;
  final bool canWrite;
  final bool? forceUrdu;

  @override
  State<ExamScreen> createState() => _ExamScreenState();
}

class _ExamScreenState extends State<ExamScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  bool _restrictedDenied = false;
  String? _error;
  String? _notice;
  String? _actionError;

  int _tab = 0;
  ExamOverview _overview = const ExamOverview();
  List<ExamAccommodation> _accommodations = const <ExamAccommodation>[];
  List<AccessLog> _accessLogs = const <AccessLog>[];
  EvidenceLog _evidence = const EvidenceLog();
  SeatingPlan? _lastSeating;
  VaultOpenResult? _openedCopy;
  PolicyPreview? _preview;
  int _pendingCount = 0;


  final Map<String, String> _ops = <String, String>{};

  late final Map<String, TextEditingController> _f;

  static const Map<String, String> _defaults = <String, String>{
    'paperDate': '2027-03-01',
    'paperStart': '09:00',
    'paperEnd': '11:00',
    'paperMax': '100',
    'seatingRooms': 'Hall A, Hall B',
    'seatingPerRoom': '30',
    'seatingInvigilators': 'inv-1, inv-2',
    'accExtra': '0',
    'policyGlobal': '0',
    'policyDelta': '0',
    'policyThreshold': '500',
    'markMarks': '7000',
    'markMax': '10000',
    'resolveFinal': '6600',
    'recheckFee': '50000',
    'sessionFrom': '2027-03-01T08:55:00Z',
    'sessionUntil': '2027-03-01T11:15:00Z',
    'sessionInvigilators': 'inv-1',
  };

  static const List<String> _fieldNames = <String>[
    'paperTitle', 'paperClass', 'paperSubject', 'paperDate', 'paperStart', 'paperEnd', 'paperMax', 'paperContent', 'unlockFrom', 'unlockUntil',
    'seatingRooms', 'seatingPerRoom', 'seatingInvigilators',
    'accStudent', 'accExtra', 'accRoom', 'accReason',
    'policyGlobal', 'policyDelta', 'policyThreshold', 'entryStudent', 'entrySubject', 'entryMarks', 'entryMax', 'applyReason',
    'markStudent', 'markMarker', 'markMarks', 'markMax', 'resolveFinal', 'resolveReason',
    'recheckStudent', 'recheckPaper', 'recheckFee', 'recheckReason', 'decideRevised', 'decideReason',
    'sessionTitle', 'sessionPapers', 'sessionPolicy', 'sessionFrom', 'sessionUntil', 'sessionInvigilators', 'releaseReason', 'openSessionId',
    'bundlePapers', 'bundleSeals', 'bundleCustodian', 'bundleReason', 'transitionBundle', 'transitionType', 'transitionSeals', 'transitionCustodian', 'transitionReason', 'openPaperId',
  ];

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

  bool _urdu(BuildContext context) =>
      widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  String _op(String prefix) => '$prefix-${DateTime.now().microsecondsSinceEpoch}';

  List<String> _csv(String name) => _ctl(name)
      .text
      .split(',')
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();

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
      List<ExamAccommodation> accommodations = const <ExamAccommodation>[];
      List<AccessLog> accessLogs = const <AccessLog>[];
      EvidenceLog evidence = const EvidenceLog();
      var restrictedDenied = false;
      if (widget.canWrite) {
        try {
          accommodations = await widget.repository.loadAccommodations();
          accessLogs = await widget.repository.loadAccessLogs();
          evidence = await widget.repository.loadEvidence();
        } on ExamRepositoryException catch (error) {
          if (error.isPermissionDenied) {
            restrictedDenied = true;
          } else {
            rethrow;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _accommodations = accommodations;
        _accessLogs = accessLogs;
        _evidence = evidence;
        _restrictedDenied = restrictedDenied;
        _pendingCount = widget.repository.pending().pendingCount;
        _loading = false;
        _error = null;
        _permissionDenied = false;
      });
    } on ExamRepositoryException catch (error) {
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
        _error = _t(context, 'Exam operations did not load. Check the connection and try again.', 'امتحانی کارروائیاں لوڈ نہیں ہوئیں۔ دوبارہ کوشش کریں۔');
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
    for (final item in List<ExamQueuedOperation>.from(queue.items)) {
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
      setState(() => _notice = _t(context, 'Queued exam changes synced.', 'قطار میں موجود امتحانی تبدیلیاں مطابقت پذیر ہو گئیں۔'));
    } else if (_pendingCount > 0) {
      setState(() => _actionError = _t(context, 'Queued exam changes did not sync. Retry with the same operation id.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ دوبارہ کوشش کریں۔'));
    }
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final examError = error is ExamRepositoryException ? error : null;
    setState(() {
      _actionError = examError?.message ?? _t(context, 'The exam action failed. Try again.', 'امتحانی کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      _conflict = examError?.isRuleConflict ?? false;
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

  List<Widget> _papersTab(BuildContext context) {
    return <Widget>[
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Papers and approved vault', 'پرچے اور منظور شدہ والٹ'), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              if (_overview.papers.isEmpty)
                Text(
                  _t(context, 'No exam papers yet. Add a paper to start the session workflow.', 'ابھی کوئی پرچہ نہیں۔ سیشن شروع کرنے کے لیے پرچہ شامل کریں۔'),
                  key: const Key('exam-empty-papers'),
                ),
              for (final paper in _overview.papers)
                ListTile(
                  key: Key('exam-paper-${paper.id}'),
                  leading: const Icon(Icons.description_outlined),
                  title: Text(paper.title),
                  subtitle: Text(
                    '${paper.classLabel} • ${paper.subject} • ${paper.examDate} ${paper.startTime}-${paper.endTime} • '
                    '${_t(context, 'version', 'ورژن')} ${paper.version} • ${paper.status}'
                    '${paper.approvedBy.isNotEmpty ? ' • ${_t(context, 'approved by', 'منظور کردہ')} ${paper.approvedBy}' : ''}',
                  ),
                  trailing: widget.canWrite && paper.status != 'frozen'
                      ? OutlinedButton(
                          key: Key('exam-approve-${paper.id}'),
                          onPressed: _busy
                              ? null
                              : () => _run(
                                    () async {
                                      final op = _ops.putIfAbsent('exam-approve', () => _op('exam-approve'));
                                      await widget.repository.approvePaper(paper.id, operationId: op, reason: 'Checked and approved');
                                      _ops.remove('exam-approve');
                                    },
                                    'Paper approved and evidence recorded.',
                                    'پرچہ منظور اور ثبوت درج ہو گیا۔',
                                  ),
                          child: Text(_t(context, 'Approve', 'منظور کریں')),
                        )
                      : null,
                ),
            ],
          ),
        ),
      ),
      if (widget.canWrite) ...<Widget>[
        _section(_t(context, 'New paper draft', 'نیا پرچہ مسودہ'), <Widget>[
          _field('exam-paper-title', 'paperTitle', _t(context, 'Title', 'عنوان')),
          Row(children: <Widget>[
            Expanded(child: _field('exam-paper-class', 'paperClass', _t(context, 'Class', 'کلاس'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-paper-subject', 'paperSubject', _t(context, 'Subject', 'مضمون'))),
          ]),
          Row(children: <Widget>[
            Expanded(child: _field('exam-paper-date', 'paperDate', _t(context, 'Exam date (YYYY-MM-DD)', 'تاریخ امتحان'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-paper-max', 'paperMax', _t(context, 'Max marks', 'زیادہ سے زیادہ نمبر'))),
          ]),
          Row(children: <Widget>[
            Expanded(child: _field('exam-paper-start', 'paperStart', _t(context, 'Start', 'آغاز'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-paper-end', 'paperEnd', _t(context, 'End', 'اختتام'))),
          ]),
          Row(children: <Widget>[
            Expanded(child: _field('exam-unlock-from', 'unlockFrom', _t(context, 'Unlock from (RFC3339)', 'کھلنے کا وقت'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-unlock-until', 'unlockUntil', _t(context, 'Unlock until', 'بند ہونے کا وقت'))),
          ]),
          _field('exam-paper-content', 'paperContent', _t(context, 'Paper content (encrypted at rest)', 'پرچے کا مواد'), maxLines: 3),
          FilledButton(
            key: const Key('exam-paper-save'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final title = _ctl('paperTitle').text.trim();
                        final classLabel = _ctl('paperClass').text.trim();
                        final subject = _ctl('paperSubject').text.trim();
                        final content = _ctl('paperContent').text.trim();
                        final maxMarks = int.tryParse(_ctl('paperMax').text.trim()) ?? 0;
                        if (title.isEmpty || classLabel.isEmpty || subject.isEmpty || content.isEmpty || maxMarks < 1) {
                          throw const ExamRepositoryException('invalid_request', 'Fill title, class, subject, content and max marks.');
                        }
                        final op = _ops.putIfAbsent('exam-paper', () => _op('exam-paper'));
                        await widget.repository.savePaper(ExamPaperDraft(
                          operationId: op,
                          title: title,
                          classLabel: classLabel,
                          subject: subject,
                          examDate: _ctl('paperDate').text.trim(),
                          startTime: _ctl('paperStart').text.trim(),
                          endTime: _ctl('paperEnd').text.trim(),
                          maxMarks: maxMarks,
                          content: content,
                          unlockFrom: _ctl('unlockFrom').text.trim(),
                          unlockUntil: _ctl('unlockUntil').text.trim(),
                        ));
                        _ops.remove('exam-paper');
                      },
                      'Paper draft saved with encrypted content.',
                      'پرچہ مسودہ خفیہ مواد کے ساتھ محفوظ ہو گیا۔',
                    ),
            child: Text(_t(context, 'Save encrypted paper', 'خفیہ پرچہ محفوظ کریں')),
          ),
        ]),
      ],
    ];
  }

  List<Widget> _seatingTab(BuildContext context) {
    final seats = _lastSeating?.seats ?? (_overview.seating.isEmpty ? const <ExamSeat>[] : _overview.seating.last.seats);
    return <Widget>[
      if (widget.canWrite)
        _section(_t(context, 'Generate seating and invigilation roster', 'بیٹھک اور نگرانی کی فہرست بنائیں'), <Widget>[
          _field('exam-seating-paper', 'paperTitle', _t(context, 'Paper id', 'پرچے کی آئی ڈی')),
          _field('exam-seating-rooms', 'seatingRooms', _t(context, 'Rooms (comma separated)', 'کمرے (کاما سے الگ)')),
          Row(children: <Widget>[
            Expanded(child: _field('exam-seating-per-room', 'seatingPerRoom', _t(context, 'Seats per room', 'فی کمرہ نشستیں'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-seating-invigilators', 'seatingInvigilators', _t(context, 'Invigilators', 'نگران'))),
          ]),
          FilledButton(
            key: const Key('exam-seating-generate'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final paper = _overview.papers.isEmpty ? null : _overview.papers.first;
                        if (paper == null) {
                          throw const ExamRepositoryException('invalid_request', 'Save a paper before generating seating.');
                        }
                        final rooms = _csv('seatingRooms');
                        final invigilators = _csv('seatingInvigilators');
                        final perRoom = int.tryParse(_ctl('seatingPerRoom').text.trim()) ?? 0;
                        if (rooms.isEmpty || invigilators.isEmpty || perRoom < 1) {
                          throw const ExamRepositoryException('invalid_request', 'Fill rooms, invigilators and seats per room.');
                        }
                        final op = _ops.putIfAbsent('exam-seating', () => _op('exam-seating'));
                        _lastSeating = await widget.repository.generateSeating(paper.id, ExamSeatingDraft(
                          operationId: op,
                          rooms: rooms,
                          seatsPerRoom: perRoom,
                          invigilators: invigilators,
                        ));
                        _ops.remove('exam-seating');
                      },
                      'Seating plan generated with balanced roster.',
                      'بیٹھک کا منصوبہ متوازن فہرست کے ساتھ بن گیا۔',
                    ),
            child: Text(_t(context, 'Generate seating', 'بیٹھک بنائیں')),
          ),
        ]),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Seating and invigilator load preview', 'بیٹھک اور نگرانی کا بوجھ'), style: Theme.of(context).textTheme.titleMedium),
              if (seats.isEmpty)
                Text(_t(context, 'No seats generated yet.', 'ابھی کوئی نشست نہیں بنی۔'), key: const Key('exam-empty-seating'))
              else
                for (final seat in seats)
                  Text(
                    '${seat.room} #${seat.seatNumber} • ${seat.displayName.isEmpty ? seat.studentId : seat.displayName} • ${seat.classLabel}'
                    '${seat.accommodations.extraTimeMinutes > 0 ? ' • +${seat.accommodations.extraTimeMinutes} ${_t(context, 'min', 'منٹ')}' : ''}'
                    '${seat.accommodations.reader ? ' • ${_t(context, 'reader', 'پڑھنے والا')}' : ''}'
                    '${seat.accommodations.scribe ? ' • ${_t(context, 'scribe', 'لکھنے والا')}' : ''}',
                    key: Key('exam-seat-${seat.room}-${seat.seatNumber}'),
                  ),
              if (_overview.seating.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                for (final plan in _overview.seating) ...<Widget>[
                  Text('${_t(context, 'Plan', 'منصوبہ')} ${plan.paperId}: ${plan.rooms.join(', ')}'),
                  for (final duty in plan.roster) Text('${duty.room}: ${duty.invigilatorId}'),
                  for (final load in plan.loads) Text('${load.invigilatorId}: ${load.duties} ${_t(context, 'duties', 'ڈیوٹیاں')}'),
                ],
              ],
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _policyTab(BuildContext context) {
    return <Widget>[
      if (widget.canWrite) ...<Widget>[
        _section(_t(context, 'Grace and moderation policy', 'رعایت اور موڈریشن پالیسی'), <Widget>[
          Row(children: <Widget>[
            Expanded(child: _field('exam-policy-global', 'policyGlobal', _t(context, 'Global grace cap (x100)', 'عالمی رعایت'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-policy-delta', 'policyDelta', _t(context, 'Moderation delta (x100)', 'موڈریشن فرق'))),
          ]),
          _field('exam-policy-threshold', 'policyThreshold', _t(context, 'Marker difference threshold (x100)', 'فرق کی حد')),
          FilledButton(
            key: const Key('exam-policy-save'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _ops.putIfAbsent('exam-policy', () => _op('exam-policy'));
                        await widget.repository.savePolicy(
                          GracePolicy(
                            globalCapX100: int.tryParse(_ctl('policyGlobal').text.trim()) ?? 0,
                            moderationDeltaX100: int.tryParse(_ctl('policyDelta').text.trim()) ?? 0,
                            differenceThresholdX100: int.tryParse(_ctl('policyThreshold').text.trim()) ?? 500,
                            hideStudentNames: true,
                          ),
                          operationId: op,
                        );
                        _ops.remove('exam-policy');
                      },
                      'Policy saved.',
                      'پالیسی محفوظ ہو گئی۔',
                    ),
            child: Text(_t(context, 'Save policy', 'پالیسی محفوظ کریں')),
          ),
        ]),
        _section(_t(context, 'Preview and apply impact', 'اثر دیکھیں اور لاگو کریں'), <Widget>[
          Row(children: <Widget>[
            Expanded(child: _field('exam-entry-student', 'entryStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-entry-subject', 'entrySubject', _t(context, 'Subject', 'مضمون'))),
          ]),
          Row(children: <Widget>[
            Expanded(child: _field('exam-entry-marks', 'entryMarks', _t(context, 'Marks (x100)', 'نمبر'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-entry-max', 'entryMax', _t(context, 'Max (x100)', 'زیادہ سے زیادہ'))),
          ]),
          _field('exam-apply-reason', 'applyReason', _t(context, 'Approval reason', 'منظوری کی وجہ')),
          Row(children: <Widget>[
            OutlinedButton(
              key: const Key('exam-policy-preview'),
              onPressed: () async {
                try {
                  final preview = await widget.repository.previewPolicy(<MarkEntry>[
                    MarkEntry(
                      studentId: _ctl('entryStudent').text.trim(),
                      subject: _ctl('entrySubject').text.trim(),
                      marksX100: int.tryParse(_ctl('entryMarks').text.trim()) ?? 0,
                      maxMarksX100: int.tryParse(_ctl('entryMax').text.trim()) ?? 10000,
                    ),
                  ]);
                  if (!mounted) return;
                  setState(() => _preview = preview);
                } catch (error) {
                  _setError(error);
                }
              },
              child: Text(_t(context, 'Preview', 'پیش نظارہ')),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('exam-policy-apply'),
              onPressed: _busy
                  ? null
                  : () => _run(
                        () async {
                          final reason = _ctl('applyReason').text.trim();
                          if (reason.isEmpty) {
                            throw const ExamRepositoryException('invalid_request', 'A reason is required before applying policy.');
                          }
                          final op = _ops.putIfAbsent('exam-policy-apply', () => _op('exam-policy-apply'));
                          await widget.repository.applyPolicy(<MarkEntry>[
                            MarkEntry(
                              studentId: _ctl('entryStudent').text.trim(),
                              subject: _ctl('entrySubject').text.trim(),
                              marksX100: int.tryParse(_ctl('entryMarks').text.trim()) ?? 0,
                              maxMarksX100: int.tryParse(_ctl('entryMax').text.trim()) ?? 10000,
                            ),
                          ], operationId: op, reason: reason);
                          _ops.remove('exam-policy-apply');
                        },
                        'Policy applied and audited.',
                        'پالیسی لاگو اور آڈٹ ہو گئی۔',
                      ),
              child: Text(_t(context, 'Apply policy', 'پالیسی لاگو کریں')),
            ),
          ]),
        ]),
      ],
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Current policy', 'موجودہ پالیسی'), style: Theme.of(context).textTheme.titleMedium),
              Text('${_t(context, 'Global cap', 'عالمی رعایت')}: ${_overview.policy.globalCapX100}'),
              Text('${_t(context, 'Moderation delta', 'موڈریشن فرق')}: ${_overview.policy.moderationDeltaX100}'),
              Text('${_t(context, 'Difference threshold', 'فرق کی حد')}: ${_overview.policy.differenceThresholdX100}'),
              if (_preview != null) ...<Widget>[
                const SizedBox(height: 8),
                Text('${_t(context, 'Impact', 'اثر')}: ${_preview!.totalBeforeX100} → ${_preview!.totalAfterX100} (${_preview!.appliedCount})', key: const Key('exam-policy-preview-result')),
                for (final entry in _preview!.entries)
                  Text('${entry.studentId} ${entry.subject}: ${entry.beforeX100} → ${entry.afterX100} (${entry.rule})'),
              ],
            ],
          ),
        ),
      ),
      if (_overview.markChanges.isNotEmpty)
        _section(_t(context, 'Mark change audit', 'نمبر تبدیلی کا آڈٹ'), <Widget>[
          for (final change in _overview.markChanges)
            Text('${change.studentId}: ${change.beforeX100} → ${change.afterX100} • ${change.reason} • ${change.actor}', key: Key('exam-mark-change-${change.id}')),
        ]),
    ];
  }

  List<Widget> _moderationTab(BuildContext context) {
    return <Widget>[
      if (widget.canWrite) ...<Widget>[
        _section(_t(context, 'Blind second marking', 'اندھا دوسرا جانچ'), <Widget>[
          Row(children: <Widget>[
            Expanded(child: _field('exam-mark-student', 'markStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-mark-marker', 'markMarker', _t(context, 'Marker id', 'جانچنے والا آئی ڈی'))),
          ]),
          Row(children: <Widget>[
            Expanded(child: _field('exam-mark-marks', 'markMarks', _t(context, 'Marks (x100)', 'نمبر'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-mark-max', 'markMax', _t(context, 'Max (x100)', 'زیادہ سے زیادہ'))),
          ]),
          FilledButton(
            key: const Key('exam-moderation-save'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final paper = _overview.papers.isEmpty ? null : _overview.papers.first;
                        if (paper == null) {
                          throw const ExamRepositoryException('invalid_request', 'Save a paper before moderation.');
                        }
                        final op = _ops.putIfAbsent('exam-mark', () => _op('exam-mark'));
                        await widget.repository.saveModerationMark(ExamModerationDraft(
                          operationId: op,
                          paperId: paper.id,
                          studentId: _ctl('markStudent').text.trim(),
                          markerId: _ctl('markMarker').text.trim(),
                          marksX100: int.tryParse(_ctl('markMarks').text.trim()) ?? 0,
                          maxMarksX100: int.tryParse(_ctl('markMax').text.trim()) ?? 10000,
                          hideNames: true,
                        ));
                        _ops.remove('exam-mark');
                      },
                      'Moderation mark saved with hidden candidate identity.',
                      'موڈریشن نمبر خفیہ شناخت کے ساتھ محفوظ ہو گیا۔',
                    ),
            child: Text(_t(context, 'Save moderation mark', 'موڈریشن نمبر محفوظ کریں')),
          ),
        ]),
        _section(_t(context, 'Resolve flagged case', 'نشان زدہ کیس حل کریں'), <Widget>[
          _field('exam-resolve-final', 'resolveFinal', _t(context, 'Final marks (x100)', 'حتمی نمبر')),
          _field('exam-resolve-reason', 'resolveReason', _t(context, 'Resolution reason', 'حل کی وجہ')),
          FilledButton(
            key: const Key('exam-moderation-resolve'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final flagged = _overview.moderationCases.where((item) => item.status != 'resolved').toList();
                        if (flagged.isEmpty) {
                          throw const ExamRepositoryException('invalid_request', 'There is no open moderation case to resolve.');
                        }
                        final op = _ops.putIfAbsent('exam-resolve', () => _op('exam-resolve'));
                        await widget.repository.resolveModerationCase(
                          flagged.first.id,
                          operationId: op,
                          finalMarksX100: int.tryParse(_ctl('resolveFinal').text.trim()) ?? 0,
                          reason: _ctl('resolveReason').text.trim(),
                        );
                        _ops.remove('exam-resolve');
                      },
                      'Moderation case resolved and mark change audited.',
                      'موڈریشن کیس حل اور نمبر تبدیلی آڈٹ ہو گئی۔',
                    ),
            child: Text(_t(context, 'Resolve case', 'کیس حل کریں')),
          ),
        ]),
        _section(_t(context, 'Parent recheck and fee', 'والدین کی دوبارہ جانچ اور فیس'), <Widget>[
          Row(children: <Widget>[
            Expanded(child: _field('exam-recheck-student', 'recheckStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-recheck-fee', 'recheckFee', _t(context, 'Fee in minor units', 'فیس'))),
          ]),
          _field('exam-recheck-reason', 'recheckReason', _t(context, 'Reason', 'وجہ')),
          OutlinedButton(
            key: const Key('exam-recheck-request'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final paper = _overview.papers.isEmpty ? null : _overview.papers.first;
                        if (paper == null) {
                          throw const ExamRepositoryException('invalid_request', 'Save a paper before a recheck request.');
                        }
                        final op = _ops.putIfAbsent('exam-recheck', () => _op('exam-recheck'));
                        await widget.repository.requestRecheck(ExamRecheckDraft(
                          operationId: op,
                          studentId: _ctl('recheckStudent').text.trim(),
                          paperId: paper.id,
                          reason: _ctl('recheckReason').text.trim(),
                          feeMinor: int.tryParse(_ctl('recheckFee').text.trim()) ?? 0,
                        ));
                        _ops.remove('exam-recheck');
                      },
                      'Recheck request recorded with fee.',
                      'دوبارہ جانچ کی درخواست فیس کے ساتھ درج ہو گئی۔',
                    ),
            child: Text(_t(context, 'Request recheck', 'دوبارہ جانچ کی درخواست')),
          ),
          _field('exam-decide-revised', 'decideRevised', _t(context, 'Revised marks (x100)', 'نئے نمبر')),
          _field('exam-decide-reason', 'decideReason', _t(context, 'Decision reason', 'فیصلے کی وجہ')),
          FilledButton(
            key: const Key('exam-recheck-approve'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final requested = _overview.rechecks.where((item) => item.status == 'requested').toList();
                        if (requested.isEmpty) {
                          throw const ExamRepositoryException('invalid_request', 'There is no open recheck request.');
                        }
                        final op = _ops.putIfAbsent('exam-decide', () => _op('exam-decide'));
                        await widget.repository.decideRecheck(
                          requested.first.id,
                          operationId: op,
                          decision: 'approve',
                          revisedMarksX100: int.tryParse(_ctl('decideRevised').text.trim()) ?? 0,
                          reason: _ctl('decideReason').text.trim(),
                        );
                        _ops.remove('exam-decide');
                      },
                      'Recheck approved and mark change audited.',
                      'دوبارہ جانچ منظور اور نمبر تبدیلی آڈٹ ہو گئی۔',
                    ),
            child: Text(_t(context, 'Approve recheck', 'دوبارہ جانچ منظور کریں')),
          ),
        ]),
      ],
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Moderation cases', 'موڈریشن کیسز'), style: Theme.of(context).textTheme.titleMedium),
              if (_overview.moderationCases.isEmpty)
                Text(_t(context, 'No moderation cases yet.', 'ابھی کوئی موڈریشن کیس نہیں۔'), key: const Key('exam-empty-moderation'))
              else
                for (final item in _overview.moderationCases)
                  ListTile(
                    key: Key('exam-case-${item.id}'),
                    title: Text('${item.displayCandidate} • ${item.status}'),
                    subtitle: Text(
                      '${item.firstMarkerId}: ${item.firstMarksX100} • ${item.secondMarkerId}: ${item.secondMarksX100} • '
                      '${_t(context, 'difference', 'فرق')} ${item.differenceX100} / ${item.thresholdX100}'
                      '${item.finalMarksX100 > 0 && item.status == 'resolved' ? ' • ${_t(context, 'final', 'حتمی')} ${item.finalMarksX100}' : ''}',
                    ),
                  ),
              if (_overview.rechecks.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Text(_t(context, 'Rechecks', 'دوبارہ جانچ'), style: const TextStyle(fontWeight: FontWeight.bold)),
                for (final item in _overview.rechecks)
                  Text('${item.studentId} • ${item.status} • ${_t(context, 'fee', 'فیس')} ${item.feeMinor}'),
              ],
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _sessionsTab(BuildContext context) {
    return <Widget>[
      if (widget.canWrite) ...<Widget>[
        _section(_t(context, 'Draft exam session', 'امتحانی سیشن مسودہ'), <Widget>[
          _field('exam-session-title', 'sessionTitle', _t(context, 'Title', 'عنوان')),
          _field('exam-session-papers', 'sessionPapers', _t(context, 'Paper ids (comma separated)', 'پرچوں کی آئی ڈیز')),
          _field('exam-session-policy', 'sessionPolicy', _t(context, 'Device policy', 'ڈیوائس پالیسی')),
          Row(children: <Widget>[
            Expanded(child: _field('exam-session-from', 'sessionFrom', _t(context, 'Release from (RFC3339)', 'کھلنے کا وقت'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-session-until', 'sessionUntil', _t(context, 'Release until', 'بند ہونے کا وقت'))),
          ]),
          _field('exam-session-invigilators', 'sessionInvigilators', _t(context, 'Invigilators', 'نگران')),
          FilledButton(
            key: const Key('exam-session-save'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final paperIds = _csv('sessionPapers');
                        if (paperIds.isEmpty) {
                          paperIds.addAll(_overview.papers.map((item) => item.id));
                        }
                        if (paperIds.isEmpty) {
                          throw const ExamRepositoryException('invalid_request', 'Save or list at least one paper id.');
                        }
                        final op = _ops.putIfAbsent('exam-session', () => _op('exam-session'));
                        await widget.repository.saveSession(ExamSessionDraft(
                          operationId: op,
                          title: _ctl('sessionTitle').text.trim(),
                          paperIds: paperIds,
                          devicePolicy: _ctl('sessionPolicy').text.trim(),
                          releaseFrom: _ctl('sessionFrom').text.trim(),
                          releaseUntil: _ctl('sessionUntil').text.trim(),
                          invigilators: _csv('sessionInvigilators'),
                        ));
                        _ops.remove('exam-session');
                      },
                      'Session draft saved.',
                      'سیشن مسودہ محفوظ ہو گیا۔',
                    ),
            child: Text(_t(context, 'Save session', 'سیشن محفوظ کریں')),
          ),
        ]),
        _section(_t(context, 'Release and open controls', 'ریلیز اور کھولنے کے کنٹرول'), <Widget>[
          _field('exam-release-reason', 'releaseReason', _t(context, 'Release reason', 'ریلیز کی وجہ')),
          FilledButton(
            key: const Key('exam-session-release'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final draft = _overview.sessions.where((item) => item.status == 'draft').toList();
                        if (draft.isEmpty) {
                          throw const ExamRepositoryException('invalid_request', 'There is no draft session to release.');
                        }
                        final op = _ops.putIfAbsent('exam-release', () => _op('exam-release'));
                        await widget.repository.releaseSession(draft.first.id, operationId: op, reason: _ctl('releaseReason').text.trim());
                        _ops.remove('exam-release');
                      },
                      'Session released. Papers, seating and roster are frozen.',
                      'سیشن جاری ہو گیا۔ پرچے، بیٹھک اور فہرست مقفل ہیں۔',
                    ),
            child: Text(_t(context, 'Release session', 'سیشن جاری کریں')),
          ),
          _field('exam-open-session', 'openSessionId', _t(context, 'Session id to open', 'کھولنے کے لیے سیشن آئی ڈی')),
          OutlinedButton(
            key: const Key('exam-session-open'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final id = _ctl('openSessionId').text.trim();
                        if (id.isEmpty) throw const ExamRepositoryException('invalid_request', 'Enter the released session id.');
                        final op = _ops.putIfAbsent('exam-open-session', () => _op('exam-open-session'));
                        await widget.repository.openSession(id, operationId: op);
                        _ops.remove('exam-open-session');
                      },
                      'Session opened inside the release window.',
                      'سیشن مقررہ وقت میں کھل گیا۔',
                    ),
            child: Text(_t(context, 'Open session', 'سیشن کھولیں')),
          ),
        ]),
      ],
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Sessions', 'سیشنز'), style: Theme.of(context).textTheme.titleMedium),
              if (_overview.sessions.isEmpty)
                Text(_t(context, 'No exam sessions yet.', 'ابھی کوئی امتحانی سیشن نہیں۔'), key: const Key('exam-empty-sessions'))
              else
                for (final session in _overview.sessions)
                  ListTile(
                    key: Key('exam-session-${session.id}'),
                    leading: Icon(session.status == 'released' ? Icons.lock_outline : Icons.lock_open_outlined),
                    title: Text(session.title),
                    subtitle: Text('${session.status} • ${session.paperIds.length} ${_t(context, 'papers', 'پرچے')} • ${session.devicePolicy}'),
                  ),
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _vaultTab(BuildContext context) {
    return <Widget>[
      if (widget.canWrite) ...<Widget>[
        _section(_t(context, 'Paper vault copy', 'پرچہ والٹ کاپی'), <Widget>[
          Text(_t(context, 'Opening a paper needs a released session and records an access log with a watermarked copy.', 'پرچہ کھولنے کے لیے جاری سیشن ضروری ہے اور واٹر مارک کاپی کے ساتھ رسائی درج ہوتی ہے۔')),
          _field('exam-open-paper', 'openPaperId', _t(context, 'Paper id', 'پرچے کی آئی ڈی')),
          _field('exam-open-session-id', 'openSessionId', _t(context, 'Session id', 'سیشن آئی ڈی')),
          FilledButton(
            key: const Key('exam-vault-open'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final paperId = _ctl('openPaperId').text.trim();
                        final sessionId = _ctl('openSessionId').text.trim();
                        if (paperId.isEmpty || sessionId.isEmpty) {
                          throw const ExamRepositoryException('invalid_request', 'Fill paper id and session id.');
                        }
                        _openedCopy = await widget.repository.openPaper(
                          paperId,
                          ExamVaultDraft(operationId: _op('exam-vault'), sessionId: sessionId, reason: 'Invigilation'),
                        );
                      },
                      'Paper copy opened and access logged.',
                      'پرچے کی کاپی کھل گئی اور رسائی درج ہو گئی۔',
                    ),
            child: Text(_t(context, 'Open paper copy', 'پرچہ کاپی کھولیں')),
          ),
          if (_openedCopy != null) ...<Widget>[
            const SizedBox(height: 8),
            SelectableText(_openedCopy!.watermark, key: const Key('exam-vault-watermark')),
            SelectableText(_openedCopy!.content, key: const Key('exam-vault-content')),
          ],
        ]),
        _section(_t(context, 'Custody bundle and seals', 'تحویل بنڈل اور مہریں'), <Widget>[
          _field('exam-bundle-papers', 'bundlePapers', _t(context, 'Paper ids (comma separated)', 'پرچوں کی آئی ڈیز')),
          _field('exam-bundle-seals', 'bundleSeals', _t(context, 'Seal ids (comma separated)', 'مہروں کی آئی ڈیز')),
          Row(children: <Widget>[
            Expanded(child: _field('exam-bundle-custodian', 'bundleCustodian', _t(context, 'Custodian', 'امین'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-bundle-reason', 'bundleReason', _t(context, 'Reason', 'وجہ'))),
          ]),
          FilledButton(
            key: const Key('exam-bundle-create'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        var papers = _csv('bundlePapers');
                        if (papers.isEmpty) papers = _overview.papers.map((item) => item.id).toList();
                        final seals = _csv('bundleSeals');
                        final custodian = _ctl('bundleCustodian').text.trim();
                        if (papers.isEmpty || seals.isEmpty || custodian.isEmpty) {
                          throw const ExamRepositoryException('invalid_request', 'Fill paper ids, seal ids and custodian.');
                        }
                        final op = _ops.putIfAbsent('exam-bundle', () => _op('exam-bundle'));
                        await widget.repository.createBundle(ExamBundleDraft(
                          operationId: op,
                          paperIds: papers,
                          sealIds: seals,
                          custodian: custodian,
                          reason: _ctl('bundleReason').text.trim(),
                        ));
                        _ops.remove('exam-bundle');
                      },
                      'Custody bundle sealed with evidence hash.',
                      'تحویل بنڈل ثبوت ہیش کے ساتھ سیل ہو گیا۔',
                    ),
            child: Text(_t(context, 'Seal bundle', 'بنڈل سیل کریں')),
          ),
          const SizedBox(height: 12),
          _field('exam-transition-bundle', 'transitionBundle', _t(context, 'Bundle id', 'بنڈل آئی ڈی')),
          Row(children: <Widget>[
            Expanded(child: _field('exam-transition-type', 'transitionType', _t(context, 'issue, return, open, verify', 'قسم'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-transition-custodian', 'transitionCustodian', _t(context, 'New custodian', 'نیا امین'))),
          ]),
          _field('exam-transition-seals', 'transitionSeals', _t(context, 'Seal ids (comma separated)', 'مہروں کی آئی ڈیز')),
          _field('exam-transition-reason', 'transitionReason', _t(context, 'Transition reason', 'وجہ')),
          OutlinedButton(
            key: const Key('exam-bundle-transition'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final id = _ctl('transitionBundle').text.trim();
                        final type = _ctl('transitionType').text.trim();
                        final seals = _csv('transitionSeals');
                        final reason = _ctl('transitionReason').text.trim();
                        if (id.isEmpty || type.isEmpty || seals.isEmpty || reason.isEmpty) {
                          throw const ExamRepositoryException('invalid_request', 'Fill bundle id, transition, seals and reason.');
                        }
                        final op = _ops.putIfAbsent('exam-transition', () => _op('exam-transition'));
                        await widget.repository.transitionBundle(id, ExamTransitionDraft(
                          operationId: op,
                          transition: type,
                          sealIds: seals,
                          custodian: _ctl('transitionCustodian').text.trim(),
                          reason: reason,
                        ));
                        _ops.remove('exam-transition');
                      },
                      'Custody transition recorded.',
                      'تحویل کی تبدیلی درج ہو گئی۔',
                    ),
            child: Text(_t(context, 'Record transition', 'تبدیلی درج کریں')),
          ),
        ]),
      ],
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Custody bundles and holds', 'تحویل بنڈل اور ہولڈز'), style: Theme.of(context).textTheme.titleMedium),
              if (_overview.bundles.isEmpty)
                Text(_t(context, 'No custody bundles yet.', 'ابھی کوئی تحویل بنڈل نہیں۔'), key: const Key('exam-empty-bundles'))
              else
                for (final bundle in _overview.bundles)
                  ListTile(
                    key: Key('exam-bundle-${bundle.id}'),
                    leading: Icon(bundle.held ? Icons.pause_circle_outline : Icons.verified_outlined),
                    title: Text('${bundle.status} • ${bundle.sealIds.join(', ')}'),
                    subtitle: Text('${_t(context, 'custodian', 'امین')}: ${bundle.custodian}${bundle.held ? ' • ${_t(context, 'HOLD', 'ہولڈ')}' : ''}'),
                  ),
              for (final hold in _overview.holds)
                Text('${_t(context, 'Hold', 'ہولڈ')}: ${hold.reason} ${hold.sealId}', key: Key('exam-hold-${hold.id}')),
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _integrityTab(BuildContext context) {
    return <Widget>[
      if (_restrictedDenied)
        Container(
          key: const Key('exam-restricted-denied'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.errorContainer, borderRadius: BorderRadius.circular(8)),
          child: Text(_t(context, 'Access logs, evidence and restricted accommodations need write permission.', 'رسائی لاگ، ثبوت اور رکاوٹ ریکارڈ کے لیے تحریری اجازت درکار ہے۔')),
        ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Evidence chain', 'ثبوت کا سلسلہ'), style: Theme.of(context).textTheme.titleMedium),
              Text(
                _evidence.valid
                    ? _t(context, 'Evidence chain valid (${_evidence.items.length} entries).', 'ثبوت کا سلسلہ درست ہے (${_evidence.items.length} اندراجات)۔')
                    : _t(context, 'Evidence chain not verified or tampered at ${_evidence.brokenAt}.', 'ثبوت کا سلسلہ تصدیق شدہ نہیں یا ${_evidence.brokenAt} پر تبدیل ہوا۔'),
                key: const Key('exam-evidence-state'),
              ),
              for (final item in _evidence.items)
                Text('#${item.seq} ${item.action} • ${item.actor} • ${item.hash.isEmpty ? '' : item.hash.substring(0, item.hash.length > 10 ? 10 : item.hash.length)}'),
            ],
          ),
        ),
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Vault and session access log', 'والٹ اور سیشن رسائی لاگ'), style: Theme.of(context).textTheme.titleMedium),
              if (_accessLogs.isEmpty)
                Text(_t(context, 'No access attempts logged yet.', 'ابھی کوئی رسائی کوشش درج نہیں۔'), key: const Key('exam-empty-access-logs'))
              else
                for (final log in _accessLogs)
                  Text('${log.kind} • ${log.actor} • ${log.outcome}${log.copyId.isNotEmpty ? ' • ${log.copyId}' : ''}', key: Key('exam-access-${log.id}')),
            ],
          ),
        ),
      ),
      if (_accommodations.isNotEmpty)
        _section(_t(context, 'Restricted accommodations', 'محدود رکاوٹ ریکارڈ'), <Widget>[
          for (final item in _accommodations)
            Text('${item.studentId} v${item.version} • +${item.extraTimeMinutes} ${_t(context, 'min', 'منٹ')}${item.reader ? ' • ${_t(context, 'reader', 'پڑھنے والا')}' : ''}${item.scribe ? ' • ${_t(context, 'scribe', 'لکھنے والا')}' : ''}', key: Key('exam-accommodation-${item.id}')),
        ]),
      if (widget.canWrite)
        _section(_t(context, 'Add accommodation version', 'رکاوٹ کا نیا ورژن'), <Widget>[
          Row(children: <Widget>[
            Expanded(child: _field('exam-acc-student', 'accStudent', _t(context, 'Student id', 'طالب علم آئی ڈی'))),
            const SizedBox(width: 8),
            Expanded(child: _field('exam-acc-extra', 'accExtra', _t(context, 'Extra minutes', 'اضافی منٹ'))),
          ]),
          _field('exam-acc-room', 'accRoom', _t(context, 'Room need (optional)', 'کمرے کی ضرورت')),
          _field('exam-acc-reason', 'accReason', _t(context, 'Reason', 'وجہ')),
          OutlinedButton(
            key: const Key('exam-accommodation-save'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final student = _ctl('accStudent').text.trim();
                        final reason = _ctl('accReason').text.trim();
                        if (student.isEmpty || reason.isEmpty) {
                          throw const ExamRepositoryException('invalid_request', 'Fill student id and reason.');
                        }
                        final op = _ops.putIfAbsent('exam-acc', () => _op('exam-acc'));
                        await widget.repository.saveAccommodation(ExamAccommodationDraft(
                          operationId: op,
                          studentId: student,
                          extraTimeMinutes: int.tryParse(_ctl('accExtra').text.trim()) ?? 0,
                          scribe: false,
                          reader: false,
                          roomNeeds: _ctl('accRoom').text.trim(),
                          reason: reason,
                        ));
                        _ops.remove('exam-acc');
                      },
                      'Accommodation version appended.',
                      'رکاوٹ کا نیا ورژن شامل ہو گیا۔',
                    ),
            child: Text(_t(context, 'Save accommodation', 'رکاوٹ محفوظ کریں')),
          ),
        ]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final body = <Widget>[
      Wrap(
        spacing: 8,
        children: <Widget>[
          _tabChip(0, 'exam-tab-papers', _t(context, 'Papers', 'پرچے'), Icons.description_outlined),
          _tabChip(1, 'exam-tab-seating', _t(context, 'Seating', 'بیٹھک'), Icons.event_seat_outlined),
          _tabChip(2, 'exam-tab-policy', _t(context, 'Policy', 'پالیسی'), Icons.rule_outlined),
          _tabChip(3, 'exam-tab-moderation', _t(context, 'Moderation', 'موڈریشن'), Icons.fact_check_outlined),
          _tabChip(4, 'exam-tab-sessions', _t(context, 'Sessions', 'سیشن'), Icons.lock_outline),
          _tabChip(5, 'exam-tab-vault', _t(context, 'Vault and custody', 'والٹ اور تحویل'), Icons.inventory_2_outlined),
          _tabChip(6, 'exam-tab-integrity', _t(context, 'Integrity', 'دیانت'), Icons.verified_user_outlined),
        ],
      ),
      const SizedBox(height: 10),
      if (!widget.canWrite) _banner('exam-readonly', _t(context, 'Read-only: your role can view exams but not change them.', 'صرف مطالعہ: آپ کا کردار امتحانات دیکھ سکتا ہے، بدل نہیں سکتا۔')),
      if (_pendingCount > 0) _banner('exam-pending-banner', _t(context, '$_pendingCount exam change(s) queued offline. Retry uses the same operation id.', '$_pendingCount امتحانی تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
      if (_notice != null) _banner('exam-notice', _notice!),
      if (_actionError != null) _banner('exam-action-error', _actionError!, error: true),
      if (_conflict) _banner('exam-conflict-banner', _t(context, 'Server refused the change. Review the latest state before retrying.', 'سرور نے تبدیلی مسترد کر دی۔ دوبارہ کوشش سے پہلے تازہ حالت دیکھیں۔'), error: true),
      if (_loading)
        const Expanded(child: Center(key: Key('exam-loading'), child: CircularProgressIndicator())),
      if (!_loading && _permissionDenied)
        Expanded(child: Center(key: const Key('exam-permission-denied'), child: Text(_t(context, 'You do not have permission to open exam operations.', 'آپ کو امتحانی کارروائیاں کھولنے کی اجازت نہیں۔')))),
      if (!_loading && !_permissionDenied && _error != null)
        Expanded(
          child: Column(
            key: const Key('exam-load-error'),
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(_error!),
              const SizedBox(height: 8),
              OutlinedButton(key: const Key('exam-retry'), onPressed: _load, child: Text(_t(context, 'Retry', 'دوبارہ کوشش'))),
            ],
          ),
        ),
      if (!_loading && !_permissionDenied && _error == null)
        Expanded(
          child: ListView(
            children: <Widget>[
              ...switch (_tab) {
                0 => _papersTab(context),
                1 => _seatingTab(context),
                2 => _policyTab(context),
                3 => _moderationTab(context),
                4 => _sessionsTab(context),
                5 => _vaultTab(context),
                _ => _integrityTab(context),
              },
            ],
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
                    _t(context, 'Exam operations and integrity', 'امتحانی کارروائیاں اور دیانت'),
                    key: const Key('exam-title'),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                OutlinedButton(
                  key: const Key('exam-sync'),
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
}
