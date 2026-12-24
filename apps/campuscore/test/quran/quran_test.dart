import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campuscore_app/features/quran/quran_models.dart';
import 'package:campuscore_app/features/quran/quran_repository.dart';
import 'package:campuscore_app/features/quran/quran_screen.dart';
import 'package:campuscore_app/features/quran/workspace_quran_outbox_store.dart';

const String _arabic = 'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ';

Widget _host(Widget child) => MaterialApp(home: child);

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

class FakeQuranSource implements QuranDataSource {
  bool offline = false;
  bool closeLoad = false;
  bool permissionDenied = false;
  bool rejectDuplicate = false;
  int logCalls = 0;
  int assignCalls = 0;
  int revisionCalls = 0;
  int reviewCalls = 0;

  QuranOverview overview = const QuranOverview();
  StudentProgress progress = const StudentProgress(
    studentId: 's-1', track: 'hifz', sabaqCount: 2, sabqiCount: 1, manzilCount: 0,
    revisionDebt: 1, revisionDue: 1, streakDays: 2, progressPercent: 50,
    latestRemark: 'Ghunnah clear',
    portions: <PortionProgress>[
      PortionProgress(portion: 'Al-Fatiha 1-7', para: 1, ruku: 1, lastKind: 'sabqi', arabicText: _arabic, tajweedRemark: 'Ghunnah clear'),
    ],
  );
  final List<QuranLogDraft> logged = <QuranLogDraft>[];

  Future<T> _guard<T>(T Function() action) async {
    if (closeLoad) await Completer<T>().future;
    if (permissionDenied) {
      throw const QuranRepositoryException('permission_denied', 'You do not have permission for this action.');
    }
    if (offline) {
      throw const QuranRepositoryException('offline', 'This device cannot reach the server.');
    }
    return action();
  }

  @override
  Future<QuranOverview> loadOverview() => _guard(() => overview);

  @override
  Future<QuranLog> recordLog(QuranLogDraft draft) => _guard(() {
        logCalls++;
        if (rejectDuplicate) throw const QuranRepositoryException('duplicate_log', 'This portion is already recorded for that day and kind.');
        final existing = logged.where((item) => item.operationId == draft.operationId).toList();
        if (existing.isNotEmpty) return _toLog(existing.first);
        logged.add(draft);
        final log = _toLog(draft);
        overview = QuranOverview(
          logs: <QuranLog>[...overview.logs, log],
          assignments: overview.assignments,
          workloads: overview.workloads,
          revisions: overview.revisions,
          parentPolicy: overview.parentPolicy,
        );
        return log;
      });

  QuranLog _toLog(QuranLogDraft draft) => QuranLog(
        id: 'log-${draft.operationId}',
        studentId: draft.studentId,
        track: draft.track,
        kind: draft.kind,
        portion: draft.portion,
        para: draft.para,
        ruku: draft.ruku,
        arabicText: draft.arabicText,
        tajweedRemark: draft.tajweedRemark,
        qariId: draft.qariId.isEmpty ? 'qari-1' : draft.qariId,
        entryDate: draft.entryDate,
      );

  @override
  Future<QuranOverview> assignQari(QuranAssignDraft draft) => _guard(() {
        assignCalls++;
        final item = QuranAssignment(
          id: 'assign-$assignCalls',
          studentId: draft.studentId,
          qariId: draft.qariId.isEmpty ? 'qari-1' : draft.qariId,
          track: draft.track,
          fromDate: '2027-03-10',
          active: true,
          reason: draft.reason,
        );
        overview = QuranOverview(
          logs: overview.logs,
          assignments: <QuranAssignment>[...overview.assignments, item],
          workloads: overview.workloads,
          revisions: overview.revisions,
          parentPolicy: overview.parentPolicy,
        );
        return overview;
      });

  @override
  Future<RevisionItem> saveRevision(QuranRevisionDraft draft) => _guard(() {
        revisionCalls++;
        final item = RevisionItem(
          id: 'rev-$revisionCalls',
          studentId: draft.studentId,
          qariId: 'qari-1',
          portion: draft.portion,
          arabicText: draft.arabicText,
          cycleDays: draft.cycleDays,
          dueDate: '2027-03-10',
          status: 'scheduled',
        );
        overview = QuranOverview(
          logs: overview.logs,
          assignments: overview.assignments,
          workloads: overview.workloads,
          revisions: <RevisionItem>[...overview.revisions, item],
          parentPolicy: overview.parentPolicy,
        );
        return item;
      });

