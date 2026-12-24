import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/students/student_360_screen.dart';
import 'package:campuscore_app/features/students/student_models.dart';
import 'package:campuscore_app/features/students/student_repository.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

StudentRecord _student() => const StudentRecord(
      id: 'student-1',
      admissionNumber: 'adm-1',
      legalName: 'Legal Learner',
      callName: 'Call Learner',
      urduName: 'اردو نام',
      academicYear: '2026-2027',
      classLabel: 'Grade 5',
      sectionLabel: 'A',
      rollNumber: '12',
      profileRevision: 2,
      guardians: [
        Guardian(
          id: 'guardian-1',
          displayName: 'Guardian One',
          phoneE164: '+923001234567',
          relationship: 'mother',
          isPrimary: true,
          rights: GuardianRights(
            fees: true,
            results: true,
            pickup: true,
            emergencyCall: true,
            custody: true,
            consent: true,
          ),
        ),
      ],
    );

class _FakeStudentRepository implements StudentRepository {
  _FakeStudentRepository(this.student, {this.conflictOnRequest = false});

  StudentRecord student;
  final bool conflictOnRequest;
  final List<IdentityChangeRequest> reviews = <IdentityChangeRequest>[];
  final List<String> decisions = <String>[];

  @override
  Future<List<StudentRecord>> listStudents(String query) async => [student];

  @override
  Future<StudentRecord> loadStudent(String studentId) async => student;

  @override
  Future<List<IdentityChangeRequest>> listIdentityChanges(String studentId) async =>
      List<IdentityChangeRequest>.of(reviews);

  @override
  Future<IdentityChangeRequest> requestIdentityChange({
    required String studentId,
    required int baseRevision,
    required String reason,
    String? legalName,
    String? callName,
    String? urduName,
  }) async {
    if (conflictOnRequest) {
      throw const StudentConflictException(
        'Another device already requested a change. Refresh before you try again.',
        pendingRequestId: 'identity/student-1/existing',
      );
    }
    final review = IdentityChangeRequest(
      id: 'identity/student-1/${reviews.length + 1}',
      studentId: studentId,
      baseRevision: baseRevision,
      reason: reason,
      requestedBy: 'registrar-1',
      requestedAt: DateTime.utc(2026, 12, 15, 9),
      proposedLegalName: legalName,
      proposedCallName: callName,
      proposedUrduName: urduName,
    );
    reviews.add(review);
    return review;
  }

  @override
  Future<IdentityChangeRequest> decideIdentityChange({
    required String studentId,
    required String requestId,
    required bool approve,
    required String reason,
  }) async {
    decisions.add('$requestId:$approve:$reason');
    final review = reviews.firstWhere((item) => item.id == requestId);
    final updated = IdentityChangeRequest(
      id: review.id,
      studentId: review.studentId,
      baseRevision: review.baseRevision,
      reason: review.reason,
      requestedBy: review.requestedBy,
      requestedAt: review.requestedAt,
      proposedLegalName: review.proposedLegalName,
      proposedCallName: review.proposedCallName,
      proposedUrduName: review.proposedUrduName,
      state: approve ? IdentityChangeState.approved : IdentityChangeState.rejected,
      decidedBy: 'principal-1',
      decisionReason: reason,
      decidedAt: DateTime.utc(2026, 12, 15, 10),
    );
    reviews[reviews.indexOf(review)] = updated;
    return updated;
  }
}

Widget _wrap(Widget child) => MaterialApp(
      theme: CampusCoreTheme.light(),
      home: Scaffold(body: child),
    );

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<_FakeStudentRepository> _pump(
  WidgetTester tester, {
  bool conflictOnRequest = false,
}) async {
  _tallWindow(tester);
  final repository = _FakeStudentRepository(_student(), conflictOnRequest: conflictOnRequest);
  await tester.pumpWidget(_wrap(Student360Screen(
    repository: repository,
    studentId: 'student-1',
    actorId: 'registrar-1',
    canWrite: true,
  )));
  await tester.pumpAndSettle();
  return repository;
}

