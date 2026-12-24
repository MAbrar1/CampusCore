import 'package:campuscore_app/features/workload/workload_models.dart';
import 'package:campuscore_app/features/workload/workload_repository.dart';
import 'package:campuscore_app/features/workload/workload_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeWorkloadSource implements WorkloadDataSource {
  bool offline = false;
  bool conflictOnDuty = false;
  int pendingConflictCalls = 0;
  int slotCalls = 0;
  int substitutionCalls = 0;
  int dutyCalls = 0;
  final Set<int> offlineOnDutyCalls = <int>{};
  final Set<int> conflictOnDutyCalls = <int>{};
  WorkloadOverview overview = const WorkloadOverview();

  Never _offline() => throw const WorkloadRepositoryException('offline', 'This device cannot reach the server.');

  void _checkOffline() {
    if (offline) _offline();
  }

  @override
  Future<WorkloadOverview> loadOverview() async {
    _checkOffline();
    return overview;
  }

  @override
  Future<WorkloadSlot> addSlot(WorkloadSlotDraft draft) async {
    _checkOffline();
    slotCalls++;
    if (pendingConflictCalls > 0) {
      pendingConflictCalls--;
      throw const WorkloadRepositoryException('slot_conflict', 'This teacher already has a period at that day and period.');
    }
    return WorkloadSlot(id: 'slot-${slotCalls}', staffId: draft.staffId, subject: draft.subject, day: draft.day, period: draft.period);
  }

  @override
  Future<WorkloadSubstitution> createSubstitution(WorkloadSubstitutionDraft draft) async {
    _checkOffline();
    substitutionCalls++;
    return WorkloadSubstitution(
      id: 'sub-${substitutionCalls}',
      absentStaffId: draft.absentStaffId,
      suggestedStaffId: 't-2',
      date: draft.date,
      day: draft.day,
      period: draft.period,
      subject: draft.subject,
      status: 'requested',
      reason: draft.reason,
    );
  }

  @override
  Future<WorkloadSubstitution> decideSubstitution(String id, WorkloadDecisionDraft draft) async {
    _checkOffline();
    return WorkloadSubstitution(
      id: id,
      absentStaffId: 't-1',
      suggestedStaffId: 't-2',
      date: '2027-03-15',
      day: 'mon',
      period: 1,
      subject: 'math',
      status: draft.decision == 'accept' ? 'accepted' : 'declined',
    );
  }

  @override
  Future<WorkloadDuty> addDuty(WorkloadDutyDraft draft) async {
    _checkOffline();
    dutyCalls++;
    if (offlineOnDutyCalls.contains(dutyCalls)) {
      throw const WorkloadRepositoryException('offline', 'This device cannot reach the server.');
    }
    if (conflictOnDuty || conflictOnDutyCalls.contains(dutyCalls)) {
      throw const WorkloadRepositoryException('duty_conflict', 'This teacher already has that duty on that date.');
    }
    return WorkloadDuty(id: 'duty-${dutyCalls}', staffId: draft.staffId, kind: draft.kind, date: draft.date, note: draft.note);
  }

  @override
  Future<WorkloadSwap> requestSwap(WorkloadSwapDraft draft) async {
    _checkOffline();
    return WorkloadSwap(
      id: 'swap-1',
      dutyId: draft.dutyId,
      fromStaffId: 't-1',
      toStaffId: draft.toStaffId,
      status: 'pending',
      reason: draft.reason,
    );
  }

  @override
  Future<WorkloadSwap> decideSwap(String id, WorkloadDecisionDraft draft) async {
    _checkOffline();
    return WorkloadSwap(
      id: id,
      dutyId: 'duty-1',
      fromStaffId: 't-1',
      toStaffId: 't-2',
      status: draft.decision == 'approve' ? 'approved' : 'rejected',
    );
  }
}