  @override
  Future<RevisionItem> reviewRevision(String revisionId, QuranReviewDraft draft) => _guard(() {
        reviewCalls++;
        final current = overview.revisions.firstWhere((item) => item.id == revisionId);
        final updated = RevisionItem(
          id: current.id,
          studentId: current.studentId,
          qariId: current.qariId,
          portion: current.portion,
          arabicText: current.arabicText,
          cycleDays: draft.result == 'weak' ? 2 : current.cycleDays,
          dueDate: '2027-03-12',
          strength: draft.result == 'weak' ? 0 : current.strength + 1,
          weakCount: draft.result == 'weak' ? current.weakCount + 1 : current.weakCount,
          status: 'scheduled',
        );
        overview = QuranOverview(
          logs: overview.logs,
          assignments: overview.assignments,
          workloads: overview.workloads,
          revisions: <RevisionItem>[for (final item in overview.revisions) item.id == updated.id ? updated : item],
          parentPolicy: overview.parentPolicy,
        );
        return updated;
      });

  @override
  Future<ParentPolicy> saveParentPolicy(ParentPolicy policy, {required String operationId}) => _guard(() {
        overview = QuranOverview(
          logs: overview.logs,
          assignments: overview.assignments,
          workloads: overview.workloads,
          revisions: overview.revisions,
          parentPolicy: policy,
        );
        return policy;
      });

  @override
  Future<StudentProgress> loadProgress(String studentId) => _guard(() => progress);
}

