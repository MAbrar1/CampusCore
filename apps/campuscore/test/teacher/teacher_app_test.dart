import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/teacher/teacher_marks_screen.dart';
import 'package:campuscore_app/features/teacher/teacher_models.dart';
import 'package:campuscore_app/features/teacher/teacher_repository.dart';
import 'package:campuscore_app/features/teacher/teacher_today_screen.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

TeacherDay _day() => const TeacherDay(
      teacherName: 'Mr. Hamza',
      dateLabel: 'Tuesday, 15 December',
      periods: <TeacherPeriod>[
        TeacherPeriod(
          id: 'p1',
          classGroupId: 'cg-7b',
          classLabel: '7-B',
          subject: 'Mathematics',
          startsAt: '09:40',
          assessmentId: 'a-math3',
          assessmentTitle: 'Quiz 3',
        ),
        TeacherPeriod(
          id: 'p2',
          classGroupId: 'cg-9a',
          classLabel: '9-A',
          subject: 'Mathematics',
          startsAt: '11:00',
        ),
      ],
      tasks: <TeacherTask>[
        TeacherTask(id: 't1', title: '7-B attendance', detail: 'Submitted', done: true),
        TeacherTask(id: 't2', title: '9-A marks entry', detail: 'Quiz 3 · due today'),
      ],
    );

MarksSheet _sheet() => MarksSheet(
      classGroupId: 'cg-7b',
      assessmentId: 'a-math3',
      classLabel: '7-B',
      subject: 'Mathematics',
      title: 'Quiz 3',
      maxMarks: 20,
      students: const <TeacherStudent>[
        TeacherStudent(id: 's1', name: 'Hassan Raza', rollNumber: '1'),
        TeacherStudent(id: 's2', name: 'Ayesha Khan', rollNumber: '2'),
      ],
    );

class _FakeTeacherSource implements TeacherDataSource {
  _FakeTeacherSource({required this.day, required this.sheet});

  final TeacherDay day;
  final MarksSheet sheet;
  final List<PendingMarkSync> submitted = <PendingMarkSync>[];
  bool failSubmit = false;

  @override
  Future<TeacherDay> loadToday() async => day;

  @override
  Future<MarksSheet> loadMarks({
    required String classGroupId,
    required String assessmentId,
  }) async =>
      sheet;

