import 'dart:async';

import 'package:campuscore_app/features/hostel/hostel_models.dart';
import 'package:campuscore_app/features/hostel/hostel_repository.dart';
import 'package:campuscore_app/features/hostel/hostel_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _roomId = '11111111-1111-4111-8111-111111111111';
const String _residentId = '22222222-2222-4222-8222-222222222222';
const String _leaveId = '33333333-3333-4333-8333-333333333333';
const String _visitorId = '44444444-4444-4444-8444-444444444444';

class _Call {
  const _Call(this.kind, this.payload);
  final String kind;
  final Map<String, Object?> payload;
}

class _FakeSource implements HostelDataSource {
  _FakeSource(this.overview);

  Map<String, Object?> overview;
  bool offline = false;
  bool loadOffline = false;
  String? failKind;
  String failCode = 'self_approval';
  String failMessage =
      'A guardian other than the requester must approve the leave pass.';
  final List<_Call> attempts = <_Call>[];
  final List<_Call> accepted = <_Call>[];

  @override
  Future<HostelOverview> loadOverview() async {
    if (offline || loadOffline) {
      throw const HostelRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    return HostelOverview.fromJson(overview);
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async {
    attempts.add(_Call(kind, payload));
    if (offline) {
      throw const HostelRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    if (failKind == kind) {
      throw HostelRepositoryException(failCode, failMessage);
    }
    accepted.add(_Call(kind, payload));
    if (kind == 'pass_request' && payload['type'] == 'visitor') {
      return <String, Object?>{'id': _visitorId, 'code': '654321'};
    }
    return <String, Object?>{'ok': true};
  }
}

class _PendingSource implements HostelDataSource {
  final Completer<HostelOverview> _pending = Completer<HostelOverview>();

  @override
  Future<HostelOverview> loadOverview() => _pending.future;

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => <String, Object?>{'ok': true};
}

Map<String, Object?> _overview({bool empty = false}) => <String, Object?>{
  'generatedAt': '2027-05-12T21:30:00Z',
  'rooms': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': _roomId,
            'name': 'Iqbal Hall',
            'capacity': 2,
            'warden': 'Mr Tariq',
            'wing': 'East',
            'active': true,
            'createdAt': '2027-05-01T08:00:00Z',
            'updatedAt': '2027-05-01T08:00:00Z',
          },
        ],
  'residents': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': _residentId,
            'studentId': 'student-1',
            'studentReference': 'CC-001',
            'roomId': _roomId,
            'bedCode': 'A',
            'guardianRef': 'guardian-1',
            'status': 'active',
            'allocatedAt': '2027-05-02T08:00:00Z',
            'history': <Object?>[
              <String, Object?>{
                'id': 'h1',
                'action': 'allocated',
                'actor': 'warden-1',
                'roomId': _roomId,
                'bedCode': 'A',
                'detail': '',
                'at': '2027-05-02T08:00:00Z',
              },
            ],
          },
        ],
  'rollCalls': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'roll-1',
            'rollDate': '2027-05-12',
            'session': 'night',
            'residentId': _residentId,
            'studentReference': 'CC-001',
            'roomId': _roomId,
            'bedCode': 'A',
            'status': 'absent',
            'note': 'Bed empty',
            'lightsOutAt': '22:00',
            'notes': '',
            'takenBy': 'warden-1',
            'takenAt': '2027-05-12T21:30:00Z',
          },
        ],
  'alerts': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'alert-1',
            'rollCallId': 'roll-1',
            'residentId': _residentId,
            'studentReference': 'CC-001',
            'guardianRef': 'guardian-1',
            'message': 'Night roll call marked this resident absent. Contact the guardian.',
            'status': 'queued',
            'createdAt': '2027-05-12T21:30:00Z',
          },
        ],
  'passes': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': _leaveId,
            'type': 'leave',
            'residentId': _residentId,
            'studentReference': 'CC-001',
            'fromDate': '2027-05-14',
            'toDate': '2027-05-16',
            'reason': 'Weekend at home',
            'status': 'pending_guardian',
            'requestedBy': 'warden-1',
            'requestedAt': '2027-05-12T10:00:00Z',
            'guardianApproved': false,
            'lateReturn': false,
          },
          <String, Object?>{
            'id': _visitorId,
            'type': 'visitor',
            'residentId': _residentId,
            'studentReference': 'CC-001',
            'fromDate': '2027-05-13',
            'toDate': '2027-05-13',
            'visitorName': 'Mr Ahmed',
            'purpose': 'Family visit',
            'status': 'pending',
            'requestedBy': 'warden-1',
            'requestedAt': '2027-05-12T10:00:00Z',
            'guardianApproved': false,
            'lateReturn': false,
          },
        ],
  'movements': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'move-1',
            'branchId': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            'kind': 'bed_allocation',
            'residentId': _residentId,
            'studentReference': 'CC-001',
            'roomId': _roomId,
            'bedCode': 'A',
            'detail': '',
            'actor': 'warden-1',
            'at': '2027-05-02T08:00:00Z',
          },
        ],
  'auditCount': empty ? 0 : 5,
  'empty': empty,
};

