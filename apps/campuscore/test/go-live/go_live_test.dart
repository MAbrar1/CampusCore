import 'dart:async';

import 'package:campuscore_app/features/go-live/go_live_models.dart';
import 'package:campuscore_app/features/go-live/go_live_repository.dart';
import 'package:campuscore_app/features/go-live/go_live_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _varianceId = '11111111-1111-4111-8111-111111111111';
const String _dayId = '22222222-2222-4222-8222-222222222222';

class _Call {
  const _Call(this.kind, this.payload);
  final String kind;
  final Map<String, Object?> payload;
}

class _FakeSource implements GoLiveDataSource {
  _FakeSource(this.overview);

  Map<String, Object?> overview;
  bool offline = false;
  bool loadOffline = false;
  String? failKind;
  String failCode = 'gates_incomplete';
  String failMessage = 'All readiness gates must be green or waived.';
  final List<_Call> attempts = <_Call>[];
  final List<_Call> accepted = <_Call>[];

  @override
  Future<GoLiveOverview> loadOverview() async {
    if (offline || loadOffline) {
      throw const GoLiveRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    return GoLiveOverview.fromJson(overview);
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async {
    attempts.add(_Call(kind, payload));
    if (offline) {
      throw const GoLiveRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    if (failKind == kind) {
      throw GoLiveRepositoryException(failCode, failMessage);
    }
    accepted.add(_Call(kind, payload));
    return <String, Object?>{'ok': true};
  }
}

class _PendingSource implements GoLiveDataSource {
  final Completer<GoLiveOverview> _pending = Completer<GoLiveOverview>();

  @override
  Future<GoLiveOverview> loadOverview() => _pending.future;

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => <String, Object?>{'ok': true};
}

List<Map<String, Object?>> _gates({
  String dataStatus = 'pending',
}) => <Map<String, Object?>>[
  <String, Object?>{
    'key': 'data',
    'title': 'Data',
    'status': dataStatus,
    'owner': dataStatus == 'pending' ? '' : 'Ms Ayesha',
    'evidence': dataStatus == 'green' ? 'Trial balance signed' : '',
    'waiverReason': dataStatus == 'waived' ? 'Board postponed' : '',
  },
  for (final key in <String>['training', 'hardware', 'backups', 'approvals'])
    <String, Object?>{
      'key': key,
      'title': key,
      'status': 'pending',
      'owner': '',
    },
];

Map<String, Object?> _overview({
  bool empty = false,
  bool live = false,
  String dataStatus = 'green',
}) => <String, Object?>{
  'generatedAt': '2027-06-01T09:00:00Z',
  'status': live ? 'live' : 'not_ready',
  'gates': empty ? <Object?>[] : _gates(dataStatus: dataStatus).cast<Object?>(),
  'setupReadiness': empty
      ? <String, Object?>{}
      : <String, Object?>{
          'total': 9,
          'resolved': 7,
          'readinessPercent': 77,
          'complete': false,
          'nextStep': 'attendance',
          'started': true,
          'steps': <Object?>[],
        },
  'signoff': empty
      ? <String, Object?>{}
      : <String, Object?>{
          'ownerName': 'Principal Sara',
          'rollbackPlan': 'Restore the Friday backup and print the register',
          'signedOffBy': 'principal-1',
          'signedOffAt': '2027-06-01T08:30:00Z',
          'note': 'Ready for pilot',
        },
  'cutover': empty
      ? <String, Object?>{}
      : <String, Object?>{
          'live': live,
          'by': live ? 'principal-1' : '',
          'at': live ? '2027-06-01T10:00:00Z' : '',
        },
  'blockers': empty
      ? <Object?>[]
      : live
      ? <Object?>[]
      : <Object?>['gate_training', 'setup_readiness_incomplete:attendance'],
  'parallelDays': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': _dayId,
            'date': '2027-06-01',
            'sourceLabel': 'Paper register',
            'note': 'First day of parallel run',
            'metrics': <Object?>[
              <String, Object?>{
                'key': 'attendance',
                'label': 'Attendance',
                'registerValue': 412,
                'systemValue': 410,
                'difference': -2,
              },
            ],
            'matched': false,
            'varianceCount': 1,
          },
        ],
  'variances': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': _varianceId,
            'dayId': _dayId,
            'date': '2027-06-01',
            'metricKey': 'attendance',
            'metricLabel': 'Attendance',
            'registerValue': 412,
            'systemValue': 410,
            'difference': -2,
            'status': 'open',
          },
        ],
  'openVariances': empty ? 0 : 1,
  'auditCount': empty ? 0 : 4,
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
  GoLiveRepository repository, {
  bool canWrite = true,
  bool canApprove = false,
  bool canRead = true,
  bool urdu = false,
  Size size = const Size(1500, 5000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _app(
      GoLiveScreen(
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

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'shows gates, readiness, sign-off, blockers and parallel-run data',
    (tester) async {
      final source = _FakeSource(_overview());
      await _pump(tester, GoLiveRepository(source: source));
      expect(find.byKey(const Key('golive-title')), findsOneWidget);
      expect(find.byKey(const Key('golive-gate-data')), findsOneWidget);
      expect(
        find.byKey(const Key('golive-setup-percent')),
        findsOneWidget,
      );
      expect(find.textContaining('Setup readiness 77%'), findsOneWidget);
      expect(find.byKey(const Key('golive-setup-next-step')), findsOneWidget);
      expect(find.byKey(const Key('golive-signoff-by')), findsOneWidget);
      expect(find.byKey(const Key('golive-status')), findsOneWidget);
      expect(
        find.byKey(const Key('golive-blocker-gate_training')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('golive-blocker-setup_readiness_incomplete:attendance')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('golive-day-$_dayId')), findsOneWidget);
      expect(
        find.byKey(const Key('golive-variance-$_varianceId')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('golive-gate-save')), findsOneWidget);
      expect(find.byKey(const Key('golive-day-save')), findsOneWidget);
      expect(find.byKey(const Key('golive-cutover-save')), findsNothing);
    },
  );

  testWidgets('shows a progress indicator while the overview loads', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        GoLiveScreen(repository: GoLiveRepository(source: _PendingSource())),
      ),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('shows the empty state when no go-live records exist', (
    tester,
  ) async {
    final source = _FakeSource(_overview(empty: true));
    await _pump(tester, GoLiveRepository(source: source));
    expect(find.byKey(const Key('golive-empty')), findsOneWidget);
    expect(find.byKey(const Key('golive-setup-empty')), findsOneWidget);
    expect(find.byKey(const Key('golive-signoff-none')), findsOneWidget);
    expect(find.byKey(const Key('golive-no-days')), findsOneWidget);
    expect(find.byKey(const Key('golive-no-variances')), findsOneWidget);
  });

  testWidgets('shows error with retry and recovers', (tester) async {
    final source = _FakeSource(_overview())..loadOffline = true;
    await _pump(tester, GoLiveRepository(source: source));
    expect(find.byKey(const Key('golive-error')), findsOneWidget);
    source.loadOffline = false;
    await _tap(tester, const Key('golive-retry'));
    expect(find.byKey(const Key('golive-error')), findsNothing);
    expect(find.byKey(const Key('golive-gate-data')), findsOneWidget);
  });

  testWidgets('shows permission denied when the role cannot read', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(tester, GoLiveRepository(source: source), canRead: false);
    expect(find.byKey(const Key('golive-denied')), findsOneWidget);
    expect(source.attempts, isEmpty);
  });

  testWidgets('read-only role sees the banner with no forms and no actions', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(
      tester,
      GoLiveRepository(source: source),
      canWrite: false,
      canApprove: false,
    );
    expect(find.byKey(const Key('golive-read-only')), findsOneWidget);
    expect(find.byKey(const Key('golive-gate-save')), findsNothing);
    expect(find.byKey(const Key('golive-setup-section')), findsOneWidget);
    expect(find.byKey(const Key('golive-signoff-save')), findsNothing);
    expect(find.byKey(const Key('golive-cutover-save')), findsNothing);
    expect(find.byKey(const Key('golive-day-save')), findsNothing);
    expect(
      find.byKey(const Key('golive-variance-resolve-$_varianceId')),
      findsNothing,
    );
  });

  testWidgets('an approver sees cut-over, sign-off and variance controls', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(
      tester,
      GoLiveRepository(source: source),
      canWrite: false,
      canApprove: true,
    );
    expect(find.byKey(const Key('golive-cutover-save')), findsOneWidget);
    expect(find.byKey(const Key('golive-signoff-save')), findsOneWidget);
    expect(
      find.byKey(const Key('golive-variance-resolve-$_varianceId')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('golive-day-save')), findsNothing);
  });

  testWidgets('shows the saved snapshot when offline after a good load', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    final repo = GoLiveRepository(source: source);
    await repo.loadOverview();
    source.offline = true;
    await _pump(tester, repo);
    expect(find.byKey(const Key('golive-cached')), findsOneWidget);
    expect(find.byKey(const Key('golive-gate-data')), findsOneWidget);
  });

  testWidgets('green gate needs evidence and waiver needs a reason', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(tester, GoLiveRepository(source: source), canApprove: true);
    await tester.enterText(
      find.byKey(const Key('golive-gate-owner')),
      'Ms Ayesha',
    );
    await _tap(tester, const Key('golive-gate-save'));
    expect(find.byKey(const Key('golive-action-error')), findsOneWidget);
    expect(find.text('Evidence is required for a green gate.'), findsOneWidget);
    expect(source.attempts, isEmpty);

    await tester.enterText(
      find.byKey(const Key('golive-gate-status')),
      'waived',
    );
    await _tap(tester, const Key('golive-gate-save'));
    expect(find.text('A reason is required to waive a gate.'), findsOneWidget);
    expect(source.attempts, isEmpty);

    await tester.enterText(
      find.byKey(const Key('golive-gate-evidence')),
      'Signed trial balance',
    );
    await tester.enterText(
      find.byKey(const Key('golive-gate-status')),
      'green',
    );
    await _tap(tester, const Key('golive-gate-save'));
    expect(source.accepted.single.kind, 'gate_update');
    expect(source.accepted.single.payload['gate'], 'data');
    expect(source.accepted.single.payload['status'], 'green');
    expect(source.accepted.single.payload['owner'], 'Ms Ayesha');
    expect(source.accepted.single.payload['evidence'], 'Signed trial balance');
    expect(find.byKey(const Key('golive-notice')), findsOneWidget);
  });

  testWidgets('shows a conflict banner for a blocked cut-over', (tester) async {
    final source = _FakeSource(_overview())
      ..failKind = 'cutover'
      ..failCode = 'gates_incomplete';
    await _pump(
      tester,
      GoLiveRepository(source: source),
      canWrite: false,
      canApprove: true,
    );
    await _tap(tester, const Key('golive-cutover-save'));
    expect(find.byKey(const Key('golive-conflict')), findsOneWidget);
    expect(find.byKey(const Key('golive-action-error')), findsNothing);
    expect(find.textContaining('green or waived'), findsOneWidget);
  });

  testWidgets('records a ready cut-over and shows live status', (tester) async {
    final source = _FakeSource(_overview(live: false));
    final repo = GoLiveRepository(source: source);
    await _pump(tester, repo, canWrite: false, canApprove: true);
    source.overview = _overview(live: true);
    await tester.enterText(
      find.byKey(const Key('golive-cutover-note')),
      'Switched on after morning assembly',
    );
    await _tap(tester, const Key('golive-cutover-save'));
    expect(source.accepted.single.kind, 'cutover');
    expect(
      source.accepted.single.payload['note'],
      'Switched on after morning assembly',
    );
    expect(find.byKey(const Key('golive-live-by')), findsOneWidget);
    expect(find.text('Live'), findsOneWidget);
  });

  testWidgets('records owner sign-off with approval', (tester) async {
    final source = _FakeSource(_overview());
    await _pump(
      tester,
      GoLiveRepository(source: source),
      canWrite: true,
      canApprove: true,
    );
    await tester.enterText(
      find.byKey(const Key('golive-signoff-owner')),
      'Principal Sara',
    );
    await tester.enterText(
      find.byKey(const Key('golive-signoff-rollback')),
      'Restore Friday backup',
    );
    await _tap(tester, const Key('golive-signoff-save'));
    expect(source.accepted.last.kind, 'signoff_record');
    expect(source.accepted.last.payload['ownerName'], 'Principal Sara');
    expect(
      source.accepted.last.payload['rollbackPlan'],
      'Restore Friday backup',
    );
    expect(find.byKey(const Key('golive-notice')), findsOneWidget);
  });

  testWidgets('records a parallel day from draft metrics without duplicates', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(tester, GoLiveRepository(source: source));
    await tester.enterText(
      find.byKey(const Key('golive-day-source')),
      'Paper register',
    );
    await tester.enterText(
      find.byKey(const Key('golive-metric-key')),
      'attendance',
    );
    await tester.enterText(
      find.byKey(const Key('golive-metric-label')),
      'Attendance',
    );
    await tester.enterText(
      find.byKey(const Key('golive-metric-register')),
      '412',
    );
    await tester.enterText(
      find.byKey(const Key('golive-metric-system')),
      '412',
    );
    await _tap(tester, const Key('golive-metric-add'));
    expect(find.byKey(const Key('golive-draft-metric-0')), findsOneWidget);
    expect(find.byKey(const Key('golive-metrics-ready')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('golive-metric-key')),
      'attendance',
    );
    await tester.enterText(
      find.byKey(const Key('golive-metric-label')),
      'Attendance again',
    );
    await tester.enterText(
      find.byKey(const Key('golive-metric-register')),
      '1',
    );
    await tester.enterText(find.byKey(const Key('golive-metric-system')), '1');
    await _tap(tester, const Key('golive-metric-add'));
    expect(find.byKey(const Key('golive-action-error')), findsOneWidget);

    await _tap(tester, const Key('golive-day-save'));
    expect(source.accepted.single.kind, 'parallel_day_record');
    final metrics = source.accepted.single.payload['metrics'] as List;
    expect(metrics, hasLength(1));
    expect((metrics.first as Map)['key'], 'attendance');
    expect((metrics.first as Map)['registerValue'], 412);
    expect(find.byKey(const Key('golive-metrics-ready')), findsNothing);
  });

  testWidgets('resolves an open variance with a required explanation', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(
      tester,
      GoLiveRepository(source: source),
      canWrite: false,
      canApprove: true,
    );
    await _tap(tester, const Key('golive-variance-resolve-$_varianceId'));
    expect(find.byKey(const Key('golive-action-error')), findsOneWidget);
    expect(source.attempts, isEmpty);

    await tester.enterText(
      find.byKey(const Key('golive-variance-explanation-$_varianceId')),
      'Two absent students were marked late in the register.',
    );
    await _tap(tester, const Key('golive-variance-resolve-$_varianceId'));
    expect(source.accepted.single.kind, 'variance_resolve');
    expect(source.accepted.single.payload['varianceId'], _varianceId);
    expect(
      source.accepted.single.payload['explanation'],
      'Two absent students were marked late in the register.',
    );
  });

  testWidgets(
    'queues a T1 change offline and replays it with the same operation id',
    (tester) async {
      final store = MemoryGoLiveOutboxStore();
      final source = _FakeSource(_overview());
      final repo = GoLiveRepository(source: source, outbox: store);
      await _pump(tester, repo);
      await tester.enterText(
        find.byKey(const Key('golive-gate-owner')),
        'Ms Ayesha',
      );
      await tester.enterText(
        find.byKey(const Key('golive-gate-evidence')),
        'Signed trial balance',
      );
      source.offline = true;
      await _tap(tester, const Key('golive-gate-save'));
      expect(repo.queuedCount, 1);
      expect(find.byKey(const Key('golive-queued')), findsOneWidget);
      expect(find.byKey(const Key('golive-notice')), findsOneWidget);
      final queuedId = '${(store.read()['entries'] as List).first['opId']}';
      expect(queuedId, isNotEmpty);

      source.offline = false;
      await _tap(tester, const Key('golive-flush'));
      expect(repo.queuedCount, 0);
      expect(source.accepted.single.kind, 'gate_update');
      expect(source.accepted.single.payload['operationId'], queuedId);
      expect(source.accepted.single.payload['owner'], 'Ms Ayesha');
    },
  );

  testWidgets(
    'renders Urdu strings with right-to-left layout and no overflow',
    (tester) async {
      final source = _FakeSource(_overview());
      await _pump(tester, GoLiveRepository(source: source), urdu: true);
      expect(find.text('گو-لائیو تیاری اور متوازی آزمائش'), findsOneWidget);
      expect(find.textContaining('ڈیٹا'), findsWidgets);
      expect(find.textContaining('Attendance'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow Urdu layout stacks fields without overflow', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(
      tester,
      GoLiveRepository(source: source),
      urdu: true,
      size: const Size(390, 844),
    );
    expect(find.byKey(const Key('golive-title')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('golive-day-save')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test(
    'repository conflict drops only the failing offline entry and throws',
    () async {
      final source = _FakeSource(_overview(empty: true));
      final store = MemoryGoLiveOutboxStore();
      final repo = GoLiveRepository(source: source, outbox: store);
      source.offline = true;
      final queued = await repo.updateGate(
        operationId: 'op-1',
        gate: 'data',
        status: 'green',
        owner: 'Ms Ayesha',
        evidence: 'Signed trial balance',
      );
      expect(queued.queued, isTrue);
      expect(repo.queuedCount, 1);
      source.offline = false;
      source
        ..failKind = 'gate_update'
        ..failCode = 'duplicate_day'
        ..failMessage = 'This day is already recorded.';
      await expectLater(
        repo.flushQueued(),
        throwsA(isA<GoLiveRepositoryException>()),
      );
      expect(repo.queuedCount, 0);
    },
  );

  test(
    'offline queue keeps consecutive different changes and dedupes repeats',
    () async {
      final source = _FakeSource(_overview(empty: true));
      final repo = GoLiveRepository(
        source: source,
        outbox: MemoryGoLiveOutboxStore(),
      );
      source.offline = true;
      await repo.updateGate(
        operationId: 'op-1',
        gate: 'data',
        status: 'green',
        owner: 'Ms Ayesha',
        evidence: 'First balance',
      );
      await repo.updateGate(
        operationId: 'op-2',
        gate: 'training',
        status: 'green',
        owner: 'Ms Ayesha',
        evidence: 'Attendance taken',
      );
      expect(repo.queuedCount, 2);
      // Same change with a fresh operation id must not add a duplicate.
      await repo.updateGate(
        operationId: 'op-3',
        gate: 'training',
        status: 'green',
        owner: 'Ms Ayesha',
        evidence: 'Attendance taken',
      );
      expect(repo.queuedCount, 2);
      source.offline = false;
      await repo.flushQueued();
      expect(repo.queuedCount, 0);
      expect(source.accepted.map((call) => call.payload['operationId']), <String>[
        'op-1',
        'op-2',
      ]);
      expect(source.accepted.map((call) => call.payload['gate']), <String>[
        'data',
        'training',
      ]);
    },
  );

  test(
    'offline queue keeps later changes after an earlier one is refused',
    () async {
      final source = _FakeSource(_overview(empty: true))..offline = true;
      final repo = GoLiveRepository(
        source: source,
        outbox: MemoryGoLiveOutboxStore(),
      );
      await repo.updateGate(
        operationId: 'op-1',
        gate: 'data',
        status: 'green',
        owner: 'Ms Ayesha',
        evidence: 'First balance',
      );
      await repo.updateGate(
        operationId: 'op-2',
        gate: 'training',
        status: 'green',
        owner: 'Second Lead',
        evidence: 'Attendance taken',
      );
      source.offline = false;
      source
        ..failKind = 'gate_update'
        ..failCode = 'not_ready'
        ..failMessage = 'Go-live is blocked.';
      await expectLater(
        repo.flushQueued(),
        throwsA(isA<GoLiveRepositoryException>()),
      );
      expect(repo.queuedCount, 1);
      source.failKind = null;
      await repo.flushQueued();
      expect(repo.queuedCount, 0);
      expect(source.accepted.single.payload['operationId'], 'op-2');
      expect(source.accepted.single.payload['gate'], 'training');
    },
  );

  test('offline queue refuses a reused operation id with different data', () async {
    final source = _FakeSource(_overview(empty: true))..offline = true;
    final repo = GoLiveRepository(
      source: source,
      outbox: MemoryGoLiveOutboxStore(),
    );
    await repo.updateGate(
      operationId: 'op-1',
      gate: 'data',
      status: 'green',
      owner: 'Ms Ayesha',
      evidence: 'First balance',
    );
    await expectLater(
      repo.updateGate(
        operationId: 'op-1',
        gate: 'data',
        status: 'waived',
        owner: 'Ms Ayesha',
        waiverReason: 'Board postponed',
      ),
      throwsA(
        isA<GoLiveRepositoryException>().having(
          (error) => error.code,
          'code',
          'operation_conflict',
        ),
      ),
    );
    expect(repo.queuedCount, 1);
  });

  test('repository loads the cached snapshot offline and keeps permission errors out of conflicts', () async {
    final source = _FakeSource(_overview());
    final repo = GoLiveRepository(source: source);
    expect(repo.servedFromCache, isFalse);
    await repo.loadOverview();
    source.offline = true;
    final cached = await repo.loadOverview();
    expect(repo.servedFromCache, isTrue);
    expect(cached.gates.first.status, 'green');
    expect(cached.parallelDays.single.metrics.single.difference, -2);
    const conflict = GoLiveRepositoryException('gates_incomplete', 'no');
    const permission = GoLiveRepositoryException('permission_denied', 'no');
    expect(conflict.isRuleConflict, isTrue);
    expect(permission.isRuleConflict, isFalse);
  });
}