void main() {
  testWidgets('display rule changes the preview and never the stored legal name', (tester) async {
    await _pump(tester);

    expect(
      tester.widget<Text>(find.byKey(const Key('student-legal-name'))).data,
      'Legal Learner',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('student-display-name'))).data,
      'Legal Learner',
    );

    await tester.tap(find.byKey(const Key('student-display-call')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('student-display-name'))).data,
      'Call Learner',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('student-legal-name'))).data,
      'Legal Learner',
    );

    await tester.tap(find.byKey(const Key('student-display-urdu')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('student-display-name'))).data,
      'اردو نام',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('student-legal-name'))).data,
      'Legal Learner',
    );
  });

  testWidgets('shows class, section, roll and guardian rights flags', (tester) async {
    await _pump(tester);

    expect(
      tester.widget<Text>(find.byKey(const Key('student-placement'))).data,
      contains('Grade 5'),
    );
    expect(find.byKey(const Key('student-guardian-guardian-1')), findsOneWidget);
    expect(
      tester.widget<Chip>(find.byKey(const Key('guardian-right-pickup-guardian-1'))).label,
      isA<Text>().having((text) => text.data, 'label', 'Pickup: yes'),
    );
    expect(
      tester.widget<Chip>(find.byKey(const Key('guardian-right-medical-guardian-1'))).label,
      isA<Text>().having((text) => text.data, 'label', 'Medical: no'),
    );
  });

  testWidgets('a two-device identity conflict is shown and adds no review', (tester) async {
    final repository = await _pump(tester, conflictOnRequest: true);

    await tester.tap(find.byKey(const Key('student-request-change')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('student-change-call')), 'Second Device Name');
    await tester.enterText(find.byKey(const Key('student-change-reason')), 'preferred name');
    await tester.tap(find.byKey(const Key('student-change-confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('student-conflict')), findsOneWidget);
    expect(
      find.text('Another device already requested a change. Refresh before you try again.'),
      findsOneWidget,
    );
    expect(repository.reviews, isEmpty);
    expect(
      tester.widget<Text>(find.byKey(const Key('student-call-name'))).data,
      'Call Learner',
    );
    await tester.tap(find.byKey(const Key('student-conflict-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('student-conflict')), findsNothing);
    expect(find.byKey(const Key('student-call-name')), findsOneWidget);
  });

  testWidgets('a read-only role sees the record but no write or decision controls', (tester) async {
    _tallWindow(tester);
    final repository = _FakeStudentRepository(_student());
    repository.reviews.add(IdentityChangeRequest(
      id: 'review-1',
      studentId: 'student-1',
      baseRevision: 2,
      reason: 'preferred name',
      requestedBy: 'registrar-1',
      requestedAt: DateTime.utc(2026, 12, 15, 9),
      proposedCallName: 'Preferred',
    ));
    await tester.pumpWidget(_wrap(Student360Screen(
      repository: repository,
      studentId: 'student-1',
      actorId: 'teacher-1',
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('student-read-only')), findsOneWidget);
    expect(find.byKey(const Key('student-request-change')), findsNothing);
    expect(find.byKey(const Key('student-review-approve-review-1')), findsNothing);
    expect(find.byKey(const Key('student-review-reject-review-1')), findsNothing);
    expect(find.byKey(const Key('student-review-no-action-review-1')), findsOneWidget);
  });

  testWidgets('a requester sees only the waiting message on their own pending review', (tester) async {
    _tallWindow(tester);
    final repository = _FakeStudentRepository(_student());
    repository.reviews.add(IdentityChangeRequest(
      id: 'review-1',
      studentId: 'student-1',
      baseRevision: 2,
      reason: 'preferred name',
      requestedBy: 'registrar-1',
      requestedAt: DateTime.utc(2026, 12, 15, 9),
      proposedCallName: 'Preferred',
    ));
    await tester.pumpWidget(_wrap(Student360Screen(
      repository: repository,
      studentId: 'student-1',
      actorId: 'registrar-1',
      canWrite: true,
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('student-review-waiting-review-1')), findsOneWidget);
    expect(find.byKey(const Key('student-review-no-action-review-1')), findsNothing);
    expect(find.byKey(const Key('student-review-approve-review-1')), findsNothing);
    expect(find.byKey(const Key('student-review-reject-review-1')), findsNothing);
  });

  testWidgets('a writer with no actor id cannot approve an identity review', (tester) async {
    _tallWindow(tester);
    final repository = _FakeStudentRepository(_student());
    repository.reviews.add(IdentityChangeRequest(
      id: 'review-1',
      studentId: 'student-1',
      baseRevision: 2,
      reason: 'preferred name',
      requestedBy: 'registrar-1',
      requestedAt: DateTime.utc(2026, 12, 15, 9),
      proposedCallName: 'Preferred',
    ));
    await tester.pumpWidget(_wrap(Student360Screen(
      repository: repository,
      studentId: 'student-1',
      actorId: '',
      canWrite: true,
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('student-review-approve-review-1')), findsNothing);
    expect(find.byKey(const Key('student-review-no-action-review-1')), findsOneWidget);
  });

  testWidgets('a change without a reason is refused before the review request', (tester) async {
    final repository = await _pump(tester);
    await tester.tap(find.byKey(const Key('student-request-change')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('student-change-call')), 'New Call');
    await tester.tap(find.byKey(const Key('student-change-confirm')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('student-change-error')), findsOneWidget);
    expect(repository.reviews, isEmpty);
  });

  testWidgets('the /students route lists records and opens Student 360', (tester) async {
    _tallWindow(tester);
    final repository = _FakeStudentRepository(_student());
    await tester.pumpWidget(CampusCoreApp(
      initialLocation: '/students',
      roles: const {TenantRole.registrar},
      actorId: 'registrar-1',
      studentRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('student-directory-student-1')), findsOneWidget);
    await tester.tap(find.byKey(const Key('student-directory-student-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('student-legal-name')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('student-legal-name'))).data,
      'Legal Learner',
    );
  });

  test('HTTP repository maps the student, reviews and conflict', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    String? auth;
    final requests = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      requests.add('${request.method} ${request.uri.path}?${request.uri.query}');
      auth = request.headers.value(HttpHeaders.authorizationHeader);
      final text = await utf8.decoder.bind(request).join();
      final body = text.trim().isEmpty
          ? <String, Object?>{}
          : Map<String, Object?>.from(jsonDecode(text) as Map);
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/v1/students' && request.method == 'GET') {
        request.response.write(jsonEncode({
          'items': [_studentJson()],
        }));
      } else if (request.uri.path == '/v1/students/student-1' && request.method == 'GET') {
        request.response.write(jsonEncode(_studentJson()));
      } else if (request.uri.path.endsWith('/identity-changes') && request.method == 'POST') {
        if (body['reason'] == 'conflict') {
          request.response.statusCode = HttpStatus.conflict;
          request.response.write(jsonEncode({
            'code': 'identity_conflict',
            'detail': 'An identity change is already waiting for review.',
            'pendingRequestId': 'identity/student-1/existing',
          }));
        } else {
          request.response.statusCode = HttpStatus.created;
          request.response.write(jsonEncode({
            'id': 'identity/student-1/1',
            'studentId': 'student-1',
            'baseRevision': 2,
            'callName': body['callName'],
            'reason': body['reason'],
            'requestedBy': 'registrar-1',
            'requestedAt': '2026-12-15T09:00:00Z',
            'state': 'pending',
          }));
        }
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    final repository = HttpStudentRepository(
      baseUrl: Uri.parse('http://${server.address.address}:${server.port}'),
      branchId: 'branch-1',
      token: () => 'token-1',
    );

    final list = await repository.listStudents('Legal');
    expect(list, hasLength(1));
    expect(list.single.legalName, 'Legal Learner');
    expect(list.single.urduName, 'اردو نام');
    expect(list.single.guardians.single.rights.consent, isTrue);

    final loaded = await repository.loadStudent('student-1');
    expect(loaded.profileRevision, 2);
    expect(loaded.classLabel, 'Grade 5');

    final requested = await repository.requestIdentityChange(
      studentId: 'student-1',
      baseRevision: 2,
      callName: 'Preferred',
      reason: 'preferred name',
    );
    expect(requested.proposedCallName, 'Preferred');
    expect(requested.isPending, isTrue);

    await expectLater(
      repository.requestIdentityChange(
        studentId: 'student-1',
        baseRevision: 2,
        legalName: 'Other',
        reason: 'conflict',
      ),
      throwsA(isA<StudentConflictException>().having(
        (error) => error.pendingRequestId,
        'pendingRequestId',
        'identity/student-1/existing',
      )),
    );
    expect(auth, 'Bearer token-1');
    expect(requests.first, contains('branchId=branch-1'));
    expect(requests.first, contains('query=Legal'));
  });
}

Map<String, Object?> _studentJson() => {
      'id': 'student-1',
      'admissionNumber': 'adm-1',
      'legalName': 'Legal Learner',
      'callName': 'Call Learner',
      'urduName': 'اردو نام',
      'academicYear': '2026-2027',
      'classLabel': 'Grade 5',
      'sectionLabel': 'A',
      'rollNumber': '12',
      'status': 'active',
      'profileRevision': 2,
      'guardians': [
        {
          'id': 'guardian-1',
          'displayName': 'Guardian One',
          'phoneE164': '+923001234567',
          'relationship': 'mother',
          'isPrimary': true,
          'rights': {
            'fees': true,
            'results': true,
            'pickup': true,
            'emergencyCall': true,
            'custody': true,
            'medical': false,
            'consent': true,
          },
        },
      ],
    };
