import 'package:campuscore_app/features/payroll/payroll_models.dart';
import 'package:campuscore_app/features/payroll/payroll_repository.dart';
import 'package:campuscore_app/features/payroll/payroll_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class FakePayrollSource implements PayrollDataSource {
  bool offline = false;
  bool conflictOnApprove = false;
  final Set<int> offlineOnSalaryCalls = <int>{};
  final Set<int> conflictOnSalaryCalls = <int>{};
  final Set<int> conflictOnRunCalls = <int>{};
  int salaryCalls = 0;
  int rulesCalls = 0;
  int runCalls = 0;
  int approveCalls = 0;
  int releaseCalls = 0;
  int statusCalls = 0;
  int confirmCalls = 0;
  int openCalls = 0;
  int advisoryCalls = 0;
  final List<String> salaryOps = <String>[];
  final List<String> runOps = <String>[];
  PayrollOverview overview = const PayrollOverview();
  PayrollAdvisory advisoryResult = const PayrollAdvisory(
    period: '2027-03',
    ruleVersion: '2027.1',
    effectiveFrom: '2027-01',
    eobiEmployeePaisa: 37000,
    taxPaisa: 24650,
    explanation: 'Period 2027-03 uses rules 2027.1.',
    taxLines: [TaxLine(explanation: '493000 paisa at 5.00% gives 24650 paisa tax')],
  );

  Never _throwOffline() => throw const PayrollRepositoryException('offline', 'This device cannot reach the server.');

  void _checkOffline() {
    if (offline) _throwOffline();
  }

  @override
  Future<PayrollOverview> loadOverview() async {
    _checkOffline();
    return overview;
  }

  @override
  Future<PayrollAdvisory> advisory(String period, int taxablePaisa) async {
    _checkOffline();
    advisoryCalls++;
    return advisoryResult;
  }

  @override
  Future<SalaryProfile> setSalary(SalaryDraft draft) async {
    salaryOps.add(draft.operationId);
    salaryCalls++;
    if (offline) _throwOffline();
    if (offlineOnSalaryCalls.contains(salaryCalls)) _throwOffline();
    if (conflictOnSalaryCalls.contains(salaryCalls)) {
      throw const PayrollRepositoryException('period_locked', 'This payroll period is locked.');
    }
    final profile = SalaryProfile(
      id: 'profile-$salaryCalls',
      staffId: draft.staffId,
      effectiveFrom: draft.effectiveFrom,
      basicPaisa: draft.basicPaisa,
      paidDays: draft.paidDays,
      workingDays: draft.workingDays,
    );
    overview = PayrollOverview(
      profiles: [...overview.profiles, profile],
      rules: overview.rules,
      runs: overview.runs,
      accesses: overview.accesses,
      events: overview.events,
      lockedPeriods: overview.lockedPeriods,
      auditCount: overview.auditCount + 1,
    );
    return profile;
  }

  @override
  Future<StatutoryRules> setRules(RulesDraft draft) async {
    rulesCalls++;
    _checkOffline();
    return StatutoryRules(
      version: draft.version,
      effectiveFrom: draft.effectiveFrom,
      eobiEmployeePaisa: draft.eobiEmployeePaisa,
      eobiEmployerPaisa: draft.eobiEmployerPaisa,
      sessiEmployeePaisa: draft.sessiEmployeePaisa,
      sessiEmployerPaisa: draft.sessiEmployerPaisa,
      taxSlabs: draft.taxSlabs,
    );
  }

  @override
  Future<PayrollRun> runPayroll(RunDraft draft) async {
    runOps.add(draft.operationId);
    runCalls++;
    if (draft.dryRun) _checkOffline();
    if (conflictOnRunCalls.contains(runCalls)) {
      throw const PayrollRepositoryException('no_salaries', 'Add at least one salary profile for this period before running payroll.');
    }
    _checkOffline();
    final lines = <Payslip>[
      const Payslip(
        staffId: 'staff-1',
        period: '2027-03',
        basicPaisa: 5000000,
        paidDays: 30,
        workingDays: 30,
        grossPaisa: 5550000,
        totalDeductionsPaisa: 381650,
        netPaisa: 5168350,
      ),
      if (draft.whatIf != null && !draft.whatIf!.isEmpty)
        const Payslip(
          staffId: 'staff-2',
          period: '2027-03',
          basicPaisa: 3000000,
          paidDays: 30,
          workingDays: 30,
          grossPaisa: 3000000,
          totalDeductionsPaisa: 351300,
          netPaisa: 2648700,
        ),
    ];
    if (draft.dryRun) {
      return PayrollRun(
        period: draft.period,
        status: 'preview',
        preparedBy: 'hr-1',
        lines: lines,
        grossTotal: 5550000,
        deductionsTotal: 381650,
        netTotal: 5168350,
        employerCostTotal: 140000,
      );
    }
    final run = PayrollRun(
      id: 'run-${overview.runs.length + 1}',
      period: draft.period,
      status: 'draft',
      preparedBy: 'hr-1',
      ruleVersion: '2027.1',
      lines: lines,
      grossTotal: 5550000,
      deductionsTotal: 381650,
      netTotal: 5168350,
      employerCostTotal: 140000,
    );
    _replaceRun(run);
    return run;
  }

  void _replaceRun(PayrollRun run) {
    final runs = <PayrollRun>[...overview.runs];
    final index = runs.indexWhere((item) => item.id == run.id);
    if (index >= 0) {
      runs[index] = run;
    } else {
      runs.add(run);
    }
    overview = PayrollOverview(
      profiles: overview.profiles,
      rules: overview.rules,
      runs: runs,
      accesses: overview.accesses,
      events: overview.events,
      lockedPeriods: overview.lockedPeriods,
      auditCount: overview.auditCount,
    );
  }

  @override
  Future<PayrollRun> approveRun(String runId, ApprovalDraft draft) async {
    approveCalls++;
    _checkOffline();
    if (conflictOnApprove) {
      throw const PayrollRepositoryException('approver_is_preparer', 'The person who prepared the run cannot approve it.');
    }
    final current = overview.runs.firstWhere((run) => run.id == runId);
    final updated = PayrollRun(
      id: current.id,
      period: current.period,
      status: draft.decision == 'approve' ? 'approved' : 'rejected',
      preparedBy: current.preparedBy,
      approvedBy: 'principal-1',
      ruleVersion: current.ruleVersion,
      lines: current.lines,
      grossTotal: current.grossTotal,
      deductionsTotal: current.deductionsTotal,
      netTotal: current.netTotal,
      employerCostTotal: current.employerCostTotal,
    );
    _replaceRun(updated);
    return updated;
  }

  @override
  Future<PayrollRun> releaseRun(String runId, ReleaseDraft draft) async {
    releaseCalls++;
    _checkOffline();
    if (draft.cashPayout && draft.payoutAck.trim().length < 4) {
      throw const PayrollRepositoryException('payout_ack_required', 'Cash payout needs an OTP or signature acknowledgement.');
    }
    final current = overview.runs.firstWhere((run) => run.id == runId);
    final updated = PayrollRun(
      id: current.id,
      period: current.period,
      status: 'released',
      preparedBy: current.preparedBy,
      approvedBy: current.approvedBy,
      releasedBy: 'principal-1',
      cashPayout: draft.cashPayout,
      payoutAcknowledged: draft.cashPayout,
      ruleVersion: current.ruleVersion,
      lines: current.lines,
      grossTotal: current.grossTotal,
      deductionsTotal: current.deductionsTotal,
      netTotal: current.netTotal,
      employerCostTotal: current.employerCostTotal,
    );
    _replaceRun(updated);
    return updated;
  }

  @override
  Future<Payslip> setPayslipStatus(String runId, String staffId, PayslipStatusDraft draft) async {
    statusCalls++;
    _checkOffline();
    if ((draft.status == 'held' || draft.status == 'disputed') && draft.reason.trim().isEmpty) {
      throw const PayrollRepositoryException('reason_required', 'A held or disputed payslip needs a reason.');
    }
    return Payslip(staffId: staffId, period: '2027-03', netPaisa: 5168350, status: draft.status);
  }

  @override
  Future<Payslip> confirmPayslip(String runId, String staffId, PayslipConfirmDraft draft) async {
    confirmCalls++;
    _checkOffline();
    return Payslip(staffId: staffId, period: '2027-03', netPaisa: 5168350, status: 'paid', confirmed: true, confirmedBy: 'staff-1');
  }

  @override
  Future<PayslipDocument> openPayslip(String runId, String staffId, PayslipOpenDraft draft) async {
    openCalls++;
    _checkOffline();
    return PayslipDocument(
      payslip: const Payslip(staffId: 'staff-1', period: '2027-03', netPaisa: 5168350),
      language: draft.language,
      watermark: 'CONFIDENTIAL PAYSLIP · 2027-03 · $staffId · access-1',
      accessId: 'access-1',
      lines: const <PayslipLine>[
        PayslipLine(labelEn: 'Basic pay (paid days)', labelUr: 'بنیادی تنخواہ (حاضری دن)', amountPaisa: 5000000, kind: 'earning'),
        PayslipLine(labelEn: 'Net pay', labelUr: 'خالص تنخواہ', amountPaisa: 5168350, kind: 'total'),
      ],
    );
  }
}

