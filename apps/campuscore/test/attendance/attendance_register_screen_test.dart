import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/attendance/attendance_models.dart';
import 'package:campuscore_app/features/attendance/attendance_register_screen.dart';
import 'package:campuscore_app/features/attendance/attendance_repository.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory attendance store for the widget tests. It keeps every mark as a
/// separate event, derives the latest status, and alerts once per student.
class _FakeAttendanceRepository implements AttendanceRepository {
  _FakeAttendanceRepository({
    List<AttendanceRow> rows = const <AttendanceRow>[],
    this.roster = const <AttendanceRosterStudent>[
      AttendanceRosterStudent(
        studentId: 's1', admissionNumber: 'A1', legalName: 'Student One',
        callName: 'Student One', rollNumber: '1',
      ),
      AttendanceRosterStudent(
        studentId: 's2', admissionNumber: 'A2', legalName: 'Student Two',
        callName: 'Student Two', rollNumber: '2',
      ),
    ],
  }) : _rows = <String, AttendanceRow>{
          for (final row in rows) row.studentId: row,
        };

  final Map<String, AttendanceRow> _rows;
  final List<AttendanceRosterStudent> roster;
  final List<Map<String, Object?>> markCalls = <Map<String, Object?>>[];
  final Set<String> _alerted = <String>{};
  int rosterCalls = 0;
  int loadCalls = 0;
  String? rosterError;
  String? loadError;
  String? markError;

  @override
  Future<AttendanceRoster> loadRoster({
    required String classGroupId,
    required String sessionDate,
  }) async {
    rosterCalls++;
    if (rosterError != null) {
      throw AttendanceRepositoryException('unavailable', rosterError!);
    }
    return AttendanceRoster(
      classGroupId: classGroupId,
      sessionDate: sessionDate,
      items: roster,
    );
  }

  @override
  Future<AttendanceRegister> loadRegister(String sessionId) async {
    loadCalls++;
    if (loadError != null) {
      throw AttendanceRepositoryException('unavailable', loadError!);
    }
    final rows = _rows.values.toList()
      ..sort((a, b) => a.studentId.compareTo(b.studentId));
    return AttendanceRegister(sessionId: sessionId, rows: rows);
  }

  @override
  Future<AttendanceMark> mark({
    required String classGroupId,
    required String sessionDate,
    required String sessionCode,
    required String studentId,
    required AttendanceStatus status,
    required String operationId,
    DateTime? eventAt,
    String? reason,
    String source = 'manual',
  }) async {
    markCalls.add(<String, Object?>{
      'classGroupId': classGroupId,
      'sessionDate': sessionDate,
      'sessionCode': sessionCode,
      'studentId': studentId,
      'status': status.wire,
      'operationId': operationId,
    });
    if (markError != null) {
      throw AttendanceRepositoryException('unavailable', markError!);
    }
    final event = AttendanceEvent(
      id: 'ev-${markCalls.length}',
      studentId: studentId,
      status: status,
      actorUserId: 'actor-1',
      source: source,
      eventAt: eventAt ?? DateTime.utc(2026, 12, 15, 8, 0),
      operationId: operationId,
      reason: reason ?? '',
    );
    final existing = _rows[studentId];
    final history = <AttendanceEvent>[event, ...?existing?.history];
    _rows[studentId] = AttendanceRow(
      studentId: studentId,
      status: status,
      eventId: event.id,
      actorUserId: event.actorUserId,
      eventAt: event.eventAt,
      operationId: operationId,
      history: history,
    );
    return AttendanceMark(
      sessionId: 'session-1',
      studentId: studentId,
      status: status,
      created: true,
      alertSent: status == AttendanceStatus.absent && _alerted.add(studentId),
    );
  }
}

AttendanceEvent _event({
  required String id,
  required String studentId,
  required AttendanceStatus status,
  required String actor,
  required DateTime at,
  required String operation,
}) =>
    AttendanceEvent(
      id: id,
      studentId: studentId,
      status: status,
      actorUserId: actor,
      source: 'manual',
      eventAt: at,
      operationId: operation,
      reason: '',
    );

