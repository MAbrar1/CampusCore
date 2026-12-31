import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/timetable/timetable_models.dart';
import 'package:campuscore_app/features/timetable/timetable_repository.dart';
import 'package:campuscore_app/features/timetable/timetable_screen.dart';
import 'package:campuscore_app/features/timetable/workspace_timetable_outbox_store.dart';
import 'package:campuscore_app/platform/notification_delivery.dart';
import 'package:campuscore_app/platform/notification_preferences.dart';
import 'package:campuscore_app/platform/secure_token_storage.dart';
import 'package:campuscore_app/shell/routing.dart';
import 'package:campuscore_domain/campuscore_domain.dart';

List<TimetablePeriod> _periods4() => const <TimetablePeriod>[
      TimetablePeriod(number: 1, label: 'P1', start: '08:00', end: '08:40'),
      TimetablePeriod(number: 2, label: 'P2', start: '08:45', end: '09:25'),
      TimetablePeriod(number: 3, label: 'P3', start: '09:30', end: '10:10'),
      TimetablePeriod(number: 4, label: 'P4', start: '10:30', end: '11:10'),
    ];

Widget _host(Widget child) => MaterialApp(
      home: child,
    );

class _FakeWorkspaceMeta {
  final Map<String, String> values = <String, String>{};

  void execute(String sql, [List<Object?> params = const <Object?>[]]) {
    if (sql.startsWith('INSERT INTO workspace_meta')) values['${params[0]}'] = '${params[1]}';
  }

  List<Map<String, Object?>> select(String sql, [List<Object?> params = const <Object?>[]]) {
    if (sql.startsWith('SELECT value FROM workspace_meta')) {
      final value = values['${params[0]}'];
      return value == null ? <Map<String, Object?>>[] : <Map<String, Object?>>[{'value': value}];
    }
    return <Map<String, Object?>>[];
  }
}

class FakeTimetableSource implements TimetableDataSource {
  bool offline = false;
  bool closeLoad = false;
  bool permissionDenied = false;
  bool rejectCalendarConflict = false;
  int publishCalls = 0;
  int calendarCalls = 0;
  int assessmentCalls = 0;
  int closureCalls = 0;

  TimetableView timetable = TimetableView.empty();
  CalendarView calendar = CalendarView(calendar: AcademicCalendar.empty());
  AssessmentView assessments = AssessmentView.empty();
  final Map<String, TimetableView> _published = <String, TimetableView>{};
  final Map<String, CalendarView> _calendars = <String, CalendarView>{};
  final Map<String, AssessmentView> _assessments = <String, AssessmentView>{};
  final Map<String, ClosureResult> _closures = <String, ClosureResult>{};

  Future<T> _guard<T>(T Function() action) async {
    if (closeLoad) await Completer<T>().future;
    if (permissionDenied) {
      throw const TimetableRepositoryException('permission_denied', 'You do not have permission for this action.');
    }
    if (offline) {
      throw const TimetableRepositoryException('offline', 'This device cannot reach the server.');
    }
    return action();
  }

  @override
  Future<TimetableView> loadTimetable() => _guard(() => timetable);

  @override
  Future<TimetableView> publishTimetable(TimetablePublishDraft draft) => _guard(() {
        publishCalls++;
        final existing = _published[draft.operationId];
        if (existing != null) return existing;
        final entries = <TimetableEntry>[
          for (var i = 0; i < draft.entries.length; i++)
            draft.entries[i].copyWith(id: draft.entries[i].id.isEmpty ? 'entry-${i + 1}' : draft.entries[i].id),
        ];
        final view = TimetableView(
          days: draft.days,
          periods: draft.periods,
          entries: entries,
          teacherConstraints: draft.teacherConstraints,
          published: true,
          publishedVersion: timetable.publishedVersion + 1,
          conflicts: const <TimetableConflict>[],
          loads: computeTimetableLoads(entries, draft.teacherConstraints),
        );
        _published[draft.operationId] = view;
        timetable = view;
        return view;
      });

  @override
  Future<CalendarView> loadCalendar() => _guard(() => calendar);