PayrollRun _draftRun(String status) => PayrollRun(
      id: 'run-1',
      period: '2027-03',
      status: status,
      preparedBy: 'hr-1',
      approvedBy: status == 'draft' ? '' : 'principal-1',
      ruleVersion: '2027.1',
      lines: const <Payslip>[
        Payslip(
          staffId: 'staff-1',
          period: '2027-03',
          basicPaisa: 5000000,
          paidDays: 30,
          workingDays: 30,
          grossPaisa: 5550000,
          totalDeductionsPaisa: 381650,
          netPaisa: 5168350,
        ),
      ],
      grossTotal: 5550000,
      deductionsTotal: 381650,
      netTotal: 5168350,
      employerCostTotal: 140000,
    );

PayrollOverview _overview({String runStatus = 'draft', List<SalaryProfile> profiles = const <SalaryProfile>[]}) => PayrollOverview(
      profiles: profiles,
      rules: const <StatutoryRules>[
        StatutoryRules(version: '2027.1', effectiveFrom: '2027-01', eobiEmployeePaisa: 37000, eobiEmployerPaisa: 100000, sessiEmployeePaisa: 20000, sessiEmployerPaisa: 40000),
      ],
      runs: <PayrollRun>[_draftRun(runStatus)],
      lockedPeriods: runStatus == 'released' ? const <String>['2027-03'] : const <String>[],
      auditCount: 3,
    );

