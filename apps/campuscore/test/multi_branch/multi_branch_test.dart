import 'dart:async';

import 'package:campuscore_app/features/multi-branch/multi_branch_models.dart';
import 'package:campuscore_app/features/multi-branch/multi_branch_repository.dart';
import 'package:campuscore_app/features/multi-branch/multi_branch_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const String _branchA = '11111111-1111-4111-8111-111111111111';
const String _branchB = '22222222-2222-4222-8222-222222222222';
const String _studentId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

class _Call {
  const _Call(this.kind, this.payload);
  final String kind;
  final Map<String, Object?> payload;
}

class _FakeSource implements MultiBranchDataSource {
  _FakeSource(this.overview);

  Map<String, Object?> overview;
  bool offline = false;
  bool loadOffline = false;
  String? failKind;
  String failCode = 'self_approval';
  String failMessage = 'A second, different person must approve the transfer.';
  final List<_Call> attempts = <_Call>[];
  final List<_Call> accepted = <_Call>[];

  @override
  Future<MultiBranchOverview> loadOverview() async {
    if (offline || loadOffline) {
      throw const MultiBranchRepositoryException('offline', 'This device cannot reach the server.');
    }
    return MultiBranchOverview.fromJson(overview);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async {
    attempts.add(_Call(kind, payload));
    if (offline) {
      throw const MultiBranchRepositoryException('offline', 'This device cannot reach the server.');
    }
    if (failKind == kind) {
      throw MultiBranchRepositoryException(failCode, failMessage);
    }
    accepted.add(_Call(kind, payload));
    return <String, Object?>{'ok': true};
  }
}

class _PendingSource implements MultiBranchDataSource {
  final Completer<MultiBranchOverview> _pending = Completer<MultiBranchOverview>();

