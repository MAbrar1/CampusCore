import 'dart:async';
import 'dart:convert';

import 'package:campuscore_app/features/staff/staff_models.dart';
import 'package:campuscore_app/features/staff/staff_repository.dart';
import 'package:campuscore_app/features/staff/staff_screen.dart';
import 'package:campuscore_app/features/staff/workspace_staff_outbox_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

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

class FakeStaffSource implements StaffDataSource {
  bool offline = false;
  bool closeLoad = false;
  bool permissionDenied = false;
  bool rejectConflict = false;
  int profileCalls = 0;
  int documentCalls = 0;
  int attendanceCalls = 0;
  final Set<String> rejectDates = <String>{};
  final Set<int> offlineOnAttendanceCalls = <int>{};
  int leaveCalls = 0;
  int decideLeaveCalls = 0;
  int requestCalls = 0;
  int decideRequestCalls = 0;
  int alertCalls = 0;

  StaffOverview overview = const StaffOverview();
  final List<String> seenPlaintexts = <String>[];

  Future<T> _guard<T>(T Function() action) async {
    if (closeLoad) await Completer<T>().future;
    if (permissionDenied) {
      throw const StaffRepositoryException('permission_denied', 'You do not have permission for this action.');
    }
    if (offline) {
      throw const StaffRepositoryException('offline', 'This device cannot reach the server.');
    }
    return action();
  }

  @override
  Future<StaffOverview> loadOverview() => _guard(() => overview);

  @override
  Future<StaffProfile> saveProfile(StaffProfileDraft draft) => _guard(() {
        profileCalls++;
        if (rejectConflict) {
          throw const StaffRepositoryException('duplicate_employee', 'This employee number is already in use.');
        }
        final profile = StaffProfile(
          id: 'staff-${profileCalls}',
          employeeNumber: draft.employeeNumber,
          legalName: draft.legalName,
          department: draft.department,
          designation: draft.designation,
          employmentStatus: draft.employmentStatus,
          contractEndDate: draft.contractEndDate,
        );
        overview = StaffOverview(
          profiles: <StaffProfile>[...overview.profiles, profile],
          documents: overview.documents,
          attendance: overview.attendance,
          leaves: overview.leaves,
          balances: overview.balances,
          requests: overview.requests,
          substitutions: overview.substitutions,
          contractAlerts: overview.contractAlerts,
        );
        return profile;
      });

  @override
  Future<StaffDocument> uploadDocument(String staffId, StaffDocumentDraft draft) => _guard(() {
        documentCalls++;
        seenPlaintexts.add(draft.plaintext);
        final document = StaffDocument(id: 'doc-$documentCalls', staffId: staffId, kind: draft.kind, label: draft.label);
        overview = StaffOverview(
          profiles: overview.profiles,
          documents: <StaffDocument>[...overview.documents, document],
          attendance: overview.attendance,
          leaves: overview.leaves,
          requests: overview.requests,
          substitutions: overview.substitutions,
          contractAlerts: overview.contractAlerts,
        );
        return document;
      });

  @override
  Future<StaffAttendance> recordAttendance(StaffAttendanceDraft draft) => _guard(() {
        attendanceCalls++;
        if (offlineOnAttendanceCalls.contains(attendanceCalls)) {
          throw const StaffRepositoryException('offline', 'This device cannot reach the server.');
        }
        if (rejectConflict || rejectDates.contains(draft.date)) {
          throw const StaffRepositoryException('duplicate_attendance', 'This staff member already has attendance for that day.');
        }
        final record = StaffAttendance(id: 'att-$attendanceCalls', staffId: draft.staffId, date: draft.date, method: draft.method, status: draft.status);
        overview = StaffOverview(
          profiles: overview.profiles,
          documents: overview.documents,
          attendance: <StaffAttendance>[...overview.attendance, record],
          leaves: overview.leaves,
          balances: overview.balances,
          requests: overview.requests,
          substitutions: overview.substitutions,
          contractAlerts: overview.contractAlerts,
        );
        return record;
      });