  @override
  Future<CalendarView> saveCalendar(AcademicCalendar value, {required String operationId}) => _guard(() {
        calendarCalls++;
        if (rejectCalendarConflict) {
          throw const TimetableRepositoryException('calendar_conflict', 'Exam overlaps holiday');
        }
        final existing = _calendars[operationId];
        if (existing != null) return existing;
        final token = calendar.subscribeToken.isEmpty ? 'token-branch' : calendar.subscribeToken;
        final view = CalendarView(
          calendar: value,
          subscribeToken: token,
          subscribePath: '/v1/timetable/calendar/ics?token=$token',
          noticeDrafts: calendar.noticeDrafts,
        );
        _calendars[operationId] = view;
        calendar = view;
        return view;
      });

  @override
  Future<ClosureResult> addClosure({required String operationId, required String date, required String reason}) => _guard(() {
        closureCalls++;
        final existing = _closures[operationId];
        if (existing != null) return existing;
        final event = CalendarEvent(id: 'closure-1', title: 'School closed', kind: 'closure', startDate: date, endDate: date, details: reason);
        final draft = NoticeDraft(
          id: 'notice-closure-1', kind: 'closure', title: 'School closure on $date',
          bodyEn: 'The school will remain closed on $date due to $reason.',
          bodyUr: 'اسکول $date کو $reason کی وجہ سے بند رہے گا۔',
          eventId: event.id,
        );
        final view = CalendarView(
          calendar: calendar.calendar.copyWith(events: <CalendarEvent>[...calendar.calendar.events, event]),
          subscribeToken: calendar.subscribeToken,
          subscribePath: calendar.subscribePath,
          noticeDrafts: <NoticeDraft>[...calendar.noticeDrafts, draft],
        );
        calendar = view;
        final result = ClosureResult(event: event, noticeDraft: draft, calendar: view);
        _closures[operationId] = result;
        return result;
      });

  @override
  Future<TeachingDays> teachingDays({required String from, required String to}) => _guard(
        () => TeachingDays(from: from, to: to, totalDays: 7, teachingDays: 5, holidays: 1, workingDays: const <int>[1, 2, 3, 4, 5, 6]),
      );

  @override
  Future<TimingWindow> effectiveTiming(String date) => _guard(
        () => TimingWindow(date: date, kind: 'regular', start: '08:00', end: '14:00', teachingDay: true),
      );

  @override
  Future<AssessmentView> loadAssessments() => _guard(() => assessments);

  @override
  Future<AssessmentView> saveAssessments(List<AssessmentCycle> cycles, {required String operationId}) => _guard(() {
        assessmentCalls++;
        final existing = _assessments[operationId];
        if (existing != null) return existing;
        final savedCycles = <AssessmentCycle>[
          for (var i = 0; i < cycles.length; i++)
            cycles[i].id.isEmpty
                ? AssessmentCycle(
                    id: 'cycle-${i + 1}', title: cycles[i].title, kind: cycles[i].kind, term: cycles[i].term,
                    startDate: cycles[i].startDate, endDate: cycles[i].endDate, weightPercent: cycles[i].weightPercent,
                    syllabus: cycles[i].syllabus, papers: cycles[i].papers,
                  )
                : cycles[i],
        ];
        final notices = <NoticeDraft>[
          for (final cycle in savedCycles)
            NoticeDraft(
              id: 'notice-${cycle.id}', kind: 'assessment', title: cycle.title,
              bodyEn: 'Assessment notice for ${cycle.title}', bodyUr: 'امتحان کا نوٹس ${cycle.title}', cycleId: cycle.id,
            ),
        ];
        final view = AssessmentView(
          items: savedCycles,
          termWeights: <TermWeight>[TermWeight(term: savedCycles.isEmpty ? '' : savedCycles.first.term, weightPercent: savedCycles.fold(0, (sum, item) => sum + item.weightPercent))],
          teacherLoads: const <AssessmentTeacherLoad>[],
          noticeDrafts: notices,
        );
        _assessments[operationId] = view;
        assessments = view;
        return view;
      });
}

TimetableEntry _entry({
  required String id,
  required String classLabel,
  required String subject,
  required String teacher,
  required String room,
  int day = 1,
  int period = 1,
  bool doublePeriod = false,
}) =>
    TimetableEntry(
      id: id, classLabel: classLabel, subject: subject, teacherId: teacher,
      room: room, day: day, period: period, doublePeriod: doublePeriod,
    );

