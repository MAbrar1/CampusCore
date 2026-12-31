import 'package:material_ui/material_ui.dart';

import '../../platform/notification_delivery.dart';
import '../../platform/notification_preferences.dart';

import 'timetable_models.dart';
import 'timetable_repository.dart';

/// Timetable and academic calendar screen (FAM-04: E-05 assessment planner,
/// E-07 timetable builder with local solver, E-08 academic calendar).
///
/// Covers loading, empty, error/retry, offline/queued, stale/conflict and
/// permission states, with English/Urdu labels and right-to-left layout.
class TimetableScreen extends StatefulWidget {
  const TimetableScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.forceUrdu,
  });

  final TimetableRepository repository;
  final bool canWrite;
  final bool? forceUrdu;

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _tab = 0;

  TimetableView _timetable = TimetableView.empty();
  CalendarView _calendar = CalendarView.empty();
  AssessmentView _assessments = AssessmentView.empty();
  TimetableOutbox _pending = TimetableOutbox();

  List<TimetableEntry> _draftEntries = <TimetableEntry>[];
  List<TeacherConstraint> _constraints = <TeacherConstraint>[];
  List<TimetableConflict> _draftConflicts = <TimetableConflict>[];
  List<SolverSubject> _solverSubjects = <SolverSubject>[];
  bool _entryDouble = false;
  String? _publishOp;

  AcademicCalendar _draftCalendar = AcademicCalendar.empty();
  String? _calendarOp;
  TeachingDays? _teachingDays;
  TimingWindow? _timingWindow;
  NoticeDraft? _lastClosureNotice;

  List<AssessmentCycle> _draftCycles = <AssessmentCycle>[];
  String? _assessmentsOp;

  late final Map<String, TextEditingController> _f;

  static const Map<String, String> _defaults = <String, String>{
    'entryDay': '1',
    'entryPeriod': '1',
    'demandWeekly': '2',
    'demandDouble': '0',
    'solverRooms': 'Room 1, Room 2',
    'solverMax': '0',
    'eventKind': 'holiday',
    'assKind': 'weekly',
    'assWeight': '40',
    'assPaperStart': '09:00',
    'assPaperEnd': '10:00',
  };

  static const List<String> _fieldNames = <String>[
    'entryClass', 'entrySection', 'entrySubject', 'entryTeacher', 'entryRoom', 'entryDay', 'entryPeriod',
    'demandClass', 'demandSubject', 'demandTeacher', 'demandWeekly', 'demandDouble', 'demandRoom',
    'solverRooms', 'solverMax',
    'termName', 'termStart', 'termEnd',
    'eventTitle', 'eventKind', 'eventStart', 'eventEnd', 'eventStartTime', 'eventEndTime', 'eventDetails',
    'timingsRegularStart', 'timingsRegularEnd', 'timingsFridayStart', 'timingsFridayEnd',
    'timingsRamadanStart', 'timingsRamadanEnd', 'ramadanStart', 'ramadanEnd',
    'teachingFrom', 'teachingTo', 'timingDate', 'closureDate', 'closureReason',
    'assTitle', 'assKind', 'assTerm', 'assStart', 'assEnd', 'assWeight',
    'assSyllabusClass', 'assSyllabusSubject', 'assSyllabusRange',
    'assPaperClass', 'assPaperSubject', 'assPaperTeacher', 'assPaperRoom',
    'assPaperDate', 'assPaperStart', 'assPaperEnd',
  ];

  @override
  void initState() {
    super.initState();
    _f = <String, TextEditingController>{
      for (final name in _fieldNames)
        name: TextEditingController(text: _defaults[name] ?? ''),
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

  void _applyCalendarToFields(AcademicCalendar calendar) {
    _ctl('timingsRegularStart').text = calendar.timings.regularStart;
    _ctl('timingsRegularEnd').text = calendar.timings.regularEnd;
    _ctl('timingsFridayStart').text = calendar.timings.fridayStart;
    _ctl('timingsFridayEnd').text = calendar.timings.fridayEnd;
    _ctl('timingsRamadanStart').text = calendar.timings.ramadanStart;
    _ctl('timingsRamadanEnd').text = calendar.timings.ramadanEnd;
    _ctl('ramadanStart').text = calendar.ramadan.startDate;
    _ctl('ramadanEnd').text = calendar.ramadan.endDate;
  }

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
      final timetable = await widget.repository.loadTimetable();
      final calendar = await widget.repository.loadCalendar();
      final assessments = await widget.repository.loadAssessments();
      if (!mounted) return;
      setState(() {
        _timetable = timetable;
        _draftEntries = List<TimetableEntry>.from(timetable.entries);
        _constraints = List<TeacherConstraint>.from(timetable.teacherConstraints);
        _draftConflicts = checkTimetableConflicts(entries: _draftEntries, teacherConstraints: _constraints);
        _calendar = calendar;
        _draftCalendar = calendar.calendar;
        final closureDrafts = calendar.noticeDrafts.where((item) => item.kind == 'closure').toList();
        if (closureDrafts.isNotEmpty) _lastClosureNotice = closureDrafts.last;
        _applyCalendarToFields(calendar.calendar);
        _assessments = assessments;
        _draftCycles = List<AssessmentCycle>.from(assessments.items);
        _pending = widget.repository.pending();
        _loading = false;
        _error = null;
        _permissionDenied = false;
      });
    } on TimetableRepositoryException catch (error) {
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
        _error = _t(
          context,
          'Timetable and calendar did not load. Check the connection and try again.',
          'ٹائم ٹیبل اور کیلنڈر لوڈ نہیں ہوئے۔ دوبارہ کوشش کریں۔',
        );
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
    final result = await widget.repository.syncPending();
    if (!mounted) return;
    var sent = result.sent;
    var pendingCount = result.pending;
    if (result.lastError != null) {
      setState(() {
        _busy = false;
        _pending = widget.repository.pending();
        _actionError = result.lastError;
        _conflict = result.hasConflict;
      });
      return;
    }
    setState(() {
      _busy = false;
      _pending = widget.repository.pending();
      _notice = _t(context, 'Queued changes synced.', 'قطار میں موجود تبدیلیاں مطابقت پذیر ہو گئیں۔');
    });
    if (sent > 0 && pendingCount == 0) {
      await _load(silent: true);
    }
  }

  void _setNotice(String message) {
    setState(() {
      _notice = message;
      _actionError = null;
      _conflict = false;
    });
  }

  void _setActionError(String message, {bool conflict = false}) {
    setState(() {
      _actionError = message;
      _conflict = conflict;
    });
  }

  void _recomputeDraftConflicts() {
    _draftConflicts = checkTimetableConflicts(entries: _draftEntries, teacherConstraints: _constraints);
  }

  void _addEntry() {
    if (!widget.canWrite) return;
    final classLabel = _ctl('entryClass').text.trim();
    final subject = _ctl('entrySubject').text.trim();
    final teacher = _ctl('entryTeacher').text.trim();
    final room = _ctl('entryRoom').text.trim();
    final day = int.tryParse(_ctl('entryDay').text.trim());
    final period = int.tryParse(_ctl('entryPeriod').text.trim());
    if (classLabel.isEmpty || subject.isEmpty || teacher.isEmpty || room.isEmpty || day == null || period == null) {
      _setActionError(_t(context, 'Fill class, subject, teacher, room, day and period.', 'کلاس، مضمون، استاد، کمرہ، دن اور پیریڈ بھریں۔'));
      return;
    }
    if (!_timetable.days.contains(day) || !_timetable.periods.any((item) => item.number == period)) {
      _setActionError(_t(context, 'The day or period is outside the timetable grid.', 'دن یا پیریڈ ٹائم ٹیبل سے باہر ہے۔'));
      return;
    }
    setState(() {
      _draftEntries = <TimetableEntry>[
        ..._draftEntries,
        TimetableEntry(
          id: '',
          classLabel: classLabel,
          sectionLabel: _ctl('entrySection').text.trim(),
          subject: subject,
          teacherId: teacher,
          room: room,
          day: day,
          period: period,
          doublePeriod: _entryDouble,
        ),
      ];
      _publishOp = null;
      _recomputeDraftConflicts();
      _notice = _t(context, 'Entry added to the local draft.', 'اندراج مقامی مسودے میں شامل ہو گیا۔');
      _actionError = null;
      _conflict = false;
    });
  }

  void _addDemand() {
    if (!widget.canWrite) return;
    final classLabel = _ctl('demandClass').text.trim();
    final subject = _ctl('demandSubject').text.trim();
    final teacher = _ctl('demandTeacher').text.trim();
    final weekly = int.tryParse(_ctl('demandWeekly').text.trim());
    final doubles = int.tryParse(_ctl('demandDouble').text.trim()) ?? 0;
    if (classLabel.isEmpty || subject.isEmpty || teacher.isEmpty || weekly == null || weekly < 1) {
      _setActionError(_t(context, 'Fill demand class, subject, teacher and weekly periods.', 'کلاس، مضمون، استاد اور ہفتہ وار پیریڈ بھریں۔'));
      return;
    }
    setState(() {
      _solverSubjects = <SolverSubject>[
        ..._solverSubjects,
        SolverSubject(
          classLabel: classLabel,
          sectionLabel: _ctl('entrySection').text.trim(),
          subject: subject,
          teacherId: teacher,
          weeklyPeriods: weekly,
          doublePeriods: doubles,
          room: _ctl('demandRoom').text.trim(),
        ),
      ];
      _notice = _t(context, 'Demand added for the local solver.', 'مقامی سالور کے لیے طلب شامل ہو گئی۔');
      _actionError = null;
      _conflict = false;
    });
  }

  void _runSolver() {
    if (!widget.canWrite) return;
    if (_solverSubjects.isEmpty) {
      _setActionError(_t(context, 'Add at least one demand before running the solver.', 'سالور چلانے سے پہلے کم از کم ایک طلب شامل کریں۔'));
      return;
    }
    final rooms = _ctl('solverRooms').text
        .split(',')
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
    final maxPeriods = int.tryParse(_ctl('solverMax').text.trim()) ?? 0;
    final constraints = List<TeacherConstraint>.from(_constraints);
    if (maxPeriods > 0) {
      for (final demand in _solverSubjects) {
        final index = constraints.indexWhere((item) => item.teacherId == demand.teacherId);
        if (index >= 0) {
          constraints[index] = TeacherConstraint(
            teacherId: constraints[index].teacherId,
            maxPeriodsPerWeek: maxPeriods,
            unavailable: constraints[index].unavailable,
          );
        } else {
          constraints.add(TeacherConstraint(teacherId: demand.teacherId, maxPeriodsPerWeek: maxPeriods));
        }
      }
    }
    final result = solveTimetable(SolverInput(
      days: _timetable.days,
      periods: _timetable.periods,
      subjects: _solverSubjects,
      teachers: constraints,
      rooms: rooms,
    ));
    setState(() {
      _constraints = constraints;
      _draftEntries = result.entries;
      _draftConflicts = <TimetableConflict>[
        ...result.conflicts,
        ...checkTimetableConflicts(entries: result.entries, teacherConstraints: constraints),
      ];
      _publishOp = null;
      _notice = _t(
        context,
        'Local solver created ${result.entries.length} draft periods with ${result.conflicts.length} unresolved conflicts.',
        'مقامی سالور نے ${result.entries.length} مسودہ پیریڈ بنائے، ${result.conflicts.length} تضادات باقی ہیں۔',
      );
      _actionError = null;
      _conflict = false;
    });
  }

  Future<void> _publishTimetable() async {
    if (!widget.canWrite || _busy) return;
    if (_draftEntries.isEmpty) {
      _setActionError(_t(context, 'Add at least one timetable entry before publish.', 'اشاعت سے پہلے کم از کم ایک اندراج شامل کریں۔'));
      return;
    }
    _recomputeDraftConflicts();
    if (_draftConflicts.isNotEmpty) {
      _setActionError(
        _t(context, 'Fix conflicts before publish: ${_draftConflicts.first.message}', 'اشاعت سے پہلے تضادات درست کریں: ${_draftConflicts.first.message}'),
        conflict: true,
      );
      return;
    }
    setState(() => _busy = true);
    _publishOp ??= 'timetable-publish-${DateTime.now().microsecondsSinceEpoch}';
    final draft = TimetablePublishDraft(
      operationId: _publishOp!,
      days: _timetable.days,
      periods: _timetable.periods,
      entries: _draftEntries,
      teacherConstraints: _constraints,
    );
    final result = await widget.repository.queueTimetablePublish(draft);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pending = widget.repository.pending();
    });
    if (result.lastError != null) {
      _setActionError(result.lastError!, conflict: result.hasConflict);
      return;
    }
    if (result.pending > 0) {
      _setNotice(_t(context, 'Published offline. The draft is queued and will sync automatically.', 'آف لائن قطار میں محفوظ ہے۔ مطابقت پذیری بعد میں ہو گی۔'));
      return;
    }
    _publishOp = null;
    _setNotice(_t(context, 'Timetable published.', 'ٹائم ٹیبل شائع ہو گیا۔'));
    await _load(silent: true);
  }

  void _addTerm() {
    if (!widget.canWrite) return;
    final name = _ctl('termName').text.trim();
    final start = _ctl('termStart').text.trim();
    final end = _ctl('termEnd').text.trim();
    if (name.isEmpty || start.isEmpty || end.isEmpty) {
      _setActionError(_t(context, 'Fill term name, start and end date.', 'ٹرم کا نام، آغاز اور اختتام بھریں۔'));
      return;
    }
    setState(() {
      _draftCalendar = _draftCalendar.copyWith(
        terms: <AcademicTerm>[..._draftCalendar.terms, AcademicTerm(name: name, startDate: start, endDate: end)],
      );
      _calendarOp = null;
      _notice = _t(context, 'Term added to the calendar draft.', 'ٹرم کیلنڈر مسودے میں شامل ہو گیا۔');
      _actionError = null;
      _conflict = false;
    });
  }

  void _addEvent() {
    if (!widget.canWrite) return;
    final title = _ctl('eventTitle').text.trim();
    final start = _ctl('eventStart').text.trim();
    if (title.isEmpty || start.isEmpty) {
      _setActionError(_t(context, 'Fill event title and start date.', 'تقریب کا عنوان اور تاریخ بھریں۔'));
      return;
    }
    setState(() {
      _draftCalendar = _draftCalendar.copyWith(
        events: <CalendarEvent>[
          ..._draftCalendar.events,
          CalendarEvent(
            title: title,
            kind: _ctl('eventKind').text.trim().isEmpty ? 'holiday' : _ctl('eventKind').text.trim(),
            startDate: start,
            endDate: _ctl('eventEnd').text.trim(),
            startTime: _ctl('eventStartTime').text.trim(),
            endTime: _ctl('eventEndTime').text.trim(),
            details: _ctl('eventDetails').text.trim(),
          ),
        ],
      );
      _calendarOp = null;
      _notice = _t(context, 'Event added to the calendar draft.', 'تقریب کیلنڈر مسودے میں شامل ہو گئی۔');
      _actionError = null;
      _conflict = false;
    });
  }

  void _toggleWorkingDay(int day) {
    if (!widget.canWrite) return;
    final days = <int>[..._draftCalendar.workingDays];
    if (days.contains(day)) {
      days.remove(day);
    } else {
      days.add(day);
    }
    days.sort();
    setState(() {
      _draftCalendar = _draftCalendar.copyWith(workingDays: days);
      _calendarOp = null;
    });
  }

  AcademicCalendar _calendarFromDraft() => _draftCalendar.copyWith(
        timings: CalendarTimings(
          regularStart: _ctl('timingsRegularStart').text.trim(),
          regularEnd: _ctl('timingsRegularEnd').text.trim(),
          fridayStart: _ctl('timingsFridayStart').text.trim(),
          fridayEnd: _ctl('timingsFridayEnd').text.trim(),
          ramadanStart: _ctl('timingsRamadanStart').text.trim(),
          ramadanEnd: _ctl('timingsRamadanEnd').text.trim(),
        ),
        ramadan: RamadanWindow(
          startDate: _ctl('ramadanStart').text.trim(),
          endDate: _ctl('ramadanEnd').text.trim(),
        ),
      );

  Future<void> _saveCalendar() async {
    if (!widget.canWrite || _busy) return;
    setState(() => _busy = true);
    final calendar = _calendarFromDraft();
    _calendarOp ??= 'calendar-save-${DateTime.now().microsecondsSinceEpoch}';
    final result = await widget.repository.queueCalendarSave(calendar, operationId: _calendarOp!);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pending = widget.repository.pending();
    });
    if (result.lastError != null) {
      _setActionError(result.lastError!, conflict: result.hasConflict);
      return;
    }
    if (result.pending > 0) {
      _setNotice(_t(context, 'Calendar saved offline and queued.', 'کیلنڈر آف لائن قطار میں محفوظ ہے۔'));
      return;
    }
    _calendarOp = null;
    _setNotice(_t(context, 'Calendar saved.', 'کیلنڈر محفوظ ہو گیا۔'));
    await _load(silent: true);
  }

  Future<void> _addClosure() async {
    if (!widget.canWrite || _busy) return;
    final date = _ctl('closureDate').text.trim();
    final reason = _ctl('closureReason').text.trim();
    if (date.isEmpty || reason.isEmpty) {
      _setActionError(_t(context, 'Fill closure date and reason.', 'بندش کی تاریخ اور وجہ بھریں۔'));
      return;
    }
    final delivery = NotificationDeliveryScope.maybeOf(context);
    setState(() => _busy = true);
    final operationId = 'calendar-closure-${DateTime.now().microsecondsSinceEpoch}';
    final result = await widget.repository.queueClosure(operationId: operationId, date: date, reason: reason);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pending = widget.repository.pending();
    });
    if (result.lastError != null) {
      _setActionError(result.lastError!, conflict: result.hasConflict);
      return;
    }
    await delivery?.deliver(
      category: NotificationCategory.schoolCritical,
      title: _t(context, 'School closure alert', 'بندش کا پیغام'),
      body: '$date: $reason',
    );
    if (result.pending > 0) {
      _setNotice(_t(context, 'Closure alert saved offline and queued.', 'بندش کا پیغام آف لائن قطار میں محفوظ ہے۔'));
      return;
    }
    _setNotice(_t(context, 'Closure alert recorded with a parent notice draft.', 'بندش درج اور والدین کے لیے نوٹس کا مسودہ تیار ہے۔'));
    await _load(silent: true);
    if (!mounted) return;
    final closures = widget.repository.pending().closures;
    if (closures.isEmpty) {
      // The notice draft comes back from the refreshed calendar view below.
      final drafts = _calendar.noticeDrafts.where((item) => item.kind == 'closure').toList();
      if (drafts.isNotEmpty) setState(() => _lastClosureNotice = drafts.last);
    }
  }

  Future<void> _checkTeachingDays() async {
    final from = _ctl('teachingFrom').text.trim();
    final to = _ctl('teachingTo').text.trim();
    if (from.isEmpty || to.isEmpty) {
      _setActionError(_t(context, 'Fill both teaching-day dates.', 'تدریسی دنوں کی دونوں تاریخیں بھریں۔'));
      return;
    }
    try {
      final result = await widget.repository.teachingDays(from: from, to: to);
      if (!mounted) return;
      setState(() {
        _teachingDays = result;
        _actionError = null;
        _conflict = false;
      });
    } on TimetableRepositoryException catch (error) {
      _setActionError(error.message);
    }
  }

  Future<void> _checkTiming() async {
    final date = _ctl('timingDate').text.trim();
    if (date.isEmpty) {
      _setActionError(_t(context, 'Enter a date for the timing check.', 'وقت کی جانچ کے لیے تاریخ درج کریں۔'));
      return;
    }
    try {
      final result = await widget.repository.effectiveTiming(date);
      if (!mounted) return;
      setState(() {
        _timingWindow = result;
        _actionError = null;
        _conflict = false;
      });
    } on TimetableRepositoryException catch (error) {
      _setActionError(error.message);
    }
  }

  void _addAssessmentCycle() {
    if (!widget.canWrite) return;
    final title = _ctl('assTitle').text.trim();
    final term = _ctl('assTerm').text.trim();
    final start = _ctl('assStart').text.trim();
    final end = _ctl('assEnd').text.trim();
    final weight = int.tryParse(_ctl('assWeight').text.trim());
    if (title.isEmpty || term.isEmpty || start.isEmpty || end.isEmpty || weight == null || weight < 1 || weight > 100) {
      _setActionError(_t(context, 'Fill assessment title, term, dates and a weight from 1 to 100.', 'عنوان، ٹرم، تاریخیں اور 1 سے 100 تک وزن بھریں۔'));
      return;
    }
    final syllabusClass = _ctl('assSyllabusClass').text.trim();
    final syllabusSubject = _ctl('assSyllabusSubject').text.trim();
    final syllabusRange = _ctl('assSyllabusRange').text.trim();
    final paperClass = _ctl('assPaperClass').text.trim();
    final paperSubject = _ctl('assPaperSubject').text.trim();
    final paperTeacher = _ctl('assPaperTeacher').text.trim();
    final paperRoom = _ctl('assPaperRoom').text.trim();
    final paperDate = _ctl('assPaperDate').text.trim();
    if (syllabusClass.isEmpty || syllabusSubject.isEmpty || syllabusRange.isEmpty ||
        paperClass.isEmpty || paperSubject.isEmpty || paperTeacher.isEmpty || paperRoom.isEmpty || paperDate.isEmpty) {
      _setActionError(_t(context, 'Fill the syllabus range and paper details.', 'نصاب کی حد اور پرچے کی تفصیلات بھریں۔'));
      return;
    }
    setState(() {
      _draftCycles = <AssessmentCycle>[
        ..._draftCycles,
        AssessmentCycle(
          title: title,
          kind: _ctl('assKind').text.trim().isEmpty ? 'weekly' : _ctl('assKind').text.trim(),
          term: term,
          startDate: start,
          endDate: end,
          weightPercent: weight,
          syllabus: <SyllabusRange>[
            SyllabusRange(classLabel: syllabusClass, subject: syllabusSubject, range: syllabusRange),
          ],
          papers: <ExamPaper>[
            ExamPaper(
              date: paperDate,
              startTime: _ctl('assPaperStart').text.trim(),
              endTime: _ctl('assPaperEnd').text.trim(),
              classLabel: paperClass,
              subject: paperSubject,
              teacherId: paperTeacher,
              room: paperRoom,
            ),
          ],
        ),
      ];
      _assessmentsOp = null;
      _notice = _t(context, 'Assessment cycle added to the plan draft.', 'امتحانی سائیکل منصوبے کے مسودے میں شامل ہو گیا۔');
      _actionError = null;
      _conflict = false;
    });
  }

  Future<void> _saveAssessments() async {
    if (!widget.canWrite || _busy) return;
    if (_draftCycles.isEmpty) {
      _setActionError(_t(context, 'Add at least one assessment cycle.', 'کم از کم ایک امتحانی سائیکل شامل کریں۔'));
      return;
    }
    setState(() => _busy = true);
    _assessmentsOp ??= 'assessments-save-${DateTime.now().microsecondsSinceEpoch}';
    final result = await widget.repository.queueAssessments(_draftCycles, operationId: _assessmentsOp!);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pending = widget.repository.pending();
    });
    if (result.lastError != null) {
      _setActionError(result.lastError!, conflict: result.hasConflict);
      return;
    }
    if (result.pending > 0) {
      _setNotice(_t(context, 'Assessment plan saved offline and queued.', 'امتحانی منصوبہ آف لائن قطار میں محفوظ ہے۔'));
      return;
    }
    _assessmentsOp = null;
    _setNotice(_t(context, 'Assessment plan saved with parent notice drafts.', 'امتحانی منصوبہ والدین کے نوٹس کے مسودوں کے ساتھ محفوظ ہو گیا۔'));
    await _load(silent: true);
  }

  Widget _tabChip(BuildContext context, int index, String key, String label, IconData icon) {
    final selected = _tab == index;
    return ChoiceChip(
      key: Key(key),
      selected: selected,
      avatar: Icon(icon, size: 18),
      label: Text(label),
      onSelected: (_) => setState(() => _tab = index),
    );
  }

  Widget _field(String key, String controllerName, String label, {int maxLines = 1, String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          maxLines: maxLines,
          decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()),
        ),
      );

  Widget _banner(String key, String text, {Widget? action, bool error = false}) {
    final theme = Theme.of(context);
    final color = error ? theme.colorScheme.errorContainer : theme.colorScheme.secondaryContainer;
    return Container(
      key: Key(key),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: <Widget>[
          Expanded(child: Text(text)),
          if (action != null) action,
        ],
      ),
    );
  }

  Widget _conflictList(BuildContext context) {
    if (_draftConflicts.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const Key('timetable-conflicts'),
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(_t(context, 'Conflicts block publish', 'تضادات اشاعت روکتے ہیں'), style: const TextStyle(fontWeight: FontWeight.bold)),
          for (var i = 0; i < _draftConflicts.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_draftConflicts[i].message, key: Key('timetable-conflict-$i')),
            ),
        ],
      ),
    );
  }

  List<Widget> _timetableTab(BuildContext context) {
    final urdu = _urdu(context);
    final loads = computeTimetableLoads(_draftEntries, _constraints);
    return <Widget>[
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                _timetable.published
                    ? _t(context, 'Published version ${_timetable.publishedVersion}', 'شائع شدہ ورژن ${_timetable.publishedVersion}')
                    : _t(context, 'Draft timetable (not published)', 'مسودہ ٹائم ٹیبل (غیر شائع شدہ)'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (_draftEntries.isEmpty)
                Text(
                  _t(context, 'No timetable entries yet. Add one or run the local solver.', 'ابھی کوئی اندراج نہیں۔ ایک شامل کریں یا مقامی سالور چلائیں۔'),
                  key: const Key('timetable-empty-timetable'),
                ),
            ],
          ),
        ),
      ),
      _conflictList(context),
      for (var i = 0; i < _draftEntries.length; i++)
        Card(
          key: Key('timetable-entry-${_draftEntries[i].id.isNotEmpty ? _draftEntries[i].id : i}'),
          child: ListTile(
            leading: CircleAvatar(child: Text('${_draftEntries[i].period}${_draftEntries[i].doublePeriod ? '+' : ''}')),
            title: Text('${_draftEntries[i].displayClass} - ${_draftEntries[i].subject}'),
            subtitle: Text(
              '${dayLabel(_draftEntries[i].day, urdu)} • ${_t(context, 'Teacher', 'استاد')} ${_draftEntries[i].teacherId} • ${_t(context, 'Room', 'کمرہ')} ${_draftEntries[i].room}',
            ),
          ),
        ),
      if (loads.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        Text(_t(context, 'Teacher load view', 'اساتذہ کا بوجھ'), style: Theme.of(context).textTheme.titleMedium),
        Container(
          key: const Key('timetable-loads'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (final load in loads)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    load.maxPeriodsPerWeek > 0
                        ? '${load.teacherId}: ${load.weeklyPeriods}/${load.maxPeriodsPerWeek} ${_t(context, 'periods/week', 'پیریڈ/ہفتہ')}'
                        : '${load.teacherId}: ${load.weeklyPeriods} ${_t(context, 'periods/week', 'پیریڈ/ہفتہ')}',
                  ),
                ),
            ],
          ),
        ),
      ],
      if (widget.canWrite) ...<Widget>[
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(_t(context, 'Add timetable entry', 'ٹائم ٹیبل اندراج شامل کریں'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                _field('timetable-entry-class', 'entryClass', _t(context, 'Class', 'کلاس')),
                _field('timetable-entry-section', 'entrySection', _t(context, 'Section (optional)', 'سیکشن (اختیاری)')),
                _field('timetable-entry-subject', 'entrySubject', _t(context, 'Subject', 'مضمون')),
                _field('timetable-entry-teacher', 'entryTeacher', _t(context, 'Teacher id', 'استاد آئی ڈی')),
                _field('timetable-entry-room', 'entryRoom', _t(context, 'Room', 'کمرہ')),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-entry-day', 'entryDay', _t(context, 'Day (1-7)', 'دن (1-7)'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-entry-period', 'entryPeriod', _t(context, 'Period', 'پیریڈ'))),
                  ],
                ),
                SwitchListTile(
                  key: const Key('timetable-entry-double'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(_t(context, 'Double period', 'دوہرا پیریڈ')),
                  value: _entryDouble,
                  onChanged: (value) => setState(() => _entryDouble = value),
                ),
                FilledButton(
                  key: const Key('timetable-entry-add'),
                  onPressed: _addEntry,
                  child: Text(_t(context, 'Add entry', 'اندراج شامل کریں')),
                ),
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
                Text(_t(context, 'Local constraint solver', 'مقامی سالور'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                _field('timetable-demand-class', 'demandClass', _t(context, 'Class', 'کلاس')),
                _field('timetable-demand-subject', 'demandSubject', _t(context, 'Subject', 'مضمون')),
                _field('timetable-demand-teacher', 'demandTeacher', _t(context, 'Teacher id', 'استاد آئی ڈی')),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-demand-weekly', 'demandWeekly', _t(context, 'Weekly periods', 'ہفتہ وار پیریڈ'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-demand-double', 'demandDouble', _t(context, 'Double periods', 'دوہرے پیریڈ'))),
                  ],
                ),
                _field('timetable-demand-room', 'demandRoom', _t(context, 'Fixed room (optional)', 'مقررہ کمرہ (اختیاری)')),
                _field('timetable-solver-rooms', 'solverRooms', _t(context, 'Rooms (comma separated)', 'کمرے (کاما سے الگ)')),
                _field('timetable-solver-max', 'solverMax', _t(context, 'Teacher weekly limit (0 = none)', 'استاد کی ہفتہ وار حد (0 = کوئی نہیں)')),
                Row(
                  children: <Widget>[
                    OutlinedButton(
                      key: const Key('timetable-demand-add'),
                      onPressed: _addDemand,
                      child: Text(_t(context, 'Add demand', 'طلب شامل کریں')),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      key: const Key('timetable-solver-run'),
                      onPressed: _runSolver,
                      child: Text(_t(context, 'Generate first draft', 'پہلا مسودہ بنائیں')),
                    ),
                  ],
                ),
                if (_solverSubjects.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  for (final demand in _solverSubjects)
                    Text('${demand.classLabel} ${demand.subject} (${demand.teacherId}) x${demand.weeklyPeriods}'),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const Key('timetable-publish'),
          onPressed: _busy ? null : _publishTimetable,
          icon: const Icon(Icons.publish_outlined),
          label: Text(_t(context, 'Publish timetable', 'ٹائم ٹیبل شائع کریں')),
        ),
      ],
    ];
  }

  List<Widget> _calendarTab(BuildContext context) {
    final urdu = _urdu(context);
    final calendar = _draftCalendar;
    return <Widget>[
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Academic calendar', 'تعلیمی کیلنڈر'), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              Text(
                '${_t(context, 'Regular', 'عام')}: ${calendar.timings.regularStart}-${calendar.timings.regularEnd} • '
                '${_t(context, 'Friday', 'جمعہ')}: ${calendar.timings.fridayStart}-${calendar.timings.fridayEnd} • '
                '${_t(context, 'Ramadan', 'رمضان')}: ${calendar.timings.ramadanStart}-${calendar.timings.ramadanEnd}',
              ),
              if (_calendar.subscribePath.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                SelectableText(
                  '${_t(context, 'Phone subscription', 'فون سبسکرپشن')}: ${_calendar.subscribePath}',
                  key: const Key('timetable-subscribe-path'),
                ),
              ],
              if (calendar.terms.isEmpty && calendar.events.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _t(context, 'No terms or calendar events yet.', 'ابھی کوئی ٹرم یا تقریب نہیں۔'),
                    key: const Key('timetable-empty-calendar'),
                  ),
                ),
            ],
          ),
        ),
      ),
      if (calendar.terms.isNotEmpty) ...<Widget>[
        Text(_t(context, 'Terms', 'ٹرم'), style: Theme.of(context).textTheme.titleMedium),
        for (var i = 0; i < calendar.terms.length; i++)
          Card(
            key: Key('timetable-term-$i'),
            child: ListTile(
              leading: const Icon(Icons.date_range_outlined),
              title: Text(calendar.terms[i].name),
              subtitle: Text('${calendar.terms[i].startDate} → ${calendar.terms[i].endDate}'),
            ),
          ),
      ],
      if (calendar.events.isNotEmpty) ...<Widget>[
        Text(_t(context, 'Events and holidays', 'تقریبات اور تعطیلات'), style: Theme.of(context).textTheme.titleMedium),
        for (var i = 0; i < calendar.events.length; i++)
          Card(
            key: Key('timetable-event-$i'),
            child: ListTile(
              leading: Icon(calendar.events[i].kind == 'exam' ? Icons.edit_calendar_outlined : Icons.event_outlined),
              title: Text(calendar.events[i].title),
              subtitle: Text(
                '${eventKindLabel(calendar.events[i].kind, urdu)} • ${calendar.events[i].startDate}'
                '${calendar.events[i].endDate.isNotEmpty && calendar.events[i].endDate != calendar.events[i].startDate ? ' → ${calendar.events[i].endDate}' : ''}'
                '${calendar.events[i].details.isNotEmpty ? ' • ${calendar.events[i].details}' : ''}',
              ),
            ),
          ),
      ],
      if (_lastClosureNotice != null)
        Card(
          key: const Key('timetable-closure-notice'),
          child: ListTile(
            leading: const Icon(Icons.campaign_outlined),
            title: Text(_lastClosureNotice!.title),
            subtitle: Text(urdu ? _lastClosureNotice!.bodyUr : _lastClosureNotice!.bodyEn),
          ),
        ),
      const SizedBox(height: 8),
      Text(_t(context, 'Teaching-day counter', 'تدریسی دن کا شمار'), style: Theme.of(context).textTheme.titleMedium),
      Row(
        children: <Widget>[
          Expanded(child: _field('timetable-teaching-from', 'teachingFrom', _t(context, 'From (YYYY-MM-DD)', 'سے (YYYY-MM-DD)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('timetable-teaching-to', 'teachingTo', _t(context, 'To (YYYY-MM-DD)', 'تک (YYYY-MM-DD)'))),
        ],
      ),
      OutlinedButton(
        key: const Key('timetable-teaching-check'),
        onPressed: _checkTeachingDays,
        child: Text(_t(context, 'Count teaching days', 'تدریسی دن گنیں')),
      ),
      if (_teachingDays != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            '${_teachingDays!.from} → ${_teachingDays!.to}: ${_teachingDays!.teachingDays} ${_t(context, 'teaching days', 'تدریسی دن')} '
            '(${_teachingDays!.holidays} ${_t(context, 'holidays', 'تعطیلات')})',
            key: const Key('timetable-teaching-days-result'),
          ),
        ),
      const SizedBox(height: 8),
      Row(
        children: <Widget>[
          Expanded(child: _field('timetable-timing-date', 'timingDate', _t(context, 'Timing date', 'وقت کی تاریخ'))),
          OutlinedButton(
            key: const Key('timetable-timing-check'),
            onPressed: _checkTiming,
            child: Text(_t(context, 'Check hours', 'اوقات دیکھیں')),
          ),
        ],
      ),
      if (_timingWindow != null)
        Text(
          '${_timingWindow!.date}: ${_timingWindow!.kind} ${_timingWindow!.start}-${_timingWindow!.end}',
          key: const Key('timetable-timing-result'),
        ),
      if (widget.canWrite) ...<Widget>[
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(_t(context, 'Add term', 'ٹرم شامل کریں'), style: Theme.of(context).textTheme.titleMedium),
                _field('timetable-term-name', 'termName', _t(context, 'Term name', 'ٹرم کا نام')),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-term-start', 'termStart', _t(context, 'Start', 'آغاز'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-term-end', 'termEnd', _t(context, 'End', 'اختتام'))),
                  ],
                ),
                OutlinedButton(
                  key: const Key('timetable-term-add'),
                  onPressed: _addTerm,
                  child: Text(_t(context, 'Add term', 'ٹرم شامل کریں')),
                ),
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
                Text(_t(context, 'Add holiday, exam or event', 'تعطیل، امتحان یا تقریب شامل کریں'), style: Theme.of(context).textTheme.titleMedium),
                _field('timetable-event-title', 'eventTitle', _t(context, 'Title', 'عنوان')),
                _field('timetable-event-kind', 'eventKind', _t(context, 'Kind: holiday, closure, exam, event', 'قسم: holiday, closure, exam, event')),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-event-start', 'eventStart', _t(context, 'Start date', 'آغاز کی تاریخ'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-event-end', 'eventEnd', _t(context, 'End date', 'اختتام کی تاریخ'))),
                  ],
                ),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-event-start-time', 'eventStartTime', _t(context, 'Start time', 'آغاز کا وقت'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-event-end-time', 'eventEndTime', _t(context, 'End time', 'اختتام کا وقت'))),
                  ],
                ),
                _field('timetable-event-details', 'eventDetails', _t(context, 'Details / closure reason', 'تفصیل / بندش کی وجہ')),
                OutlinedButton(
                  key: const Key('timetable-event-add'),
                  onPressed: _addEvent,
                  child: Text(_t(context, 'Add calendar event', 'کیلنڈر تقریب شامل کریں')),
                ),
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
                Text(_t(context, 'School timings and Ramadan', 'اسکول کے اوقات اور رمضان'), style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: <Widget>[
                    for (var day = 1; day <= 7; day++)
                      FilterChip(
                        key: Key('timetable-working-day-$day'),
                        label: Text(dayLabel(day, urdu)),
                        selected: _draftCalendar.workingDays.contains(day),
                        onSelected: (_) => _toggleWorkingDay(day),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-timings-regular-start', 'timingsRegularStart', _t(context, 'Regular start', 'عام آغاز'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-timings-regular-end', 'timingsRegularEnd', _t(context, 'Regular end', 'عام اختتام'))),
                  ],
                ),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-timings-friday-start', 'timingsFridayStart', _t(context, 'Friday start', 'جمعہ آغاز'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-timings-friday-end', 'timingsFridayEnd', _t(context, 'Friday end', 'جمعہ اختتام'))),
                  ],
                ),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-timings-ramadan-start', 'timingsRamadanStart', _t(context, 'Ramadan start', 'رمضان آغاز'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-timings-ramadan-end', 'timingsRamadanEnd', _t(context, 'Ramadan end', 'رمضان اختتام'))),
                  ],
                ),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-ramadan-start', 'ramadanStart', _t(context, 'Ramadan from', 'رمضان سے'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-ramadan-end', 'ramadanEnd', _t(context, 'Ramadan to', 'رمضان تک'))),
                  ],
                ),
                FilledButton(
                  key: const Key('timetable-calendar-save'),
                  onPressed: _busy ? null : _saveCalendar,
                  child: Text(_t(context, 'Save calendar', 'کیلنڈر محفوظ کریں')),
                ),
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
                Text(_t(context, 'Closure alert (D+02)', 'بندش کا پیغام'), style: Theme.of(context).textTheme.titleMedium),
                _field('timetable-closure-date', 'closureDate', _t(context, 'Closure date', 'بندش کی تاریخ')),
                _field('timetable-closure-reason', 'closureReason', _t(context, 'Reason', 'وجہ')),
                OutlinedButton(
                  key: const Key('timetable-closure-add'),
                  onPressed: _busy ? null : _addClosure,
                  child: Text(_t(context, 'Record closure and draft notice', 'بندش درج کریں اور نوٹس بنائیں')),
                ),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _assessmentsTab(BuildContext context) {
    final urdu = _urdu(context);
    return <Widget>[
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_t(context, 'Assessment cycle planner', 'امتحانی سائیکل منصوبہ'), style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 6),
              if (_draftCycles.isEmpty)
                Text(
                  _t(context, 'No assessment cycles yet. Add weekly, monthly, mid-term or annual tests.', 'ابھی کوئی امتحانی سائیکل نہیں۔ ہفتہ وار، ماہانہ، درمیانی یا سالانہ ٹیسٹ شامل کریں۔'),
                  key: const Key('timetable-empty-assessments'),
                ),
              for (final weight in _assessments.termWeights)
                Text('${weight.term}: ${weight.weightPercent}% ${_t(context, 'total weight', 'کل وزن')}'),
            ],
          ),
        ),
      ),
      for (var i = 0; i < _draftCycles.length; i++)
        Card(
          key: Key('timetable-cycle-$i'),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('${_draftCycles[i].title} • ${assessmentKindLabel(_draftCycles[i].kind, urdu)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                Text('${_draftCycles[i].term} • ${_draftCycles[i].startDate} → ${_draftCycles[i].endDate} • ${_draftCycles[i].weightPercent}%'),
                for (final paper in _draftCycles[i].papers)
                  Text('${paper.date} ${paper.startTime}-${paper.endTime} • ${paper.classLabel} ${paper.subject} • ${paper.teacherId} • ${paper.room}'),
                for (final range in _draftCycles[i].syllabus)
                  Text('${_t(context, 'Syllabus', 'نصاب')}: ${range.classLabel} ${range.subject} — ${range.range}'),
              ],
            ),
          ),
        ),
      if (_assessments.teacherLoads.isNotEmpty) ...<Widget>[
        Text(_t(context, 'Teacher exam load', 'اساتذہ کا امتحانی بوجھ'), style: Theme.of(context).textTheme.titleMedium),
        for (final load in _assessments.teacherLoads)
          Text('${load.teacherId}: ${load.papers} ${_t(context, 'papers', 'پرچے')} • ${load.totalMinutes} ${_t(context, 'minutes', 'منٹ')}'),
      ],
      if (_assessments.noticeDrafts.isNotEmpty) ...<Widget>[
        const SizedBox(height: 8),
        Text(_t(context, 'Parent notice drafts', 'والدین کے نوٹس کے مسودے'), style: Theme.of(context).textTheme.titleMedium),
        Container(
          key: const Key('timetable-assessment-notices'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              for (final notice in _assessments.noticeDrafts)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.campaign_outlined),
                    title: Text(notice.title),
                    subtitle: Text(urdu ? notice.bodyUr : notice.bodyEn),
                  ),
                ),
            ],
          ),
        ),
      ],
      if (widget.canWrite) ...<Widget>[
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(_t(context, 'Add assessment cycle', 'امتحانی سائیکل شامل کریں'), style: Theme.of(context).textTheme.titleMedium),
                _field('timetable-ass-title', 'assTitle', _t(context, 'Title', 'عنوان')),
                _field('timetable-ass-kind', 'assKind', _t(context, 'Kind: weekly, monthly, mid_term, annual', 'قسم: weekly, monthly, mid_term, annual')),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-ass-term', 'assTerm', _t(context, 'Term', 'ٹرم'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-ass-weight', 'assWeight', _t(context, 'Weight %', 'وزن %'))),
                  ],
                ),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-ass-start', 'assStart', _t(context, 'Window start', 'آغاز'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-ass-end', 'assEnd', _t(context, 'Window end', 'اختتام'))),
                  ],
                ),
                Text(_t(context, 'Syllabus range', 'نصاب کی حد'), style: Theme.of(context).textTheme.labelLarge),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-ass-syllabus-class', 'assSyllabusClass', _t(context, 'Class', 'کلاس'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-ass-syllabus-subject', 'assSyllabusSubject', _t(context, 'Subject', 'مضمون'))),
                  ],
                ),
                _field('timetable-ass-syllabus-range', 'assSyllabusRange', _t(context, 'Chapters or topics', 'ابواب یا موضوعات')),
                Text(_t(context, 'Datesheet paper', 'تاریخِ پرچہ'), style: Theme.of(context).textTheme.labelLarge),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-ass-paper-class', 'assPaperClass', _t(context, 'Class', 'کلاس'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-ass-paper-subject', 'assPaperSubject', _t(context, 'Subject', 'مضمون'))),
                  ],
                ),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-ass-paper-teacher', 'assPaperTeacher', _t(context, 'Teacher id', 'استاد آئی ڈی'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-ass-paper-room', 'assPaperRoom', _t(context, 'Room', 'کمرہ'))),
                  ],
                ),
                _field('timetable-ass-paper-date', 'assPaperDate', _t(context, 'Paper date', 'پرچے کی تاریخ')),
                Row(
                  children: <Widget>[
                    Expanded(child: _field('timetable-ass-paper-start', 'assPaperStart', _t(context, 'Start time', 'آغاز کا وقت'))),
                    const SizedBox(width: 8),
                    Expanded(child: _field('timetable-ass-paper-end', 'assPaperEnd', _t(context, 'End time', 'اختتام کا وقت'))),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  children: <Widget>[
                    OutlinedButton(
                      key: const Key('timetable-cycle-add'),
                      onPressed: _addAssessmentCycle,
                      child: Text(_t(context, 'Add cycle', 'سائیکل شامل کریں')),
                    ),
                    FilledButton(
                      key: const Key('timetable-assessments-save'),
                      onPressed: _busy ? null : _saveAssessments,
                      child: Text(_t(context, 'Save assessment plan', 'امتحانی منصوبہ محفوظ کریں')),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final body = Scaffold(
      appBar: AppBar(
        title: Text(
          _t(context, 'Timetable & calendar', 'ٹائم ٹیبل اور کیلنڈر'),
          key: const Key('timetable-title'),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: _loading
            ? const Center(child: CircularProgressIndicator(key: Key('timetable-loading')))
            : _permissionDenied
                ? Center(
                    key: const Key('timetable-permission-denied'),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Icon(Icons.lock_outline, size: 42),
                        const SizedBox(height: 8),
                        Text(
                          _t(context, 'You do not have permission to open timetable and calendar.', 'آپ کو ٹائم ٹیبل اور کیلنڈر کھولنے کی اجازت نہیں ہے۔'),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('timetable-retry'),
                          onPressed: _load,
                          child: Text(_t(context, 'Try again', 'دوبارہ کوشش کریں')),
                        ),
                      ],
                    ),
                  )
                : _error != null
                    ? Center(
                        key: const Key('timetable-load-error'),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(Icons.error_outline, size: 42),
                            const SizedBox(height: 8),
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 8),
                            FilledButton(
                              key: const Key('timetable-retry'),
                              onPressed: _load,
                              child: Text(_t(context, 'Retry', 'دوبارہ کوشش کریں')),
                            ),
                          ],
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          if (!widget.canWrite)
                            _banner(
                              'timetable-readonly',
                              _t(context, 'Read-only: marks.write permission is required to change timetable or calendar.', 'صرف پڑھنے کی اجازت: ٹائم ٹیبل یا کیلنڈر بدلنے کے لیے marks.write درکار ہے۔'),
                            ),
                          if (_pending.pendingCount > 0)
                            _banner(
                              'timetable-pending-banner',
                              _t(context, '${_pending.pendingCount} queued change(s) waiting to sync.', '${_pending.pendingCount} تبدیلیاں مطابقت پذیری کا انتظار کر رہی ہیں۔'),
                              action: widget.canWrite
                                  ? TextButton(
                                      key: const Key('timetable-sync'),
                                      onPressed: _busy ? null : _sync,
                                      child: Text(_t(context, 'Sync now', 'ابھی مطابقت کریں')),
                                    )
                                  : null,
                            ),
                          if (_actionError != null)
                            _banner(
                              'timetable-action-error',
                              _actionError!,
                              error: true,
                              action: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: <Widget>[
                                  if (_conflict)
                                    Text(
                                      _t(context, 'Conflict / stale', 'تضاد / پرانی حالت'),
                                      key: const Key('timetable-conflict-banner'),
                                      style: const TextStyle(fontWeight: FontWeight.bold),
                                    ),
                                  TextButton(
                                    onPressed: () => setState(() => _actionError = null),
                                    child: Text(_t(context, 'Dismiss', 'ہٹائیں')),
                                  ),
                                ],
                              ),
                            ),
                          if (_notice != null)
                            _banner('timetable-notice', _notice!),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: <Widget>[
                                _tabChip(context, 0, 'timetable-tab-timetable', _t(context, 'Timetable', 'ٹائم ٹیبل'), Icons.calendar_view_week_outlined),
                                const SizedBox(width: 8),
                                _tabChip(context, 1, 'timetable-tab-calendar', _t(context, 'Calendar', 'کیلنڈر'), Icons.calendar_month_outlined),
                                const SizedBox(width: 8),
                                _tabChip(context, 2, 'timetable-tab-assessments', _t(context, 'Assessments', 'امتحانات'), Icons.assignment_outlined),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: switch (_tab) {
                                  0 => _timetableTab(context),
                                  1 => _calendarTab(context),
                                  _ => _assessmentsTab(context),
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
      ),
    );
    return Directionality(
      textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
      child: body,
    );
  }
}