  @override
  Future<StaffLeave> createLeave(StaffLeaveDraft draft) => _guard(() {
        leaveCalls++;
        final leave = StaffLeave(
          id: 'leave-$leaveCalls', staffId: draft.staffId, leaveType: draft.leaveType,
          fromDate: draft.fromDate, toDate: draft.toDate, days: 2, reason: draft.reason,
        );
        overview = StaffOverview(
          profiles: overview.profiles,
          documents: overview.documents,
          attendance: overview.attendance,
          leaves: <StaffLeave>[...overview.leaves, leave],
          balances: overview.balances,
          requests: overview.requests,
          substitutions: overview.substitutions,
          contractAlerts: overview.contractAlerts,
        );
        return leave;
      });

  @override
  Future<StaffLeave> decideLeave(String leaveId, StaffDecisionDraft draft) => _guard(() {
        decideLeaveCalls++;
        final current = overview.leaves.firstWhere((item) => item.id == leaveId);
        final updated = StaffLeave(
          id: current.id, staffId: current.staffId, leaveType: current.leaveType,
          fromDate: current.fromDate, toDate: current.toDate, days: current.days,
          status: draft.decision == 'approve' ? 'approved' : 'rejected', reason: current.reason,
        );
        overview = StaffOverview(
          profiles: overview.profiles,
          documents: overview.documents,
          attendance: overview.attendance,
          leaves: <StaffLeave>[for (final item in overview.leaves) item.id == leaveId ? updated : item],
          balances: <StaffBalance>[
            StaffBalance(staffId: current.staffId, leaveType: 'casual', entitlement: 12, used: 2, remaining: 10),
          ],
          requests: overview.requests,
          substitutions: <StaffSubstitution>[
            if (draft.decision == 'approve') ...<StaffSubstitution>[
              StaffSubstitution(id: 'sub-1', staffId: current.staffId, date: current.fromDate, note: 'Cover needed'),
              StaffSubstitution(id: 'sub-2', staffId: current.staffId, date: current.toDate, note: 'Cover needed'),
            ],
          ],
          contractAlerts: overview.contractAlerts,
        );
        return updated;
      });

  @override
  Future<StaffRequest> createRequest(StaffRequestDraft draft) => _guard(() {
        requestCalls++;
        final request = StaffRequest(id: 'req-$requestCalls', staffId: draft.staffId, kind: draft.kind, note: draft.note);
        overview = StaffOverview(
          profiles: overview.profiles,
          documents: overview.documents,
          attendance: overview.attendance,
          leaves: overview.leaves,
          balances: overview.balances,
          requests: <StaffRequest>[...overview.requests, request],
          substitutions: overview.substitutions,
          contractAlerts: overview.contractAlerts,
        );
        return request;
      });

  @override
  Future<StaffRequest> decideRequest(String requestId, StaffDecisionDraft draft) => _guard(() {
        decideRequestCalls++;
        final current = overview.requests.firstWhere((item) => item.id == requestId);
        final updated = StaffRequest(
          id: current.id, staffId: current.staffId, kind: current.kind, note: current.note,
          status: draft.decision == 'approve' ? 'approved' : 'rejected',
          template: draft.decision == 'approve' ? 'Staff ${current.kind} for ${current.staffId}' : '',
        );
        overview = StaffOverview(
          profiles: overview.profiles,
          documents: overview.documents,
          attendance: overview.attendance,
          leaves: overview.leaves,
          balances: overview.balances,
          requests: <StaffRequest>[for (final item in overview.requests) item.id == requestId ? updated : item],
          substitutions: overview.substitutions,
          contractAlerts: overview.contractAlerts,
        );
        return updated;
      });

