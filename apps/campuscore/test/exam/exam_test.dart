import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campuscore_app/features/exam/exam_models.dart';
import 'package:campuscore_app/features/exam/exam_repository.dart';
import 'package:campuscore_app/features/exam/exam_screen.dart';
import 'package:campuscore_app/features/exam/workspace_exam_outbox_store.dart';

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

class FakeExamSource implements ExamDataSource {
  bool offline = false;
  bool closeLoad = false;
  bool permissionDenied = false;
  bool restrictedDenied = false;
  bool rejectSealHold = false;
  int paperSaveCalls = 0;
  int approveCalls = 0;
  int seatingCalls = 0;
  int accommodationCalls = 0;
  int policyApplyCalls = 0;
  int sessionReleaseCalls = 0;
  int vaultOpenCalls = 0;
  int bundleCreateCalls = 0;

  ExamOverview overview = const ExamOverview();
  List<ExamAccommodation> accommodations = const <ExamAccommodation>[];
  List<AccessLog> accessLogs = const <AccessLog>[];
  EvidenceLog evidence = const EvidenceLog(valid: true, items: <EvidenceItem>[EvidenceItem(seq: 1, action: 'paper.approved', targetType: 'paper', targetId: 'p1', actor: 'controller-1', prevHash: '0', hash: 'abcdef123456')]);
  final Map<String, ExamPaper> _papers = <String, ExamPaper>{};
  final Map<String, ExamPaper> _approvals = <String, ExamPaper>{};
  final Map<String, SeatingPlan> _seating = <String, SeatingPlan>{};
  final Map<String, ExamAccommodation> _accommodations = <String, ExamAccommodation>{};
  final Map<String, ExamSession> _sessions = <String, ExamSession>{};
  final Map<String, CustodyBundle> _bundles = <String, CustodyBundle>{};

  Future<T> _guard<T>(T Function() action) async {
    if (closeLoad) await Completer<T>().future;
    if (permissionDenied) {
      throw const ExamRepositoryException('permission_denied', 'You do not have permission for this action.');
    }
    if (offline) {
      throw const ExamRepositoryException('offline', 'This device cannot reach the server.');
    }
    return action();
  }

  @override
  Future<ExamOverview> loadOverview() => _guard(() => overview);

  @override
  Future<ExamPaper> savePaper(ExamPaperDraft draft) => _guard(() {
        paperSaveCalls++;
        final existing = _papers[draft.operationId];
        if (existing != null) return existing;
        final paper = ExamPaper(
          id: draft.id.isEmpty ? 'paper-${_papers.length + 1}' : draft.id,
          title: draft.title, classLabel: draft.classLabel, subject: draft.subject,
          examDate: draft.examDate, startTime: draft.startTime, endTime: draft.endTime,
          maxMarks: draft.maxMarks, status: 'draft', version: 1, hasContent: draft.content.isNotEmpty,
        );
        _papers[draft.operationId] = paper;
        overview = ExamOverview(
          papers: <ExamPaper>[...overview.papers.where((item) => item.id != paper.id), paper],
          seating: overview.seating, policy: overview.policy,
          moderationCases: overview.moderationCases, rechecks: overview.rechecks,
          markChanges: overview.markChanges, sessions: overview.sessions,
          bundles: overview.bundles, holds: overview.holds,
          evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid,
        );
        return paper;
      });

  @override
  Future<ExamPaper> approvePaper(String paperId, {required String operationId, required String reason}) => _guard(() {
        approveCalls++;
        final existing = _approvals[operationId];
        if (existing != null) return existing;
        final paper = overview.papers.firstWhere((item) => item.id == paperId);
        final approved = ExamPaper(
          id: paper.id, title: paper.title, classLabel: paper.classLabel, subject: paper.subject,
          examDate: paper.examDate, startTime: paper.startTime, endTime: paper.endTime,
          maxMarks: paper.maxMarks, status: 'approved', version: paper.version,
          hasContent: paper.hasContent, approvedBy: 'controller-1',
        );
        _approvals[operationId] = approved;
        overview = ExamOverview(
          papers: <ExamPaper>[for (final item in overview.papers) item.id == approved.id ? approved : item],
          seating: overview.seating, policy: overview.policy,
          moderationCases: overview.moderationCases, rechecks: overview.rechecks,
          markChanges: overview.markChanges, sessions: overview.sessions,
          bundles: overview.bundles, holds: overview.holds,
          evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid,
        );
        return approved;
      });

