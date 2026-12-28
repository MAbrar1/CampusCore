import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/go-live/go_live_models.dart';
import 'package:campuscore_app/features/go-live/go_live_repository.dart';
import 'package:campuscore_app/features/go-live/go_live_screen.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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
  String? failOwner;
  String failCode = 'not_ready';
  String failMessage = 'Go-live is blocked: gate_pending:backups';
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
    if (failKind == kind &&
        (failOwner == null || payload['owner'] == failOwner)) {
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

Map<String, Object?> _gate(String kind, String status) => <String, Object?>{
  'kind': kind,
  'status': status,
  'owner': status == 'pending' ? '' : '$kind lead',
  'note': status == 'green' ? 'Checked for $kind' : '',
  'waiverReason': status == 'waived' ? 'Covered by the branch policy' : '',
  'signedOffBy': status == 'pending' ? '' : 'lead-1',
  'signedOffAt': status == 'pending' ? '' : '2027-06-01T09:00:00Z',
};

Map<String, Object?> _overview({
  bool empty = false,
  bool live = false,
  bool ready = true,
  bool setupComplete = true,
  String setupNextStep = 'campus',
}) => <String, Object?>{
  'generatedAt': '2027-06-01T09:00:00Z',
  'gates': empty
      ? <Object?>[for (final kind in goLiveGateKinds) _gate(kind, 'pending')]
      : <Object?>[
          _gate('data', 'green'),
          _gate('training', 'waived'),
          _gate('hardware', 'green'),
          _gate('backups', 'green'),
          _gate('approvals', ready ? 'green' : 'pending'),
        ],
  'rollbackPlan': empty
      ? <String, Object?>{}
      : <String, Object?>{
          'plan': 'Restore Friday backup and reopen paper registers.',
          'owner': 'IT Lead',
          'updatedBy': 'lead-1',
          'updatedAt': '2027-06-01T09:00:00Z',
        },
  'cutover': live
      ? <String, Object?>{
          'approved': true,
          'approvedBy': 'owner-1',
          'approvedAt': '2027-06-01T09:30:00Z',
        }
      : <String, Object?>{'approved': false},
  'parallelDays': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'day-1',
            'date': '2027-06-07',
            'registerCount': 198,
            'campusCount': 196,
            'variance': 2,
            'note': 'Pilot day one',
            'explanation': 'Two absent learners were in the paper register.',
            'resolvedBy': 'lead-1',
            'resolvedAt': '2027-06-07T15:00:00Z',
          },
          <String, Object?>{
            'id': 'day-2',
            'date': '2027-06-08',
            'registerCount': 200,
            'campusCount': 200,
            'variance': 0,
          },
        ],
  'setupReadiness': <String, Object?>{
    'readinessPercent': setupComplete ? 100 : 11,
    'resolved': setupComplete ? 9 : 1,
    'total': 9,
    'complete': setupComplete,
    'nextStep': setupComplete ? '' : setupNextStep,
  },
  'readinessPercent': empty ? 0 : (ready ? 100 : 80),
  'ready': ready && !empty,
  'blocking': <Object?>[
    if (empty) ...<Object?>['gate_pending:data', 'rollback_plan_missing'],
    if (!empty && !ready) 'gate_pending:approvals',
    if (!setupComplete) 'setup_readiness_incomplete:$setupNextStep',
  ],
  'empty': empty,
};