  @override
  Future<List<StaffContractAlert>> runContractAlerts(StaffAlertDraft draft) => _guard(() {
        alertCalls++;
        final alerts = <StaffContractAlert>[
          const StaffContractAlert(staffId: 'staff-1', employeeNumber: 'EMP-001', legalName: 'Ayesha Malik', contractEndDate: '2027-04-09', daysLeft: 20),
        ];
        overview = StaffOverview(
          profiles: overview.profiles,
          documents: overview.documents,
          attendance: overview.attendance,
          leaves: overview.leaves,
          balances: overview.balances,
          requests: overview.requests,
          substitutions: overview.substitutions,
          contractAlerts: alerts,
        );
        return alerts;
      });
}

void main() {
  test('workspace outbox persists the T1 staff queue across restart', () async {
    final meta = _FakeWorkspaceMeta();
    final store = WorkspaceStaffOutboxStore(execute: meta.execute, select: meta.select);
    final source = FakeStaffSource()..offline = true;
    final repository = StaffRepository(source: source, outbox: store);
    await expectLater(
      repository.recordAttendance(const StaffAttendanceDraft(
        operationId: 'workspace-att', staffId: 'staff-1', date: '2027-03-10',
      )),
      throwsA(isA<StaffRepositoryException>()),
    );
    expect(meta.values.containsKey(WorkspaceStaffOutboxStore.key), isTrue);
    final reloaded = StaffRepository(
      source: FakeStaffSource(),
      outbox: WorkspaceStaffOutboxStore(execute: meta.execute, select: meta.select),
    );
    expect(reloaded.pending().pendingCount, 1);
    expect(reloaded.pending().items.single.operationId, 'workspace-att');
  });

  test('repository replays offline write once and flags operation id conflict', () async {
    final source = FakeStaffSource()..offline = true;
    final repository = StaffRepository(source: source);
    const draft = StaffAttendanceDraft(operationId: 'att-op', staffId: 'staff-1', date: '2027-03-10');
    await expectLater(repository.recordAttendance(draft), throwsA(isA<StaffRepositoryException>()));
    await expectLater(repository.recordAttendance(draft), throwsA(isA<StaffRepositoryException>()));
    expect(repository.pending().pendingCount, 1);
    const changed = StaffAttendanceDraft(operationId: 'att-op', staffId: 'staff-2', date: '2027-03-10');
    await expectLater(
      repository.recordAttendance(changed),
      throwsA(predicate((error) => error is StaffRepositoryException && error.code == 'operation_conflict')),
    );
    source.offline = false;
    final synced = await repository.queueOperation(operationId: 'att-op', kind: 'attendance_record', payload: draft.toJson());
    expect(synced.pending, 0);
    expect(source.attendanceCalls, 1);
    expect(repository.pending().pendingCount, 0);
  });

  testWidgets('screen shows loading, permission denied and error with retry', (tester) async {
    final loadingSource = FakeStaffSource()..closeLoad = true;
    await tester.pumpWidget(_host(StaffScreen(key: UniqueKey(), repository: StaffRepository(source: loadingSource))));
    expect(find.byKey(const Key('staff-loading')), findsOneWidget);

    final deniedSource = FakeStaffSource()..permissionDenied = true;
    await tester.pumpWidget(_host(StaffScreen(key: UniqueKey(), repository: StaffRepository(source: deniedSource))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-permission-denied')), findsOneWidget);

    final offlineSource = FakeStaffSource()..offline = true;
    await tester.pumpWidget(_host(StaffScreen(key: UniqueKey(), repository: StaffRepository(source: offlineSource))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-load-error')), findsOneWidget);
    expect(find.byKey(const Key('staff-retry')), findsOneWidget);
  });

  testWidgets('screen runs profile, document, attendance, leave, request and alert flows', (tester) async {
    tester.view.physicalSize = const Size(1300, 4200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final source = FakeStaffSource();
    final repository = StaffRepository(source: source);
    await tester.pumpWidget(_host(StaffScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-empty-profiles')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('staff-emp-no')), 'EMP-001');
    await tester.enterText(find.byKey(const Key('staff-legal-name')), 'Ayesha Malik');
    await tester.enterText(find.byKey(const Key('staff-department')), 'Science');
    await tester.enterText(find.byKey(const Key('staff-designation')), 'Teacher');
    await tester.ensureVisible(find.byKey(const Key('staff-profile-save')));
    await tester.tap(find.byKey(const Key('staff-profile-save')));
    await tester.pumpAndSettle();
    expect(source.profileCalls, 1);
    expect(find.byKey(const Key('staff-profile-staff-1')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('staff-doc-staff')), 'staff-1');
    await tester.enterText(find.byKey(const Key('staff-doc-label')), 'CNIC copy');
    await tester.enterText(find.byKey(const Key('staff-doc-plain')), '35202-1234567-8');
    await tester.ensureVisible(find.byKey(const Key('staff-doc-save')));
    await tester.tap(find.byKey(const Key('staff-doc-save')));
    await tester.pumpAndSettle();
    expect(source.documentCalls, 1);
    expect(source.seenPlaintexts.single, '35202-1234567-8');
    expect(find.byKey(const Key('staff-document-doc-1')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('staff-att-staff')), 'staff-1');
    await tester.enterText(find.byKey(const Key('staff-att-date')), '2027-03-10');
    await tester.ensureVisible(find.byKey(const Key('staff-att-save')));
    await tester.tap(find.byKey(const Key('staff-att-save')));
    await tester.pumpAndSettle();
    expect(source.attendanceCalls, 1);

    await tester.enterText(find.byKey(const Key('staff-leave-staff')), 'staff-1');
    await tester.enterText(find.byKey(const Key('staff-leave-from')), '2027-03-15');
    await tester.enterText(find.byKey(const Key('staff-leave-to')), '2027-03-16');
    await tester.ensureVisible(find.byKey(const Key('staff-leave-save')));
    await tester.tap(find.byKey(const Key('staff-leave-save')));
    await tester.pumpAndSettle();
    expect(source.leaveCalls, 1);
    await tester.ensureVisible(find.byKey(const Key('staff-leave-approve-leave-1')));
    await tester.tap(find.byKey(const Key('staff-leave-approve-leave-1')));
    await tester.pumpAndSettle();
    expect(source.decideLeaveCalls, 1);
    expect(find.byKey(const Key('staff-substitution-sub-1')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('staff-req-staff')), 'staff-1');
    await tester.ensureVisible(find.byKey(const Key('staff-req-save')));
    await tester.tap(find.byKey(const Key('staff-req-save')));
    await tester.pumpAndSettle();
    expect(source.requestCalls, 1);
    await tester.ensureVisible(find.byKey(const Key('staff-request-approve-req-1')));
    await tester.tap(find.byKey(const Key('staff-request-approve-req-1')));
    await tester.pumpAndSettle();
    expect(source.decideRequestCalls, 1);
    expect(find.textContaining('Staff salary for staff-1'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('staff-alerts-run')));
    await tester.tap(find.byKey(const Key('staff-alerts-run')));
    await tester.pumpAndSettle();
    expect(source.alertCalls, 1);
    expect(find.byKey(const Key('staff-alert-staff-1')), findsOneWidget);

    source.offline = true;
    await tester.enterText(find.byKey(const Key('staff-att-date')), '2027-03-11');
    await tester.ensureVisible(find.byKey(const Key('staff-att-save')));
    await tester.tap(find.byKey(const Key('staff-att-save')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 1);
    expect(find.byKey(const Key('staff-pending-banner')), findsOneWidget);
  });

  testWidgets('read-only auditor and Urdu layout hide write forms and documents', (tester) async {
    tester.view.physicalSize = const Size(1300, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final source = FakeStaffSource();
    await tester.pumpWidget(_host(StaffScreen(
      repository: StaffRepository(source: source),
      canWrite: false,
      forceUrdu: true,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-readonly')), findsOneWidget);
    expect(find.byKey(const Key('staff-profile-save')), findsNothing);
    expect(find.byKey(const Key('staff-documents-hidden')), findsOneWidget);
    expect(find.text('عملے کے ریکارڈ اور چھٹیاں'), findsOneWidget);
  });

  test('flush keeps later items after an offline failure and retries them in order', () async {
    final source = FakeStaffSource()..offline = true;
    final repository = StaffRepository(source: source);
    const dates = <String>['2027-03-10', '2027-03-11', '2027-03-12'];
    for (var i = 0; i < dates.length; i++) {
      await expectLater(
        repository.recordAttendance(StaffAttendanceDraft(operationId: 'off-$i', staffId: 'staff-1', date: dates[i])),
        throwsA(predicate((error) => error is StaffRepositoryException && error.isOffline)),
      );
    }
    expect(repository.pending().pendingCount, 3);
    source.offline = false;
    source.offlineOnAttendanceCalls.add(2);
    final partial = await repository.flush();
    expect(partial.sent, 1);
    expect(partial.pending, 2);
    expect(partial.lastErrorCode, 'offline');
    expect(partial.hasConflict, isFalse);
    expect(source.attendanceCalls, 2);
    expect(repository.pending().items.map((item) => item.operationId), <String>['off-1', 'off-2']);

    source.offlineOnAttendanceCalls.clear();
    final rest = await repository.flush();
    expect(rest.sent, 2);
    expect(rest.pending, 0);
    expect(rest.lastError, isNull);
    expect(source.attendanceCalls, 4);
    expect(repository.pending().pendingCount, 0);
    expect(source.overview.attendance.map((item) => item.date), <String>['2027-03-10', '2027-03-11', '2027-03-12']);
  });

  test('flush reports a conflict, drops the refused item and still syncs later items', () async {
    final source = FakeStaffSource()..offline = true;
    final repository = StaffRepository(source: source);
    const dates = <String>['2027-03-10', '2027-03-11', '2027-03-12'];
    for (var i = 0; i < dates.length; i++) {
      await expectLater(
        repository.recordAttendance(StaffAttendanceDraft(operationId: 'c-$i', staffId: 'staff-1', date: dates[i])),
        throwsA(isA<StaffRepositoryException>()),
      );
    }
    source.offline = false;
    source.rejectDates.add('2027-03-10');
    final result = await repository.flush();
    expect(result.sent, 2);
    expect(result.pending, 0);
    expect(result.lastErrorCode, 'duplicate_attendance');
    expect(result.hasConflict, isTrue);
    expect(source.attendanceCalls, 3);
    expect(repository.pending().pendingCount, 0);
    expect(source.overview.attendance.map((item) => item.date), <String>['2027-03-11', '2027-03-12']);
  });

  test('queued profile conflict is reported and removed after server refusal', () async {
    final source = FakeStaffSource()..offline = true;
    final repository = StaffRepository(source: source);
    const draft = StaffProfileDraft(operationId: 'profile-conflict', employeeNumber: 'EMP-001', legalName: 'Ayesha Malik');
    await expectLater(repository.saveProfile(draft), throwsA(isA<StaffRepositoryException>()));
    expect(repository.pending().pendingCount, 1);
    source.offline = false;
    source.rejectConflict = true;
    final result = await repository.flush();
    expect(result.sent, 0);
    expect(result.pending, 0);
    expect(result.lastErrorCode, 'duplicate_employee');
    expect(result.hasConflict, isTrue);
  });

  test('document upload is not queued offline and plaintext never reaches the outbox', () async {
    final source = FakeStaffSource()..offline = true;
    final repository = StaffRepository(source: source);
    const plain = '35202-1234567-8';
    await expectLater(
      repository.uploadDocument('staff-1', const StaffDocumentDraft(operationId: 'doc-off', kind: 'cnic', label: 'CNIC', plaintext: plain)),
      throwsA(predicate((error) => error is StaffRepositoryException && error.isOffline && error.message.contains('needs a connection'))),
    );
    expect(repository.pending().pendingCount, 0);
    expect(jsonEncode(repository.outbox.read()).contains(plain), isFalse);
    await expectLater(
      repository.queueOperation(
        operationId: 'doc-off',
        kind: 'document_upload',
        payload: const StaffDocumentDraft(operationId: 'doc-off', kind: 'cnic', label: 'CNIC', plaintext: plain).toJson(),
      ),
      throwsA(predicate((error) => error is StaffRepositoryException && error.code == 'invalid_request')),
    );
    expect(repository.pending().pendingCount, 0);
  });

  testWidgets('screen retries an offline change and announces the sync', (tester) async {
    final source = FakeStaffSource()..offline = false;
    final repository = StaffRepository(source: source);
    await tester.pumpWidget(_host(StaffScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-sync')), findsOneWidget);
    source.offline = true;
    await tester.enterText(find.byKey(const Key('staff-att-staff')), 'staff-1');
    await tester.enterText(find.byKey(const Key('staff-att-date')), '2027-03-10');
    await tester.ensureVisible(find.byKey(const Key('staff-att-save')));
    await tester.tap(find.byKey(const Key('staff-att-save')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 1);
    expect(find.byKey(const Key('staff-pending-banner')), findsOneWidget);
    expect(find.textContaining('offline'), findsWidgets);

    // Retry while still offline keeps the same queued item.
    await tester.tap(find.byKey(const Key('staff-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 1);
    expect(find.byKey(const Key('staff-action-error')), findsOneWidget);

    source.offline = false;
    await tester.tap(find.byKey(const Key('staff-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 0);
    expect(find.byKey(const Key('staff-pending-banner')), findsNothing);
    expect(find.byKey(const Key('staff-notice')), findsOneWidget);
    expect(find.byKey(const Key('staff-attendance-att-1')), findsOneWidget);
    expect(source.attendanceCalls, 1);
  });

  testWidgets('screen shows conflict and still applies the valid queued changes', (tester) async {
    final source = FakeStaffSource()
      ..overview = const StaffOverview(profiles: <StaffProfile>[
        StaffProfile(id: 'staff-1', employeeNumber: 'EMP-001', legalName: 'Ayesha Malik'),
      ])
      ..offline = true;
    final repository = StaffRepository(source: source);
    await tester.pumpWidget(_host(StaffScreen(repository: repository, canWrite: true)));
    await tester.pumpAndSettle();
    // Offline load shows the load error; queue through the repository, then
    // reload the screen online to exercise the sync button.
    await expectLater(
      repository.recordAttendance(const StaffAttendanceDraft(operationId: 's-1', staffId: 'staff-1', date: '2027-03-10')),
      throwsA(isA<StaffRepositoryException>()),
    );
    await expectLater(
      repository.recordAttendance(const StaffAttendanceDraft(operationId: 's-2', staffId: 'staff-1', date: '2027-03-11')),
      throwsA(isA<StaffRepositoryException>()),
    );
    source.offline = false;
    source.rejectDates.add('2027-03-11');
    await tester.pumpWidget(_host(StaffScreen(key: UniqueKey(), repository: repository, canWrite: true)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-pending-banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('staff-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 0);
    expect(find.byKey(const Key('staff-conflict-banner')), findsOneWidget);
    expect(find.byKey(const Key('staff-notice')), findsOneWidget);
    expect(find.byKey(const Key('staff-attendance-att-1')), findsOneWidget);
    expect(source.attendanceCalls, 2);
  });

  testWidgets('offline document upload is refused and not kept in the outbox', (tester) async {
    tester.view.physicalSize = const Size(1300, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final source = FakeStaffSource();
    final repository = StaffRepository(source: source);
    await tester.pumpWidget(_host(StaffScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-doc-online-note')), findsOneWidget);
    source.offline = true;
    await tester.enterText(find.byKey(const Key('staff-doc-staff')), 'staff-1');
    await tester.enterText(find.byKey(const Key('staff-doc-label')), 'CNIC copy');
    await tester.enterText(find.byKey(const Key('staff-doc-plain')), '35202-1234567-8');
    await tester.ensureVisible(find.byKey(const Key('staff-doc-save')));
    await tester.tap(find.byKey(const Key('staff-doc-save')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 0);
    expect(find.byKey(const Key('staff-pending-banner')), findsNothing);
    expect(find.byKey(const Key('staff-action-error')), findsOneWidget);
    expect(jsonEncode(repository.outbox.read()).contains('35202-1234567-8'), isFalse);
  });

  testWidgets('action permission denial shows a refusal and queues nothing', (tester) async {
    final source = FakeStaffSource();
    final repository = StaffRepository(source: source);
    await tester.pumpWidget(_host(StaffScreen(repository: repository)));
    await tester.pumpAndSettle();
    source.permissionDenied = true;
    await tester.enterText(find.byKey(const Key('staff-emp-no')), 'EMP-001');
    await tester.enterText(find.byKey(const Key('staff-legal-name')), 'Ayesha Malik');
    await tester.ensureVisible(find.byKey(const Key('staff-profile-save')));
    await tester.tap(find.byKey(const Key('staff-profile-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-action-error')), findsOneWidget);
    expect(find.byKey(const Key('staff-conflict-banner')), findsNothing);
    expect(repository.pending().pendingCount, 0);
    expect(source.profileCalls, 0);
  });

  testWidgets('partial offline sync keeps the unsent staff item and retries it', (tester) async {
    final source = FakeStaffSource()..offline = true;
    final repository = StaffRepository(source: source);
    for (final date in <String>['2027-03-10', '2027-03-11']) {
      await expectLater(
        repository.recordAttendance(StaffAttendanceDraft(operationId: 'part-$date', staffId: 'staff-1', date: date)),
        throwsA(isA<StaffRepositoryException>()),
      );
    }
    source.offline = false;
    source.offlineOnAttendanceCalls.add(2);
    await tester.pumpWidget(_host(StaffScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-pending-banner')), findsOneWidget);

    await tester.tap(find.byKey(const Key('staff-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 1);
    expect(source.attendanceCalls, 2);
    expect(find.byKey(const Key('staff-pending-banner')), findsOneWidget);
    expect(find.byKey(const Key('staff-action-error')), findsOneWidget);
    expect(find.byKey(const Key('staff-notice')), findsOneWidget);

    source.offlineOnAttendanceCalls.clear();
    await tester.tap(find.byKey(const Key('staff-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 0);
    expect(source.attendanceCalls, 3);
    expect(find.byKey(const Key('staff-pending-banner')), findsNothing);
    expect(find.byKey(const Key('staff-notice')), findsOneWidget);
    expect(find.textContaining('2027-03-11'), findsOneWidget);
  });

  testWidgets('offline load still shows queued staff changes and sync recovers', (tester) async {
    final source = FakeStaffSource()..offline = true;
    final repository = StaffRepository(source: source);
    await expectLater(
      repository.recordAttendance(const StaffAttendanceDraft(operationId: 'open-1', staffId: 'staff-1', date: '2027-03-10')),
      throwsA(isA<StaffRepositoryException>()),
    );
    await tester.pumpWidget(_host(StaffScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('staff-load-error')), findsOneWidget);
    expect(find.byKey(const Key('staff-pending-banner')), findsOneWidget);

    source.offline = false;
    await tester.tap(find.byKey(const Key('staff-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 0);
    expect(find.byKey(const Key('staff-pending-banner')), findsNothing);
    expect(find.byKey(const Key('staff-attendance-att-1')), findsOneWidget);
  });
}