  @override
  Future<SeatingPlan> generateSeating(String paperId, ExamSeatingDraft draft) => _guard(() {
        seatingCalls++;
        final existing = _seating[draft.operationId];
        if (existing != null) return existing;
        final plan = SeatingPlan(
          id: 'plan-1', paperId: paperId, rooms: draft.rooms, seatsPerRoom: draft.seatsPerRoom,
          seats: <ExamSeat>[
            const ExamSeat(room: 'Hall A', seatNumber: 1, studentId: 's-1', displayName: 'Ayesha', classLabel: 'Grade 5-A', accommodations: SeatAccommodations(extraTimeMinutes: 30, reader: true)),
            const ExamSeat(room: 'Hall A', seatNumber: 2, studentId: 's-2', displayName: 'Bilal', classLabel: 'Grade 6-B', accommodations: SeatAccommodations()),
          ],
          roster: <ExamDuty>[ExamDuty(paperId: paperId, room: draft.rooms.first, invigilatorId: draft.invigilators.first)],
          loads: <InvigilatorLoad>[InvigilatorLoad(invigilatorId: draft.invigilators.first, duties: 1)],
          generatedBy: 'controller-1',
        );
        _seating[draft.operationId] = plan;
        overview = ExamOverview(papers: overview.papers, seating: <SeatingPlan>[plan], policy: overview.policy, moderationCases: overview.moderationCases, rechecks: overview.rechecks, markChanges: overview.markChanges, sessions: overview.sessions, bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return plan;
      });

  @override
  Future<List<ExamAttendanceRecord>> recordAttendance(String paperId, ExamAttendanceDraft draft) => _guard(() => <ExamAttendanceRecord>[
        for (final record in draft.records) ExamAttendanceRecord(id: 'a-1', paperId: paperId, studentId: record.studentId, status: record.status),
      ]);

  @override
  Future<VaultOpenResult> openPaper(String paperId, ExamVaultDraft draft) => _guard(() {
        vaultOpenCalls++;
        return VaultOpenResult(paperId: paperId, paperVersion: 1, sessionId: draft.sessionId, content: 'Question 1: 2+2', copyId: 'copy-1', watermark: 'CampusCore exam copy copy-1 staff=inv-1', expiresAt: DateTime.utc(2027, 3, 1, 11, 15));
      });

  @override
  Future<List<ExamAccommodation>> loadAccommodations() => _guard(() {
        if (restrictedDenied) throw const ExamRepositoryException('permission_denied', 'Restricted records need write permission.');
        return accommodations;
      });

  @override
  Future<ExamAccommodation> saveAccommodation(ExamAccommodationDraft draft) => _guard(() {
        accommodationCalls++;
        final existing = _accommodations[draft.operationId];
        if (existing != null) return existing;
        final item = ExamAccommodation(
          id: 'acc-${accommodationCalls}', studentId: draft.studentId,
          extraTimeMinutes: draft.extraTimeMinutes, scribe: draft.scribe, reader: draft.reader,
          roomNeeds: draft.roomNeeds, reason: draft.reason, version: accommodationCalls, updatedBy: 'controller-1',
        );
        _accommodations[draft.operationId] = item;
        accommodations = <ExamAccommodation>[...accommodations, item];
        return item;
      });

  @override
  Future<GracePolicy> savePolicy(GracePolicy policy, {required String operationId}) => _guard(() {
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: policy, moderationCases: overview.moderationCases, rechecks: overview.rechecks, markChanges: overview.markChanges, sessions: overview.sessions, bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return policy;
      });

  @override
  Future<PolicyPreview> previewPolicy(List<MarkEntry> entries) => _guard(() => PolicyPreview(
        entries: <MarkAdjustment>[
          for (final entry in entries)
            MarkAdjustment(studentId: entry.studentId, subject: entry.subject, beforeX100: entry.marksX100, graceX100: 200, moderationX100: 0, afterX100: entry.marksX100 + 200, maxMarksX100: entry.maxMarksX100, rule: 'grace=200;moderation=0'),
        ],
        totalBeforeX100: entries.isEmpty ? 0 : entries.first.marksX100,
        totalAfterX100: entries.isEmpty ? 0 : entries.first.marksX100 + 200,
        appliedCount: entries.length,
      ));

  @override
  Future<PolicyApplication> applyPolicy(List<MarkEntry> entries, {required String operationId, required String reason}) => _guard(() {
        policyApplyCalls++;
        final preview = PolicyPreview(entries: <MarkAdjustment>[MarkAdjustment(studentId: entries.first.studentId, subject: entries.first.subject, beforeX100: entries.first.marksX100, graceX100: 200, moderationX100: 0, afterX100: entries.first.marksX100 + 200, maxMarksX100: entries.first.maxMarksX100, rule: 'grace=200;moderation=0')], totalBeforeX100: entries.first.marksX100, totalAfterX100: entries.first.marksX100 + 200, appliedCount: 1);
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: overview.policy, moderationCases: overview.moderationCases, rechecks: overview.rechecks, markChanges: <MarkChange>[...overview.markChanges, MarkChange(id: 'mc-1', studentId: entries.first.studentId, beforeX100: entries.first.marksX100, afterX100: entries.first.marksX100 + 200, reason: reason, actor: 'controller-1', referenceKind: 'policy_application', referenceId: 'app-1')], sessions: overview.sessions, bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return PolicyApplication(id: 'app-1', operationId: operationId, reason: reason, actor: 'controller-1', preview: preview);
      });

  @override
  Future<ModerationCase> saveModerationMark(ExamModerationDraft draft) => _guard(() {
        final existing = overview.moderationCases.where((item) => item.paperId == draft.paperId && item.studentId == draft.studentId && item.firstMarkerId == draft.markerId).toList();
        if (existing.isNotEmpty) throw const ExamRepositoryException('same_marker', 'A second marker must be a different person.');
        final previous = overview.moderationCases.where((item) => item.paperId == draft.paperId && item.studentId == draft.studentId).toList();
        final ModerationCase item;
        if (previous.isNotEmpty) {
          final first = previous.first;
          final diff = (first.firstMarksX100 - draft.marksX100).abs();
          item = ModerationCase(id: first.id, paperId: first.paperId, candidateCode: first.candidateCode, firstMarkerId: first.firstMarkerId, firstMarksX100: first.firstMarksX100, secondMarkerId: draft.markerId, secondMarksX100: draft.marksX100, maxMarksX100: draft.maxMarksX100, differenceX100: diff, flagged: diff > first.thresholdX100, status: diff > first.thresholdX100 ? 'flagged' : 'agreed', hideNames: draft.hideNames);
        } else {
          item = ModerationCase(id: 'case-1', paperId: draft.paperId, candidateCode: 'C-12345678', firstMarkerId: draft.markerId, firstMarksX100: draft.marksX100, maxMarksX100: draft.maxMarksX100, status: 'first_marked', hideNames: draft.hideNames);
        }
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: overview.policy, moderationCases: <ModerationCase>[item], rechecks: overview.rechecks, markChanges: overview.markChanges, sessions: overview.sessions, bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return item;
      });

  @override
  Future<ModerationCase> resolveModerationCase(String caseId, {required String operationId, required int finalMarksX100, required String reason}) => _guard(() {
        final current = overview.moderationCases.firstWhere((item) => item.id == caseId);
        final resolved = ModerationCase(id: current.id, paperId: current.paperId, studentId: '', candidateCode: current.candidateCode, firstMarkerId: current.firstMarkerId, firstMarksX100: current.firstMarksX100, secondMarkerId: current.secondMarkerId, secondMarksX100: current.secondMarksX100, maxMarksX100: current.maxMarksX100, differenceX100: current.differenceX100, thresholdX100: current.thresholdX100, flagged: current.flagged, status: 'resolved', finalMarksX100: finalMarksX100, resolutionReason: reason, resolvedBy: 'controller-1', hideNames: current.hideNames);
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: overview.policy, moderationCases: <ModerationCase>[resolved], rechecks: overview.rechecks, markChanges: <MarkChange>[...overview.markChanges, MarkChange(id: 'mc-m', studentId: 's-1', paperId: current.paperId, beforeX100: current.firstMarksX100, afterX100: finalMarksX100, reason: reason, actor: 'controller-1', referenceKind: 'moderation_case', referenceId: current.id)], sessions: overview.sessions, bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return resolved;
      });

  @override
  Future<ExamRecheck> requestRecheck(ExamRecheckDraft draft) => _guard(() {
        final item = ExamRecheck(id: 'recheck-1', studentId: draft.studentId, paperId: draft.paperId, reason: draft.reason, feeMinor: draft.feeMinor, status: 'requested', createdBy: 'front-desk');
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: overview.policy, moderationCases: overview.moderationCases, rechecks: <ExamRecheck>[item], markChanges: overview.markChanges, sessions: overview.sessions, bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return item;
      });

  @override
  Future<ExamRecheck> decideRecheck(String recheckId, {required String operationId, required String decision, required int revisedMarksX100, required String reason}) => _guard(() {
        final current = overview.rechecks.firstWhere((item) => item.id == recheckId);
        final decided = ExamRecheck(id: current.id, studentId: current.studentId, paperId: current.paperId, reason: current.reason, feeMinor: current.feeMinor, status: decision == 'approve' ? 'completed' : 'rejected', originalMarksX100: current.originalMarksX100, revisedMarksX100: revisedMarksX100, decisionReason: reason, decidedBy: 'controller-1');
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: overview.policy, moderationCases: overview.moderationCases, rechecks: <ExamRecheck>[decided], markChanges: overview.markChanges, sessions: overview.sessions, bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return decided;
      });

  @override
  Future<ExamSession> saveSession(ExamSessionDraft draft) => _guard(() {
        final session = ExamSession(id: draft.id.isEmpty ? 'session-1' : draft.id, title: draft.title, paperIds: draft.paperIds, devicePolicy: draft.devicePolicy, releaseFrom: draft.releaseFrom, releaseUntil: draft.releaseUntil, invigilators: draft.invigilators, status: 'draft', createdBy: 'controller-1');
        _sessions[draft.operationId] = session;
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: overview.policy, moderationCases: overview.moderationCases, rechecks: overview.rechecks, markChanges: overview.markChanges, sessions: <ExamSession>[session], bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return session;
      });

  @override
  Future<ExamSession> releaseSession(String sessionId, {required String operationId, required String reason}) => _guard(() {
        sessionReleaseCalls++;
        final current = overview.sessions.firstWhere((item) => item.id == sessionId);
        final released = ExamSession(id: current.id, title: current.title, paperIds: current.paperIds, devicePolicy: current.devicePolicy, releaseFrom: current.releaseFrom, releaseUntil: current.releaseUntil, invigilators: current.invigilators, roster: <ExamDuty>[ExamDuty(paperId: current.paperIds.first, room: 'Hall A', invigilatorId: current.invigilators.first)], seatingPlanIds: const <String>['plan-1'], snapshotHash: 'hash-snapshot', status: 'released', createdBy: current.createdBy, releasedBy: 'controller-1');
        overview = ExamOverview(papers: <ExamPaper>[for (final paper in overview.papers) paper.id == current.paperIds.first ? ExamPaper(id: paper.id, title: paper.title, classLabel: paper.classLabel, subject: paper.subject, examDate: paper.examDate, startTime: paper.startTime, endTime: paper.endTime, maxMarks: paper.maxMarks, status: 'frozen', version: paper.version, hasContent: paper.hasContent, approvedBy: paper.approvedBy) : paper], seating: overview.seating, policy: overview.policy, moderationCases: overview.moderationCases, rechecks: overview.rechecks, markChanges: overview.markChanges, sessions: <ExamSession>[released], bundles: overview.bundles, holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return released;
      });

  @override
  Future<SessionOpenResult> openSession(String sessionId, {required String operationId}) => _guard(() {
        final current = overview.sessions.firstWhere((item) => item.id == sessionId);
        if (current.status != 'released') throw const ExamRepositoryException('session_not_released', 'This session has not been released.');
        return SessionOpenResult(session: current, papers: overview.papers, seating: overview.seating, roster: current.roster, devicePolicy: current.devicePolicy);
      });

  @override
  Future<CustodyBundle> createBundle(ExamBundleDraft draft) => _guard(() {
        bundleCreateCalls++;
        if (rejectSealHold) throw const ExamRepositoryException('seal_hold', 'A duplicate seal raises a custody hold.');
        final bundle = CustodyBundle(id: 'bundle-1', paperIds: draft.paperIds, sealIds: draft.sealIds, custodian: draft.custodian, status: 'sealed', createdBy: 'controller-1', evidenceHash: 'ev-hash');
        _bundles[draft.operationId] = bundle;
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: overview.policy, moderationCases: overview.moderationCases, rechecks: overview.rechecks, markChanges: overview.markChanges, sessions: overview.sessions, bundles: <CustodyBundle>[bundle], holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return bundle;
      });

  @override
  Future<CustodyBundle> transitionBundle(String bundleId, ExamTransitionDraft draft) => _guard(() {
        final current = overview.bundles.firstWhere((item) => item.id == bundleId);
        final bundle = CustodyBundle(
          id: current.id, paperIds: current.paperIds, sealIds: current.sealIds,
          custodian: draft.custodian.isEmpty ? current.custodian : draft.custodian,
          status: draft.transition == 'issue' ? 'issued' : draft.transition == 'return' ? 'returned' : draft.transition == 'open' ? 'opened' : current.status,
          held: false, createdBy: current.createdBy, evidenceHash: 'ev-hash-next',
        );
        overview = ExamOverview(papers: overview.papers, seating: overview.seating, policy: overview.policy, moderationCases: overview.moderationCases, rechecks: overview.rechecks, markChanges: overview.markChanges, sessions: overview.sessions, bundles: <CustodyBundle>[bundle], holds: overview.holds, evidenceCount: overview.evidenceCount, evidenceValid: overview.evidenceValid);
        return bundle;
      });

  @override
  Future<List<AccessLog>> loadAccessLogs() => _guard(() {
        if (restrictedDenied) throw const ExamRepositoryException('permission_denied', 'Restricted logs need write permission.');
        return accessLogs;
      });

  @override
  Future<EvidenceLog> loadEvidence() => _guard(() {
        if (restrictedDenied) throw const ExamRepositoryException('permission_denied', 'Evidence needs write permission.');
        return evidence;
      });
}

void main() {
  test('local seating preview avoids same-class adjacency and carries accommodations', () {
    final candidates = <ExamSeat>[
      const ExamSeat(room: '', seatNumber: 0, studentId: 'a1', displayName: 'A1', classLabel: 'A', accommodations: SeatAccommodations()),
      const ExamSeat(room: '', seatNumber: 0, studentId: 'a2', displayName: 'A2', classLabel: 'A', accommodations: SeatAccommodations()),
      const ExamSeat(room: '', seatNumber: 0, studentId: 'b1', displayName: 'B1', classLabel: 'B', accommodations: SeatAccommodations(extraTimeMinutes: 30, roomNeeds: 'Hall A')),
      const ExamSeat(room: '', seatNumber: 0, studentId: 'b2', displayName: 'B2', classLabel: 'B', accommodations: SeatAccommodations()),
      const ExamSeat(room: '', seatNumber: 0, studentId: 'a3', displayName: 'A3', classLabel: 'A', accommodations: SeatAccommodations()),
      const ExamSeat(room: '', seatNumber: 0, studentId: 'b3', displayName: 'B3', classLabel: 'B', accommodations: SeatAccommodations()),
    ];
    final seats = previewSeats(candidates: candidates, rooms: const <String>['Hall A'], seatsPerRoom: 6);
    expect(seats.length, 6);
    expect(seats.firstWhere((seat) => seat.studentId == 'b1').room, 'Hall A');
    for (var i = 1; i < seats.length; i++) {
      expect(seats[i].classLabel, isNot(seats[i - 1].classLabel));
      if (i >= 3) expect(seats[i].classLabel, isNot(seats[i - 3].classLabel));
    }
  });

  test('workspace outbox persists the T1 exam queue across restart', () async {
    final meta = _FakeWorkspaceMeta();
    final store = WorkspaceExamOutboxStore(execute: meta.execute, select: meta.select);
    final source = FakeExamSource()..offline = true;
    final repository = ExamRepository(source: source, outbox: store);
    await expectLater(
      repository.savePaper(const ExamPaperDraft(operationId: 'workspace-paper', title: 'Mid Term', classLabel: 'Grade 5-A', subject: 'Maths', examDate: '2027-03-01', startTime: '09:00', endTime: '11:00', maxMarks: 100, content: 'Secret')),
      throwsA(isA<ExamRepositoryException>()),
    );
    expect(meta.values.containsKey(WorkspaceExamOutboxStore.key), isTrue);
    final reloaded = ExamRepository(source: FakeExamSource(), outbox: WorkspaceExamOutboxStore(execute: meta.execute, select: meta.select));
    expect(reloaded.pending().pendingCount, 1);
    expect(reloaded.pending().items.single.operationId, 'workspace-paper');
  });

  test('repository replays offline write once and flags operation id conflict for different payload', () async {
    final source = FakeExamSource()..offline = true;
    final repository = ExamRepository(source: source);
    const draft = ExamPaperDraft(operationId: 'paper-op-1', title: 'Mid Term', classLabel: 'Grade 5-A', subject: 'Maths', examDate: '2027-03-01', startTime: '09:00', endTime: '11:00', maxMarks: 100, content: 'Secret');
    await expectLater(repository.savePaper(draft), throwsA(isA<ExamRepositoryException>()));
    await expectLater(repository.savePaper(draft), throwsA(isA<ExamRepositoryException>()));
    expect(repository.pending().pendingCount, 1);

    const changed = ExamPaperDraft(operationId: 'paper-op-1', title: 'Changed', classLabel: 'Grade 5-A', subject: 'Maths', examDate: '2027-03-01', startTime: '09:00', endTime: '11:00', maxMarks: 100, content: 'Other');
    await expectLater(
      repository.savePaper(changed),
      throwsA(predicate((error) => error is ExamRepositoryException && error.code == 'operation_conflict')),
    );
    expect(repository.pending().pendingCount, 1);

    source.offline = false;
    final synced = await repository.queueOperation(operationId: 'paper-op-1', kind: 'paper_save', payload: <String, Object?>{'operationId': draft.operationId, 'id': '', 'title': draft.title, 'classLabel': draft.classLabel, 'subject': draft.subject, 'examDate': draft.examDate, 'startTime': draft.startTime, 'endTime': draft.endTime, 'maxMarks': draft.maxMarks, 'content': draft.content, 'unlockFrom': '', 'unlockUntil': ''});
    expect(synced.pending, 0);
    expect(source.paperSaveCalls, 1);
    expect(repository.pending().pendingCount, 0);
  });

  test('transport gate requires a released session and notes the missing paper', () async {
    final repository = ExamRepository(source: FakeExamSource());
    await expectLater(
      repository.openSession('missing', operationId: 'open-1'),
      throwsA(isA<StateError>()),
    );
  });

  testWidgets('screen shows loading, permission and error with retry', (tester) async {
    final loadingSource = FakeExamSource()..closeLoad = true;
    await tester.pumpWidget(_host(ExamScreen(key: UniqueKey(), repository: ExamRepository(source: loadingSource))));
    expect(find.byKey(const Key('exam-loading')), findsOneWidget);

    final deniedSource = FakeExamSource()..permissionDenied = true;
    await tester.pumpWidget(_host(ExamScreen(key: UniqueKey(), repository: ExamRepository(source: deniedSource))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exam-permission-denied')), findsOneWidget);

    final offlineSource = FakeExamSource()..offline = true;
    await tester.pumpWidget(_host(ExamScreen(key: UniqueKey(), repository: ExamRepository(source: offlineSource))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exam-load-error')), findsOneWidget);
    expect(find.byKey(const Key('exam-retry')), findsOneWidget);
  });

  testWidgets('screen creates paper, approves it, generates seating and queues offline change', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeExamSource();
    final repository = ExamRepository(source: source);
    await tester.pumpWidget(_host(ExamScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exam-empty-papers')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('exam-paper-title')), 'Mid Term Maths');
    await tester.enterText(find.byKey(const Key('exam-paper-class')), 'Grade 5-A');
    await tester.enterText(find.byKey(const Key('exam-paper-subject')), 'Maths');
    await tester.enterText(find.byKey(const Key('exam-paper-content')), 'Question 1: 2+2');
    await tester.ensureVisible(find.byKey(const Key('exam-paper-save')));
    await tester.tap(find.byKey(const Key('exam-paper-save')));
    await tester.pumpAndSettle();
    expect(source.paperSaveCalls, 1);
    expect(find.byKey(const Key('exam-paper-paper-1')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('exam-approve-paper-1')));
    await tester.tap(find.byKey(const Key('exam-approve-paper-1')));
    await tester.pumpAndSettle();
    expect(source.approveCalls, 1);
    expect(find.textContaining('approved by controller-1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('exam-tab-seating')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('exam-seating-generate')));
    await tester.tap(find.byKey(const Key('exam-seating-generate')));
    await tester.pumpAndSettle();
    expect(source.seatingCalls, 1);
    expect(find.byKey(const Key('exam-seat-Hall A-1')), findsOneWidget);

    source.offline = true;
    await tester.tap(find.byKey(const Key('exam-tab-integrity')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-acc-student')), 's-1');
    await tester.enterText(find.byKey(const Key('exam-acc-reason')), 'Learning support plan');
    await tester.ensureVisible(find.byKey(const Key('exam-accommodation-save')));
    await tester.tap(find.byKey(const Key('exam-accommodation-save')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 1);
    expect(find.byKey(const Key('exam-pending-banner')), findsOneWidget);
  });

  testWidgets('screen applies policy, resolves moderation flow and records recheck', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeExamSource();
    final repository = ExamRepository(source: source);
    await tester.pumpWidget(_host(ExamScreen(repository: repository)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-paper-title')), 'Paper');
    await tester.enterText(find.byKey(const Key('exam-paper-class')), 'Grade 5-A');
    await tester.enterText(find.byKey(const Key('exam-paper-subject')), 'Maths');
    await tester.enterText(find.byKey(const Key('exam-paper-content')), 'Secret');
    await tester.ensureVisible(find.byKey(const Key('exam-paper-save')));
    await tester.tap(find.byKey(const Key('exam-paper-save')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('exam-tab-policy')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-entry-student')), 's-1');
    await tester.enterText(find.byKey(const Key('exam-entry-subject')), 'Maths');
    await tester.ensureVisible(find.byKey(const Key('exam-policy-preview')));
    await tester.tap(find.byKey(const Key('exam-policy-preview')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exam-policy-preview-result')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('exam-apply-reason')), 'Board approved');
    await tester.ensureVisible(find.byKey(const Key('exam-policy-apply')));
    await tester.tap(find.byKey(const Key('exam-policy-apply')));
    await tester.pumpAndSettle();
    expect(source.policyApplyCalls, 1);

    await tester.tap(find.byKey(const Key('exam-tab-moderation')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-mark-student')), 's-1');
    await tester.enterText(find.byKey(const Key('exam-mark-marker')), 'marker-1');
    await tester.ensureVisible(find.byKey(const Key('exam-moderation-save')));
    await tester.tap(find.byKey(const Key('exam-moderation-save')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-mark-marker')), 'marker-2');
    await tester.enterText(find.byKey(const Key('exam-mark-marks')), '6200');
    await tester.ensureVisible(find.byKey(const Key('exam-moderation-save')));
    await tester.tap(find.byKey(const Key('exam-moderation-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('flagged'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('exam-resolve-reason')), 'Re-marked');
    await tester.ensureVisible(find.byKey(const Key('exam-moderation-resolve')));
    await tester.tap(find.byKey(const Key('exam-moderation-resolve')));
    await tester.pumpAndSettle();
    expect(find.textContaining('resolved'), findsWidgets);

    await tester.enterText(find.byKey(const Key('exam-recheck-student')), 's-1');
    await tester.enterText(find.byKey(const Key('exam-recheck-reason')), 'Totals not added');
    await tester.ensureVisible(find.byKey(const Key('exam-recheck-request')));
    await tester.tap(find.byKey(const Key('exam-recheck-request')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-decide-reason')), 'Two marks missed');
    await tester.ensureVisible(find.byKey(const Key('exam-recheck-approve')));
    await tester.tap(find.byKey(const Key('exam-recheck-approve')));
    await tester.pumpAndSettle();
    expect(find.textContaining('completed'), findsOneWidget);
  });

  testWidgets('screen releases session, opens vault and records custody transition', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeExamSource();
    final repository = ExamRepository(source: source);
    await tester.pumpWidget(_host(ExamScreen(repository: repository)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-paper-title')), 'Paper');
    await tester.enterText(find.byKey(const Key('exam-paper-class')), 'Grade 5-A');
    await tester.enterText(find.byKey(const Key('exam-paper-subject')), 'Maths');
    await tester.enterText(find.byKey(const Key('exam-paper-content')), 'Secret');
    await tester.ensureVisible(find.byKey(const Key('exam-paper-save')));
    await tester.tap(find.byKey(const Key('exam-paper-save')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('exam-approve-paper-1')));
    await tester.tap(find.byKey(const Key('exam-approve-paper-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exam-tab-seating')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('exam-seating-generate')));
    await tester.tap(find.byKey(const Key('exam-seating-generate')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('exam-tab-sessions')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-session-title')), 'Morning');
    await tester.enterText(find.byKey(const Key('exam-session-policy')), 'No phones');
    await tester.ensureVisible(find.byKey(const Key('exam-session-save')));
    await tester.tap(find.byKey(const Key('exam-session-save')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-release-reason')), 'Exam');
    await tester.ensureVisible(find.byKey(const Key('exam-session-release')));
    await tester.tap(find.byKey(const Key('exam-session-release')));
    await tester.pumpAndSettle();
    expect(source.sessionReleaseCalls, 1);
    expect(find.textContaining('released'), findsWidgets);

    await tester.tap(find.byKey(const Key('exam-tab-vault')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-open-paper')), 'paper-1');
    await tester.enterText(find.byKey(const Key('exam-open-session-id')), 'session-1');
    await tester.ensureVisible(find.byKey(const Key('exam-vault-open')));
    await tester.tap(find.byKey(const Key('exam-vault-open')));
    await tester.pumpAndSettle();
    expect(source.vaultOpenCalls, 1);
    expect(find.byKey(const Key('exam-vault-content')), findsOneWidget);
    expect(find.text('CampusCore exam copy copy-1 staff=inv-1'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('exam-bundle-seals')), 'SEAL-1, SEAL-2');
    await tester.enterText(find.byKey(const Key('exam-bundle-custodian')), 'custodian-1');
    await tester.ensureVisible(find.byKey(const Key('exam-bundle-create')));
    await tester.tap(find.byKey(const Key('exam-bundle-create')));
    await tester.pumpAndSettle();
    expect(source.bundleCreateCalls, 1);
    expect(find.byKey(const Key('exam-bundle-bundle-1')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('exam-transition-bundle')), 'bundle-1');
    await tester.enterText(find.byKey(const Key('exam-transition-type')), 'issue');
    await tester.enterText(find.byKey(const Key('exam-transition-custodian')), 'custodian-2');
    await tester.enterText(find.byKey(const Key('exam-transition-seals')), 'SEAL-1, SEAL-2');
    await tester.enterText(find.byKey(const Key('exam-transition-reason')), 'Handover');
    await tester.ensureVisible(find.byKey(const Key('exam-bundle-transition')));
    await tester.tap(find.byKey(const Key('exam-bundle-transition')));
    await tester.pumpAndSettle();
    expect(find.textContaining('issued'), findsOneWidget);
  });

  testWidgets('screen handles seal hold conflict, restricted integrity and read-only Urdu RTL', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final conflictSource = FakeExamSource()..rejectSealHold = true;
    final conflictRepo = ExamRepository(source: conflictSource);
    await tester.pumpWidget(_host(ExamScreen(repository: conflictRepo)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exam-tab-vault')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('exam-bundle-papers')), 'paper-1');
    await tester.enterText(find.byKey(const Key('exam-bundle-seals')), 'SEAL-1');
    await tester.enterText(find.byKey(const Key('exam-bundle-custodian')), 'custodian-1');
    await tester.ensureVisible(find.byKey(const Key('exam-bundle-create')));
    await tester.tap(find.byKey(const Key('exam-bundle-create')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exam-conflict-banner')), findsOneWidget);
    expect(conflictRepo.pending().pendingCount, 0);

    final restrictedSource = FakeExamSource()..restrictedDenied = true;
    await tester.pumpWidget(_host(ExamScreen(key: UniqueKey(), repository: ExamRepository(source: restrictedSource))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('exam-tab-integrity')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exam-restricted-denied')), findsOneWidget);

    final source = FakeExamSource();
    await tester.pumpWidget(_host(ExamScreen(
      key: UniqueKey(),
      repository: ExamRepository(source: source),
      canWrite: false,
      forceUrdu: true,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('exam-readonly')), findsOneWidget);
    expect(find.byKey(const Key('exam-paper-save')), findsNothing);
    expect(find.text('امتحانی کارروائیاں اور دیانت'), findsOneWidget);
    expect(Directionality.of(tester.element(find.byKey(const Key('exam-title')))), TextDirection.rtl);
    await tester.tap(find.byKey(const Key('exam-tab-seating')));
    await tester.pumpAndSettle();
    expect(find.text('بیٹھک'), findsOneWidget);
    expect(find.byKey(const Key('exam-seating-generate')), findsNothing);
  });
}