void main() {
  test('local solver balances periods, respects constraints and explains unplaced demand', () {
    final result = solveTimetable(SolverInput(
      days: const <int>[1, 2, 3, 4, 5],
      periods: _periods4(),
      subjects: const <SolverSubject>[
        SolverSubject(classLabel: 'Grade 5-A', subject: 'Maths', teacherId: 't-1', weeklyPeriods: 4, doublePeriods: 1),
        SolverSubject(classLabel: 'Grade 5-A', subject: 'Science', teacherId: 't-2', weeklyPeriods: 2),
        SolverSubject(classLabel: 'Grade 6-B', subject: 'Maths', teacherId: 't-1', weeklyPeriods: 2),
      ],
      teachers: const <TeacherConstraint>[
        TeacherConstraint(
          teacherId: 't-1',
          maxPeriodsPerWeek: 6,
          unavailable: <TimetableSlot>[TimetableSlot(day: 1, period: 1)],
        ),
      ],
      rooms: const <String>['R1', 'R2'],
    ));
    expect(result.conflicts, isEmpty);
    expect(result.entries.length, 7);
    expect(result.entries.fold<int>(0, (sum, entry) => sum + (entry.doublePeriod ? 2 : 1)), 8);
    expect(result.entries.where((entry) => entry.doublePeriod).length, 1);
    final doubleEntry = result.entries.firstWhere((entry) => entry.doublePeriod);
    expect(doubleEntry.period, isNot(4));
    final t1 = result.loads.firstWhere((load) => load.teacherId == 't-1');
    expect(t1.weeklyPeriods, 6);
    expect(checkTimetableConflicts(entries: result.entries, teacherConstraints: result.loads.isEmpty ? const <TeacherConstraint>[] : const <TeacherConstraint>[
      TeacherConstraint(teacherId: 't-1', maxPeriodsPerWeek: 6),
    ]), isEmpty);

    final limited = solveTimetable(SolverInput(
      days: const <int>[1],
      periods: _periods4(),
      subjects: const <SolverSubject>[
        SolverSubject(classLabel: 'Grade 5-A', subject: 'Maths', teacherId: 't-1', weeklyPeriods: 2),
      ],
      teachers: const <TeacherConstraint>[TeacherConstraint(teacherId: 't-1', maxPeriodsPerWeek: 1)],
      rooms: const <String>['R1'],
    ));
    expect(limited.entries.length, 1);
    expect(limited.conflicts.length, 1);
    expect(limited.conflicts.single.type, 'load');
    expect(limited.conflicts.single.message, contains('exceed the weekly limit of 1'));
  });

  test('local conflict check catches double-booked teacher, room and class', () {
    final entries = <TimetableEntry>[
      _entry(id: 'a', classLabel: 'Grade 5-A', subject: 'Maths', teacher: 't-1', room: 'R1'),
      _entry(id: 'b', classLabel: 'Grade 6-B', subject: 'Science', teacher: 't-1', room: 'R1'),
      _entry(id: 'c', classLabel: 'Grade 5-A', subject: 'English', teacher: 't-2', room: 'R2'),
    ];
    final conflicts = checkTimetableConflicts(entries: entries, teacherConstraints: const <TeacherConstraint>[]);
    expect(conflicts.map((item) => item.type).toSet(), containsAll(<String>['teacher', 'room', 'class']));
  });

  test('models parse calendar, subscription path and notice drafts', () {
    final view = CalendarView.fromJson(<String, Object?>{
      'calendar': <String, Object?>{
        'terms': <Object?>[<String, Object?>{'id': 'term-1', 'name': 'Term 1', 'startDate': '2027-01-01', 'endDate': '2027-03-31'}],
        'events': <Object?>[<String, Object?>{'id': 'e1', 'title': 'Holiday', 'kind': 'holiday', 'startDate': '2027-02-05'}],
        'timings': <String, Object?>{'regularStart': '08:00', 'regularEnd': '14:00', 'fridayStart': '08:00', 'fridayEnd': '12:00', 'ramadanStart': '08:30', 'ramadanEnd': '13:00'},
        'ramadan': <String, Object?>{'startDate': '2027-02-18', 'endDate': '2027-03-19'},
        'workingDays': <Object?>[1, 2, 3, 4, 5, 6],
      },
      'subscribeToken': 'abc',
      'subscribePath': '/v1/timetable/calendar/ics/abc',
      'conflicts': <Object?>[],
      'noticeDrafts': <Object?>[<String, Object?>{'id': 'n1', 'kind': 'closure', 'title': 'Closed', 'bodyEn': 'Closed', 'bodyUr': 'بند', 'createdAt': '2026-12-19T09:00:00Z'}],
    });
    expect(view.calendar.terms.single.name, 'Term 1');
    expect(view.subscribePath, '/v1/timetable/calendar/ics/abc');
    expect(view.noticeDrafts.single.bodyUr, 'بند');
  });

  test('repository queues offline publish once and replays with the same operation id', () async {
    final source = FakeTimetableSource()..offline = true;
    final repository = TimetableRepository(source: source);
    final draft = TimetablePublishDraft(
      operationId: 'publish-op-1',
      days: const <int>[1, 2],
      periods: _periods4(),
      entries: <TimetableEntry>[_entry(id: '', classLabel: 'Grade 5-A', subject: 'Maths', teacher: 't-1', room: 'R1')],
      teacherConstraints: const <TeacherConstraint>[],
    );
    final first = await repository.queueTimetablePublish(draft);
    expect(first.pending, 1);
    expect(first.lastError, isNotNull);
    await repository.queueTimetablePublish(draft);
    expect(repository.pending().publish.length, 1);
    expect(repository.pending().publish.single.operationId, 'publish-op-1');
    expect(source.publishCalls, 0);

    source.offline = false;
    final synced = await repository.syncPending();
    expect(synced.sent, 1);
    expect(synced.pending, 0);
    expect(source.publishCalls, 1);
    expect(source.timetable.entries.single.id, 'entry-1');
  });

  test('workspace outbox survives a new store instance with queued timetable and calendar work', () async {
    final meta = _FakeWorkspaceMeta();
    final store = WorkspaceTimetableOutboxStore(execute: meta.execute, select: meta.select);
    final source = FakeTimetableSource()..offline = true;
    final repository = TimetableRepository(source: source, outbox: store);
    await repository.queueTimetablePublish(const TimetablePublishDraft(
      operationId: 'workspace-publish',
      days: <int>[1],
      periods: <TimetablePeriod>[TimetablePeriod(number: 1, label: 'P1', start: '08:00', end: '08:40')],
      entries: <TimetableEntry>[],
      teacherConstraints: <TeacherConstraint>[],
    ));
    await repository.queueCalendarSave(AcademicCalendar.empty(), operationId: 'workspace-calendar');
    await repository.queueAssessments(const <AssessmentCycle>[], operationId: 'workspace-assessments');
    await repository.queueClosure(operationId: 'workspace-closure', date: '2027-02-10', reason: 'Rain');
    expect(meta.values.containsKey(WorkspaceTimetableOutboxStore.key), isTrue);
    final reloaded = WorkspaceTimetableOutboxStore(execute: meta.execute, select: meta.select).read();
    expect(reloaded.publish.single.operationId, 'workspace-publish');
    expect(reloaded.calendars.single.operationId, 'workspace-calendar');
    expect(reloaded.assessments.single.operationId, 'workspace-assessments');
    expect(reloaded.closures.single.operationId, 'workspace-closure');
  });

  testWidgets('screen shows loading, permission, error and retry states', (tester) async {
    final loadingSource = FakeTimetableSource()..closeLoad = true;
    await tester.pumpWidget(_host(TimetableScreen(
      key: UniqueKey(),
      repository: TimetableRepository(source: loadingSource),
    )));
    expect(find.byKey(const Key('timetable-loading')), findsOneWidget);

    final deniedSource = FakeTimetableSource()..permissionDenied = true;
    await tester.pumpWidget(_host(TimetableScreen(
      key: UniqueKey(),
      repository: TimetableRepository(source: deniedSource),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-permission-denied')), findsOneWidget);

    final offlineSource = FakeTimetableSource()..offline = true;
    await tester.pumpWidget(_host(TimetableScreen(
      key: UniqueKey(),
      repository: TimetableRepository(source: offlineSource),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-load-error')), findsOneWidget);
    expect(find.byKey(const Key('timetable-retry')), findsOneWidget);
  });

  testWidgets('screen queues an offline timetable publish and syncs once', (tester) async {
    final source = FakeTimetableSource();
    final repository = TimetableRepository(source: source);
    await tester.pumpWidget(_host(TimetableScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-empty-timetable')), findsOneWidget);

    source.offline = true;
    await tester.enterText(find.byKey(const Key('timetable-entry-class')), 'Grade 5-A');
    await tester.enterText(find.byKey(const Key('timetable-entry-subject')), 'Maths');
    await tester.enterText(find.byKey(const Key('timetable-entry-teacher')), 't-1');
    await tester.enterText(find.byKey(const Key('timetable-entry-room')), 'R1');
    await tester.ensureVisible(find.byKey(const Key('timetable-entry-add')));
    await tester.tap(find.byKey(const Key('timetable-entry-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-entry-0')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('timetable-publish')));
    await tester.tap(find.byKey(const Key('timetable-publish')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-pending-banner')), findsOneWidget);
    expect(repository.pending().publish.length, 1);
    final op = repository.pending().publish.single.operationId;

    await tester.ensureVisible(find.byKey(const Key('timetable-publish')));
    await tester.tap(find.byKey(const Key('timetable-publish')));
    await tester.pumpAndSettle();
    expect(repository.pending().publish.length, 1);
    expect(repository.pending().publish.single.operationId, op);
    expect(source.publishCalls, 0);

    source.offline = false;
    await tester.tap(find.byKey(const Key('timetable-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 0);
    expect(source.publishCalls, 1);
    expect(source.timetable.published, isTrue);
    expect(find.byKey(const Key('timetable-entry-entry-1')), findsOneWidget);
  });

  testWidgets('screen blocks a local timetable conflict and shows the clash', (tester) async {
    final source = FakeTimetableSource();
    final repository = TimetableRepository(source: source);
    await tester.pumpWidget(_host(TimetableScreen(repository: repository)));
    await tester.pumpAndSettle();

    Future<void> add(String classLabel, String subject, String teacher, String room) async {
      await tester.enterText(find.byKey(const Key('timetable-entry-class')), classLabel);
      await tester.enterText(find.byKey(const Key('timetable-entry-subject')), subject);
      await tester.enterText(find.byKey(const Key('timetable-entry-teacher')), teacher);
      await tester.enterText(find.byKey(const Key('timetable-entry-room')), room);
      await tester.ensureVisible(find.byKey(const Key('timetable-entry-add')));
      await tester.tap(find.byKey(const Key('timetable-entry-add')));
      await tester.pumpAndSettle();
    }

    await add('Grade 5-A', 'Maths', 't-1', 'R1');
    await add('Grade 6-B', 'Science', 't-1', 'R2');
    expect(find.byKey(const Key('timetable-conflicts')), findsOneWidget);
    expect(find.byKey(const Key('timetable-conflict-0')), findsOneWidget);
    expect(find.textContaining('Teacher t-1 is double-booked'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('timetable-publish')));
    await tester.tap(find.byKey(const Key('timetable-publish')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-conflict-banner')), findsOneWidget);
    expect(repository.pending().publish, isEmpty);
    expect(source.publishCalls, 0);
  });

  testWidgets('screen saves calendar, closure, teaching days and assessment plan', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeTimetableSource();
    final repository = TimetableRepository(source: source);
    await tester.pumpWidget(_host(TimetableScreen(repository: repository)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('timetable-tab-calendar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-empty-calendar')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('timetable-term-name')), 'Term 1');
    await tester.enterText(find.byKey(const Key('timetable-term-start')), '2027-01-01');
    await tester.enterText(find.byKey(const Key('timetable-term-end')), '2027-03-31');
    await tester.ensureVisible(find.byKey(const Key('timetable-term-add')));
    await tester.tap(find.byKey(const Key('timetable-term-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-term-0')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('timetable-event-title')), 'Founder Day');
    await tester.enterText(find.byKey(const Key('timetable-event-kind')), 'holiday');
    await tester.enterText(find.byKey(const Key('timetable-event-start')), '2027-02-05');
    await tester.ensureVisible(find.byKey(const Key('timetable-event-add')));
    await tester.tap(find.byKey(const Key('timetable-event-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-event-0')), findsOneWidget);

    source.offline = true;
    await tester.ensureVisible(find.byKey(const Key('timetable-calendar-save')));
    await tester.tap(find.byKey(const Key('timetable-calendar-save')));
    await tester.pumpAndSettle();
    expect(repository.pending().calendars.length, 1);
    final calOp = repository.pending().calendars.single.operationId;
    await tester.ensureVisible(find.byKey(const Key('timetable-calendar-save')));
    await tester.tap(find.byKey(const Key('timetable-calendar-save')));
    await tester.pumpAndSettle();
    expect(repository.pending().calendars.single.operationId, calOp);

    await tester.enterText(find.byKey(const Key('timetable-closure-date')), '2027-02-10');
    await tester.enterText(find.byKey(const Key('timetable-closure-reason')), 'Heavy rain');
    await tester.ensureVisible(find.byKey(const Key('timetable-closure-add')));
    await tester.tap(find.byKey(const Key('timetable-closure-add')));
    await tester.pumpAndSettle();
    expect(repository.pending().closures.length, 1);

    source.offline = false;
    await tester.tap(find.byKey(const Key('timetable-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 0);
    expect(source.calendarCalls, 1);
    expect(source.closureCalls, 1);
    expect(find.byKey(const Key('timetable-closure-notice')), findsOneWidget);
    expect(find.byKey(const Key('timetable-subscribe-path')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('timetable-teaching-from')), '2027-02-01');
    await tester.enterText(find.byKey(const Key('timetable-teaching-to')), '2027-02-07');
    await tester.ensureVisible(find.byKey(const Key('timetable-teaching-check')));
    await tester.tap(find.byKey(const Key('timetable-teaching-check')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-teaching-days-result')), findsOneWidget);
    expect(find.textContaining('5 teaching days'), findsOneWidget);

    await tester.tap(find.byKey(const Key('timetable-tab-assessments')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-empty-assessments')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('timetable-ass-title')), 'Weekly Quiz');
    await tester.enterText(find.byKey(const Key('timetable-ass-term')), 'Term 1');
    await tester.enterText(find.byKey(const Key('timetable-ass-start')), '2027-02-08');
    await tester.enterText(find.byKey(const Key('timetable-ass-end')), '2027-02-12');
    await tester.enterText(find.byKey(const Key('timetable-ass-syllabus-class')), 'Grade 5-A');
    await tester.enterText(find.byKey(const Key('timetable-ass-syllabus-subject')), 'Maths');
    await tester.enterText(find.byKey(const Key('timetable-ass-syllabus-range')), 'Chapters 1-3');
    await tester.enterText(find.byKey(const Key('timetable-ass-paper-class')), 'Grade 5-A');
    await tester.enterText(find.byKey(const Key('timetable-ass-paper-subject')), 'Maths');
    await tester.enterText(find.byKey(const Key('timetable-ass-paper-teacher')), 't-1');
    await tester.enterText(find.byKey(const Key('timetable-ass-paper-room')), 'R1');
    await tester.enterText(find.byKey(const Key('timetable-ass-paper-date')), '2027-02-08');
    await tester.ensureVisible(find.byKey(const Key('timetable-cycle-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timetable-cycle-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-cycle-0')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('timetable-assessments-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timetable-assessments-save')));
    await tester.pumpAndSettle();
    expect(source.assessmentCalls, 1);
    expect(repository.pending().pendingCount, 0);
    expect(find.byKey(const Key('timetable-assessment-notices')), findsOneWidget);
  });

  testWidgets('screen closure alert goes through the preference scope during quiet hours', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final source = FakeTimetableSource();
    final repository = TimetableRepository(source: source);
    final prefs = NotificationPreferenceController(
      store: MemorySecureKeyValueStore(),
    );
    await prefs.load();
    addTearDown(prefs.dispose);
    await prefs.setQuietHoursEnabled(true);
    await prefs.setQuietHours(startMinutes: 22 * 60, endMinutes: 6 * 60);
    final delivery = NotificationDeliveryService(
      preferences: prefs,
      clock: () => DateTime(2026, 12, 31, 23, 0),
    );
    addTearDown(delivery.dispose);
    await tester.pumpWidget(MaterialApp(
      home: NotificationDeliveryScope(
        service: delivery,
        child: NotificationDeliveryHost(
          service: delivery,
          child: TimetableScreen(repository: repository),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timetable-tab-calendar')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('timetable-closure-date')), '2027-02-10');
    await tester.enterText(find.byKey(const Key('timetable-closure-reason')), 'Heavy rain');
    await tester.ensureVisible(find.byKey(const Key('timetable-closure-add')));
    await tester.tap(find.byKey(const Key('timetable-closure-add')));
    await tester.pumpAndSettle();
    expect(source.closureCalls, 1);
    expect(delivery.delivered, hasLength(1));
    expect(delivery.latest!.category, NotificationCategory.schoolCritical);
    expect(delivery.latest!.title, 'School closure alert');
    expect(delivery.latest!.body, '2027-02-10: Heavy rain');
  });

  testWidgets('screen handles server calendar conflict and read-only Urdu RTL', (tester) async {
    final conflictSource = FakeTimetableSource()..rejectCalendarConflict = true;
    final conflictRepo = TimetableRepository(source: conflictSource);
    await tester.pumpWidget(_host(TimetableScreen(repository: conflictRepo)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timetable-tab-calendar')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('timetable-calendar-save')));
    await tester.tap(find.byKey(const Key('timetable-calendar-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-conflict-banner')), findsOneWidget);
    expect(repositoryPendingCount(conflictRepo), 1);

    final source = FakeTimetableSource();
    await tester.pumpWidget(_host(TimetableScreen(
      key: UniqueKey(),
      repository: TimetableRepository(source: source),
      canWrite: false,
      forceUrdu: true,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-readonly')), findsOneWidget);
    expect(find.byKey(const Key('timetable-publish')), findsNothing);
    expect(find.byKey(const Key('timetable-entry-add')), findsNothing);
    expect(find.text('ٹائم ٹیبل اور کیلنڈر'), findsOneWidget);
    final element = tester.element(find.byKey(const Key('timetable-title')));
    expect(Directionality.of(element), TextDirection.rtl);
    await tester.tap(find.byKey(const Key('timetable-tab-calendar')));
    await tester.pumpAndSettle();
    expect(find.text('کیلنڈر'), findsOneWidget);
    expect(find.byKey(const Key('timetable-calendar-save')), findsNothing);
  });

  testWidgets('desktop shell exposes timetable with English and Urdu labels and permission guard', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repository = TimetableRepository(source: FakeTimetableSource());

    await tester.pumpWidget(CampusCoreApp(
      roles: const <TenantRole>{TenantRole.teacher},
      initialLocation: CampusCorePaths.timetable,
      timetableRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('timetable-title')), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
    final englishNav = find.byKey(const Key('cc-nav-/timetable'));
    expect(englishNav, findsOneWidget);
    expect(find.descendant(of: englishNav, matching: find.text('Timetable')), findsOneWidget);

    await tester.pumpWidget(CampusCoreApp(
      key: UniqueKey(),
      localeOverride: const Locale('ur'),
      roles: const <TenantRole>{TenantRole.teacher},
      initialLocation: CampusCorePaths.timetable,
      timetableRepository: repository,
    ));
    await tester.pumpAndSettle();
    final urduNav = find.byKey(const Key('cc-nav-/timetable'));
    expect(urduNav, findsOneWidget);
    expect(find.descendant(of: urduNav, matching: find.text('ٹائم ٹیبل')), findsOneWidget);
    expect(Directionality.of(tester.element(urduNav)), TextDirection.rtl);

    await tester.pumpWidget(CampusCoreApp(
      key: UniqueKey(),
      roles: const <TenantRole>{TenantRole.student},
      initialLocation: CampusCorePaths.timetable,
      timetableRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byKey(const Key('cc-nav-/timetable')), findsNothing);
  });
}

int repositoryPendingCount(TimetableRepository repository) => repository.pending().pendingCount;