  @override
  Future<MultiBranchOverview> loadOverview() => _pending.future;

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => <String, Object?>{'ok': true};
}

Map<String, Object?> _overview({bool empty = false}) => <String, Object?>{
      'generatedAt': '2027-04-10T08:00:00Z',
      'settings': <String, Object?>{'staleAfterHours': 72, 'undoHours': 72},
      'branches': empty
          ? <Object?>[]
          : <Object?>[
              <String, Object?>{
                'branchId': _branchA,
                'branchName': 'Demo Campus A',
                'asOfDate': '2027-04-10',
                'syncedAt': '2027-04-10T07:00:00Z',
                'activeStudents': 400,
                'feeCollectedMinor': 3600000,
                'feeExpectedMinor': 4000000,
                'attendancePresent': 380,
                'attendanceTotal': 400,
                'collectionRateBps': 9000,
                'attendanceRateBps': 9500,
                'collectedPerStudentMinor': 9000,
                'healthScore': 100,
                'stale': false,
                'rank': 1,
                'risks': <Object?>[],
              },
              <String, Object?>{
                'branchId': _branchB,
                'branchName': 'Demo Campus B',
                'asOfDate': '2027-04-06',
                'syncedAt': '2027-04-06T08:00:00Z',
                'activeStudents': 100,
                'feeCollectedMinor': 500000,
                'feeExpectedMinor': 1000000,
                'attendancePresent': 80,
                'attendanceTotal': 100,
                'collectionRateBps': 5000,
                'attendanceRateBps': 8000,
                'collectedPerStudentMinor': 5000,
                'healthScore': 35,
                'stale': true,
                'rank': 0,
                'risks': <Object?>['stale'],
              },
            ],
      'liveTotals': <String, Object?>{
        'freshBranches': empty ? 0 : 1,
        'staleBranches': empty ? 0 : 1,
        'excludedStale': empty ? <Object?>[] : <Object?>[_branchB],
        'activeStudents': empty ? 0 : 400,
        'feeCollectedMinor': empty ? 0 : 3600000,
        'feeExpectedMinor': empty ? 0 : 4000000,
        'attendancePresent': empty ? 0 : 380,
        'attendanceTotal': empty ? 0 : 400,
        'cashInMinor': 0,
        'expensesMinor': 0,
        'collectionRateBps': empty ? 0 : 9000,
        'attendanceRateBps': empty ? 0 : 9500,
        'collectedPerStudentMinor': empty ? 0 : 9000,
      },
      'league': empty ? <Object?>[] : <Object?>[_branchA],
      'brief': empty
          ? <Object?>[]
          : <Object?>[
              <String, Object?>{'code': 'stale_branch', 'branchId': _branchB, 'ref': ''},
              <String, Object?>{'code': 'pending_transfer', 'branchId': _branchA, 'ref': 'transfer-1'},
            ],
      'transfers': empty
          ? <Object?>[]
          : <Object?>[
              <String, Object?>{
                'id': 'transfer-1',
                'studentId': _studentId,
                'studentReference': 'STU-1001',
                'fromBranchId': _branchA,
                'toBranchId': _branchB,
                'balanceMinor': 45000,
                'currency': 'PKR',
                'reason': 'Family moved',
                'status': 'pending',
                'requestedBy': 'owner-1',
                'requestedAt': '2027-04-10T07:30:00Z',
                'approvals': <Object?>[
                  <String, Object?>{'by': 'owner-1', 'at': '2027-04-10T07:30:00Z'},
                ],
                'reversibleUntil': '',
                'pairedEntries': <Object?>[],
                'reversalEntries': <Object?>[],
                'studentHistory': <Object?>[
                  <String, Object?>{
                    'action': 'requested',
                    'actor': 'owner-1',
                    'branchId': _branchA,
                    'detail': 'Family moved',
                    'at': '2027-04-10T07:30:00Z',
                  },
                ],
              },
              <String, Object?>{
                'id': 'transfer-2',
                'studentId': _studentId,
                'studentReference': 'STU-1002',
                'fromBranchId': _branchA,
                'toBranchId': _branchB,
                'balanceMinor': 20000,
                'currency': 'PKR',
                'reason': 'Guardian request',
                'status': 'approved',
                'requestedBy': 'owner-1',
                'requestedAt': '2027-04-09T07:30:00Z',
                'approvedBy': 'principal-2',
                'approvedAt': '2027-04-09T08:00:00Z',
                'reversibleUntil': '2027-04-12T08:00:00Z',
                'pairedEntries': <Object?>[
                  <String, Object?>{'branchId': _branchA, 'account': '5100', 'debitMinor': 20000, 'creditMinor': 0},
                ],
                'reversalEntries': <Object?>[],
                'studentHistory': <Object?>[
                  <String, Object?>{
                    'action': 'approved',
                    'actor': 'principal-2',
                    'branchId': _branchA,
                    'detail': 'second approval recorded',
                    'at': '2027-04-09T08:00:00Z',
                  },
                ],
              },
            ],
      'interBranch': empty
          ? <Object?>[]
          : <Object?>[
              <String, Object?>{
                'id': 'entry-1',
                'fromBranchId': _branchA,
                'toBranchId': _branchB,
                'amountMinor': 50000,
                'currency': 'PKR',
                'description': 'Shared exam printing',
                'status': 'posted',
                'requestedBy': 'owner-1',
                'requestedAt': '2027-04-09T08:00:00Z',
                'approvedBy': 'principal-2',
                'approvedAt': '2027-04-09T09:00:00Z',
              },
              <String, Object?>{
                'id': 'entry-2',
                'fromBranchId': _branchB,
                'toBranchId': _branchA,
                'amountMinor': 10000,
                'currency': 'PKR',
                'description': 'Shared transport',
                'status': 'pending',
                'requestedBy': 'owner-1',
                'requestedAt': '2027-04-10T08:00:00Z',
              },
            ],
      'consolidated': <String, Object?>{
        'netted': empty
            ? <Object?>[]
            : <Object?>[
                <String, Object?>{'fromBranchId': _branchA, 'toBranchId': _branchB, 'netMinor': 50000},
              ],
        'positions': empty
            ? <Object?>[]
            : <Object?>[
                <String, Object?>{'branchId': _branchA, 'receivableMinor': 0, 'payableMinor': 50000, 'netMinor': -50000},
                <String, Object?>{'branchId': _branchB, 'receivableMinor': 50000, 'payableMinor': 0, 'netMinor': 50000},
              ],
        'eliminationsMinor': empty ? 0 : 50000,
        'netGroupMinor': 0,
      },
      'feeStructures': empty
          ? <Object?>[]
          : <Object?>[
              <String, Object?>{
                'id': 'structure-1',
                'name': 'Group 2027',
                'currency': 'PKR',
                'effectiveFrom': '2027-04-01',
                'status': 'published',
                'version': 1,
                'heads': <Object?>[
                  <String, Object?>{'code': 'TUITION', 'label': 'Tuition', 'amountMinor': 120000, 'locked': true},
                  <String, Object?>{'code': 'TRANSPORT', 'label': 'Transport', 'amountMinor': 20000, 'locked': false},
                ],
                'overrides': <Object?>[
                  <String, Object?>{
                    'id': 'override-1',
                    'branchId': _branchA,
                    'effectiveFrom': '2027-05-01',
                    'reason': 'Local transport cost',
                    'heads': <Object?>[
                      <String, Object?>{'code': 'TRANSPORT', 'amountMinor': 25000},
                    ],
                  },
                ],
              },
            ],
      'delegationMatrix': empty
          ? <Object?>[]
          : <Object?>[
              <String, Object?>{'area': 'branding', 'mode': 'admin_only', 'locked': false},
              <String, Object?>{
                'area': 'fees',
                'mode': 'delegable',
                'locked': true,
                'lockedBy': 'super-1',
                'lockedAt': '2027-04-09T08:00:00Z',
              },
            ],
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
  MultiBranchRepository repository, {
  bool canWrite = true,
  bool canApprove = true,
  bool canRead = true,
  bool urdu = false,
}) async {
  tester.view.physicalSize = const Size(1500, 4200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    _app(
      MultiBranchScreen(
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
  testWidgets('shows loading, then the group dashboard, transfers, ledger and fees', (tester) async {
    final source = _FakeSource(_overview());
    await _pump(tester, MultiBranchRepository(source: source));
    expect(find.byKey(const Key('multi-branch-title')), findsOneWidget);
    expect(find.byKey(const Key('multi-branch-totals')), findsOneWidget);
    expect(find.textContaining('Demo Campus A'), findsWidgets);
    expect(find.textContaining('Demo Campus B'), findsWidgets);
    expect(find.textContaining('Stale'), findsWidgets);
    expect(find.byKey(const Key('multi-branch-risks-$_branchB')), findsOneWidget);
    expect(find.byKey(const Key('multi-branch-brief-0')), findsOneWidget);
    expect(find.byKey(const Key('mb-transfer-transfer-1')), findsOneWidget);
    expect(find.byKey(const Key('mb-transfer-transfer-2')), findsOneWidget);
    expect(find.byKey(const Key('mb-ib-entry-1')), findsOneWidget);
    expect(find.byKey(const Key('mb-consolidated')), findsOneWidget);
    expect(find.byKey(const Key('mb-netted-$_branchA-$_branchB')), findsOneWidget);
    expect(find.byKey(const Key('mb-fee-structure-1')), findsOneWidget);
    expect(find.textContaining('Version 1'), findsOneWidget);
    expect(find.textContaining('TUITION Tuition: 120000'), findsOneWidget);
    expect(find.textContaining('(Locked)'), findsOneWidget);
    expect(find.byKey(const Key('mb-delegation-branding')), findsOneWidget);
    expect(find.byKey(const Key('mb-delegation-fees')), findsOneWidget);
    expect(find.byKey(const Key('mb-delegation-locked-fees')), findsOneWidget);
    expect(find.textContaining('Fees and finance'), findsOneWidget);
  });

  testWidgets('shows a progress indicator while the overview loads', (tester) async {
    await tester.pumpWidget(_app(MultiBranchScreen(repository: MultiBranchRepository(source: _PendingSource()))));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
  });

  testWidgets('shows the empty state when there are no group records', (tester) async {
    final source = _FakeSource(_overview(empty: true));
    await _pump(tester, MultiBranchRepository(source: source));
    expect(find.byKey(const Key('multi-branch-empty')), findsOneWidget);
  });

  testWidgets('shows error with retry and recovers', (tester) async {
    final source = _FakeSource(_overview())..loadOffline = true;
    await _pump(tester, MultiBranchRepository(source: source));
    expect(find.byKey(const Key('multi-branch-error')), findsOneWidget);
    source.loadOffline = false;
    await tester.tap(find.byKey(const Key('multi-branch-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('multi-branch-error')), findsNothing);
    expect(find.byKey(const Key('multi-branch-totals')), findsOneWidget);
  });

  testWidgets('shows permission denied when the role cannot read', (tester) async {
    final source = _FakeSource(_overview());
    await _pump(tester, MultiBranchRepository(source: source), canRead: false);
    expect(find.byKey(const Key('multi-branch-denied')), findsOneWidget);
    expect(source.attempts, isEmpty);
  });

  testWidgets('read-only role sees the banner and disabled actions', (tester) async {
    final source = _FakeSource(_overview());
    await _pump(tester, MultiBranchRepository(source: source), canWrite: false, canApprove: false);
    expect(find.byKey(const Key('multi-branch-read-only')), findsOneWidget);
    final button = tester.widget<FilledButton>(find.byKey(const Key('mb-branch-save')));
    expect(button.onPressed, isNull);
    final delegable = tester.widget<OutlinedButton>(
      find.byKey(const Key('mb-delegation-delegable-branding')),
    );
    expect(delegable.onPressed, isNull);
    expect(find.byKey(const Key('mb-transfer-approve-transfer-1')), findsNothing);
    expect(find.byKey(const Key('mb-transfer-reverse-transfer-2')), findsNothing);
  });

  testWidgets('shows the saved snapshot when offline after a good load', (tester) async {
    final source = _FakeSource(_overview());
    final repo = MultiBranchRepository(source: source);
    await repo.loadOverview();
    source.offline = true;
    await _pump(tester, repo);
    expect(find.byKey(const Key('multi-branch-cached')), findsOneWidget);
    expect(find.textContaining('Demo Campus A'), findsWidgets);
  });

  testWidgets('shows a conflict banner for a rule failure', (tester) async {
    final source = _FakeSource(_overview())..failKind = 'transfer_approve';
    await _pump(tester, MultiBranchRepository(source: source));
    await tester.tap(find.byKey(const Key('mb-transfer-approve-transfer-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('multi-branch-conflict')), findsOneWidget);
    expect(find.byKey(const Key('multi-branch-action-error')), findsNothing);
    expect(find.textContaining('different person'), findsOneWidget);
  });

  testWidgets('approves a pending transfer and reverses an approved transfer', (tester) async {
    final source = _FakeSource(_overview());
    final repo = MultiBranchRepository(source: source);
    await _pump(tester, repo);
    await tester.tap(find.byKey(const Key('mb-transfer-approve-transfer-1')));
    await tester.pumpAndSettle();
    expect(source.accepted.last.kind, 'transfer_approve');
    expect(source.accepted.last.payload['transferId'], 'transfer-1');

    await tester.enterText(find.byKey(const Key('mb-reverse-reason')), 'Admission cancelled');
    await tester.ensureVisible(find.byKey(const Key('mb-transfer-reverse-transfer-2')));
    await tester.tap(find.byKey(const Key('mb-transfer-reverse-transfer-2')));
    await tester.pumpAndSettle();
    expect(source.accepted.last.kind, 'transfer_reverse');
    expect(source.accepted.last.payload['transferId'], 'transfer-2');
    expect(source.accepted.last.payload['reason'], 'Admission cancelled');
  });

  testWidgets('queues a T2 change offline and replays with the same operation id', (tester) async {
    final source = _FakeSource(_overview(empty: true));
    final store = MemoryMultiBranchOutboxStore();
    final repo = MultiBranchRepository(source: source, outbox: store);
    await _pump(tester, repo);
    await tester.enterText(find.byKey(const Key('mb-branch-id')), _branchA);
    await tester.enterText(find.byKey(const Key('mb-branch-name')), 'Demo Campus A');
    await tester.enterText(find.byKey(const Key('mb-branch-students')), '100');
    await tester.enterText(find.byKey(const Key('mb-branch-collected')), '900000');
    await tester.enterText(find.byKey(const Key('mb-branch-expected')), '1000000');
    await tester.enterText(find.byKey(const Key('mb-branch-present')), '90');
    await tester.enterText(find.byKey(const Key('mb-branch-total')), '100');
    source.offline = true;
    await tester.tap(find.byKey(const Key('mb-branch-save')));
    await tester.pumpAndSettle();
    expect(repo.queuedCount, 1);
    expect(find.byKey(const Key('multi-branch-queued')), findsOneWidget);
    expect(find.byKey(const Key('multi-branch-notice')), findsOneWidget);
    final queuedId = '${(store.read()['entries'] as List).first['opId']}';
    expect(queuedId, isNotEmpty);

    source.offline = false;
    await tester.tap(find.byKey(const Key('multi-branch-flush')));
    await tester.pumpAndSettle();
    expect(repo.queuedCount, 0);
    expect(source.accepted.single.kind, 'branch_snapshot');
    expect(source.accepted.single.payload['operationId'], queuedId);
    expect(source.accepted.single.payload['branchId'], _branchA);
  });

  testWidgets('updates a delegation row and shows a locked conflict', (tester) async {
    final source = _FakeSource(_overview());
    final repo = MultiBranchRepository(source: source);
    await _pump(tester, repo);
    final lockedButton = tester.widget<OutlinedButton>(
      find.byKey(const Key('mb-delegation-delegable-fees')),
    );
    expect(lockedButton.onPressed, isNull);
    await tester.ensureVisible(find.byKey(const Key('mb-delegation-delegable-branding')));
    await tester.tap(find.byKey(const Key('mb-delegation-delegable-branding')));
    await tester.pumpAndSettle();
    expect(source.accepted.last.kind, 'delegation_set');
    expect(source.accepted.last.payload['area'], 'branding');
    expect(source.accepted.last.payload['mode'], 'delegable');

    source
      ..failKind = 'delegation_set'
      ..failCode = 'delegation_locked'
      ..failMessage = 'Super Admin has locked this setting area.';
    await tester.tap(find.byKey(const Key('mb-delegation-delegable-branding')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('multi-branch-conflict')), findsOneWidget);
    expect(find.textContaining('locked'), findsWidgets);
  });

  testWidgets('renders Urdu strings with right-to-left layout', (tester) async {
    final source = _FakeSource(_overview());
    await _pump(tester, MultiBranchRepository(source: source), urdu: true);
    expect(find.text('ملٹی برانچ آپریشنز'), findsOneWidget);
    expect(find.textContaining('پرانی'), findsWidgets);
    expect(find.textContaining('گروپ ڈیش بورڈ'), findsOneWidget);
    expect(find.textContaining('Demo Campus A'), findsWidgets);
    expect(find.textContaining('ورژن'), findsOneWidget);
    expect(find.textContaining('برانچ مینیجر اختیارات'), findsOneWidget);
    expect(find.textContaining('فیس اور مالیات'), findsOneWidget);
  });

  test('repository conflict drops only the failing offline entry and throws', () async {
    final source = _FakeSource(_overview(empty: true));
    final store = MemoryMultiBranchOutboxStore();
    final repo = MultiBranchRepository(source: source, outbox: store);
    source.offline = true;
    final queued = await repo.requestTransfer(
      operationId: 'op-1',
      studentId: _studentId,
      studentReference: 'STU-1',
      fromBranchId: _branchA,
      toBranchId: _branchB,
      balanceMinor: 1,
      reason: 'moved',
    );
    expect(queued.queued, isTrue);
    expect(repo.queuedCount, 1);
    source.offline = false;
    source
      ..failKind = 'transfer_request'
      ..failCode = 'same_branch'
      ..failMessage = 'Branches must differ.';
    await expectLater(repo.flushQueued(), throwsA(isA<MultiBranchRepositoryException>()));
    expect(repo.queuedCount, 0);
  });

  test('repository loads the cached snapshot offline', () async {
    final source = _FakeSource(_overview());
    final repo = MultiBranchRepository(source: source);
    expect(repo.servedFromCache, isFalse);
    await repo.loadOverview();
    source.offline = true;
    final cached = await repo.loadOverview();
    expect(repo.servedFromCache, isTrue);
    expect(cached.branches.first.stale, isFalse);
    expect(cached.liveTotals.freshBranches, 1);
  });
}