  @override
  Future<void> submitMarks(PendingMarkSync operation) async {
    if (failSubmit) throw Exception('offline');
    submitted.add(operation);
  }
}

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('today view shows next class and tasks, and opens marks entry', (tester) async {
    _tallWindow(tester);
    final source = _FakeTeacherSource(day: _day(), sheet: _sheet());
    final repository = TeacherRepository(source: source);
    await tester.pumpWidget(MaterialApp(home: TeacherTodayScreen(repository: repository)));
    await tester.pumpAndSettle();

    expect(find.text('Mr. Hamza'), findsOneWidget);
    expect(find.byKey(const Key('teacher-next-class')), findsOneWidget);
    expect(find.text('09:40 · 7-B · Mathematics'), findsOneWidget);
    expect(find.byKey(const Key('teacher-task-t2')), findsOneWidget);

    await tester.tap(find.byKey(const Key('teacher-tab-classes')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('teacher-open-marks-p1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('teacher-publish')), findsOneWidget);
    expect(find.text('Maximum marks: 20'), findsOneWidget);
  });

  testWidgets('marks changes after publish create a revision with a reason', (tester) async {
    _tallWindow(tester);
    final source = _FakeTeacherSource(day: _day(), sheet: _sheet());
    final repository = TeacherRepository(
      source: source,
      clock: () => DateTime.utc(2026, 12, 15, 9, 0),
    );
    await tester.pumpWidget(MaterialApp(
      home: TeacherMarksScreen(
        repository: repository,
        classGroupId: 'cg-7b',
        assessmentId: 'a-math3',
        actorId: 'Mr. Hamza',
      ),
    ));
    await tester.pumpAndSettle();

    // First publish creates revision 1 with no reason.
    await tester.enterText(find.byKey(const Key('teacher-mark-s1')), '14');
    await tester.pump();
    await tester.tap(find.byKey(const Key('teacher-publish')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('teacher-revision-1')), findsOneWidget);
    expect(find.text('Published revision 1.'), findsOneWidget);
    expect(source.submitted.single.revision, 1);

    // A change after publish asks for a reason and creates revision 2.
    await tester.enterText(find.byKey(const Key('teacher-mark-s1')), '18');
    await tester.pump();
    await tester.tap(find.byKey(const Key('teacher-publish')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('teacher-reason-dialog')), findsOneWidget);

    // An empty reason is refused and keeps the dialog open.
    await tester.tap(find.byKey(const Key('teacher-reason-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Write a reason for the change.'), findsOneWidget);
    expect(find.byKey(const Key('teacher-revision-2')), findsNothing);

    await tester.enterText(find.byKey(const Key('teacher-reason')), 'Recheck answer 4');
    await tester.tap(find.byKey(const Key('teacher-reason-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('teacher-revision-1')), findsOneWidget);
    expect(find.byKey(const Key('teacher-revision-2')), findsOneWidget);
    expect(find.textContaining('Recheck answer 4'), findsOneWidget);

    final revisions = _lastSheetRevisions(source);
    expect(revisions.map((r) => r.revision), <int>[1, 2]);
    expect(revisions[0].marks['s1'], 14);
    expect(revisions[1].marks['s1'], 18);
    expect(revisions[1].reason, 'Recheck answer 4');
  });

  testWidgets('a reader can view marks but sees no edit or publish controls', (tester) async {
    _tallWindow(tester);
    final source = _FakeTeacherSource(day: _day(), sheet: _sheet());
    final repository = TeacherRepository(source: source);
    await tester.pumpWidget(MaterialApp(
      home: TeacherMarksScreen(
        repository: repository,
        classGroupId: 'cg-7b',
        assessmentId: 'a-math3',
        canWrite: false,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('teacher-marks-read-only')), findsOneWidget);
    expect(find.byKey(const Key('teacher-publish')), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byKey(const Key('teacher-mark-value-s1')), findsOneWidget);
  });

  testWidgets('the /teacher route opens from the shell for a teacher', (tester) async {
    _tallWindow(tester);
    final repository = TeacherRepository(
      source: _FakeTeacherSource(day: _day(), sheet: _sheet()),
    );
    await tester.pumpWidget(CampusCoreApp(
      initialLocation: '/teacher',
      roles: const {TenantRole.teacher},
      actorId: 'teacher-1',
      teacherRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('teacher-title')), findsOneWidget);
    expect(find.text('Mr. Hamza'), findsOneWidget);
  });

  test('HTTP teacher source reads today and marks and posts a revision', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    String? auth;
    final requests = <String>[];
    Map<String, Object?>? posted;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      requests.add('${request.method} ${request.uri.path}?${request.uri.query}');
      auth = request.headers.value(HttpHeaders.authorizationHeader);
      final text = await utf8.decoder.bind(request).join();
      request.response.headers.contentType = ContentType.json;
      if (request.method == 'GET' && request.uri.path == '/v1/teacher/today') {
        request.response.write(jsonEncode({
          'teacherName': 'Teacher',
          'dateLabel': '2026-12-16',
          'periods': [
            {
              'id': 'a-math3',
              'classGroupId': 'cg-7b',
              'classLabel': '7-B',
              'subject': 'Mathematics',
              'startsAt': '',
              'assessmentId': 'a-math3',
              'assessmentTitle': 'Quiz 3',
            },
          ],
          'tasks': [
            {'id': 'marks-a-math3', 'title': '7-B marks entry', 'detail': 'Quiz 3', 'done': false},
          ],
        }));
      } else if (request.method == 'GET' && request.uri.path == '/v1/teacher/marks') {
        request.response.write(jsonEncode({
          'classGroupId': 'cg-7b',
          'assessmentId': 'a-math3',
          'classLabel': '7-B',
          'subject': 'Mathematics',
          'title': 'Quiz 3',
          'maxMarks': 20,
          'students': [
            {'id': 's1', 'name': 'Hassan Raza', 'rollNumber': '1'},
          ],
          'revisions': [
            {
              'revision': 1,
              'marks': {'s1': 14},
              'publishedAt': '2026-12-16T09:00:00Z',
              'publishedBy': 'teacher-1',
              'reason': '',
            },
          ],
        }));
      } else if (request.method == 'POST' && request.uri.path == '/v1/teacher/marks') {
        posted = Map<String, Object?>.from(jsonDecode(text) as Map);
        request.response.statusCode = HttpStatus.created;
        request.response.write(jsonEncode({
          'revision': 2,
          'marks': {'s1': 18},
          'publishedAt': '2026-12-16T09:05:00Z',
          'publishedBy': 'teacher-1',
          'reason': 'Recheck answer 4',
        }));
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    final source = HttpTeacherDataSource(
      baseUrl: Uri.parse('http://${server.address.address}:${server.port}'),
      branchId: 'branch-1',
      token: () => 'token-1',
    );
    final day = await source.loadToday();
    expect(day.teacherName, 'Teacher');
    expect(day.periods.single.assessmentId, 'a-math3');
    expect(day.tasks.single.done, isFalse);

    final sheet = await source.loadMarks(classGroupId: 'cg-7b', assessmentId: 'a-math3');
    expect(sheet.maxMarks, 20);
    expect(sheet.revisions.single.marks['s1'], 14);

    await source.submitMarks(PendingMarkSync(
      operationId: 'op-1',
      classGroupId: 'cg-7b',
      assessmentId: 'a-math3',
      revision: 2,
      marks: const {'s1': 18},
      reason: 'Recheck answer 4',
      publishedAt: DateTime.utc(2026, 12, 16, 9, 5),
      publishedBy: 'Teacher',
    ));
    expect(posted?['branchId'], 'branch-1');
    expect(posted?['revision'], 2);
    expect((posted?['marks'] as Map)['s1'], 18);
    expect(posted?['operationId'], 'op-1');
    expect(auth, 'Bearer token-1');
    expect(requests.first, contains('branchId=branch-1'));
    expect(requests.first, contains('date='));
  });

  test('offline marks entry stays in the queue and syncs without loss', () async {
    final source = _FakeTeacherSource(day: _day(), sheet: _sheet())..failSubmit = true;
    final outbox = MemoryTeacherOutboxStore();
    final repository = TeacherRepository(
      source: source,
      outbox: outbox,
      clock: () => DateTime.utc(2026, 12, 15, 9, 0),
    );
    final sheet = _sheet();
    sheet.updateMark('s1', 15);
    await repository.publishMarks(sheet: sheet, actor: 'Mr. Hamza');

    // The failed send keeps the entry, including across a repository restart.
    expect((await repository.pending()).length, 1);
    final restarted = TeacherRepository(source: source, outbox: outbox);
    expect((await restarted.pending()).single.marks['s1'], 15);
    expect(source.submitted, isEmpty);

    // A later change while still offline appends a second queued revision.
    sheet.updateMark('s1', 17);
    await restarted.publishMarks(sheet: sheet, actor: 'Mr. Hamza', reason: 'Correction');
    expect((await restarted.pending()).length, 2);

    // Sync sends both in order and clears them once accepted.
    source.failSubmit = false;
    final sent = await restarted.syncPending();
    expect(sent, 2);
    expect(await restarted.pending(), isEmpty);
    expect(source.submitted.map((item) => item.revision), <int>[1, 2]);
    expect(source.submitted.last.marks['s1'], 17);
    expect(source.submitted.last.reason, 'Correction');

    // A second sync sends nothing twice.
    expect(await restarted.syncPending(), 0);
    expect(source.submitted.length, 2);
  });
}

List<MarkRevision> _lastSheetRevisions(_FakeTeacherSource source) => source.sheet.revisions;