Widget _app(Widget home, {bool urdu = false}) => MaterialApp(
  locale: Locale(urdu ? 'ur' : 'en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: appLocalizationsDelegates,
  home: Scaffold(body: home),
);

Future<void> _pump(
  WidgetTester tester,
  HostelRepository repository, {
  bool canWrite = true,
  bool canApprove = false,
  bool canRead = true,
  bool urdu = false,
  Size size = const Size(1500, 3600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _app(
      HostelScreen(
        repository: repository,
        canRead: canRead,
        canWrite: canWrite,
        canApprove: canApprove,
      ),
      urdu: urdu,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'shows loading, then rooms, residents, roll call, alerts, passes and movements',
    (tester) async {
      final source = _FakeSource(_overview());
      await _pump(tester, HostelRepository(source: source));
      expect(find.byKey(const Key('hostel-title')), findsOneWidget);
      expect(find.byKey(const Key('hostel-room-$_roomId')), findsOneWidget);
      expect(find.textContaining('Occupied 1 of 2'), findsOneWidget);
      expect(
        find.byKey(const Key('hostel-resident-$_residentId')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('hostel-roll-roll-1')), findsOneWidget);
      expect(find.byKey(const Key('hostel-alert-alert-1')), findsOneWidget);
      expect(find.byKey(const Key('hostel-pass-$_leaveId')), findsOneWidget);
      expect(find.byKey(const Key('hostel-pass-$_visitorId')), findsOneWidget);
      expect(find.byKey(const Key('hostel-move-move-1')), findsOneWidget);
      expect(find.byKey(const Key('hostel-roll-save')), findsOneWidget);
      expect(find.byKey(const Key('hostel-room-save')), findsOneWidget);
    },
  );

  testWidgets('shows a progress indicator while the overview loads', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        HostelScreen(repository: HostelRepository(source: _PendingSource())),
      ),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('shows the empty state when there are no hostel records', (
    tester,
  ) async {
    final source = _FakeSource(_overview(empty: true));
    await _pump(tester, HostelRepository(source: source));
    expect(find.byKey(const Key('hostel-empty')), findsOneWidget);
    expect(find.byKey(const Key('hostel-no-rooms')), findsOneWidget);
  });

  testWidgets('shows error with retry and recovers', (tester) async {
    final source = _FakeSource(_overview())..loadOffline = true;
    await _pump(tester, HostelRepository(source: source));
    expect(find.byKey(const Key('hostel-error')), findsOneWidget);
    source.loadOffline = false;
    await tester.tap(find.byKey(const Key('hostel-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('hostel-error')), findsNothing);
    expect(find.byKey(const Key('hostel-room-$_roomId')), findsOneWidget);
  });

  testWidgets('shows permission denied when the role cannot read', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(tester, HostelRepository(source: source), canRead: false);
    expect(find.byKey(const Key('hostel-denied')), findsOneWidget);
    expect(source.attempts, isEmpty);
  });

  testWidgets('read-only role sees the banner with no forms and no actions', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(
      tester,
      HostelRepository(source: source),
      canWrite: false,
      canApprove: false,
    );
    expect(find.byKey(const Key('hostel-read-only')), findsOneWidget);
    expect(find.byKey(const Key('hostel-room-save')), findsNothing);
    expect(find.byKey(const Key('hostel-resident-save')), findsNothing);
    expect(find.byKey(const Key('hostel-roll-save')), findsNothing);
    expect(find.byKey(const Key('hostel-pass-save')), findsNothing);
    expect(
      find.byKey(const Key('hostel-pass-approve-$_leaveId')),
      findsNothing,
    );
    expect(
      find.byKey(const Key('hostel-pass-action-$_visitorId')),
      findsNothing,
    );
  });

  testWidgets('shows the saved snapshot when offline after a good load', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    final repo = HostelRepository(source: source);
    await repo.loadOverview();
    source.offline = true;
    await _pump(tester, repo);
    expect(find.byKey(const Key('hostel-cached')), findsOneWidget);
    expect(find.byKey(const Key('hostel-room-$_roomId')), findsOneWidget);
  });

  testWidgets('guardian approves a pending leave pass without write access', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    final repo = HostelRepository(source: source);
    await _pump(tester, repo, canWrite: false, canApprove: true);
    expect(find.byKey(const Key('hostel-room-save')), findsNothing);
    await tester.tap(find.byKey(const Key('hostel-pass-approve-$_leaveId')));
    await tester.pumpAndSettle();
    expect(source.accepted.single.kind, 'pass_approve');
    expect(source.accepted.single.payload['passId'], _leaveId);
    expect(find.byKey(const Key('hostel-notice')), findsOneWidget);
  });

  testWidgets(
    'shows a conflict banner for a rule failure and an action error for permission denial',
    (tester) async {
      final source = _FakeSource(_overview())..failKind = 'pass_approve';
      await _pump(
        tester,
        HostelRepository(source: source),
        canWrite: false,
        canApprove: true,
      );
      await tester.tap(find.byKey(const Key('hostel-pass-approve-$_leaveId')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hostel-conflict')), findsOneWidget);
      expect(find.byKey(const Key('hostel-action-error')), findsNothing);
      expect(find.textContaining('requester'), findsOneWidget);

      source
        ..failKind = 'room_save'
        ..failCode = 'permission_denied'
        ..failMessage = 'You do not have permission for this action.';
      await _pump(tester, HostelRepository(source: source), canWrite: true);
      await tester.enterText(
        find.byKey(const Key('hostel-room-name')),
        'New Hall',
      );
      await tester.enterText(
        find.byKey(const Key('hostel-room-capacity')),
        '2',
      );
      await tester.enterText(
        find.byKey(const Key('hostel-room-warden')),
        'Mr Tariq',
      );
      await tester.tap(find.byKey(const Key('hostel-room-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('hostel-action-error')), findsOneWidget);
      expect(find.byKey(const Key('hostel-conflict')), findsNothing);
    },
  );

  testWidgets(
    'queues a T1 change offline and replays it with the same operation id',
    (tester) async {
      final store = MemoryHostelOutboxStore();
      final source = _FakeSource(_overview());
      final repo = HostelRepository(source: source, outbox: store);
      await _pump(tester, repo);
      await tester.enterText(
        find.byKey(const Key('hostel-room-name')),
        'Liaquat Hall',
      );
      await tester.enterText(
        find.byKey(const Key('hostel-room-capacity')),
        '2',
      );
      await tester.enterText(
        find.byKey(const Key('hostel-room-warden')),
        'Mr Tariq',
      );
      source.offline = true;
      await tester.tap(find.byKey(const Key('hostel-room-save')));
      await tester.pumpAndSettle();
      expect(repo.queuedCount, 1);
      expect(find.byKey(const Key('hostel-queued')), findsOneWidget);
      expect(find.byKey(const Key('hostel-notice')), findsOneWidget);
      final queuedId = '${(store.read()['entries'] as List).first['opId']}';
      expect(queuedId, isNotEmpty);

      source.offline = false;
      await tester.tap(find.byKey(const Key('hostel-flush')));
      await tester.pumpAndSettle();
      expect(repo.queuedCount, 0);
      expect(source.accepted.single.kind, 'room_save');
      expect(source.accepted.single.payload['operationId'], queuedId);
      expect(source.accepted.single.payload['name'], 'Liaquat Hall');
    },
  );

  testWidgets(
    'records a visitor OTP check-in and shows the pass code once on request',
    (tester) async {
      final source = _FakeSource(_overview());
      await _pump(tester, HostelRepository(source: source));
      await tester.enterText(
        find.byKey(const Key('hostel-pass-code-$_visitorId')),
        '123456',
      );
      await tester.tap(find.byKey(const Key('hostel-pass-action-$_visitorId')));
      await tester.pumpAndSettle();
      expect(source.accepted.last.kind, 'visitor_checkin');
      expect(source.accepted.last.payload['passId'], _visitorId);
      expect(source.accepted.last.payload['code'], '123456');

      await tester.enterText(
        find.byKey(const Key('hostel-pass-type')),
        'visitor',
      );
      await tester.enterText(
        find.byKey(const Key('hostel-pass-resident')),
        _residentId,
      );
      await tester.enterText(
        find.byKey(const Key('hostel-pass-visitor-name')),
        'Ms Fatima',
      );
      await tester.enterText(
        find.byKey(const Key('hostel-pass-purpose')),
        'Parent meeting',
      );
      await tester.ensureVisible(find.byKey(const Key('hostel-pass-save')));
      await tester.tap(find.byKey(const Key('hostel-pass-save')));
      await tester.pumpAndSettle();
      expect(source.accepted.last.kind, 'pass_request');
      expect(find.textContaining('654321'), findsOneWidget);
    },
  );

  testWidgets(
    'renders Urdu strings with right-to-left layout and no overflow',
    (tester) async {
      final source = _FakeSource(_overview());
      await _pump(tester, HostelRepository(source: source), urdu: true);
      expect(find.text('ہاسٹل اور بورڈنگ'), findsOneWidget);
      expect(find.textContaining('Iqbal Hall'), findsWidgets);
      expect(find.textContaining('بھرے'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow Urdu layout stacks fields without overflow', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(
      tester,
      HostelRepository(source: source),
      urdu: true,
      size: const Size(390, 844),
    );
    expect(find.byKey(const Key('hostel-title')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('hostel-room-save')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test(
    'repository conflict drops only the failing offline entry and throws',
    () async {
      final source = _FakeSource(_overview(empty: true));
      final store = MemoryHostelOutboxStore();
      final repo = HostelRepository(source: source, outbox: store);
      source.offline = true;
      final queued = await repo.saveRoom(
        operationId: 'op-1',
        name: 'Hall',
        capacity: 2,
        warden: 'Mr Tariq',
      );
      expect(queued.queued, isTrue);
      expect(repo.queuedCount, 1);
      source.offline = false;
      source
        ..failKind = 'room_save'
        ..failCode = 'duplicate_room'
        ..failMessage = 'Another hostel room already uses this name.';
      await expectLater(
        repo.flushQueued(),
        throwsA(isA<HostelRepositoryException>()),
      );
      expect(repo.queuedCount, 0);
    },
  );

  test('repository refuses a reused operation id with different data', () async {
    final source = _FakeSource(_overview(empty: true));
    final repo = HostelRepository(source: source);
    source.offline = true;
    await repo.saveRoom(
      operationId: 'op-same',
      name: 'Hall',
      capacity: 2,
      warden: 'Mr Tariq',
    );
    source.offline = false;
    await expectLater(
      repo.saveRoom(
        operationId: 'op-same',
        name: 'Other Hall',
        capacity: 2,
        warden: 'Mr Tariq',
      ),
      throwsA(
        isA<HostelRepositoryException>().having(
          (e) => e.code,
          'code',
          'operation_conflict',
        ),
      ),
    );
    expect(repo.queuedCount, 1);
    final result = await repo.saveRoom(
      operationId: 'op-same',
      name: 'Hall',
      capacity: 2,
      warden: 'Mr Tariq',
    );
    expect(result.queued, isFalse);
    expect(source.accepted.single.payload['name'], 'Hall');
    expect(repo.queuedCount, 0);
  });

  test('repository loads the cached snapshot offline and keeps permission errors out of conflicts', () async {
    final source = _FakeSource(_overview());
    final repo = HostelRepository(source: source);
    expect(repo.servedFromCache, isFalse);
    await repo.loadOverview();
    source.offline = true;
    final cached = await repo.loadOverview();
    expect(repo.servedFromCache, isTrue);
    expect(cached.rooms.single.name, 'Iqbal Hall');
    expect(cached.residents.single.history.length, 1);
    expect(cached.passes.first.status, 'pending_guardian');
    const conflict = HostelRepositoryException('self_approval', 'no');
    const permission = HostelRepositoryException('permission_denied', 'no');
    expect(conflict.isRuleConflict, isTrue);
    expect(permission.isRuleConflict, isFalse);
  });
}
