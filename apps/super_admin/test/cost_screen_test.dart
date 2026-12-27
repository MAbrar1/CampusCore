import 'dart:async';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_super_admin/features/cost/cost_repository.dart';
import 'package:campuscore_super_admin/features/cost/cost_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _tenant = '11111111-1111-4111-8111-111111111111';
const _branch = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

final _targets = <CostTenantTarget>[
  const CostTenantTarget(
    id: _tenant,
    code: 'campus-01',
    branches: <CostBranchTarget>[
      CostBranchTarget(id: _branch, code: 'main', name: 'Main Campus'),
    ],
  ),
];

const _readyStatement = CostStatement(
  month: '2026-12',
  tenantId: _tenant,
  branchId: '',
  currency: 'PKR',
  totalMinor: 4200,
  actualMinor: 3000,
  estimatedMinor: 1200,
  unallocatedMinor: 500,
  meteredEventCount: 2,
  activeStudents: 200,
  costPerActiveStudentMinor: 21,
  generatedAt: '2026-12-15T09:00:00Z',
  lines: const <CostStatementLine>[
    CostStatementLine(
      id: 'line-1',
      source: 'meter_event',
      tenantId: _tenant,
      branchId: _branch,
      category: 'sms',
      provider: 'sms-a',
      metricKey: 'sms_sent',
      description: 'sms_sent',
      quantity: 10,
      unit: 'sms',
      unitRateMinor: 250,
      currency: 'PKR',
      nativeCurrency: 'PKR',
      exchangeRate: 1,
      fxCapturedAt: '2026-12-15T09:00:00Z',
      amountMinor: 2500,
      classification: 'actual',
      allocationMethod: 'direct',
      invoiceRef: 'INV-1',
      reconciliationStatus: 'pending',
      occurredAt: '2026-12-10T08:00:00Z',
      basisMetricKey: '',
    ),
    CostStatementLine(
      id: 'line-2',
      source: 'meter_event',
      tenantId: _tenant,
      branchId: _branch,
      category: 'ai_ocr',
      provider: 'ocr-a',
      metricKey: 'pages',
      description: 'pages',
      quantity: 3,
      unit: 'pages',
      unitRateMinor: 150,
      currency: 'PKR',
      nativeCurrency: 'PKR',
      exchangeRate: 1,
      fxCapturedAt: '2026-12-15T09:00:00Z',
      amountMinor: 450,
      classification: 'estimated',
      allocationMethod: 'direct',
      invoiceRef: '',
      reconciliationStatus: 'pending',
      occurredAt: '2026-12-10T08:00:00Z',
      basisMetricKey: '',
    ),
    CostStatementLine(
      id: 'line-3',
      source: 'shared_allocation',
      tenantId: _tenant,
      branchId: _branch,
      category: 'cloud_compute_database',
      provider: 'cloud-a',
      metricKey: 'requests',
      description: 'Shared database pool',
      quantity: 0,
      unit: '',
      unitRateMinor: 0,
      currency: 'PKR',
      nativeCurrency: 'PKR',
      exchangeRate: 1,
      fxCapturedAt: '2026-12-15T09:00:00Z',
      amountMinor: 750,
      classification: 'estimated',
      allocationMethod: 'usage_share',
      invoiceRef: '',
      reconciliationStatus: 'pending',
      occurredAt: '2026-12-15T09:00:00Z',
      basisMetricKey: 'requests',
    ),
    CostStatementLine(
      id: 'line-4',
      source: 'unallocated',
      tenantId: _tenant,
      branchId: '',
      category: 'cloud_compute_database',
      provider: 'cloud-a',
      metricKey: 'gpu_hours',
      description: 'Unused GPU pool',
      quantity: 0,
      unit: '',
      unitRateMinor: 0,
      currency: 'PKR',
      nativeCurrency: 'PKR',
      exchangeRate: 1,
      fxCapturedAt: '2026-12-15T09:00:00Z',
      amountMinor: 500,
      classification: 'actual',
      allocationMethod: 'unallocated',
      invoiceRef: '',
      reconciliationStatus: 'pending',
      occurredAt: '2026-12-15T09:00:00Z',
      basisMetricKey: 'gpu_hours',
    ),
  ],
);