WorkloadOverview _sampleOverview() => const WorkloadOverview(
      slots: [WorkloadSlot(id: 'slot-1', staffId: 't-1', subject: 'math', day: 'mon', period: 1)],
      loads: [
        WorkloadLoad(
          staffId: 't-1',
          subjects: ['math'],
          periodsPerWeek: 25,
          maxPeriods: 24,
          freePeriods: 0,
          overloaded: true,
        ),
      ],
      substitutions: [
        WorkloadSubstitution(
          id: 'sub-1',
          absentStaffId: 't-1',
          suggestedStaffId: 't-2',
          date: '2027-03-15',
          day: 'mon',
          period: 1,
          subject: 'math',
          status: 'requested',
        ),
      ],
      duties: [WorkloadDuty(id: 'duty-1', staffId: 't-1', kind: 'gate', date: '2027-03-15')],
      swaps: [
        WorkloadSwap(id: 'swap-1', dutyId: 'duty-1', fromStaffId: 't-1', toStaffId: 't-2', status: 'pending'),
      ],
      alerts: [
        WorkloadAlert(id: 'alert-1', staffId: 't-2', kind: 'substitution_request', message: 'Cover requested', refId: 'sub-1'),
      ],
      fairness: WorkloadFairness(dutyCounts: [WorkloadStaffCount(staffId: 't-1', count: 1)], min: 1, max: 1, range: 0),
    );

