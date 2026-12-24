import 'package:campuscore_app/features/library/library_models.dart';
import 'package:campuscore_app/features/library/library_repository.dart';
import 'package:campuscore_app/features/library/library_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeLibrarySource implements LibraryDataSource {
  bool offline = false;
  Object? failWith;
  LibraryOverview overview = const LibraryOverview(
    books: <LibraryBook>[
      LibraryBook(id: 'b-1', title: 'Urdu Reader 5', author: 'Board', qrCode: 'BK-001', totalCopies: 2, availableQty: 1),
    ],
    loans: <LibraryLoan>[
      LibraryLoan(id: 'l-1', bookId: 'b-1', studentId: 's-1', guardianId: 'g-1', issuedAt: '2027-03-01T08:00:00Z', dueAt: '2027-03-15T08:00:00Z'),
    ],
    policy: LibraryPolicy(loanDays: 14, graceDays: 2, finePerDayPaisa: 5000, maxFinePaisa: 15000),
    visits: <LibraryVisit>[
      LibraryVisit(id: 'v-1', passCode: 'PASS42', visitorName: 'Ayesha Khan', hostName: 'Principal', purpose: 'PTM', studentId: 's-1', guardianAuthorized: true, status: 'pre_registered'),
    ],
    blocklist: <LibraryBlocklistEntry>[LibraryBlocklistEntry(id: 'bl-1', name: 'Blocked Person', reason: 'Unsafe')],
    auditCount: 2,
  );

  final List<String> calls = <String>[];
  final List<String> operationIds = <String>[];
  final List<Map<String, Object?>> payloads = <Map<String, Object?>>[];
  int loadCalls = 0;

  Future<T> _guard<T>(T Function() result) async {
    if (offline) throw const LibraryRepositoryException('offline', 'This device cannot reach the server.');
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<LibraryOverview> loadOverview() async {
    loadCalls++;
    return _guard(() => overview);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) => _guard(() {
        calls.add(kind);
        operationIds.add('${payload['operationId'] ?? ''}');
        payloads.add(Map<String, Object?>.from(payload));
        switch (kind) {
          case 'book_add':
            return <String, Object?>{'id': 'b-new', 'title': payload['title'], 'author': payload['author'], 'qrCode': payload['qrCode'], 'totalCopies': payload['totalCopies'], 'availableQty': payload['totalCopies']};
          case 'policy_set':
            return <String, Object?>{
              'loanDays': payload['loanDays'], 'graceDays': payload['graceDays'],
              'finePerDayPaisa': payload['finePerDayPaisa'], 'maxFinePaisa': payload['maxFinePaisa'],
              'updatedAt': '2027-03-02T08:00:00Z',
            };
          case 'book_issue':
            return <String, Object?>{'id': 'l-new', 'bookId': 'b-1', 'studentId': payload['studentId'], 'guardianId': payload['guardianId'], 'issuedAt': '2027-03-02T08:00:00Z', 'dueAt': '2027-03-16T08:00:00Z'};
          case 'loan_return':
            return <String, Object?>{'id': payload['loanId'], 'bookId': 'b-1', 'studentId': 's-1', 'guardianId': 'g-1', 'issuedAt': '2027-03-01T08:00:00Z', 'dueAt': '2027-03-15T08:00:00Z', 'returnedAt': '2027-03-02T08:00:00Z'};
          case 'overdue_run':
            return <String, Object?>{'reminders': 1, 'fines': 0};
          case 'visitor_preregister':
            return <String, Object?>{'id': 'v-new', 'passCode': 'PASS99', 'visitorName': payload['visitorName'], 'visitorContact': payload['visitorContact'] ?? '', 'hostName': payload['hostName'], 'purpose': payload['purpose'], 'guardianAuthorized': payload['guardianAuthorized'] == true, 'idChecked': false, 'status': 'pre_registered', 'createdAt': '2027-03-02T08:00:00Z'};
          case 'visitor_checkin':
            return <String, Object?>{'id': payload['visitId'], 'passCode': payload['passCode'], 'visitorName': 'Ayesha Khan', 'hostName': 'Principal', 'purpose': 'PTM', 'guardianAuthorized': true, 'idChecked': payload['idChecked'] == true, 'status': 'checked_in', 'createdAt': '2027-03-02T08:00:00Z', 'checkedInAt': '2027-03-02T09:00:00Z'};
          case 'visitor_checkout':
            return <String, Object?>{'id': payload['visitId'], 'passCode': 'PASS42', 'visitorName': 'Ayesha Khan', 'hostName': 'Principal', 'purpose': 'PTM', 'guardianAuthorized': true, 'idChecked': true, 'status': 'checked_out', 'createdAt': '2027-03-02T08:00:00Z', 'checkedInAt': '2027-03-02T09:00:00Z', 'checkedOutAt': '2027-03-02T10:00:00Z'};
          case 'blocklist_add':
            return <String, Object?>{'id': 'bl-new', 'name': payload['name'], 'contact': payload['contact'] ?? '', 'reason': payload['reason'], 'createdAt': '2027-03-02T08:00:00Z'};
          default:
            return <String, Object?>{'id': 'new-id'};
        }
      });
}