Widget _wrap(Widget child, {bool urdu = false}) {
  final locale = Locale(urdu ? 'ur' : 'en');
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: appLocalizationsDelegates,
    theme: CampusCoreTheme.forLocale(CampusCoreTheme.light(), locale),
    home: Scaffold(body: child),
  );
}

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pump(
  WidgetTester tester,
  GoLiveRepository repository, {
  bool canRead = true,
  bool canWrite = true,
  bool canApprove = true,
  bool urdu = false,
}) async {
  _tallWindow(tester);
  await tester.pumpWidget(
    _wrap(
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

void main() {
  testWidgets('shows readiness, gates, rollback plan and parallel-run days', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(tester, GoLiveRepository(source: source));
    expect(find.byKey(const Key('go-live-title')), findsOneWidget);
    expect(find.byKey(const Key('go-live-ready-percent')), findsOneWidget);
    expect(find.byKey(const Key('go-live-ready')), findsOneWidget);
    expect(find.byKey(const Key('go-live-gate-data')), findsOneWidget);
    expect(find.byKey(const Key('go-live-gate-approvals')), findsOneWidget);
    expect(
      find.textContaining('Waiver: Covered by the branch policy'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('go-live-rollback')), findsOneWidget);
    expect(find.byKey(const Key('go-live-day-day-1')), findsOneWidget);
    expect(find.byKey(const Key('go-live-day-day-2')), findsOneWidget);
    expect(find.textContaining('No difference'), findsOneWidget);
    expect(find.byKey(const Key('go-live-gate-save')), findsOneWidget);
    expect(find.byKey(const Key('go-live-rollback-save')), findsOneWidget);
    expect(find.byKey(const Key('go-live-parallel-save')), findsOneWidget);
    expect(find.byKey(const Key('go-live-approve')), findsOneWidget);
  });

  testWidgets('shows a progress indicator while the overview loads', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        GoLiveScreen(repository: GoLiveRepository(source: _PendingSource())),
      ),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('go-live-title')), findsOneWidget);
  });

  testWidgets('shows the empty state when no gate or day is recorded', (
    tester,
  ) async {
    final source = _FakeSource(_overview(empty: true, ready: false));
    await _pump(tester, GoLiveRepository(source: source));
    expect(find.byKey(const Key('go-live-empty')), findsOneWidget);
    expect(find.byKey(const Key('go-live-no-parallel-days')), findsOneWidget);
    expect(
      find.byKey(const Key('go-live-blocker-gate_pending:data')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('go-live-blocker-rollback_plan_missing')),
      findsOneWidget,
    );
  });

  testWidgets('shows error with retry and recovers', (tester) async {
    final source = _FakeSource(_overview())..loadOffline = true;
    await _pump(tester, GoLiveRepository(source: source));
    expect(find.byKey(const Key('go-live-error')), findsOneWidget);
    source.loadOffline = false;
    await tester.tap(find.byKey(const Key('go-live-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('go-live-error')), findsNothing);
    expect(find.byKey(const Key('go-live-gate-data')), findsOneWidget);
  });

  testWidgets('shows permission denied when the role cannot read', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    await _pump(tester, GoLiveRepository(source: source), canRead: false);
    expect(find.byKey(const Key('go-live-denied')), findsOneWidget);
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
    expect(find.byKey(const Key('go-live-read-only')), findsOneWidget);
    expect(find.byKey(const Key('go-live-gate-save')), findsNothing);
    expect(find.byKey(const Key('go-live-rollback-save')), findsNothing);
    expect(find.byKey(const Key('go-live-parallel-save')), findsNothing);
    expect(find.byKey(const Key('go-live-approve')), findsNothing);
    expect(find.byKey(const Key('go-live-gate-data')), findsOneWidget);
  });

  testWidgets('shows the saved snapshot when offline after a good load', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    final repo = GoLiveRepository(source: source);
    await repo.loadOverview();
    source.offline = true;
    await _pump(tester, repo);
    expect(find.byKey(const Key('go-live-cached')), findsOneWidget);
    expect(find.byKey(const Key('go-live-gate-data')), findsOneWidget);
  });

  testWidgets('approver approves go-live without write access', (tester) async {
    final source = _FakeSource(_overview());
    await _pump(
      tester,
      GoLiveRepository(source: source),
      canWrite: false,
      canApprove: true,
    );
    expect(find.byKey(const Key('go-live-gate-save')), findsNothing);
    await tester.tap(find.byKey(const Key('go-live-approve')));
    await tester.pumpAndSettle();
    expect(source.accepted.single.kind, 'go_live_approve');
    expect(find.byKey(const Key('go-live-notice')), findsOneWidget);
  });

  testWidgets(
    'saves a gate, rollback plan and parallel day with mapped payloads',
    (tester) async {
      final source = _FakeSource(_overview());
      await _pump(tester, GoLiveRepository(source: source));

      await tester.enterText(
        find.byKey(const Key('go-live-gate-owner')),
        'Data Lead',
      );
      await tester.enterText(
        find.byKey(const Key('go-live-gate-note')),
        'All rows checked',
      );
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      final gate = source.accepted.single;
      expect(gate.kind, 'gate_save');
      expect(gate.payload['kind'], 'data');
      expect(gate.payload['status'], 'green');
      expect(gate.payload['owner'], 'Data Lead');
      expect(gate.payload['note'], 'All rows checked');
      expect('${gate.payload['operationId']}'.isNotEmpty, isTrue);

      await tester.enterText(
        find.byKey(const Key('go-live-rollback-plan')),
        'Restore Friday backup.',
      );
      await tester.enterText(
        find.byKey(const Key('go-live-rollback-owner')),
        'IT Lead',
      );
      await tester.tap(find.byKey(const Key('go-live-rollback-save')));
      await tester.pumpAndSettle();
      expect(source.accepted.last.kind, 'rollback_plan_save');
      expect(source.accepted.last.payload['plan'], 'Restore Friday backup.');
      expect(source.accepted.last.payload['owner'], 'IT Lead');

      await tester.enterText(
        find.byKey(const Key('go-live-parallel-date')),
        '2027-06-09',
      );
      await tester.enterText(
        find.byKey(const Key('go-live-parallel-register')),
        '201',
      );
      await tester.enterText(
        find.byKey(const Key('go-live-parallel-campus')),
        '200',
      );
      await tester.tap(find.byKey(const Key('go-live-parallel-save')));
      await tester.pumpAndSettle();
      expect(source.accepted.last.kind, 'parallel_day_record');
      expect(source.accepted.last.payload['date'], '2027-06-09');
      expect(source.accepted.last.payload['registerCount'], 201);
      expect(source.accepted.last.payload['campusCount'], 200);
    },
  );

  testWidgets('explains an open variance and rejects an empty explanation', (
    tester,
  ) async {
    final overview = _overview(ready: false);
    (overview['parallelDays'] as List<Object?>).add(<String, Object?>{
      'id': 'day-open',
      'date': '2027-06-09',
      'registerCount': 205,
      'campusCount': 203,
      'variance': 2,
    });
    final source = _FakeSource(overview);
    await _pump(tester, GoLiveRepository(source: source));
    expect(find.byKey(const Key('go-live-day-open-day-open')), findsNothing);
    await tester.tap(find.byKey(const Key('go-live-day-resolve-day-open')));
    await tester.pumpAndSettle();
    expect(source.attempts, isEmpty);
    expect(find.byKey(const Key('go-live-action-error')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('go-live-day-explain-day-open')),
      'Two late admissions',
    );
    await tester.tap(find.byKey(const Key('go-live-day-resolve-day-open')));
    await tester.pumpAndSettle();
    final call = source.accepted.single;
    expect(call.kind, 'variance_resolve');
    expect(call.payload['dayId'], 'day-open');
    expect(call.payload['explanation'], 'Two late admissions');
  });

  testWidgets(
    'shows a conflict banner for a rule failure and no conflict for permission denial',
    (tester) async {
      final source = _FakeSource(_overview())..failKind = 'go_live_approve';
      await _pump(tester, GoLiveRepository(source: source));
      await tester.tap(find.byKey(const Key('go-live-approve')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('go-live-conflict')), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const Key('go-live-conflict')),
                matching: find.byType(Text),
              ),
            )
            .data,
        contains('Go-live is blocked'),
      );

      final denied = _FakeSource(_overview())
        ..failKind = 'gate_save'
        ..failCode = 'permission_denied'
        ..failMessage = 'You do not have permission for this action.';
      await _pump(tester, GoLiveRepository(source: denied));
      await tester.enterText(
        find.byKey(const Key('go-live-gate-owner')),
        'Data Lead',
      );
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('go-live-action-error')), findsOneWidget);
      expect(find.byKey(const Key('go-live-conflict')), findsNothing);
    },
  );

  testWidgets(
    'queues a gate offline and replays it with the same operation id',
    (tester) async {
      final source = _FakeSource(_overview());
      final repo = GoLiveRepository(source: source);
      await repo.loadOverview();
      source.offline = true;
      await _pump(tester, repo);
      await tester.enterText(
        find.byKey(const Key('go-live-gate-owner')),
        'Data Lead',
      );
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('go-live-queued')), findsOneWidget);
      expect(find.byKey(const Key('go-live-flush')), findsOneWidget);
      expect(repo.queuedCount, 1);
      final queuedOp = source.attempts.single.payload['operationId'];

      source.offline = false;
      await tester.tap(find.byKey(const Key('go-live-flush')));
      await tester.pumpAndSettle();
      expect(source.accepted.single.kind, 'gate_save');
      expect(source.accepted.single.payload['operationId'], queuedOp);
      expect(repo.queuedCount, 0);
      expect(find.byKey(const Key('go-live-queued')), findsNothing);
    },
  );

  testWidgets(
    'queues two different gate saves offline without an operation conflict',
    (tester) async {
      final source = _FakeSource(_overview());
      final repo = GoLiveRepository(source: source);
      await repo.loadOverview();
      source.offline = true;
      await _pump(tester, repo);
      await tester.enterText(
        find.byKey(const Key('go-live-gate-owner')),
        'Data Lead',
      );
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      expect(repo.queuedCount, 1);
      await tester.enterText(
        find.byKey(const Key('go-live-gate-owner')),
        'Second Lead',
      );
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('go-live-conflict')), findsNothing);
      expect(repo.queuedCount, 2);
      source.offline = false;
      await tester.tap(find.byKey(const Key('go-live-flush')));
      await tester.pumpAndSettle();
      expect(source.accepted.length, 2);
      expect(
        source.accepted
            .map((call) => call.payload['operationId'])
            .toSet()
            .length,
        2,
      );
      expect(
        source.accepted.map((call) => call.payload['owner']).toList(),
        <String>['Data Lead', 'Second Lead'],
      );
    },
  );

  testWidgets('shows the setup readiness meter link and setup blocker', (
    tester,
  ) async {
    final source = _FakeSource(
      _overview(ready: false, setupComplete: false, setupNextStep: 'teachers'),
    );
    await _pump(tester, GoLiveRepository(source: source));
    expect(find.byKey(const Key('go-live-setup-percent')), findsOneWidget);
    expect(find.byKey(const Key('go-live-setup-meter')), findsOneWidget);
    expect(find.textContaining('Next best step: Teachers'), findsWidgets);
    expect(
      find.byKey(
        const Key('go-live-blocker-setup_readiness_incomplete:teachers'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Setup step open: Teachers'), findsOneWidget);
  });

  testWidgets(
    'keeps a queued change after an earlier queued change is refused',
    (tester) async {
      final source = _FakeSource(_overview());
      final outbox = MemoryGoLiveOutboxStore();
      final repo = GoLiveRepository(source: source, outbox: outbox);
      await repo.loadOverview();
      source.offline = true;
      await _pump(tester, repo);
      await tester.enterText(
        find.byKey(const Key('go-live-gate-owner')),
        'First Lead',
      );
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('go-live-gate-owner')),
        'Third Lead',
      );
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      expect(repo.queuedCount, 2);
      final entries = (outbox.read()['entries'] as List<Object?>)
          .cast<Map<Object?, Object?>>();
      final thirdOp = entries
          .map((entry) => Map<String, Object?>.from(entry))
          .firstWhere(
            (entry) =>
                (entry['payload'] as Map<Object?, Object?>)['owner'] ==
                'Third Lead',
          )['opId'];

      source.offline = false;
      source.failKind = 'gate_save';
      source.failOwner = 'First Lead';
      source.failCode = 'not_ready';
      source.failMessage = 'Go-live is blocked: gate_pending:backups';
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('go-live-conflict')), findsOneWidget);
      expect(repo.queuedCount, 1);

      source.failKind = null;
      source.failOwner = null;
      await tester.tap(find.byKey(const Key('go-live-gate-save')));
      await tester.pumpAndSettle();
      expect(source.accepted.single.payload['owner'], 'Third Lead');
      expect(source.accepted.single.payload['operationId'], thirdOp);
      expect(repo.queuedCount, 0);
    },
  );

  testWidgets('flush keeps later queued changes after a rule refusal', (
    tester,
  ) async {
    final source = _FakeSource(_overview());
    final outbox = MemoryGoLiveOutboxStore();
    final repo = GoLiveRepository(source: source, outbox: outbox);
    await repo.loadOverview();
    source.offline = true;
    await _pump(tester, repo);
    await tester.enterText(
      find.byKey(const Key('go-live-gate-owner')),
      'First Lead',
    );
    await tester.tap(find.byKey(const Key('go-live-gate-save')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('go-live-gate-owner')),
      'Second Lead',
    );
    await tester.tap(find.byKey(const Key('go-live-gate-save')));
    await tester.pumpAndSettle();
    expect(repo.queuedCount, 2);
    final entries = (outbox.read()['entries'] as List<Object?>)
        .cast<Map<Object?, Object?>>();
    final secondOp = entries
        .map((entry) => Map<String, Object?>.from(entry))
        .firstWhere(
          (entry) =>
              (entry['payload'] as Map<Object?, Object?>)['owner'] ==
              'Second Lead',
        )['opId'];

    source.offline = false;
    source.failKind = 'gate_save';
    source.failOwner = 'First Lead';
    source.failCode = 'not_ready';
    source.failMessage = 'Go-live is blocked: gate_pending:backups';
    await tester.tap(find.byKey(const Key('go-live-flush')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('go-live-conflict')), findsOneWidget);
    expect(repo.queuedCount, 1);

    source.failKind = null;
    source.failOwner = null;
    await tester.tap(find.byKey(const Key('go-live-flush')));
    await tester.pumpAndSettle();
    expect(source.accepted.single.payload['owner'], 'Second Lead');
    expect(source.accepted.single.payload['operationId'], secondOp);
    expect(repo.queuedCount, 0);
    expect(find.byKey(const Key('go-live-queued')), findsNothing);
  });

  testWidgets('rotates the operation id after an operation conflict', (
    tester,
  ) async {
    final source = _FakeSource(_overview())
      ..failKind = 'gate_save'
      ..failCode = 'operation_conflict'
      ..failMessage = 'This operation id was already used with different data.';
    await _pump(tester, GoLiveRepository(source: source));
    await tester.enterText(
      find.byKey(const Key('go-live-gate-owner')),
      'Data Lead',
    );
    await tester.tap(find.byKey(const Key('go-live-gate-save')));
    await tester.pumpAndSettle();
    final firstOp = source.attempts.single.payload['operationId'];

    source.failKind = null;
    await tester.tap(find.byKey(const Key('go-live-gate-save')));
    await tester.pumpAndSettle();
    expect(source.accepted.single.payload['operationId'], isNot(firstOp));
  });

  testWidgets('shows the live banner after cut-over approval', (tester) async {
    final source = _FakeSource(_overview(live: true));
    await _pump(tester, GoLiveRepository(source: source));
    expect(find.byKey(const Key('go-live-live')), findsOneWidget);
    expect(find.byKey(const Key('go-live-approve')), findsNothing);
    expect(find.textContaining('Approved by owner-1'), findsOneWidget);
  });

  testWidgets('narrow Urdu RTL layout has no overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = _FakeSource(_overview(ready: false));
    await tester.pumpWidget(
      _wrap(
        GoLiveScreen(
          repository: GoLiveRepository(source: source),
          canWrite: true,
          canApprove: true,
        ),
        urdu: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('گو لائیو منظور کریں'), findsOneWidget);
    expect(find.byKey(const Key('go-live-gate-data')), findsOneWidget);
  });

  testWidgets(
    'the go-live route opens from the shell and hides it from teachers',
    (tester) async {
      _tallWindow(tester);
      final source = _FakeSource(_overview());
      await tester.pumpWidget(
        CampusCoreApp(
          initialLocation: '/go-live',
          roles: const {TenantRole.branchManager},
          goLiveRepository: GoLiveRepository(source: source),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('go-live-title')), findsOneWidget);
      expect(find.byKey(const Key('go-live-gate-save')), findsOneWidget);

      await tester.pumpWidget(
        CampusCoreApp(
          key: UniqueKey(),
          initialLocation: '/go-live',
          roles: const {TenantRole.auditor},
          goLiveRepository: GoLiveRepository(source: source),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('go-live-title')), findsOneWidget);
      expect(find.byKey(const Key('go-live-read-only')), findsOneWidget);
      expect(find.byKey(const Key('go-live-gate-save')), findsNothing);

      await tester.pumpWidget(
        CampusCoreApp(
          key: UniqueKey(),
          initialLocation: '/go-live',
          roles: const {TenantRole.teacher},
          goLiveRepository: GoLiveRepository(source: source),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('go-live-title')), findsNothing);
    },
  );

  test(
    'repository refuses a reused operation id with different data',
    () async {
      final source = _FakeSource(_overview())..offline = true;
      final repo = GoLiveRepository(source: source);
      await repo.saveGate(
        operationId: 'op-1',
        kind: 'data',
        status: 'green',
        owner: 'Data Lead',
      );
      await expectLater(
        repo.saveGate(
          operationId: 'op-1',
          kind: 'data',
          status: 'green',
          owner: 'Another Lead',
        ),
        throwsA(
          isA<GoLiveRepositoryException>().having(
            (error) => error.code,
            'code',
            'operation_conflict',
          ),
        ),
      );
    },
  );

  test(
    'HTTP source maps GET overview and POST commands with branch scope',
    () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      String? auth;
      Map<String, Object?>? received;
      Uri? path;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        auth = request.headers.value(HttpHeaders.authorizationHeader);
        path = request.uri;
        if (request.method == 'POST') {
          received = Map<String, Object?>.from(
            jsonDecode(await utf8.decoder.bind(request).join()) as Map,
          );
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(_overview()));
        await request.response.close();
      });

      final source = HttpGoLiveDataSource(
        baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
        branchId: 'branch-1',
        token: () => 'token-1',
      );
      final overview = await source.loadOverview();
      expect(overview.ready, isTrue);
      expect(overview.parallelDays.length, 2);
      expect(auth, 'Bearer token-1');
      expect(path?.path, '/v1/go-live');
      expect(path?.queryParameters['branchId'], 'branch-1');

      await source.execute('variance_resolve', <String, Object?>{
        'operationId': 'op-1',
        'dayId': 'day-9',
        'explanation': 'Late admissions',
      });
      expect(path?.path, '/v1/go-live/parallel-days/day-9/resolve');
      expect(received?['branchId'], 'branch-1');
      expect(received?['explanation'], 'Late admissions');
      expect(received?.containsKey('dayId'), isFalse);
    },
  );
}
