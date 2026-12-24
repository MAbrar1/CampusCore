import 'dart:math' as math;

/// Models, local conflict checks and the local constraint solver for FAM-04
/// (E-05 assessment planner, E-07 timetable builder, E-08 academic calendar).
/// The solver runs on-device so T1 offline draft work stays possible.

String _text(Object? value) => value == null ? '' : '$value';
int _int(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;
bool _bool(Object? value) => value == true || value == 'true';
DateTime? _date(Object? value) {
  final raw = _text(value).trim();
  if (raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toUtc();
}

Map<String, Object?> _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : const <String, Object?>{};

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];

List<Map<String, Object?>> _maps(Object? value) => [
      for (final item in _list(value))
        if (item is Map) Map<String, Object?>.from(item),
    ];

class TimetablePeriod {
  const TimetablePeriod({
    required this.number,
    required this.label,
    required this.start,
    required this.end,
  });

  final int number;
  final String label;
  final String start;
  final String end;

  factory TimetablePeriod.fromJson(Map<String, Object?> json) => TimetablePeriod(
        number: _int(json['number']),
        label: _text(json['label']),
        start: _text(json['start']),
        end: _text(json['end']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'number': number,
        'label': label,
        'start': start,
        'end': end,
      };
}

class TimetableSlot {
  const TimetableSlot({required this.day, required this.period});

  final int day;
  final int period;

  factory TimetableSlot.fromJson(Map<String, Object?> json) => TimetableSlot(
        day: _int(json['day']),
        period: _int(json['period']),
      );

  Map<String, Object?> toJson() => <String, Object?>{'day': day, 'period': period};
}

class TeacherConstraint {
  const TeacherConstraint({
    required this.teacherId,
    this.maxPeriodsPerWeek = 0,
    this.unavailable = const <TimetableSlot>[],
  });

  final String teacherId;
  final int maxPeriodsPerWeek;
  final List<TimetableSlot> unavailable;

  factory TeacherConstraint.fromJson(Map<String, Object?> json) => TeacherConstraint(
        teacherId: _text(json['teacherId']),
        maxPeriodsPerWeek: _int(json['maxPeriodsPerWeek']),
        unavailable: [
          for (final item in _maps(json['unavailable'])) TimetableSlot.fromJson(item),
        ],
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'teacherId': teacherId,
        if (maxPeriodsPerWeek > 0) 'maxPeriodsPerWeek': maxPeriodsPerWeek,
        'unavailable': [for (final slot in unavailable) slot.toJson()],
      };
}

class TimetableEntry {
  const TimetableEntry({
    required this.id,
    required this.classLabel,
    this.sectionLabel = '',
    required this.subject,
    required this.teacherId,
    required this.room,
    required this.day,
    required this.period,
    this.doublePeriod = false,
  });

  final String id;
  final String classLabel;
  final String sectionLabel;
  final String subject;
  final String teacherId;
  final String room;
  final int day;
  final int period;
  final bool doublePeriod;

  factory TimetableEntry.fromJson(Map<String, Object?> json) => TimetableEntry(
        id: _text(json['id']),
        classLabel: _text(json['classLabel']),
        sectionLabel: _text(json['sectionLabel']),
        subject: _text(json['subject']),
        teacherId: _text(json['teacherId']),
        room: _text(json['room']),
        day: _int(json['day']),
        period: _int(json['period']),
        doublePeriod: _bool(json['doublePeriod']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'classLabel': classLabel,
        if (sectionLabel.trim().isNotEmpty) 'sectionLabel': sectionLabel,
        'subject': subject,
        'teacherId': teacherId,
        'room': room,
        'day': day,
        'period': period,
        'doublePeriod': doublePeriod,
      };

  TimetableEntry copyWith({
    String? id,
    String? classLabel,
    String? sectionLabel,
    String? subject,
    String? teacherId,
    String? room,
    int? day,
    int? period,
    bool? doublePeriod,
  }) =>
      TimetableEntry(
        id: id ?? this.id,
        classLabel: classLabel ?? this.classLabel,
        sectionLabel: sectionLabel ?? this.sectionLabel,
        subject: subject ?? this.subject,
        teacherId: teacherId ?? this.teacherId,
        room: room ?? this.room,
        day: day ?? this.day,
        period: period ?? this.period,
        doublePeriod: doublePeriod ?? this.doublePeriod,
      );

  String get displayClass => sectionLabel.trim().isEmpty ? classLabel : '$classLabel $sectionLabel';
}

class TimetableConflict {
  const TimetableConflict({
    required this.type,
    required this.message,
    this.day = 0,
    this.period = 0,
    this.date = '',
    this.entryIds = const <String>[],
  });

  final String type;
  final String message;
  final int day;
  final int period;
  final String date;
  final List<String> entryIds;

  factory TimetableConflict.fromJson(Map<String, Object?> json) => TimetableConflict(
        type: _text(json['type']),
        message: _text(json['message']),
        day: _int(json['day']),
        period: _int(json['period']),
        date: _text(json['date']),
        entryIds: [for (final item in _list(json['entryIds'])) '$item'],
      );
}

class TimetableDayLoad {
  const TimetableDayLoad({required this.day, required this.periods});

  final int day;
  final int periods;

  factory TimetableDayLoad.fromJson(Map<String, Object?> json) =>
      TimetableDayLoad(day: _int(json['day']), periods: _int(json['periods']));
}

class TeacherLoad {
  const TeacherLoad({
    required this.teacherId,
    required this.weeklyPeriods,
    this.maxPeriodsPerWeek = 0,
    this.days = const <TimetableDayLoad>[],
  });

  final String teacherId;
  final int weeklyPeriods;
  final int maxPeriodsPerWeek;
  final List<TimetableDayLoad> days;

  factory TeacherLoad.fromJson(Map<String, Object?> json) => TeacherLoad(
        teacherId: _text(json['teacherId']),
        weeklyPeriods: _int(json['weeklyPeriods']),
        maxPeriodsPerWeek: _int(json['maxPeriodsPerWeek']),
        days: [
          for (final item in _maps(json['days'])) TimetableDayLoad.fromJson(item),
        ],
      );
}

class TimetableView {
  const TimetableView({
    required this.days,
    required this.periods,
    required this.entries,
    required this.teacherConstraints,
    required this.published,
    required this.publishedVersion,
    required this.conflicts,
    required this.loads,
    this.publishedAt,
    this.publishedBy = '',
  });

  final List<int> days;
  final List<TimetablePeriod> periods;
  final List<TimetableEntry> entries;
  final List<TeacherConstraint> teacherConstraints;
  final bool published;
  final int publishedVersion;
  final DateTime? publishedAt;
  final String publishedBy;
  final List<TimetableConflict> conflicts;
  final List<TeacherLoad> loads;

  factory TimetableView.empty() => const TimetableView(
        days: <int>[1, 2, 3, 4, 5, 6],
        periods: <TimetablePeriod>[
          TimetablePeriod(number: 1, label: 'Period 1', start: '08:00', end: '08:40'),
          TimetablePeriod(number: 2, label: 'Period 2', start: '08:45', end: '09:25'),
          TimetablePeriod(number: 3, label: 'Period 3', start: '09:30', end: '10:10'),
          TimetablePeriod(number: 4, label: 'Period 4', start: '10:30', end: '11:10'),
          TimetablePeriod(number: 5, label: 'Period 5', start: '11:15', end: '11:55'),
          TimetablePeriod(number: 6, label: 'Period 6', start: '12:00', end: '12:40'),
        ],
        entries: <TimetableEntry>[],
        teacherConstraints: <TeacherConstraint>[],
        published: false,
        publishedVersion: 0,
        conflicts: <TimetableConflict>[],
        loads: <TeacherLoad>[],
      );

  factory TimetableView.fromJson(Map<String, Object?> json) => TimetableView(
        days: [for (final item in _list(json['days'])) _int(item)],
        periods: [
          for (final item in _maps(json['periods'])) TimetablePeriod.fromJson(item),
        ],
        entries: [
          for (final item in _maps(json['entries'])) TimetableEntry.fromJson(item),
        ],
        teacherConstraints: [
          for (final item in _maps(json['teacherConstraints'])) TeacherConstraint.fromJson(item),
        ],
        published: _bool(json['published']),
        publishedVersion: _int(json['publishedVersion']),
        publishedAt: _date(json['publishedAt']),
        publishedBy: _text(json['publishedBy']),
        conflicts: [
          for (final item in _maps(json['conflicts'])) TimetableConflict.fromJson(item),
        ],
        loads: [for (final item in _maps(json['loads'])) TeacherLoad.fromJson(item)],
      );
}

class TimetablePublishDraft {
  const TimetablePublishDraft({
    required this.operationId,
    required this.days,
    required this.periods,
    required this.entries,
    required this.teacherConstraints,
  });

  final String operationId;
  final List<int> days;
  final List<TimetablePeriod> periods;
  final List<TimetableEntry> entries;
  final List<TeacherConstraint> teacherConstraints;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'days': days,
        'periods': [for (final period in periods) period.toJson()],
        'entries': [for (final entry in entries) entry.toJson()],
        'teacherConstraints': [
          for (final constraint in teacherConstraints) constraint.toJson(),
        ],
      };

  factory TimetablePublishDraft.fromJson(Map<String, Object?> json) => TimetablePublishDraft(
        operationId: _text(json['operationId']),
        days: [for (final item in _list(json['days'])) _int(item)],
        periods: [
          for (final item in _maps(json['periods'])) TimetablePeriod.fromJson(item),
        ],
        entries: [
          for (final item in _maps(json['entries'])) TimetableEntry.fromJson(item),
        ],
        teacherConstraints: [
          for (final item in _maps(json['teacherConstraints'])) TeacherConstraint.fromJson(item),
        ],
      );
}

class NoticeDraft {
  const NoticeDraft({
    required this.id,
    required this.kind,
    required this.title,
    required this.bodyEn,
    required this.bodyUr,
    this.createdAt,
    this.classLabel = '',
    this.cycleId = '',
    this.eventId = '',
  });

  final String id;
  final String kind;
  final String title;
  final String bodyEn;
  final String bodyUr;
  final DateTime? createdAt;
  final String classLabel;
  final String cycleId;
  final String eventId;

  factory NoticeDraft.fromJson(Map<String, Object?> json) => NoticeDraft(
        id: _text(json['id']),
        kind: _text(json['kind']),
        title: _text(json['title']),
        bodyEn: _text(json['bodyEn']),
        bodyUr: _text(json['bodyUr']),
        createdAt: _date(json['createdAt']),
        classLabel: _text(json['classLabel']),
        cycleId: _text(json['cycleId']),
        eventId: _text(json['eventId']),
      );
}

class CalendarTimings {
  const CalendarTimings({
    this.regularStart = '08:00',
    this.regularEnd = '14:00',
    this.fridayStart = '08:00',
    this.fridayEnd = '12:00',
    this.ramadanStart = '08:30',
    this.ramadanEnd = '13:00',
  });

  final String regularStart;
  final String regularEnd;
  final String fridayStart;
  final String fridayEnd;
  final String ramadanStart;
  final String ramadanEnd;

  factory CalendarTimings.fromJson(Map<String, Object?> json) => CalendarTimings(
        regularStart: _text(json['regularStart']).trim().isEmpty ? '08:00' : _text(json['regularStart']),
        regularEnd: _text(json['regularEnd']).trim().isEmpty ? '14:00' : _text(json['regularEnd']),
        fridayStart: _text(json['fridayStart']).trim().isEmpty ? '08:00' : _text(json['fridayStart']),
        fridayEnd: _text(json['fridayEnd']).trim().isEmpty ? '12:00' : _text(json['fridayEnd']),
        ramadanStart: _text(json['ramadanStart']).trim().isEmpty ? '08:30' : _text(json['ramadanStart']),
        ramadanEnd: _text(json['ramadanEnd']).trim().isEmpty ? '13:00' : _text(json['ramadanEnd']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'regularStart': regularStart,
        'regularEnd': regularEnd,
        'fridayStart': fridayStart,
        'fridayEnd': fridayEnd,
        'ramadanStart': ramadanStart,
        'ramadanEnd': ramadanEnd,
      };

  CalendarTimings copyWith({
    String? regularStart,
    String? regularEnd,
    String? fridayStart,
    String? fridayEnd,
    String? ramadanStart,
    String? ramadanEnd,
  }) =>
      CalendarTimings(
        regularStart: regularStart ?? this.regularStart,
        regularEnd: regularEnd ?? this.regularEnd,
        fridayStart: fridayStart ?? this.fridayStart,
        fridayEnd: fridayEnd ?? this.fridayEnd,
        ramadanStart: ramadanStart ?? this.ramadanStart,
        ramadanEnd: ramadanEnd ?? this.ramadanEnd,
      );
}

class RamadanWindow {
  const RamadanWindow({this.startDate = '', this.endDate = ''});

  final String startDate;
  final String endDate;

  factory RamadanWindow.fromJson(Map<String, Object?> json) => RamadanWindow(
        startDate: _text(json['startDate']),
        endDate: _text(json['endDate']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        if (startDate.trim().isNotEmpty) 'startDate': startDate,
        if (endDate.trim().isNotEmpty) 'endDate': endDate,
      };
}

class AcademicTerm {
  const AcademicTerm({
    this.id = '',
    required this.name,
    required this.startDate,
    required this.endDate,
  });

  final String id;
  final String name;
  final String startDate;
  final String endDate;

  factory AcademicTerm.fromJson(Map<String, Object?> json) => AcademicTerm(
        id: _text(json['id']),
        name: _text(json['name']),
        startDate: _text(json['startDate']),
        endDate: _text(json['endDate']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        if (id.trim().isNotEmpty) 'id': id,
        'name': name,
        'startDate': startDate,
        'endDate': endDate,
      };
}

class CalendarEvent {
  const CalendarEvent({
    this.id = '',
    required this.title,
    required this.kind,
    required this.startDate,
    this.endDate = '',
    this.startTime = '',
    this.endTime = '',
    this.details = '',
  });

  final String id;
  final String title;
  final String kind;
  final String startDate;
  final String endDate;
  final String startTime;
  final String endTime;
  final String details;

  factory CalendarEvent.fromJson(Map<String, Object?> json) => CalendarEvent(
        id: _text(json['id']),
        title: _text(json['title']),
        kind: _text(json['kind']),
        startDate: _text(json['startDate']),
        endDate: _text(json['endDate']),
        startTime: _text(json['startTime']),
        endTime: _text(json['endTime']),
        details: _text(json['details']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        if (id.trim().isNotEmpty) 'id': id,
        'title': title,
        'kind': kind,
        'startDate': startDate,
        if (endDate.trim().isNotEmpty) 'endDate': endDate,
        if (startTime.trim().isNotEmpty) 'startTime': startTime,
        if (endTime.trim().isNotEmpty) 'endTime': endTime,
        if (details.trim().isNotEmpty) 'details': details,
      };
}

class AcademicCalendar {
  const AcademicCalendar({
    this.terms = const <AcademicTerm>[],
    this.events = const <CalendarEvent>[],
    this.timings = const CalendarTimings(),
    this.ramadan = const RamadanWindow(),
    this.workingDays = const <int>[1, 2, 3, 4, 5, 6],
  });

  final List<AcademicTerm> terms;
  final List<CalendarEvent> events;
  final CalendarTimings timings;
  final RamadanWindow ramadan;
  final List<int> workingDays;

  factory AcademicCalendar.empty() => const AcademicCalendar();

  factory AcademicCalendar.fromJson(Map<String, Object?> json) => AcademicCalendar(
        terms: [for (final item in _maps(json['terms'])) AcademicTerm.fromJson(item)],
        events: [for (final item in _maps(json['events'])) CalendarEvent.fromJson(item)],
        timings: CalendarTimings.fromJson(_map(json['timings'])),
        ramadan: RamadanWindow.fromJson(_map(json['ramadan'])),
        workingDays: _list(json['workingDays']).isEmpty
            ? const <int>[1, 2, 3, 4, 5, 6]
            : [for (final item in _list(json['workingDays'])) _int(item)],
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'terms': [for (final term in terms) term.toJson()],
        'events': [for (final event in events) event.toJson()],
        'timings': timings.toJson(),
        'ramadan': ramadan.toJson(),
        'workingDays': workingDays,
      };

  AcademicCalendar copyWith({
    List<AcademicTerm>? terms,
    List<CalendarEvent>? events,
    CalendarTimings? timings,
    RamadanWindow? ramadan,
    List<int>? workingDays,
  }) =>
      AcademicCalendar(
        terms: terms ?? this.terms,
        events: events ?? this.events,
        timings: timings ?? this.timings,
        ramadan: ramadan ?? this.ramadan,
        workingDays: workingDays ?? this.workingDays,
      );
}

class CalendarView {
  const CalendarView({
    required this.calendar,
    this.subscribeToken = '',
    this.subscribePath = '',
    this.conflicts = const <TimetableConflict>[],
    this.noticeDrafts = const <NoticeDraft>[],
  });

  final AcademicCalendar calendar;
  final String subscribeToken;
  final String subscribePath;
  final List<TimetableConflict> conflicts;
  final List<NoticeDraft> noticeDrafts;

  factory CalendarView.empty() => CalendarView(calendar: AcademicCalendar.empty());

  factory CalendarView.fromJson(Map<String, Object?> json) => CalendarView(
        calendar: AcademicCalendar.fromJson(_map(json['calendar'])),
        subscribeToken: _text(json['subscribeToken']),
        subscribePath: _text(json['subscribePath']),
        conflicts: [
          for (final item in _maps(json['conflicts'])) TimetableConflict.fromJson(item),
        ],
        noticeDrafts: [
          for (final item in _maps(json['noticeDrafts'])) NoticeDraft.fromJson(item),
        ],
      );
}

class ClosureResult {
  const ClosureResult({
    required this.event,
    required this.noticeDraft,
    required this.calendar,
  });

  final CalendarEvent event;
  final NoticeDraft noticeDraft;
  final CalendarView calendar;

  factory ClosureResult.fromJson(Map<String, Object?> json) => ClosureResult(
        event: CalendarEvent.fromJson(_map(json['event'])),
        noticeDraft: NoticeDraft.fromJson(_map(json['noticeDraft'])),
        calendar: CalendarView.fromJson(_map(json['calendar'])),
      );
}

class TeachingDays {
  const TeachingDays({
    required this.from,
    required this.to,
    required this.totalDays,
    required this.teachingDays,
    required this.holidays,
    required this.workingDays,
  });

  final String from;
  final String to;
  final int totalDays;
  final int teachingDays;
  final int holidays;
  final List<int> workingDays;

  factory TeachingDays.fromJson(Map<String, Object?> json) => TeachingDays(
        from: _text(json['from']),
        to: _text(json['to']),
        totalDays: _int(json['totalDays']),
        teachingDays: _int(json['teachingDays']),
        holidays: _int(json['holidays']),
        workingDays: [for (final item in _list(json['workingDays'])) _int(item)],
      );
}

class TimingWindow {
  const TimingWindow({
    required this.date,
    required this.kind,
    required this.start,
    required this.end,
    required this.teachingDay,
  });

  final String date;
  final String kind;
  final String start;
  final String end;
  final bool teachingDay;

  factory TimingWindow.fromJson(Map<String, Object?> json) => TimingWindow(
        date: _text(json['date']),
        kind: _text(json['kind']),
        start: _text(json['start']),
        end: _text(json['end']),
        teachingDay: _bool(json['teachingDay']),
      );
}

class SyllabusRange {
  const SyllabusRange({
    required this.classLabel,
    required this.subject,
    required this.range,
  });

  final String classLabel;
  final String subject;
  final String range;

  factory SyllabusRange.fromJson(Map<String, Object?> json) => SyllabusRange(
        classLabel: _text(json['classLabel']),
        subject: _text(json['subject']),
        range: _text(json['range']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'classLabel': classLabel,
        'subject': subject,
        'range': range,
      };
}

class ExamPaper {
  const ExamPaper({
    required this.date,
    required this.startTime,
    required this.endTime,
    required this.classLabel,
    required this.subject,
    required this.teacherId,
    required this.room,
  });

  final String date;
  final String startTime;
  final String endTime;
  final String classLabel;
  final String subject;
  final String teacherId;
  final String room;

  factory ExamPaper.fromJson(Map<String, Object?> json) => ExamPaper(
        date: _text(json['date']),
        startTime: _text(json['startTime']),
        endTime: _text(json['endTime']),
        classLabel: _text(json['classLabel']),
        subject: _text(json['subject']),
        teacherId: _text(json['teacherId']),
        room: _text(json['room']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'date': date,
        'startTime': startTime,
        'endTime': endTime,
        'classLabel': classLabel,
        'subject': subject,
        'teacherId': teacherId,
        'room': room,
      };
}

class AssessmentCycle {
  const AssessmentCycle({
    this.id = '',
    required this.title,
    required this.kind,
    required this.term,
    required this.startDate,
    required this.endDate,
    required this.weightPercent,
    this.syllabus = const <SyllabusRange>[],
    this.papers = const <ExamPaper>[],
  });

  final String id;
  final String title;
  final String kind;
  final String term;
  final String startDate;
  final String endDate;
  final int weightPercent;
  final List<SyllabusRange> syllabus;
  final List<ExamPaper> papers;

  factory AssessmentCycle.fromJson(Map<String, Object?> json) => AssessmentCycle(
        id: _text(json['id']),
        title: _text(json['title']),
        kind: _text(json['kind']),
        term: _text(json['term']),
        startDate: _text(json['startDate']),
        endDate: _text(json['endDate']),
        weightPercent: _int(json['weightPercent']),
        syllabus: [
          for (final item in _maps(json['syllabus'])) SyllabusRange.fromJson(item),
        ],
        papers: [for (final item in _maps(json['papers'])) ExamPaper.fromJson(item)],
      );

  Map<String, Object?> toJson() => <String, Object?>{
        if (id.trim().isNotEmpty) 'id': id,
        'title': title,
        'kind': kind,
        'term': term,
        'startDate': startDate,
        'endDate': endDate,
        'weightPercent': weightPercent,
        'syllabus': [for (final item in syllabus) item.toJson()],
        'papers': [for (final item in papers) item.toJson()],
      };
}

class TermWeight {
  const TermWeight({required this.term, required this.weightPercent});

  final String term;
  final int weightPercent;

  factory TermWeight.fromJson(Map<String, Object?> json) =>
      TermWeight(term: _text(json['term']), weightPercent: _int(json['weightPercent']));
}

class AssessmentTeacherLoad {
  const AssessmentTeacherLoad({
    required this.teacherId,
    required this.papers,
    required this.totalMinutes,
    required this.dates,
  });

  final String teacherId;
  final int papers;
  final int totalMinutes;
  final List<String> dates;

  factory AssessmentTeacherLoad.fromJson(Map<String, Object?> json) => AssessmentTeacherLoad(
        teacherId: _text(json['teacherId']),
        papers: _int(json['papers']),
        totalMinutes: _int(json['totalMinutes']),
        dates: [for (final item in _list(json['dates'])) '$item'],
      );
}

class AssessmentView {
  const AssessmentView({
    this.items = const <AssessmentCycle>[],
    this.termWeights = const <TermWeight>[],
    this.teacherLoads = const <AssessmentTeacherLoad>[],
    this.noticeDrafts = const <NoticeDraft>[],
  });

  final List<AssessmentCycle> items;
  final List<TermWeight> termWeights;
  final List<AssessmentTeacherLoad> teacherLoads;
  final List<NoticeDraft> noticeDrafts;

  factory AssessmentView.empty() => const AssessmentView();

  factory AssessmentView.fromJson(Map<String, Object?> json) => AssessmentView(
        items: [for (final item in _maps(json['items'])) AssessmentCycle.fromJson(item)],
        termWeights: [
          for (final item in _maps(json['termWeights'])) TermWeight.fromJson(item),
        ],
        teacherLoads: [
          for (final item in _maps(json['teacherLoads'])) AssessmentTeacherLoad.fromJson(item),
        ],
        noticeDrafts: [
          for (final item in _maps(json['noticeDrafts'])) NoticeDraft.fromJson(item),
        ],
      );
}

String dayLabel(int day, bool urdu) {
  const en = <String>['', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  const ur = <String>['', 'پیر', 'منگل', 'بدھ', 'جمعرات', 'جمعہ', 'ہفتہ', 'اتوار'];
  if (day < 1 || day > 7) return '$day';
  return urdu ? ur[day] : en[day];
}

String assessmentKindLabel(String kind, bool urdu) {
  final en = <String, String>{
    'weekly': 'Weekly test',
    'monthly': 'Monthly test',
    'mid_term': 'Mid-term exam',
    'annual': 'Annual exam',
  };
  final ur = <String, String>{
    'weekly': 'ہفتہ وار ٹیسٹ',
    'monthly': 'ماہانہ ٹیسٹ',
    'mid_term': 'درمیانی امتحان',
    'annual': 'سالانہ امتحان',
  };
  return (urdu ? ur : en)[kind] ?? kind;
}

String eventKindLabel(String kind, bool urdu) {
  final en = <String, String>{
    'holiday': 'Holiday',
    'closure': 'Closure',
    'exam': 'Exam',
    'event': 'Event',
  };
  final ur = <String, String>{
    'holiday': 'تعطیل',
    'closure': 'بندش',
    'exam': 'امتحان',
    'event': 'تقریب',
  };
  return (urdu ? ur : en)[kind] ?? kind;
}

/// Local conflict check mirroring the server's publish rule: double-booked
/// teacher, room or class, teacher availability and weekly load limits.
List<TimetableConflict> checkTimetableConflicts({
  required List<TimetableEntry> entries,
  required List<TeacherConstraint> teacherConstraints,
}) {
  final constraints = <String, TeacherConstraint>{
    for (final item in teacherConstraints) item.teacherId.trim(): item,
  };
  final unavailable = <String>{};
  for (final item in teacherConstraints) {
    for (final slot in item.unavailable) {
      unavailable.add('${item.teacherId.trim()}|${slot.day}|${slot.period}');
    }
  }
  final conflicts = <TimetableConflict>[];
  final seen = <String>{};
  void add(TimetableConflict conflict) {
    final key = '${conflict.type}|${conflict.message}|${conflict.day}|${conflict.period}';
    if (seen.add(key)) conflicts.add(conflict);
  }

  final classBusy = <String, TimetableEntry>{};
  final teacherBusy = <String, TimetableEntry>{};
  final roomBusy = <String, TimetableEntry>{};
  final teacherCount = <String, int>{};
  for (var i = 0; i < entries.length; i++) {
    final raw = entries[i];
    final entry = raw.id.trim().isEmpty ? raw.copyWith(id: 'entry-${i + 1}') : raw;
    final slots = entry.doublePeriod ? 2 : 1;
    teacherCount[entry.teacherId.trim()] = (teacherCount[entry.teacherId.trim()] ?? 0) + slots;
    for (var offset = 0; offset < slots; offset++) {
      final period = entry.period + offset;
      final slotKey = '${entry.day}|$period';
      if (unavailable.contains('${entry.teacherId.trim()}|${entry.day}|$period')) {
        add(TimetableConflict(
          type: 'availability',
          day: entry.day,
          period: period,
          message:
              'Teacher ${entry.teacherId} is unavailable on day ${entry.day} period $period (${entry.displayClass} ${entry.subject})',
          entryIds: <String>[entry.id],
        ));
      }
      final classKey = '${entry.classLabel.trim().toLowerCase()}|${entry.sectionLabel.trim().toLowerCase()}|$slotKey';
      final otherClass = classBusy[classKey];
      if (otherClass != null && otherClass.id != entry.id) {
        add(TimetableConflict(
          type: 'class',
          day: entry.day,
          period: period,
          message:
              'Class ${entry.displayClass} is double-booked on day ${entry.day} period $period (${otherClass.subject} and ${entry.subject})',
          entryIds: <String>[otherClass.id, entry.id],
        ));
      } else {
        classBusy[classKey] = entry;
      }
      final teacherKey = '${entry.teacherId.trim()}|$slotKey';
      final otherTeacher = teacherBusy[teacherKey];
      if (otherTeacher != null && otherTeacher.id != entry.id) {
        add(TimetableConflict(
          type: 'teacher',
          day: entry.day,
          period: period,
          message:
              'Teacher ${entry.teacherId} is double-booked on day ${entry.day} period $period (${otherTeacher.displayClass} and ${entry.displayClass})',
          entryIds: <String>[otherTeacher.id, entry.id],
        ));
      } else {
        teacherBusy[teacherKey] = entry;
      }
      final roomKey = '${entry.room.trim().toLowerCase()}|$slotKey';
      final otherRoom = roomBusy[roomKey];
      if (otherRoom != null && otherRoom.id != entry.id) {
        add(TimetableConflict(
          type: 'room',
          day: entry.day,
          period: period,
          message:
              'Room ${entry.room} is double-booked on day ${entry.day} period $period (${otherRoom.displayClass} and ${entry.displayClass})',
          entryIds: <String>[otherRoom.id, entry.id],
        ));
      } else {
        roomBusy[roomKey] = entry;
      }
    }
  }
  teacherCount.forEach((teacherId, count) {
    final constraint = constraints[teacherId];
    if (constraint != null && constraint.maxPeriodsPerWeek > 0 && count > constraint.maxPeriodsPerWeek) {
      add(TimetableConflict(
        type: 'load',
        message:
            'Teacher $teacherId has $count periods this week, above the limit of ${constraint.maxPeriodsPerWeek}',
      ));
    }
  });
  conflicts.sort((a, b) {
    final dayCompare = a.day.compareTo(b.day);
    if (dayCompare != 0) return dayCompare;
    final periodCompare = a.period.compareTo(b.period);
    if (periodCompare != 0) return periodCompare;
    final typeCompare = a.type.compareTo(b.type);
    if (typeCompare != 0) return typeCompare;
    return a.message.compareTo(b.message);
  });
  return conflicts;
}

/// Weekly and daily teacher loads computed from timetable entries.
List<TeacherLoad> computeTimetableLoads(
  List<TimetableEntry> entries,
  List<TeacherConstraint> constraints,
) {
  final weekly = <String, int>{};
  final byDay = <String, Map<int, int>>{};
  for (final entry in entries) {
    final teacher = entry.teacherId.trim();
    final slots = entry.doublePeriod ? 2 : 1;
    weekly[teacher] = (weekly[teacher] ?? 0) + slots;
    final days = byDay.putIfAbsent(teacher, () => <int, int>{});
    days[entry.day] = (days[entry.day] ?? 0) + slots;
  }
  final maxes = <String, int>{
    for (final item in constraints) item.teacherId.trim(): item.maxPeriodsPerWeek,
  };
  final ids = <String>{...weekly.keys, ...maxes.keys}.toList()..sort();
  return [
    for (final id in ids)
      TeacherLoad(
        teacherId: id,
        weeklyPeriods: weekly[id] ?? 0,
        maxPeriodsPerWeek: maxes[id] ?? 0,
        days: (byDay[id] ?? const <int, int>{}).entries
            .map((item) => TimetableDayLoad(day: item.key, periods: item.value))
            .toList()
          ..sort((a, b) => a.day.compareTo(b.day)),
      ),
  ];
}

class SolverSubject {
  const SolverSubject({
    required this.classLabel,
    this.sectionLabel = '',
    required this.subject,
    required this.teacherId,
    required this.weeklyPeriods,
    this.doublePeriods = 0,
    this.room = '',
  });

  final String classLabel;
  final String sectionLabel;
  final String subject;
  final String teacherId;
  final int weeklyPeriods;
  final int doublePeriods;
  final String room;
}

class SolverInput {
  const SolverInput({
    required this.days,
    required this.periods,
    required this.subjects,
    this.teachers = const <TeacherConstraint>[],
    this.rooms = const <String>['Room 1', 'Room 2'],
  });

  final List<int> days;
  final List<TimetablePeriod> periods;
  final List<SolverSubject> subjects;
  final List<TeacherConstraint> teachers;
  final List<String> rooms;
}

class SolverResult {
  const SolverResult({
    required this.entries,
    required this.conflicts,
    required this.loads,
  });

  final List<TimetableEntry> entries;
  final List<TimetableConflict> conflicts;
  final List<TeacherLoad> loads;
}

class _Demand {
  const _Demand({
    required this.classLabel,
    required this.sectionLabel,
    required this.subject,
    required this.teacherId,
    required this.room,
    required this.periods,
    required this.sourceOrder,
  });

  final String classLabel;
  final String sectionLabel;
  final String subject;
  final String teacherId;
  final String room;
  final int periods;
  final int sourceOrder;
}

/// Deterministic local greedy constraint solver: places double periods first,
/// respects teacher availability and weekly load limits, avoids class/teacher/
/// room clashes, and balances each teacher across days. Unplaced demands are
/// returned as explainable conflicts.
SolverResult solveTimetable(SolverInput input) {
  final days = [...input.days]..sort();
  final periods = [...input.periods]..sort((a, b) => a.number.compareTo(b.number));
  final periodNumbers = <int>{for (final period in periods) period.number};
  final rooms = input.rooms.where((room) => room.trim().isNotEmpty).toList();
  final fallbackRooms = rooms.isEmpty ? const <String>['Room 1'] : rooms;
  final constraints = <String, TeacherConstraint>{
    for (final item in input.teachers) item.teacherId.trim(): item,
  };
  final unavailable = <String>{};
  for (final item in input.teachers) {
    for (final slot in item.unavailable) {
      unavailable.add('${item.teacherId.trim()}|${slot.day}|${slot.period}');
    }
  }

  final demands = <_Demand>[];
  var order = 0;
  for (final subject in input.subjects) {
    final weekly = math.max(0, subject.weeklyPeriods);
    final pairCount = subject.doublePeriods.clamp(0, weekly ~/ 2).toInt();
    var pairs = pairCount;
    while (pairs > 0) {
      demands.add(_Demand(
        classLabel: subject.classLabel.trim(),
        sectionLabel: subject.sectionLabel.trim(),
        subject: subject.subject.trim(),
        teacherId: subject.teacherId.trim(),
        room: subject.room.trim(),
        periods: 2,
        sourceOrder: order++,
      ));
      pairs--;
    }
    final singles = weekly - pairCount * 2;
    for (var i = 0; i < singles; i++) {
      demands.add(_Demand(
        classLabel: subject.classLabel.trim(),
        sectionLabel: subject.sectionLabel.trim(),
        subject: subject.subject.trim(),
        teacherId: subject.teacherId.trim(),
        room: subject.room.trim(),
        periods: 1,
        sourceOrder: order++,
      ));
    }
  }
  demands.sort((a, b) {
    final periodCompare = b.periods.compareTo(a.periods);
    if (periodCompare != 0) return periodCompare;
    final teacherCompare = a.teacherId.compareTo(b.teacherId);
    if (teacherCompare != 0) return teacherCompare;
    final classCompare = a.classLabel.compareTo(b.classLabel);
    if (classCompare != 0) return classCompare;
    final subjectCompare = a.subject.compareTo(b.subject);
    if (subjectCompare != 0) return subjectCompare;
    return a.sourceOrder.compareTo(b.sourceOrder);
  });

  final classBusy = <String>{};
  final teacherBusy = <String>{};
  final roomBusy = <String>{};
  final teacherWeek = <String, int>{};
  final teacherDay = <String, Map<int, int>>{};
  final classSubjectDay = <String>{};
  final entries = <TimetableEntry>[];
  final conflicts = <TimetableConflict>[];

  String slotKey(int day, int period) => '$day|$period';
  bool slotsFree(String teacherId, String classKey, String room, int day, int period, int count) {
    for (var offset = 0; offset < count; offset++) {
      final p = period + offset;
      if (!periodNumbers.contains(p)) return false;
      if (unavailable.contains('$teacherId|$day|$p')) return false;
      final key = slotKey(day, p);
      if (classBusy.contains('$classKey|$key') ||
          teacherBusy.contains('$teacherId|$key') ||
          roomBusy.contains('${room.toLowerCase()}|$key')) {
        return false;
      }
    }
    return true;
  }

  for (final demand in demands) {
    final classKey = '${demand.classLabel.toLowerCase()}|${demand.sectionLabel.toLowerCase()}';
    final constraint = constraints[demand.teacherId];
    final maxWeek = constraint?.maxPeriodsPerWeek ?? 0;
    final currentWeek = teacherWeek[demand.teacherId] ?? 0;
    final dayMap = teacherDay.putIfAbsent(demand.teacherId, () => <int, int>{});
    final candidateRooms = demand.room.isNotEmpty ? <String>[demand.room] : fallbackRooms;
    final candidates = <MapEntry<int, int>>[];
    for (final day in days) {
      for (final period in periods) {
        if (periodNumbers.contains(period.number + (demand.periods == 2 ? 1 : 0))) {
          candidates.add(MapEntry(day, period.number));
        }
      }
    }
    candidates.sort((a, b) {
      final loadCompare = (dayMap[a.key] ?? 0).compareTo(dayMap[b.key] ?? 0);
      if (loadCompare != 0) return loadCompare;
      final dayCompare = a.key.compareTo(b.key);
      if (dayCompare != 0) return dayCompare;
      return a.value.compareTo(b.value);
    });

    var placed = false;
    var maxBreached = false;
    for (var pass = 0; pass < 2 && !placed; pass++) {
      for (final candidate in candidates) {
        final day = candidate.key;
        final period = candidate.value;
        if (pass == 0 && classSubjectDay.contains('$classKey|${demand.subject.toLowerCase()}|$day')) {
          continue;
        }
        if (maxWeek > 0 && currentWeek + demand.periods > maxWeek) {
          maxBreached = true;
          continue;
        }
        for (final room in candidateRooms) {
          if (!slotsFree(demand.teacherId, classKey, room, day, period, demand.periods)) {
            continue;
          }
          final entry = TimetableEntry(
            id: 'draft-${entries.length + 1}',
            classLabel: demand.classLabel,
            sectionLabel: demand.sectionLabel,
            subject: demand.subject,
            teacherId: demand.teacherId,
            room: room,
            day: day,
            period: period,
            doublePeriod: demand.periods == 2,
          );
          entries.add(entry);
          teacherWeek[demand.teacherId] = currentWeek + demand.periods;
          dayMap[day] = (dayMap[day] ?? 0) + demand.periods;
          classSubjectDay.add('$classKey|${demand.subject.toLowerCase()}|$day');
          for (var offset = 0; offset < demand.periods; offset++) {
            final key = slotKey(day, period + offset);
            classBusy.add('$classKey|$key');
            teacherBusy.add('${demand.teacherId}|$key');
            roomBusy.add('${room.toLowerCase()}|$key');
          }
          placed = true;
          break;
        }
        if (placed) break;
      }
    }
    if (!placed) {
      if (maxBreached && maxWeek > 0) {
        conflicts.add(TimetableConflict(
          type: 'load',
          message:
              'Could not place ${demand.classLabel} ${demand.subject}: teacher ${demand.teacherId} would exceed the weekly limit of $maxWeek.',
        ));
      } else {
        conflicts.add(TimetableConflict(
          type: 'unplaced',
          message:
              'Could not place ${demand.classLabel} ${demand.subject} for ${demand.teacherId}: no free period, teacher or room slot matches the constraints.',
        ));
      }
    }
  }

  return SolverResult(
    entries: entries,
    conflicts: conflicts,
    loads: computeTimetableLoads(entries, input.teachers),
  );
}