AttendanceRow _row(String studentId, List<AttendanceEvent> history) {
  final latest = history.first;
  return AttendanceRow(
    studentId: studentId,
    status: latest.status,
    eventId: latest.id,
    actorUserId: latest.actorUserId,
    eventAt: latest.eventAt,
    operationId: latest.operationId,
    history: history,
  );
}

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pumpScreen(
  WidgetTester tester,
  _FakeAttendanceRepository repository, {
  String sessionId = 'session-1',
}) async {
  _tallWindow(tester);
  await tester.pumpWidget(MaterialApp(
    theme: CampusCoreTheme.light(),
    home: Scaffold(
      body: AttendanceRegisterScreen(
        repository: repository,
        classGroupId: 'class-1',
        sessionDate: '2026-12-15',
        sessionCode: 'morning',
        sessionId: sessionId,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('loads the register and shows the latest status with history', (tester) async {
    final repository = _FakeAttendanceRepository(rows: <AttendanceRow>[
      _row('s1', <AttendanceEvent>[
        _event(
          id: 'e2', studentId: 's1', status: AttendanceStatus.present,
          actor: 'teacher-2', at: DateTime.utc(2026, 12, 15, 8, 30), operation: 'op-2',
        ),
        _event(
          id: 'e1', studentId: 's1', status: AttendanceStatus.absent,
          actor: 'teacher-1', at: DateTime.utc(2026, 12, 15, 8, 0), operation: 'op-1',
        ),
      ]),
      _row('s2', <AttendanceEvent>[
        _event(
          id: 'e3', studentId: 's2', status: AttendanceStatus.absent,
          actor: 'teacher-1', at: DateTime.utc(2026, 12, 15, 8, 0), operation: 'op-3',
        ),
      ]),
    ]);
    await _pumpScreen(tester, repository);

    expect(repository.rosterCalls, 1);
    expect(repository.loadCalls, 1);
    expect(find.byKey(const Key('attendance-row-s1')), findsOneWidget);
    expect(find.byKey(const Key('attendance-row-s2')), findsOneWidget);
    expect(find.text('Student One'), findsOneWidget);
    expect(
      tester.widget<ChoiceChip>(find.byKey(const Key('attendance-mark-s1-present'))).selected,
      isTrue,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-history-count-s1'))).data,
      '2 events',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-history-count-s2'))).data,
      '1 event',
    );
    final history = tester.widget<Text>(find.byKey(const Key('attendance-history-s1'))).data ?? '';
    expect(history, contains('Absent'));
  });

  testWidgets('loads the class roster from the server for a new roll call', (tester) async {
    final repository = _FakeAttendanceRepository(roster: const <AttendanceRosterStudent>[
      AttendanceRosterStudent(
        studentId: 's9', admissionNumber: 'A9', legalName: 'Ayesha Khan',
        callName: 'Ayesha', rollNumber: '9',
      ),
    ]);
    await _pumpScreen(tester, repository, sessionId: '');

    expect(repository.rosterCalls, 1);
    expect(repository.loadCalls, 0);
    expect(find.byKey(const Key('attendance-row-s9')), findsOneWidget);
    expect(find.text('Ayesha'), findsOneWidget);
    expect(find.text('Ayesha Khan'), findsNothing);
  });

  testWidgets('marking a student sends one event and reloads the register', (tester) async {
    final repository = _FakeAttendanceRepository();
    await _pumpScreen(tester, repository);

    await tester.tap(find.byKey(const Key('attendance-mark-s1-present')));
    await tester.pumpAndSettle();

    expect(repository.markCalls, hasLength(1));
    final call = repository.markCalls.single;
    expect(call['studentId'], 's1');
    expect(call['status'], 'present');
    expect(call['classGroupId'], 'class-1');
    expect(call['sessionDate'], '2026-12-15');
    expect(call['sessionCode'], 'morning');
    expect(
      RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')
          .hasMatch(call['operationId'] as String),
      isTrue,
    );
    expect(repository.loadCalls, 2);
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-status-note'))).data,
      'Marked Present.',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-history-count-s1'))).data,
      '1 event',
    );
  });

  testWidgets('an absence alert note shows only for the first absence', (tester) async {
    final repository = _FakeAttendanceRepository();
    await _pumpScreen(tester, repository);

    await tester.tap(find.byKey(const Key('attendance-mark-s1-absent')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-status-note'))).data,
      'Marked Absent. Guardians receive one absence alert.',
    );

    await tester.tap(find.byKey(const Key('attendance-mark-s1-absent')));
    await tester.pumpAndSettle();
    expect(repository.markCalls, hasLength(2));
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-status-note'))).data,
      'Marked Absent.',
    );
  });

  testWidgets('mark all present skips students already present', (tester) async {
    final repository = _FakeAttendanceRepository(rows: <AttendanceRow>[
      _row('s1', <AttendanceEvent>[
        _event(
          id: 'e1', studentId: 's1', status: AttendanceStatus.present,
          actor: 'teacher-1', at: DateTime.utc(2026, 12, 15, 8, 0), operation: 'op-1',
        ),
      ]),
    ]);
    await _pumpScreen(tester, repository);

    await tester.tap(find.byKey(const Key('attendance-all-present')));
    await tester.pumpAndSettle();

    expect(repository.markCalls, hasLength(1));
    expect(repository.markCalls.single['studentId'], 's2');
    expect(repository.markCalls.single['status'], 'present');
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-status-note'))).data,
      'Saved 1 marks.',
    );

    await tester.tap(find.byKey(const Key('attendance-all-present')));
    await tester.pumpAndSettle();
    expect(repository.markCalls, hasLength(1));
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-status-note'))).data,
      'Every student is already present.',
    );
  });

  testWidgets('repository errors show on roster, load and mark, and a retry reuses the operation id', (tester) async {
    final repository = _FakeAttendanceRepository()
      ..rosterError = 'The class roster could not load.';
    await _pumpScreen(tester, repository);

    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-error'))).data,
      'The class roster could not load.',
    );
    expect(repository.rosterCalls, 1);
    expect(repository.loadCalls, 0);

    repository.rosterError = null;
    repository.loadError = 'The register could not load.';
    await tester.tap(find.byKey(const Key('attendance-refresh')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-error'))).data,
      'The register could not load.',
    );
    expect(repository.rosterCalls, 2);
    expect(repository.loadCalls, 1);

    repository.loadError = null;
    await tester.tap(find.byKey(const Key('attendance-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('attendance-error')), findsNothing);

    repository.markError = 'The mark was refused.';
    await tester.tap(find.byKey(const Key('attendance-mark-s1-present')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('attendance-error'))).data,
      'The mark was refused.',
    );
    expect(repository.markCalls, hasLength(1));

    repository.markError = null;
    await tester.tap(find.byKey(const Key('attendance-mark-s1-present')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('attendance-error')), findsNothing);
    expect(repository.markCalls, hasLength(2));
    expect(
      repository.markCalls[0]['operationId'],
      repository.markCalls[1]['operationId'],
    );
  });

  testWidgets('the attendance route loads the roster for a teacher and denies a role without read', (tester) async {
    _tallWindow(tester);
    final repository = _FakeAttendanceRepository(rows: <AttendanceRow>[
      _row('s1', <AttendanceEvent>[
        _event(
          id: 'e1', studentId: 's1', status: AttendanceStatus.present,
          actor: 'teacher-1', at: DateTime.utc(2026, 12, 15, 8, 0), operation: 'op-1',
        ),
      ]),
    ]);
    await tester.pumpWidget(CampusCoreApp(
      initialLocation:
          '/attendance?classGroupId=class-1&sessionDate=2026-12-15&sessionCode=morning&sessionId=session-1',
      roles: const <TenantRole>{TenantRole.teacher},
      attendanceRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('attendance-row-s1')), findsOneWidget);
    expect(repository.rosterCalls, 1);
    expect(repository.loadCalls, 1);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('attendance-all-present'))).onPressed,
      isNotNull,
    );

    await tester.pumpWidget(CampusCoreApp(
      key: UniqueKey(),
      initialLocation: '/attendance?classGroupId=class-1&sessionDate=2026-12-15',
      roles: const <TenantRole>{TenantRole.frontDesk},
      attendanceRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byKey(const Key('attendance-row-s1')), findsNothing);
  });

  test('HTTP repository loads roster, register and mark with branch and bearer token', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final uris = <Uri>[];
    Map<String, Object?>? received;
    String? auth;
    var status = 200;
    var reply = <String, Object?>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      uris.add(request.uri);
      auth = request.headers.value(HttpHeaders.authorizationHeader);
      final text = await utf8.decoder.bind(request).join();
      if (text.trim().isNotEmpty) {
        received = Map<String, Object?>.from(jsonDecode(text) as Map);
      }
      request.response.statusCode = status;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(reply));
      await request.response.close();
    });

    final repository = HttpAttendanceRepository(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
      branchId: 'branch-1',
      token: () => 'token-1',
    );

    reply = <String, Object?>{
      'classGroupId': 'class-1',
      'sessionDate': '2026-12-15',
      'items': [
        {
          'studentId': 's1', 'admissionNumber': 'A1', 'legalName': 'Student One',
          'callName': 'Call One', 'rollNumber': '1',
        },
      ],
    };
    final roster = await repository.loadRoster(
      classGroupId: 'class-1',
      sessionDate: '2026-12-15',
    );
    expect(auth, 'Bearer token-1');
    expect(uris.last.path, '/v1/attendance/roster');
    expect(uris.last.queryParameters['branchId'], 'branch-1');
    expect(uris.last.queryParameters['classGroupId'], 'class-1');
    expect(uris.last.queryParameters['date'], '2026-12-15');
    expect(roster.items.single.displayName, 'Call One');

    status = 201;
    reply = <String, Object?>{
      'event': {'studentId': 's1', 'status': 'absent'},
      'session': {'id': 'session-9'},
      'created': true,
      'alertSent': true,
    };
    received = null;
    final marked = await repository.mark(
      classGroupId: 'class-1',
      sessionDate: '2026-12-15',
      sessionCode: 'morning',
      studentId: 's1',
      status: AttendanceStatus.absent,
      operationId: 'op-1',
    );
    expect(uris.last.path, '/v1/attendance/events');
    expect(received?['branchId'], 'branch-1');
    expect(received?['status'], 'absent');
    expect(received?['operationId'], 'op-1');
    expect(marked.sessionId, 'session-9');
    expect(marked.alertSent, isTrue);

    status = 403;
    reply = <String, Object?>{
      'code': 'branch_scope',
      'detail': 'The token is not valid for this branch.',
    };
    await expectLater(
      repository.loadRegister('session-9'),
      throwsA(
        isA<AttendanceRepositoryException>()
            .having((error) => error.code, 'code', 'branch_scope')
            .having((error) => error.message, 'message', contains('not valid for this branch')),
      ),
    );
    expect(uris.last.path, '/v1/attendance/register');
    expect(uris.last.queryParameters['sessionId'], 'session-9');
  });
}