const _readyBudget = CostBudgetView(
  id: 'budget-1',
  tenantId: _tenant,
  branchId: '',
  softWarningMinor: 3000,
  hardCapMinor: 4000,
  autoThrottle: true,
  throttleChannels: <String>['sms', 'whatsapp'],
  currency: 'PKR',
  enabled: true,
  version: 2,
  updatedBy: 'operator-1',
  updatedAt: '2026-12-15T09:00:00Z',
  month: '2026-12',
  spentMinor: 4200,
  level: 'hard',
  throttleActive: true,
  throttledChannels: <String>['sms', 'whatsapp'],
  alerts: <CostAlert>[
    CostAlert(id: 'alert-1', budgetId: 'budget-1', level: 'soft', spentMinor: 4200, createdAt: '2026-12-15T09:00:00Z'),
    CostAlert(id: 'alert-2', budgetId: 'budget-1', level: 'hard', spentMinor: 4200, createdAt: '2026-12-15T09:00:00Z'),
  ],
);

class _FakeCostRepository implements CostRepository {
  _FakeCostRepository({
    this.statement = _readyStatement,
    this.budgets = const <CostBudgetView>[_readyBudget],
    this.error,
    this.saveError,
    this.gate,
  });

  CostStatement statement;
  List<CostBudgetView> budgets;
  Object? error;
  Object? saveError;
  Completer<void>? gate;

  int fetchTargetsCalls = 0;
  int fetchStatementCalls = 0;
  final meters = <CostMeterInput>[];
  final pools = <CostPoolInput>[];
  final budgetInputs = <CostBudgetInput>[];
  final activeInputs = <CostActiveStudentsInput>[];

  @override
  Future<List<CostTenantTarget>> fetchTargets() async {
    fetchTargetsCalls++;
    if (gate != null) await gate!.future;
    if (error != null) throw error!;
    return _targets;
  }

  @override
  Future<CostStatement> fetchStatement({
    required String tenantId,
    String branchId = '',
    required String month,
  }) async {
    fetchStatementCalls++;
    if (error != null) throw error!;
    return statement;
  }

  @override
  Future<List<CostBudgetView>> fetchBudgets({
    required String tenantId,
    String branchId = '',
    required String month,
  }) async {
    if (error != null) throw error!;
    return budgets;
  }

  @override
  Future<void> recordMeter(CostMeterInput input) async {
    if (saveError != null) throw saveError!;
    meters.add(input);
  }

  @override
  Future<void> createPool(CostPoolInput input) async {
    if (saveError != null) throw saveError!;
    pools.add(input);
  }

  @override
  Future<void> saveBudget(CostBudgetInput input) async {
    if (saveError != null) throw saveError!;
    budgetInputs.add(input);
  }

  @override
  Future<void> saveActiveStudents(CostActiveStudentsInput input) async {
    if (saveError != null) throw saveError!;
    activeInputs.add(input);
  }
}