Future<void> _pump(
  WidgetTester tester,
  LibraryRepository repository, {
  bool canWrite = true,
  bool canVisitors = true,
  bool canVisitorWrite = true,
  bool urdu = false,
}) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: LibraryScreen(
        key: UniqueKey(),
        repository: repository,
        canWrite: canWrite,
        canVisitors: canVisitors,
        canVisitorWrite: canVisitorWrite,
        forceUrdu: urdu,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  group('LibraryRepository outbox', () {
    test('queues an offline issue under one operation id and replays the same id', () async {
      final source = FakeLibrarySource()..offline = true;
      final repository = LibraryRepository(source: source);

      await expectLater(
        repository.issueBook(operationId: 'op-issue-1', qrCode: 'BK-001', studentId: 's-1', guardianId: 'g-1'),
        throwsA(isA<LibraryRepositoryException>()),
      );
      expect(repository.pending().pendingCount, 1);
      expect(repository.pending().items.single.payload['qrCode'], 'BK-001');

      source.offline = false;
      final result = await repository.flush();
      expect(result.sent, 1);
      expect(result.pending, 0);
      expect(repository.pending().pendingCount, 0);
      expect(source.operationIds, <String>['op-issue-1']);
      expect(source.calls, <String>['book_issue']);
    });

    test('keeps a rule conflict out of the queue and reports it on flush', () async {
      final source = FakeLibrarySource()
        ..offline = true;
      final repository = LibraryRepository(source: source);
      await expectLater(
        repository.checkInVisitor(visitId: 'v-1', operationId: 'op-ci-1', passCode: 'WRONG', idChecked: true),
        throwsA(isA<LibraryRepositoryException>()),
      );
      expect(repository.pending().pendingCount, 1);
      source.offline = false;
      source.failWith = const LibraryRepositoryException('invalid_pass_code', 'The QR pass code does not match this visit.');
      final result = await repository.flush();
      expect(result.sent, 0);
      expect(result.pending, 0);
      expect(result.hasConflict, isTrue);
      expect(result.lastErrorCode, 'invalid_pass_code');
    });

    test('a queued payload cannot be reused with a different payload for the same operation id', () async {
      final source = FakeLibrarySource()..offline = true;
      final repository = LibraryRepository(source: source);
      await expectLater(
        repository.addBook(operationId: 'op-book-1', title: 'Maths 5', qrCode: 'BK-002', totalCopies: 2),
        throwsA(isA<LibraryRepositoryException>()),
      );
      source.offline = false;
      await expectLater(
        repository.addBook(operationId: 'op-book-1', title: 'Science 5', qrCode: 'BK-003', totalCopies: 2),
        throwsA(predicate((error) => error is LibraryRepositoryException && error.code == 'operation_conflict')),
      );
      await repository.addBook(operationId: 'op-book-1', title: 'Maths 5', qrCode: 'BK-002', totalCopies: 2);
      expect(repository.pending().pendingCount, 0);
      expect(source.calls, <String>['book_add']);
    });

    test('visitor payload keeps the guardian authorization flag and optional ids', () async {
      final source = FakeLibrarySource();
      final repository = LibraryRepository(source: source);
      final visit = await repository.preRegisterVisitor(
        operationId: 'op-vis-1',
        visitorName: 'Ayesha Khan',
        visitorContact: '0300',
        hostName: 'Principal',
        purpose: 'PTM',
        studentId: 's-1',
        guardianId: 'g-1',
        guardianAuthorized: true,
      );
      expect(visit.passCode, 'PASS99');
      expect(visit.guardianAuthorized, isTrue);
      expect(source.payloads.single['guardianAuthorized'], isTrue);
      expect(source.payloads.single['studentId'], 's-1');
      expect(source.payloads.single.containsKey('branchId'), isFalse);
    });
  });

  group('LibraryScreen', () {
    testWidgets('shows catalogue, loans, policy and visitor pass in English', (tester) async {
      final repository = LibraryRepository(source: FakeLibrarySource());
      await _pump(tester, repository);
      expect(find.byKey(const Key('library-title')), findsOneWidget);
      expect(find.text('Urdu Reader 5 · Board'), findsOneWidget);
      expect(find.textContaining('available: 1 / 2'), findsOneWidget);
      expect(find.textContaining('PASS42'), findsOneWidget);
      expect(find.byKey(const Key('library-book-save')), findsOneWidget);
      expect(find.byKey(const Key('library-visitor-save')), findsOneWidget);
    });

    testWidgets('shows Urdu labels in RTL', (tester) async {
      final repository = LibraryRepository(source: FakeLibrarySource());
      await _pump(tester, repository, urdu: true);
      expect(find.text('لائبریری اور زائرین'), findsOneWidget);
      expect(find.byKey(const Key('library-visitor-save')), findsOneWidget);
      final direction = tester.widget<Directionality>(find.ancestor(of: find.byKey(const Key('library-title')), matching: find.byType(Directionality)).first);
      expect(direction.textDirection, TextDirection.rtl);
    });

    testWidgets('read-only hides book and visitor forms but keeps the log', (tester) async {
      final repository = LibraryRepository(source: FakeLibrarySource());
      await _pump(tester, repository, canWrite: false, canVisitorWrite: false);
      expect(find.byKey(const Key('library-read-only')), findsOneWidget);
      expect(find.byKey(const Key('library-book-save')), findsNothing);
      expect(find.byKey(const Key('library-visitor-save')), findsNothing);
      expect(find.byKey(const Key('library-checkin-run')), findsNothing);
      expect(find.textContaining('PASS42'), findsOneWidget);
    });

    testWidgets('a gate officer sees visitor forms only', (tester) async {
      final repository = LibraryRepository(source: FakeLibrarySource());
      await _pump(tester, repository, canWrite: false, canVisitorWrite: true);
      expect(find.byKey(const Key('library-book-save')), findsNothing);
      expect(find.byKey(const Key('library-visitor-save')), findsOneWidget);
      expect(find.byKey(const Key('library-read-only')), findsNothing);
    });

    testWidgets('offline issue queues, shows the pending banner, then syncs with the same operation id', (tester) async {
      final source = FakeLibrarySource();
      final repository = LibraryRepository(source: source);
      await _pump(tester, repository);
      await tester.enterText(find.byKey(const Key('library-issue-qr')), 'BK-001');
      await tester.enterText(find.byKey(const Key('library-issue-student')), 's-1');
      await tester.enterText(find.byKey(const Key('library-issue-guardian')), 'g-1');
      source.offline = true;
      await _tap(tester, 'library-issue-save');

      expect(find.byKey(const Key('library-pending-banner')), findsOneWidget);
      expect(find.text('Sync (1)'), findsOneWidget);
      expect(repository.pending().pendingCount, 1);

      source.offline = false;
      await _tap(tester, 'library-sync');
      expect(repository.pending().pendingCount, 0);
      expect(find.text('Sync (0)'), findsOneWidget);
      expect(source.operationIds.toSet().length, 1);
      expect(source.calls, <String>['book_issue']);
    });

    testWidgets('a blocked visitor shows the conflict banner and keeps no queued item', (tester) async {
      final source = FakeLibrarySource();
      final repository = LibraryRepository(source: source);
      await _pump(tester, repository);
      await tester.enterText(find.byKey(const Key('library-checkin-visit')), 'v-1');
      await tester.enterText(find.byKey(const Key('library-checkin-pass')), 'PASS42');
      await _tap(tester, 'library-checkin-idchecked');
      source.failWith = const LibraryRepositoryException('visitor_blocked', 'This visitor is on the blocklist.');
      await _tap(tester, 'library-checkin-run');

      expect(find.byKey(const Key('library-action-error')), findsOneWidget);
      expect(find.byKey(const Key('library-conflict')), findsOneWidget);
      expect(find.text('This visitor is on the blocklist.'), findsOneWidget);
      expect(repository.pending().pendingCount, 0);
    });

    testWidgets('a student visit requires the guardian authorization flag in the request', (tester) async {
      final source = FakeLibrarySource();
      final repository = LibraryRepository(source: source);
      await _pump(tester, repository);
      await tester.enterText(find.byKey(const Key('library-visitor-name')), 'Ayesha Khan');
      await tester.enterText(find.byKey(const Key('library-visitor-host')), 'Principal');
      await tester.enterText(find.byKey(const Key('library-visitor-purpose')), 'PTM');
      await tester.enterText(find.byKey(const Key('library-visitor-student')), 's-1');
      await _tap(tester, 'library-visitor-authorized');
      await _tap(tester, 'library-visitor-save');
      expect(source.payloads.single['guardianAuthorized'], isTrue);
      expect(source.payloads.single['studentId'], 's-1');
    });
  });
}