Future<void> _pump(
  WidgetTester tester,
  WorkloadRepository repository, {
  bool canWrite = true,
  bool? forceUrdu,
}) async {
  tester.view.physicalSize = const Size(1200, 1000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: WorkloadScreen(repository: repository, canWrite: canWrite, forceUrdu: forceUrdu),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('workload repository outbox', () {
    test('offline failure keeps items, then drops a conflict and syncs later items', () async {
      final source = FakeWorkloadSource()..offline = true;
      final repository = WorkloadRepository(source: source);

      await expectLater(
        repository.addSlot(const WorkloadSlotDraft(operationId: 'op-1', staffId: 't-1', subject: 'math', day: 'mon', period: 1)),
        throwsA(isA<WorkloadRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      await expectLater(
        repository.addSlot(const WorkloadSlotDraft(operationId: 'op-2', staffId: 't-2', subject: 'math', day: 'mon', period: 2)),
        throwsA(isA<WorkloadRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      expect(repository.pending().pendingCount, 2);

      source.offline = false;
      source.pendingConflictCalls = 0;
      final first = await repository.flush();
      expect(first.sent, 2);
      expect(first.pending, 0);
      expect(first.lastError, isNull);

      source.offline = true;
      await expectLater(
        repository.addSlot(const WorkloadSlotDraft(operationId: 'op-3', staffId: 't-1', subject: 'math', day: 'mon', period: 1)),
        throwsA(isA<WorkloadRepositoryException>()),
      );
      await expectLater(
        repository.addDuty(const WorkloadDutyDraft(operationId: 'op-4', staffId: 't-2', kind: 'gate', date: '2027-03-15')),
        throwsA(isA<WorkloadRepositoryException>()),
      );
      expect(repository.pending().pendingCount, 2);

      source.offline = false;
      source.pendingConflictCalls = 1;
      final second = await repository.flush();
      expect(second.sent, 1);
      expect(second.pending, 0);
      expect(second.lastErrorCode, 'slot_conflict');
      expect(second.hasConflict, true);
      expect(source.dutyCalls, 1);
    });

    test('same operation id with a different payload is refused before sending', () async {
      final source = FakeWorkloadSource()..offline = true;
      final repository = WorkloadRepository(source: source);
      await expectLater(
        repository.addSlot(const WorkloadSlotDraft(operationId: 'op-1', staffId: 't-1', subject: 'math', day: 'mon', period: 1)),
        throwsA(isA<WorkloadRepositoryException>()),
      );
      await expectLater(
        repository.queueOperation(
          operationId: 'op-1',
          kind: 'slot_add',
          payload: const WorkloadSlotDraft(operationId: 'op-1', staffId: 't-9', subject: 'math', day: 'mon', period: 1).toJson(),
        ),
        throwsA(isA<WorkloadRepositoryException>().having((e) => e.code, 'code', 'operation_conflict')),
      );
      expect(source.slotCalls, 0);
    });
  });

  group('workload screen', () {
    testWidgets('read-only role sees load warning, documents queue and no write forms', (tester) async {
      final source = FakeWorkloadSource()..overview = _sampleOverview();
      await _pump(tester, WorkloadRepository(source: source), canWrite: false);

      expect(find.byKey(const Key('workload-read-only')), findsOneWidget);
      expect(find.byKey(const Key('workload-overload-t-1')), findsOneWidget);
      expect(find.byKey(const Key('workload-load-t-1')), findsOneWidget);
      expect(find.byKey(const Key('workload-sub-sub-1')), findsOneWidget);
      expect(find.byKey(const Key('workload-duty-duty-1')), findsOneWidget);
      expect(find.byKey(const Key('workload-fairness')), findsOneWidget);
      expect(find.byKey(const Key('workload-alert-alert-1')), findsOneWidget);
      expect(find.byKey(const Key('workload-slot-save')), findsNothing);
      expect(find.byKey(const Key('workload-sub-save')), findsNothing);
      expect(find.byKey(const Key('workload-duty-save')), findsNothing);
      expect(find.byKey(const Key('workload-sub-accept-sub-1')), findsNothing);
      expect(find.byKey(const Key('workload-swap-approve-swap-1')), findsNothing);
    });

    testWidgets('offline slot save queues, then sync sends it and reloads', (tester) async {
      final source = FakeWorkloadSource();
      final repository = WorkloadRepository(source: source);
      await _pump(tester, repository);
      expect(find.byKey(const Key('workload-empty-loads')), findsOneWidget);

      source.offline = true;
      await tester.enterText(find.byKey(const Key('workload-slot-staff')), 't-1');
      await tester.enterText(find.byKey(const Key('workload-slot-subject')), 'math');
      await tester.ensureVisible(find.byKey(const Key('workload-slot-save')));
      await tester.tap(find.byKey(const Key('workload-slot-save')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('workload-action-error')), findsOneWidget);
      expect(repository.pending().pendingCount, 1);
      expect(find.byKey(const Key('workload-sync')), findsOneWidget);
      expect(find.byKey(const Key('workload-pending-banner')), findsOneWidget);

      // Retry while still offline keeps the queued item.
      await tester.tap(find.byKey(const Key('workload-sync')));
      await tester.pumpAndSettle();
      expect(repository.pending().pendingCount, 1);
      expect(find.byKey(const Key('workload-action-error')), findsOneWidget);

      source.offline = false;
      source.overview = _sampleOverview();
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 800));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('workload-sync')));
      await tester.tap(find.byKey(const Key('workload-sync')));
      await tester.pumpAndSettle();

      expect(repository.pending().pendingCount, 0);
      expect(find.byKey(const Key('workload-notice')), findsOneWidget);
      expect(find.byKey(const Key('workload-load-t-1')), findsOneWidget);
    });

    testWidgets('permission denial shows the denied state without forms', (tester) async {
      final source = _DeniedWorkloadSource();
      await _pump(tester, WorkloadRepository(source: source));

      expect(find.byKey(const Key('workload-denied')), findsOneWidget);
      expect(find.byKey(const Key('workload-slot-save')), findsNothing);
    });

    testWidgets('partial offline sync keeps the unsent item and retries it in order', (tester) async {
      final source = FakeWorkloadSource()..offline = true;
      final repository = WorkloadRepository(source: source);
      await expectLater(
        repository.addSlot(const WorkloadSlotDraft(operationId: 'p-1', staffId: 't-1', subject: 'math', day: 'mon', period: 1)),
        throwsA(isA<WorkloadRepositoryException>()),
      );
      await expectLater(
        repository.addDuty(const WorkloadDutyDraft(operationId: 'p-2', staffId: 't-2', kind: 'gate', date: '2027-03-15')),
        throwsA(isA<WorkloadRepositoryException>()),
      );
      expect(repository.pending().pendingCount, 2);
      source.offline = false;
      source.overview = _sampleOverview();
      source.offlineOnDutyCalls.add(1);
      await _pump(tester, repository);
      expect(find.byKey(const Key('workload-pending-banner')), findsOneWidget);

      await tester.tap(find.byKey(const Key('workload-sync')));
      await tester.pumpAndSettle();
      expect(repository.pending().pendingCount, 1);
      expect(source.slotCalls, 1);
      expect(source.dutyCalls, 1);
      expect(find.byKey(const Key('workload-pending-banner')), findsOneWidget);
      expect(find.byKey(const Key('workload-action-error')), findsOneWidget);
      expect(find.byKey(const Key('workload-notice')), findsOneWidget);

      source.offlineOnDutyCalls.clear();
      await tester.tap(find.byKey(const Key('workload-sync')));
      await tester.pumpAndSettle();
      expect(repository.pending().pendingCount, 0);
      expect(source.dutyCalls, 2);
      expect(find.byKey(const Key('workload-pending-banner')), findsNothing);
      expect(find.byKey(const Key('workload-action-error')), findsNothing);
      expect(find.byKey(const Key('workload-notice')), findsOneWidget);
    });

    testWidgets('conflict drop is shown and later queued changes still sync', (tester) async {
      final source = FakeWorkloadSource()..offline = true;
      final repository = WorkloadRepository(source: source);
      for (final entry in <List<String>>[
        <String>['c-1', '2027-03-15'],
        <String>['c-2', '2027-03-16'],
      ]) {
        await expectLater(
          repository.addDuty(WorkloadDutyDraft(operationId: entry[0], staffId: 't-1', kind: 'gate', date: entry[1])),
          throwsA(isA<WorkloadRepositoryException>()),
        );
      }
      source.offline = false;
      source.overview = _sampleOverview();
      source.conflictOnDutyCalls.add(1);
      await _pump(tester, repository);
      expect(find.byKey(const Key('workload-pending-banner')), findsOneWidget);

      await tester.tap(find.byKey(const Key('workload-sync')));
      await tester.pumpAndSettle();
      expect(repository.pending().pendingCount, 0);
      expect(source.dutyCalls, 2);
      expect(find.byKey(const Key('workload-conflict')), findsOneWidget);
      expect(find.byKey(const Key('workload-action-error')), findsOneWidget);
      expect(find.byKey(const Key('workload-notice')), findsOneWidget);
      expect(find.byKey(const Key('workload-pending-banner')), findsNothing);
    });

    testWidgets('offline load still shows queued changes and sync recovers', (tester) async {
      final source = FakeWorkloadSource()..offline = true;
      final repository = WorkloadRepository(source: source);
      await expectLater(
        repository.addDuty(const WorkloadDutyDraft(operationId: 'open-1', staffId: 't-1', kind: 'gate', date: '2027-03-15')),
        throwsA(isA<WorkloadRepositoryException>()),
      );
      await _pump(tester, repository);
      expect(find.byKey(const Key('workload-error')), findsOneWidget);
      expect(find.byKey(const Key('workload-pending-banner')), findsOneWidget);

      source.offline = false;
      source.overview = _sampleOverview();
      await tester.tap(find.byKey(const Key('workload-sync')));
      await tester.pumpAndSettle();
      expect(repository.pending().pendingCount, 0);
      expect(find.byKey(const Key('workload-pending-banner')), findsNothing);
      expect(find.byKey(const Key('workload-load-t-1')), findsOneWidget);
    });

    testWidgets('Urdu state renders right-to-left with Urdu labels', (tester) async {
      final source = FakeWorkloadSource()..overview = _sampleOverview();
      await _pump(tester, WorkloadRepository(source: source), canWrite: false, forceUrdu: true);
      final context = tester.element(find.byKey(const Key('workload-title')));
      expect(Directionality.of(context), TextDirection.rtl);
      expect(find.text('ورک لوڈ، متبادل اور ڈیوٹی روسٹر'), findsOneWidget);
      expect(find.byKey(const Key('workload-read-only')), findsOneWidget);
      expect(find.byKey(const Key('workload-slot-save')), findsNothing);
    });
  });
}

class _DeniedWorkloadSource extends FakeWorkloadSource {
  @override
  Future<WorkloadOverview> loadOverview() async {
    throw const WorkloadRepositoryException('permission_denied', 'You do not have permission for this action.');
  }
}