Widget _app(
  CostRepository repository, {
  Locale? locale,
}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: CostScreen(
      repository: repository,
      tenantId: _tenant,
      initialMonth: '2026-12',
      now: () => DateTime.utc(2026, 12, 15, 9),
    ),
  );
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows loading, then the monthly statement with estimates and explanations', (tester) async {
    final repo = _FakeCostRepository(gate: Completer<void>());
    await tester.pumpWidget(_app(repo));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    repo.gate!.complete();
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('cost-total'))).data,
      contains('PKR 42.00'),
    );
    expect(find.textContaining('Estimated values are app-side estimates'), findsOneWidget);
    expect(find.textContaining('Unallocated: \u2066PKR 5.00\u2069'), findsOneWidget);
    expect(find.textContaining('Cost per active student: \u2066PKR 0.21\u2069'), findsOneWidget);
    expect(find.textContaining('sms-a · 10 sms at \u2066PKR 2.50\u2069 per sms'), findsOneWidget);
    expect(find.textContaining('Shared database pool'), findsOneWidget);
    expect(find.textContaining('Allocated by requests usage share'), findsOneWidget);
    expect(find.textContaining('not allocated because no metered gpu_hours usage'), findsOneWidget);
    expect(find.text('Hard cap reached'), findsOneWidget);
    expect(find.textContaining('Throttled channels: SMS, WhatsApp'), findsOneWidget);
    expect(find.textContaining('Soft warning alert'), findsOneWidget);
    expect(find.textContaining('Hard cap alert'), findsOneWidget);
    expect(repo.fetchTargetsCalls, 1);
    expect(repo.fetchStatementCalls, 1);
  });

  testWidgets('shows the empty statement and no-budget message', (tester) async {
    final repo = _FakeCostRepository(
      statement: const CostStatement(
        month: '2026-12',
        tenantId: _tenant,
        branchId: '',
        currency: 'PKR',
        totalMinor: 0,
        actualMinor: 0,
        estimatedMinor: 0,
        unallocatedMinor: 0,
        meteredEventCount: 0,
        activeStudents: 0,
        costPerActiveStudentMinor: null,
        generatedAt: '2026-12-15T09:00:00Z',
        lines: <CostStatementLine>[],
      ),
      budgets: const <CostBudgetView>[],
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();
    expect(find.text('No cost lines or budgets for this month.'), findsOneWidget);
    expect(find.text('No budget set for this scope.'), findsOneWidget);
    expect(find.text('No active student count for this scope.'), findsOneWidget);
  });

  testWidgets('shows error, offline and denied states with retry', (tester) async {
    await tester.pumpWidget(_app(_FakeCostRepository(error: const CostRequestException('Server down'))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not load the cost statement'), findsOneWidget);
    expect(find.textContaining('Server down'), findsOneWidget);
    expect(find.byKey(const Key('cost-retry')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_app(_FakeCostRepository(error: const CostOfflineException())));
    await tester.pumpAndSettle();
    expect(find.textContaining('needs a live server connection'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(_app(_FakeCostRepository(error: const CostAccessDeniedException())));
    await tester.pumpAndSettle();
    expect(find.textContaining('platform operator with cost permission'), findsOneWidget);
  });

  testWidgets('shows Urdu offline and denied fallback text', (tester) async {
    await tester.pumpWidget(
      _app(_FakeCostRepository(error: const CostOfflineException()), locale: const Locale('ur')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('لائیو کنکشن'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      _app(_FakeCostRepository(error: const CostAccessDeniedException()), locale: const Locale('ur')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('لاگت کی اجازت'), findsOneWidget);
  });

  testWidgets('records metering, shared pool, active student count and budget', (tester) async {
    final repo = _FakeCostRepository();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('cost-meter-provider')), 'sms-a');
    await tester.enterText(find.byKey(const Key('cost-meter-metric')), 'sms_sent');
    await tester.enterText(find.byKey(const Key('cost-meter-quantity')), '10');
    await tester.enterText(find.byKey(const Key('cost-meter-rate')), '2.50');
    await tester.enterText(find.byKey(const Key('cost-meter-invoice')), 'INV-9');
    await _tapVisible(tester, find.byKey(const Key('cost-meter-submit')));
    expect(find.text('Meter event recorded.'), findsOneWidget);
    final meter = repo.meters.single;
    expect(meter.operationId.length, greaterThanOrEqualTo(8));
    expect(meter.tenantId, _tenant);
    expect(meter.branchId, '');
    expect(meter.month, '2026-12');
    expect(meter.category, 'sms');
    expect(meter.provider, 'sms-a');
    expect(meter.metricKey, 'sms_sent');
    expect(meter.quantity, 10);
    expect(meter.unitRateMinor, 250);
    expect(meter.currency, 'PKR');
    expect(meter.classification, 'estimated');
    expect(meter.allocationMethod, 'direct');
    expect(meter.invoiceRef, 'INV-9');

    await tester.enterText(find.byKey(const Key('cost-pool-provider')), 'cloud-a');
    await tester.enterText(find.byKey(const Key('cost-pool-description')), 'Shared database pool');
    await tester.enterText(find.byKey(const Key('cost-pool-total')), '5.00');
    await tester.enterText(find.byKey(const Key('cost-pool-basis')), 'requests');
    await _tapVisible(tester, find.byKey(const Key('cost-pool-submit')));
    expect(find.text('Shared pool added.'), findsOneWidget);
    final pool = repo.pools.single;
    expect(pool.category, 'cloud_compute_database');
    expect(pool.provider, 'cloud-a');
    expect(pool.description, 'Shared database pool');
    expect(pool.totalMinor, 500);
    expect(pool.basisMetricKey, 'requests');
    expect(pool.classification, 'estimated');

    await tester.enterText(find.byKey(const Key('cost-active-count')), '200');
    await tester.enterText(find.byKey(const Key('cost-active-reason')), 'Monthly active count');
    await _tapVisible(tester, find.byKey(const Key('cost-active-submit')));
    expect(find.text('Active student count saved.'), findsOneWidget);
    final active = repo.activeInputs.single;
    expect(active.activeStudents, 200);
    expect(active.reason, 'Monthly active count');

    await tester.enterText(find.byKey(const Key('cost-budget-soft')), '10');
    await tester.enterText(find.byKey(const Key('cost-budget-hard')), '20');
    await tester.enterText(find.byKey(const Key('cost-budget-reason')), 'Monthly guardrail');
    await _tapVisible(tester, find.byKey(const Key('cost-budget-auto')));
    await _tapVisible(tester, find.byKey(const Key('cost-channel-whatsapp')));
    await _tapVisible(tester, find.byKey(const Key('cost-budget-submit')));
    expect(find.text('Budget saved.'), findsOneWidget);
    final budget = repo.budgetInputs.single;
    expect(budget.softWarningMinor, 1000);
    expect(budget.hardCapMinor, 2000);
    expect(budget.autoThrottle, isTrue);
    expect(budget.throttleChannels, containsAll(<String>['sms', 'whatsapp']));
    expect(budget.reason, 'Monthly guardrail');
    expect(budget.expectedVersion, 2);
  });

  testWidgets('shows a conflict banner when the budget changed on the server', (tester) async {
    final repo = _FakeCostRepository(saveError: const CostConflictException());
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('cost-budget-soft')), '10');
    await tester.enterText(find.byKey(const Key('cost-budget-hard')), '20');
    await tester.enterText(find.byKey(const Key('cost-budget-reason')), 'Monthly guardrail');
    await _tapVisible(tester, find.byKey(const Key('cost-budget-submit')));
    expect(find.byKey(const Key('cost-conflict')), findsOneWidget);
    expect(find.textContaining('budget changed on the server'), findsOneWidget);
    expect(repo.budgetInputs, isEmpty);
  });

  testWidgets('renders the cost screen in Urdu with RTL direction', (tester) async {
    final repo = _FakeCostRepository();
    await tester.pumpWidget(_app(repo, locale: const Locale('ur')));
    await tester.pumpAndSettle();
    expect(Directionality.of(tester.element(find.byType(CostScreen))), TextDirection.rtl);
    expect(find.textContaining('لاگت کا گوشوارہ'), findsNothing);
    expect(find.textContaining('ماہانہ لاگت گوشوارہ'), findsOneWidget);
    expect(find.textContaining('متوقع'), findsWidgets);
    expect(find.text('سخت حد پہنچ گئی'), findsOneWidget);
    expect(find.textContaining('بند چینلز'), findsOneWidget);
    expect(find.textContaining('غیر تقسیم شدہ:'), findsOneWidget);
  });
}