Future<void> _pump(
  WidgetTester tester,
  PayrollRepository repository, {
  bool canWrite = true,
  bool canApprove = true,
  bool? forceUrdu,
}) async {
  tester.view.physicalSize = const Size(1200, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: PayrollScreen(
      repository: repository,
      canWrite: canWrite,
      canApprove: canApprove,
      forceUrdu: forceUrdu,
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.enterText(find.byKey(Key(key)), text);
  await tester.pumpAndSettle();
}

void main() {
  group('payroll repository outbox', () {
    test('offline changes queue, replay the same operation ids and keep conflicts', () async {
      final source = FakePayrollSource()..offline = true;
      final repository = PayrollRepository(source: source);

      await expectLater(
        repository.setSalary(const SalaryDraft(operationId: 'sal-1', staffId: 'staff-1', effectiveFrom: '2027-01', basicPaisa: 5000000)),
        throwsA(isA<PayrollRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      await expectLater(
        repository.runPayroll(const RunDraft(operationId: 'run-1', period: '2027-03')),
        throwsA(isA<PayrollRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      // A dry run never queues offline.
      await expectLater(
        repository.runPayroll(const RunDraft(operationId: 'preview-1', period: '2027-03', dryRun: true)),
        throwsA(isA<PayrollRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      // Approval needs the server and never queues.
      await expectLater(
        repository.approveRun('run-1', const ApprovalDraft(operationId: 'approve-1', decision: 'approve', secondFactor: '123456')),
        throwsA(isA<PayrollRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      expect(repository.pending().pendingCount, 2);

      // Retry while still offline keeps both items.
      source.offline = false;
      source.offlineOnSalaryCalls.add(2);
      final failed = await repository.flush();
      expect(failed.sent, 0);
      expect(failed.pending, 2);
      expect(failed.lastErrorCode, 'offline');
      expect(failed.hasConflict, false);

      // A permanent refusal is dropped and later queued items still sync.
      source.offlineOnSalaryCalls.clear();
      source.conflictOnSalaryCalls.add(3);
      final mixed = await repository.flush();
      expect(mixed.sent, 1);
      expect(mixed.pending, 0);
      expect(mixed.lastErrorCode, 'period_locked');
      expect(mixed.hasConflict, true);
      expect(source.runOps, <String>['run-1', 'preview-1', 'run-1']);
      expect(source.salaryOps, <String>['sal-1', 'sal-1', 'sal-1']);
    });

    test('same operation id with a changed payload is refused before sending', () async {
      final source = FakePayrollSource()..offline = true;
      final repository = PayrollRepository(source: source);
      await expectLater(
        repository.setSalary(const SalaryDraft(operationId: 'sal-1', staffId: 'staff-1', effectiveFrom: '2027-01', basicPaisa: 5000000)),
        throwsA(isA<PayrollRepositoryException>()),
      );
      await expectLater(
        repository.setSalary(const SalaryDraft(operationId: 'sal-1', staffId: 'staff-2', effectiveFrom: '2027-01', basicPaisa: 5000000)),
        throwsA(isA<PayrollRepositoryException>().having((e) => e.code, 'code', 'operation_conflict')),
      );
      expect(source.salaryCalls, 1);
    });
  });

  group('payroll screen', () {
    testWidgets('offline salary save queues, retries offline and syncs when back online', (tester) async {
      final source = FakePayrollSource()..overview = _overview();
      final repository = PayrollRepository(source: source);
      await _pump(tester, repository);
      expect(find.byKey(const Key('payroll-title')), findsOneWidget);
      expect(find.byKey(const Key('payroll-run-card-run-1')), findsOneWidget);

      source.offline = true;
      await _enter(tester, 'payroll-sal-staff', 'staff-1');
      await _enter(tester, 'payroll-sal-effective', '2027-01');
      await _enter(tester, 'payroll-sal-basic', '5000000');
      await _tap(tester, const Key('payroll-sal-save'));

      expect(find.byKey(const Key('payroll-action-error')), findsOneWidget);
      expect(repository.pending().pendingCount, 1);
      expect(find.byKey(const Key('payroll-pending-banner')), findsOneWidget);

      // Sync while offline keeps the queued item and shows the offline error.
      await _tap(tester, const Key('payroll-sync'));
      expect(repository.pending().pendingCount, 1);
      expect(find.byKey(const Key('payroll-action-error')), findsOneWidget);

      source.offline = false;
      await _tap(tester, const Key('payroll-sync'));
      expect(repository.pending().pendingCount, 0);
      expect(find.byKey(const Key('payroll-notice')), findsOneWidget);
      expect(find.byKey(const Key('payroll-profile-staff-1-2027-01')), findsOneWidget);
      expect(source.salaryOps.length, 3);
      expect(source.salaryOps.toSet().length, 1);
      expect(source.salaryOps.first, startsWith('payroll-sal-save-'));
    });

    testWidgets('offline open keeps pending changes visible and retry loads the register', (tester) async {
      final source = FakePayrollSource()..offline = true;
      final repository = PayrollRepository(source: source);
      await expectLater(
        repository.setSalary(const SalaryDraft(operationId: 'queued-1', staffId: 'staff-1', effectiveFrom: '2027-01', basicPaisa: 5000000)),
        throwsA(isA<PayrollRepositoryException>()),
      );
      await _pump(tester, repository);
      expect(find.byKey(const Key('payroll-error')), findsOneWidget);
      expect(find.byKey(const Key('payroll-pending-banner')), findsOneWidget);
      expect(find.byKey(const Key('payroll-sync')), findsOneWidget);

      source.offline = false;
      source.overview = _overview();
      await _tap(tester, const Key('payroll-retry'));
      expect(find.byKey(const Key('payroll-error')), findsNothing);
      expect(find.byKey(const Key('payroll-run-card-run-1')), findsOneWidget);
    });

    testWidgets('read-only role sees records, payslips and no write actions', (tester) async {
      final source = FakePayrollSource()..overview = _overview();
      await _pump(tester, PayrollRepository(source: source), canWrite: false, canApprove: false);

      expect(find.byKey(const Key('payroll-read-only')), findsOneWidget);
      expect(find.byKey(const Key('payroll-run-card-run-1')), findsOneWidget);
      expect(find.byKey(const Key('payroll-rules-2027.1')), findsOneWidget);
      expect(find.byKey(const Key('payroll-payslip-staff-1')), findsOneWidget);
      expect(find.byKey(const Key('payroll-run')), findsNothing);
      expect(find.byKey(const Key('payroll-sal-save')), findsNothing);
      expect(find.byKey(const Key('payroll-rules-save')), findsNothing);
      expect(find.byKey(const Key('payroll-approve-run-1')), findsNothing);
      expect(find.byKey(const Key('payroll-confirm-staff-1')), findsNothing);
      expect(find.byKey(const Key('payroll-status-reason')), findsNothing);

      await _tap(tester, const Key('payroll-open-staff-1'));
      expect(find.byKey(const Key('payroll-payslip-doc')), findsOneWidget);
      expect(find.textContaining('CONFIDENTIAL PAYSLIP'), findsOneWidget);
      expect(find.textContaining('Basic pay'), findsOneWidget);
      expect(source.openCalls, 1);
    });

    testWidgets('partial sync failure reports conflict and still sends later items', (tester) async {
      final source = FakePayrollSource()..overview = _overview();
      final repository = PayrollRepository(source: source);
      source.offline = true;
      await expectLater(
        repository.setSalary(const SalaryDraft(operationId: 'q-1', staffId: 'staff-1', effectiveFrom: '2027-01', basicPaisa: 10)),
        throwsA(isA<PayrollRepositoryException>()),
      );
      await expectLater(
        repository.setSalary(const SalaryDraft(operationId: 'q-2', staffId: 'staff-2', effectiveFrom: '2027-01', basicPaisa: 20)),
        throwsA(isA<PayrollRepositoryException>()),
      );
      source.offline = false;
      source.conflictOnSalaryCalls.add(3);

      await _pump(tester, repository);
      expect(find.byKey(const Key('payroll-pending-banner')), findsOneWidget);
      await _tap(tester, const Key('payroll-sync'));

      expect(repository.pending().pendingCount, 0);
      expect(source.salaryCalls, 4);
      expect(find.byKey(const Key('payroll-conflict')), findsOneWidget);
      expect(find.byKey(const Key('payroll-notice')), findsOneWidget);
    });

    testWidgets('dry run shows preview without saving, then approve and release run', (tester) async {
      final source = FakePayrollSource()..overview = _overview();
      final repository = PayrollRepository(source: source);
      await _pump(tester, repository);

      await _enter(tester, 'payroll-run-period', '2027-03');
      await _enter(tester, 'payroll-whatif-staff', 'staff-1');
      await _enter(tester, 'payroll-whatif-delta', '1000000');
      await _tap(tester, const Key('payroll-preview'));
      expect(find.byKey(const Key('payroll-preview-result')), findsOneWidget);
      expect(find.textContaining('staff-2'), findsWidgets);
      expect(repository.pending().pendingCount, 0);
      expect(source.approveCalls, 0);

      // Approve with a second factor.
      await _enter(tester, 'payroll-second-factor', '123456');
      await _tap(tester, const Key('payroll-approve-run-1'));
      expect(find.byKey(const Key('payroll-notice')), findsOneWidget);
      expect(source.approveCalls, 1);
      expect(find.byKey(const Key('payroll-run-card-run-1')), findsOneWidget);
      expect(find.textContaining('Approved'), findsWidgets);

      // Cash release needs an acknowledgement.
      await _enter(tester, 'payroll-release-reason', 'March payroll');
      await _tap(tester, const Key('payroll-cash-run-1'));
      await _enter(tester, 'payroll-payout-ack', 'OTP-778899');
      await _tap(tester, const Key('payroll-release-run-1'));
      expect(source.releaseCalls, 1);
      expect(find.textContaining('Released'), findsWidgets);

      // Held payslip needs a reason, then succeeds with one.
      await _tap(tester, const Key('payroll-held-staff-1'));
      expect(find.byKey(const Key('payroll-conflict')), findsOneWidget);
      expect(source.statusCalls, 1);
      await _enter(tester, 'payroll-status-reason', 'Net pay query');
      await _tap(tester, const Key('payroll-held-staff-1'));
      expect(source.statusCalls, 2);
    });

    testWidgets('approval by the preparer shows a conflict and leaves the run in draft', (tester) async {
      final source = FakePayrollSource()
        ..overview = _overview()
        ..conflictOnApprove = true;
      await _pump(tester, PayrollRepository(source: source));
      await _enter(tester, 'payroll-second-factor', '123456');
      await _tap(tester, const Key('payroll-approve-run-1'));
      expect(find.byKey(const Key('payroll-conflict')), findsOneWidget);
      expect(source.approveCalls, 1);
      expect(find.byKey(const Key('payroll-approve-run-1')), findsOneWidget);
    });

    testWidgets('offline approval is refused and not queued', (tester) async {
      final source = FakePayrollSource()..overview = _overview();
      final repository = PayrollRepository(source: source);
      await _pump(tester, repository);
      source.offline = true;
      await _enter(tester, 'payroll-second-factor', '123456');
      await _tap(tester, const Key('payroll-approve-run-1'));
      expect(find.byKey(const Key('payroll-action-error')), findsOneWidget);
      expect(repository.pending().pendingCount, 0);
    });

    testWidgets('advisory explains tax and rules save validates slabs', (tester) async {
      final source = FakePayrollSource()..overview = _overview();
      final repository = PayrollRepository(source: source);
      await _pump(tester, repository);
      await _enter(tester, 'payroll-adv-period', '2027-03');
      await _enter(tester, 'payroll-adv-taxable', '5493000');
      await _tap(tester, const Key('payroll-adv-run'));
      expect(find.byKey(const Key('payroll-advisory')), findsOneWidget);
      expect(find.textContaining('2027.1'), findsWidgets);
      expect(source.advisoryCalls, 1);

      await _enter(tester, 'payroll-rules-version', '2027.2');
      await _enter(tester, 'payroll-rules-effective', '2027-07');
      await _enter(tester, 'payroll-rules-slabs', 'bad slab line');
      await _tap(tester, const Key('payroll-rules-save'));
      expect(find.byKey(const Key('payroll-action-error')), findsOneWidget);
      expect(source.rulesCalls, 0);
    });

    testWidgets('approver without write permission can approve and release', (tester) async {
      final source = FakePayrollSource()..overview = _overview();
      await _pump(tester, PayrollRepository(source: source), canWrite: false, canApprove: true);
      expect(find.byKey(const Key('payroll-sal-save')), findsNothing);
      expect(find.byKey(const Key('payroll-approve-run-1')), findsOneWidget);
      await _enter(tester, 'payroll-second-factor', '123456');
      await _tap(tester, const Key('payroll-approve-run-1'));
      expect(source.approveCalls, 1);
      expect(find.byKey(const Key('payroll-release-run-1')), findsOneWidget);
      await _tap(tester, const Key('payroll-release-run-1'));
      expect(source.releaseCalls, 1);
      expect(find.textContaining('Released'), findsWidgets);
    });

    testWidgets('Urdu uses right-to-left layout and labels', (tester) async {
      final source = FakePayrollSource()..overview = _overview();
      await _pump(tester, PayrollRepository(source: source), forceUrdu: true);
      expect(find.byKey(const Key('payroll-title')), findsOneWidget);
      expect(find.textContaining('پے رول'), findsWidgets);
      expect(
        tester
            .widget<Directionality>(
              find.descendant(of: find.byType(PayrollScreen), matching: find.byType(Directionality)).first,
            )
            .textDirection,
        TextDirection.rtl,
      );
    });
  });
}