void main() {
  test('workspace outbox persists the T1 Quran queue across restart', () async {
    final meta = _FakeWorkspaceMeta();
    final store = WorkspaceQuranOutboxStore(execute: meta.execute, select: meta.select);
    final source = FakeQuranSource()..offline = true;
    final repository = QuranRepository(source: source, outbox: store);
    await expectLater(
      repository.recordLog(const QuranLogDraft(
        operationId: 'workspace-log', studentId: 's-1', track: 'hifz', kind: 'sabaq',
        portion: 'Al-Mulk', arabicText: _arabic, entryDate: '2027-03-10',
      )),
      throwsA(isA<QuranRepositoryException>()),
    );
    expect(meta.values.containsKey(WorkspaceQuranOutboxStore.key), isTrue);
    final reloaded = QuranRepository(source: FakeQuranSource(), outbox: WorkspaceQuranOutboxStore(execute: meta.execute, select: meta.select));
    expect(reloaded.pending().pendingCount, 1);
    expect(reloaded.pending().items.single.operationId, 'workspace-log');
    expect(reloaded.pending().items.single.payload['arabicText'], _arabic);
  });

  test('repository replays offline write once and flags operation id conflict', () async {
    final source = FakeQuranSource()..offline = true;
    final repository = QuranRepository(source: source);
    const draft = QuranLogDraft(
      operationId: 'log-op-1', studentId: 's-1', track: 'hifz', kind: 'sabaq',
      portion: 'Al-Mulk', arabicText: _arabic, entryDate: '2027-03-10',
    );
    await expectLater(repository.recordLog(draft), throwsA(isA<QuranRepositoryException>()));
    await expectLater(repository.recordLog(draft), throwsA(isA<QuranRepositoryException>()));
    expect(repository.pending().pendingCount, 1);
    const changed = QuranLogDraft(
      operationId: 'log-op-1', studentId: 's-1', track: 'hifz', kind: 'sabaq',
      portion: 'Al-Mulk 2', entryDate: '2027-03-10',
    );
    await expectLater(
      repository.recordLog(changed),
      throwsA(predicate((error) => error is QuranRepositoryException && error.code == 'operation_conflict')),
    );
    source.offline = false;
    final synced = await repository.queueOperation(operationId: 'log-op-1', kind: 'log_record', payload: draft.toJson());
    expect(synced.pending, 0);
    expect(source.logCalls, 1);
    expect(repository.pending().pendingCount, 0);
  });

  testWidgets('screen shows loading, permission denied and error with retry', (tester) async {
    final loadingSource = FakeQuranSource()..closeLoad = true;
    await tester.pumpWidget(_host(QuranScreen(key: UniqueKey(), repository: QuranRepository(source: loadingSource))));
    expect(find.byKey(const Key('quran-loading')), findsOneWidget);

    final deniedSource = FakeQuranSource()..permissionDenied = true;
    await tester.pumpWidget(_host(QuranScreen(key: UniqueKey(), repository: QuranRepository(source: deniedSource))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quran-permission-denied')), findsOneWidget);

    final offlineSource = FakeQuranSource()..offline = true;
    await tester.pumpWidget(_host(QuranScreen(key: UniqueKey(), repository: QuranRepository(source: offlineSource))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quran-load-error')), findsOneWidget);
    expect(find.byKey(const Key('quran-retry')), findsOneWidget);
  });

  testWidgets('screen records sabaq offline, shows Arabic diacritics, Qari, revision and parent view', (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeQuranSource();
    final repository = QuranRepository(source: source);
    await tester.pumpWidget(_host(QuranScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quran-empty-logs')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('quran-log-student')), 's-1');
    await tester.enterText(find.byKey(const Key('quran-log-portion')), 'Al-Mulk');
    await tester.enterText(find.byKey(const Key('quran-log-arabic')), _arabic);
    await tester.enterText(find.byKey(const Key('quran-log-date')), '2027-03-10');
    await tester.ensureVisible(find.byKey(const Key('quran-log-save')));
    await tester.tap(find.byKey(const Key('quran-log-save')));
    await tester.pumpAndSettle();
    expect(source.logCalls, 1);

    await tester.enterText(find.byKey(const Key('quran-progress-student')), 's-1');
    await tester.ensureVisible(find.byKey(const Key('quran-progress-load')));
    await tester.tap(find.byKey(const Key('quran-progress-load')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quran-progress-summary')), findsOneWidget);
    expect(find.textContaining('Revision debt'), findsOneWidget);
    expect(find.text(_arabic), findsWidgets);

    source.offline = true;
    await tester.enterText(find.byKey(const Key('quran-log-portion')), 'An-Naba');
    await tester.ensureVisible(find.byKey(const Key('quran-log-save')));
    await tester.tap(find.byKey(const Key('quran-log-save')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 1);
    expect(find.byKey(const Key('quran-pending-banner')), findsOneWidget);
    source.offline = false;

    await tester.tap(find.byKey(const Key('quran-tab-qaris')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('quran-assign-student')), 's-1');
    await tester.enterText(find.byKey(const Key('quran-assign-qari')), 'qari-1');
    await tester.ensureVisible(find.byKey(const Key('quran-assign-save')));
    await tester.tap(find.byKey(const Key('quran-assign-save')));
    await tester.pumpAndSettle();
    expect(source.assignCalls, 1);

    await tester.tap(find.byKey(const Key('quran-tab-revision')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('quran-plan-student')), 's-1');
    await tester.enterText(find.byKey(const Key('quran-plan-portion')), 'Al-Mulk');
    await tester.ensureVisible(find.byKey(const Key('quran-plan-save')));
    await tester.tap(find.byKey(const Key('quran-plan-save')));
    await tester.pumpAndSettle();
    expect(source.revisionCalls, 1);
    await tester.ensureVisible(find.byKey(const Key('quran-review-weak-rev-1')));
    await tester.tap(find.byKey(const Key('quran-review-weak-rev-1')));
    await tester.pumpAndSettle();
    expect(source.reviewCalls, 1);
    expect(find.textContaining('weak 1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('quran-tab-parent')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quran-parent-note')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('quran-policy-visibility')), 'detailed');
    await tester.ensureVisible(find.byKey(const Key('quran-policy-save')));
    await tester.tap(find.byKey(const Key('quran-policy-save')));
    await tester.pumpAndSettle();
    expect(source.overview.parentPolicy.visibility, 'detailed');
  });

  test('repository maps rule conflicts and keeps queue while source stays down', () async {
    final source = FakeQuranSource()..rejectDuplicate = true;
    final repository = QuranRepository(source: source);
    await expectLater(
      repository.recordLog(const QuranLogDraft(
        operationId: 'dup', studentId: 's-1', track: 'hifz', kind: 'sabaq', portion: 'Al-Mulk', entryDate: '2027-03-10',
      )),
      throwsA(predicate((error) => error is QuranRepositoryException && error.isRuleConflict)),
    );
    expect(repository.pending().pendingCount, 0);
  });

  testWidgets('read-only Urdu layout hides write forms', (tester) async {
    final source = FakeQuranSource();
    await tester.pumpWidget(_host(QuranScreen(
      repository: QuranRepository(source: source),
      canWrite: false,
      forceUrdu: true,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('quran-readonly')), findsOneWidget);
    expect(find.byKey(const Key('quran-log-save')), findsNothing);
    expect(find.text('قرآن اور حفظ کی پیش رفت'), findsOneWidget);
    expect(find.byKey(const Key('quran-tab-progress')), findsOneWidget);
  });
}
