import 'package:campuscore_app/features/principal/principal_models.dart';
import 'package:campuscore_app/features/principal/principal_repository.dart';
import 'package:campuscore_app/features/principal/principal_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String _studentId = '44444444-4444-4444-4444-444444444444';
const String _riskId = '88888888-8888-8888-8888-888888888888';
const String _anomalyId = '99999999-9999-9999-9999-999999999999';

class FakePrincipalSource implements PrincipalDataSource {
  bool offline = false;
  Object? failWith;
  PrincipalOverview overview = const PrincipalOverview(
    metrics: <PrincipalMetric>[
      PrincipalMetric(
        id: 'm-1', key: 'attendance_rate', label: 'Attendance today', value: 94, unit: 'percent',
        periodDate: '2027-03-10', definition: 'Present share of enrolled students.',
        sourceTables: const <String>['school.attendance_events'], refreshedAt: '2027-03-10T08:00:00Z',
        recordedBy: 'principal-1', ageSeconds: 30, stale: false, freshness: 'fresh',
      ),
      PrincipalMetric(
        id: 'm-2', key: 'collection_rate', label: 'Collection versus target', value: 80, unit: 'percent',
        periodDate: '2027-03-10', definition: 'Receipts divided by the day target.',
        sourceTables: const <String>['school.fee_ledger'], refreshedAt: '2027-03-10T06:00:00Z',
        recordedBy: 'principal-1', ageSeconds: 7200, stale: true, freshness: 'stale',
      ),
    ],
    healthScore: 87,
    healthBasis: <String>['attendance_rate', 'collection_rate'],
    attentionClasses: <PrincipalAttentionClass>[
      PrincipalAttentionClass(id: 'a-1', className: 'Class 7-B', reason: 'No attendance marked yet.', by: 'principal-1'),
    ],
    risks: <PrincipalRisk>[
      PrincipalRisk(
        id: _riskId, category: 'repeated_absence', title: 'Repeated absence', reason: 'Five consecutive absences.',
        suggestedAction: 'Call the guardian today.', factors: <String>['5 consecutive absences'], score: 85,
        subjectType: 'student', subjectId: _studentId, ownerCall: true, status: 'open',
        detectedBy: 'principal-1', events: <PrincipalRiskEvent>[],
      ),
    ],
    ownerCallList: <PrincipalRisk>[
      PrincipalRisk(
        id: _riskId, category: 'repeated_absence', title: 'Repeated absence', reason: 'Five consecutive absences.',
        suggestedAction: 'Call the guardian today.', factors: <String>['5 consecutive absences'], score: 85,
        ownerCall: true, status: 'open', detectedBy: 'principal-1',
      ),
    ],
    anomalies: <PrincipalAnomaly>[
      PrincipalAnomaly(
        id: _anomalyId, kind: 'unusual_cash', observed: 180, baseline: 100, thresholdPercent: 20,
        deviationPercent: 80, score: 80,
        explanation: 'Unusual cash is 80% above the baseline (180 vs 100); the alert threshold is 20%.',
        status: 'open', detectedBy: 'principal-1', reviews: <PrincipalAnomalyReview>[],
      ),
    ],
    staleMetrics: 1,
    openRisks: 1,
    openAnomalies: 1,
    generatedAt: '2027-03-10T08:00:00Z',
    auditCount: 3,
  );

  final List<String> calls = <String>[];
  final List<String> operationIds = <String>[];
  final List<Map<String, Object?>> payloads = <Map<String, Object?>>[];
  int loadCalls = 0;

  Future<T> _guard<T>(T Function() result) async {
    if (offline) throw const PrincipalRepositoryException('offline', 'This device cannot reach the server.');
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<PrincipalOverview> loadOverview() async {
    loadCalls++;
    return _guard(() => overview);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) => _guard(() {
        calls.add(kind);
        operationIds.add('${payload['operationId'] ?? ''}');
        payloads.add(Map<String, Object?>.from(payload));
        switch (kind) {
          case 'metric_record':
            return <String, Object?>{
              'id': 'm-new', 'key': payload['key'], 'label': payload['label'], 'value': payload['value'],
              'unit': payload['unit'], 'periodDate': payload['periodDate'], 'definition': payload['definition'],
              'sourceTables': payload['sourceTables'] ?? <String>[], 'refreshedAt': '2027-03-10T08:00:00Z',
              'recordedBy': 'principal-1', 'ageSeconds': 0, 'stale': false, 'freshness': 'fresh',
            };
          case 'attention_add':
            return <String, Object?>{
              'id': 'a-new', 'className': payload['className'], 'reason': payload['reason'],
              'at': '2027-03-10T08:00:00Z', 'by': 'principal-1',
            };
          case 'risk_create':
            return <String, Object?>{
              'id': 'r-new', 'category': payload['category'], 'title': payload['title'], 'reason': payload['reason'],
              'suggestedAction': payload['suggestedAction'], 'factors': payload['factors'] ?? <String>[],
              'score': payload['score'], 'ownerCall': payload['ownerCall'] == true, 'status': 'open',
              'detectedAt': '2027-03-10T08:00:00Z', 'detectedBy': 'principal-1', 'events': <Object?>[],
            };
          case 'risk_resolve':
            return <String, Object?>{
              'id': payload['riskId'], 'category': 'repeated_absence', 'title': 'Repeated absence', 'reason': 'Five.',
              'suggestedAction': 'Call.', 'factors': <String>[], 'score': 85, 'ownerCall': true,
              'status': 'resolved', 'detectedAt': '2027-03-10T08:00:00Z', 'detectedBy': 'principal-1',
              'events': <Object?>[
                <String, Object?>{'id': 'ev-1', 'decision': 'resolved', 'note': payload['note'], 'by': 'principal-1'},
              ],
            };
          case 'anomaly_detect':
            return <String, Object?>{
              'id': 'an-new', 'kind': payload['kind'], 'observed': payload['observed'],
              'baseline': payload['baseline'], 'thresholdPercent': payload['thresholdPercent'],
              'deviationPercent': 80, 'score': 80, 'explanation': 'Unusual cash is 80% above the baseline.',
              'status': 'open', 'detectedAt': '2027-03-10T08:00:00Z', 'detectedBy': 'principal-1', 'reviews': <Object?>[],
            };
          case 'anomaly_review':
            return <String, Object?>{
              'id': payload['anomalyId'], 'kind': 'unusual_cash', 'observed': 180, 'baseline': 100,
              'thresholdPercent': 20, 'deviationPercent': 80, 'score': 80,
              'explanation': 'Unusual cash is 80% above the baseline.', 'status': payload['decision'],
              'detectedAt': '2027-03-10T08:00:00Z', 'detectedBy': 'principal-1', 'reviews': <Object?>[],
            };
          default:
            return <String, Object?>{'id': 'new-id'};
        }
      });
}

Future<void> _pump(WidgetTester tester, PrincipalRepository repository, {bool write = true, bool urdu = false}) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: PrincipalScreen(
        key: UniqueKey(),
        repository: repository,
        canWrite: write,
        forceUrdu: urdu,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester, String key, String value) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.enterText(finder, value);
  await tester.pump();
}

void main() {
  group('principal repository outbox', () {
    test('metric recording queues offline, keeps the operation id and replays the same payload', () async {
      final source = FakePrincipalSource()..offline = true;
      final repo = PrincipalRepository(source: source);
      await expectLater(
        repo.recordMetric(
          operationId: 'op-1', key: 'app_reach', label: 'App reach', value: 62, unit: 'percent',
          periodDate: '2027-03-10', definition: 'Active guardian app users.', sourceTables: const <String>['school.app_sessions'],
        ),
        throwsA(isA<PrincipalRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      expect(repo.pending().pendingCount, 1);
      expect(repo.pending().items.single.operationId, 'op-1');
      expect(repo.pending().items.single.kind, 'metric_record');

      source.offline = false;
      final result = await repo.flush();
      expect(result.sent, 1);
      expect(result.pending, 0);
      expect(source.operationIds, <String>['op-1']);
      expect(source.calls.single, 'metric_record');
      expect(source.payloads.single['value'], 62);
      expect(source.payloads.single['sourceTables'], <String>['school.app_sessions']);
    });

    test('a different payload with the same operation id is refused before sending', () async {
      final source = FakePrincipalSource()..offline = true;
      final repo = PrincipalRepository(source: source);
      await expectLater(
        repo.createRisk(
          operationId: 'op-same', category: 'expiry', title: 'Expiring', reason: 'Soon.',
          suggestedAction: 'Ask for a copy.', score: 30,
        ),
        throwsA(isA<PrincipalRepositoryException>()),
      );
      source.offline = false;
      await expectLater(
        repo.createRisk(
          operationId: 'op-same', category: 'expiry', title: 'Changed', reason: 'Soon.',
          suggestedAction: 'Ask for a copy.', score: 30,
        ),
        throwsA(isA<PrincipalRepositoryException>().having((e) => e.code, 'code', 'operation_conflict')),
      );
      expect(source.calls, isEmpty);
      expect(repo.pending().pendingCount, 1);
    });

    test('flush drops a queued change that the server refuses with a rule conflict', () async {
      final source = FakePrincipalSource()..offline = true;
      final repo = PrincipalRepository(source: source);
      await expectLater(
        repo.detectAnomaly(operationId: 'an-op', kind: 'unusual_cash', observed: 105, baseline: 100, thresholdPercent: 20),
        throwsA(isA<PrincipalRepositoryException>()),
      );
      expect(repo.pending().pendingCount, 1);
      source.offline = false;
      source.failWith = const PrincipalRepositoryException('below_threshold', 'Below the alert threshold.');
      final result = await repo.flush();
      expect(result.sent, 0);
      expect(result.pending, 0);
      expect(result.hasConflict, true);
      expect(repo.pending().pendingCount, 0);
    });

    test('an offline open shows the saved snapshot and marks it as cached', () async {
      final source = FakePrincipalSource();
      final repo = PrincipalRepository(source: source);
      final online = await repo.loadOverview();
      expect(online.metrics.length, 2);
      expect(repo.servedFromCache, false);

      source.offline = true;
      final cached = await repo.loadOverview();
      expect(cached.metrics.length, 2);
      expect(repo.servedFromCache, true);

      source.offline = false;
      await repo.loadOverview();
      expect(repo.servedFromCache, false);
    });
  });

  group('principal screen', () {
    testWidgets('English full view shows metrics, freshness, console, risks and anomalies', (tester) async {
      final source = FakePrincipalSource();
      await _pump(tester, PrincipalRepository(source: source));
      expect(find.byKey(const Key('principal-title')), findsOneWidget);
      expect(find.text('Live dashboard'), findsOneWidget);
      expect(find.text('Principal console today'), findsOneWidget);
      expect(find.text('Early-risk radar'), findsOneWidget);
      expect(find.text('Anomaly alerts'), findsOneWidget);
      expect(find.textContaining('School health score: 87 / 100'), findsOneWidget);
      expect(find.byKey(const Key('principal-read-only')), findsNothing);
      expect(find.byKey(const Key('principal-metric-save')), findsOneWidget);
      expect(find.byKey(const Key('principal-attention-save')), findsOneWidget);
      expect(find.byKey(const Key('principal-risk-save')), findsOneWidget);
      expect(find.byKey(const Key('principal-anomaly-detect-save')), findsOneWidget);
      expect(find.byKey(const Key('principal-metric-freshness-attendance_rate')), findsOneWidget);
      expect(find.text('Stale – not live'), findsOneWidget);
      expect(find.byKey(const Key('principal-stale')), findsOneWidget);
      expect(find.byKey(const Key('principal-call-$_riskId')), findsOneWidget);
      expect(find.byKey(const Key('principal-anomaly-$_anomalyId')), findsOneWidget);
      expect(find.textContaining('Unusual cash is 80% above the baseline'), findsOneWidget);
    });

    testWidgets('tapping a metric shows its definition, source tables and last refresh', (tester) async {
      final source = FakePrincipalSource();
      await _pump(tester, PrincipalRepository(source: source));
      expect(find.textContaining('Present share of enrolled students.'), findsNothing);
      await _tap(tester, 'principal-metric-attendance_rate');
      expect(find.textContaining('Present share of enrolled students.'), findsOneWidget);
      expect(find.textContaining('school.attendance_events'), findsOneWidget);
      expect(find.textContaining('Last refresh: 2027-03-10T08:00:00Z'), findsWidgets);
    });

    testWidgets('Urdu view shows right-to-left label and Urdu sections', (tester) async {
      final source = FakePrincipalSource();
      await _pump(tester, PrincipalRepository(source: source), urdu: true);
      expect(find.text('پرنسپل ڈیش بورڈ'), findsOneWidget);
      expect(find.text('لائیو ڈیش بورڈ'), findsOneWidget);
      expect(find.text('Live dashboard'), findsNothing);
    });

    testWidgets('read-only role sees data, no forms and a read-only banner', (tester) async {
      final source = FakePrincipalSource();
      await _pump(tester, PrincipalRepository(source: source), write: false);
      expect(find.byKey(const Key('principal-read-only')), findsOneWidget);
      expect(find.byKey(const Key('principal-metric-save')), findsNothing);
      expect(find.byKey(const Key('principal-attention-save')), findsNothing);
      expect(find.byKey(const Key('principal-risk-save')), findsNothing);
      expect(find.byKey(const Key('principal-anomaly-detect-save')), findsNothing);
      expect(find.text('Live dashboard'), findsOneWidget);
    });

    testWidgets('recording a metric while offline shows the pending banner and queues one change', (tester) async {
      final source = FakePrincipalSource();
      final repo = PrincipalRepository(source: source);
      await _pump(tester, repo);
      source.offline = true;
      await _fill(tester, 'principal-m-key', 'app_reach');
      await _fill(tester, 'principal-m-label', 'App reach');
      await _fill(tester, 'principal-m-value', '62');
      await _fill(tester, 'principal-m-definition', 'Active guardian app users.');
      await _fill(tester, 'principal-m-sources', 'school.app_sessions');
      await _tap(tester, 'principal-metric-save');
      expect(find.byKey(const Key('principal-pending')), findsOneWidget);
      expect(find.byKey(const Key('principal-action-error')), findsOneWidget);
      expect(repo.pending().pendingCount, 1);
      expect(repo.pending().items.single.kind, 'metric_record');

      source.offline = false;
      await _tap(tester, 'principal-sync');
      expect(repo.pending().pendingCount, 0);
      expect(source.calls, <String>['metric_record']);
    });

    testWidgets('a rule conflict shows the conflict banner and keeps the form for review', (tester) async {
      final source = FakePrincipalSource();
      await _pump(tester, PrincipalRepository(source: source));
      source.failWith = const PrincipalRepositoryException('below_threshold', 'The deviation is below the alert threshold; no alert was raised.');
      await _fill(tester, 'principal-an-observed', '105');
      await _fill(tester, 'principal-an-baseline', '100');
      await _tap(tester, 'principal-anomaly-detect-save');
      expect(find.byKey(const Key('principal-conflict')), findsOneWidget);
      expect(find.byKey(const Key('principal-action-error')), findsOneWidget);
      expect(find.text('105'), findsOneWidget);
    });

    testWidgets('an offline open with a saved snapshot shows the cached banner, not an error', (tester) async {
      final source = FakePrincipalSource();
      final repo = PrincipalRepository(source: source);
      await _pump(tester, repo);
      source.offline = true;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: PrincipalScreen(key: UniqueKey(), repository: repo)),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('principal-cached')), findsOneWidget);
      expect(find.byKey(const Key('principal-error')), findsNothing);
      expect(find.text('Live dashboard'), findsOneWidget);
    });

    testWidgets('risk, console and anomaly commands send the expected kinds', (tester) async {
      final source = FakePrincipalSource();
      await _pump(tester, PrincipalRepository(source: source));
      await _fill(tester, 'principal-a-class', 'Class 6-A');
      await _fill(tester, 'principal-a-reason', 'Teacher absent.');
      await _tap(tester, 'principal-attention-save');
      expect(source.calls.contains('attention_add'), true);
      expect(find.text('Class added to the console.'), findsOneWidget);

      await _fill(tester, 'principal-r-title', 'Cash variance');
      await _fill(tester, 'principal-r-reason', 'Evening count is short.');
      await _fill(tester, 'principal-r-action', 'Verify the slips.');
      await _fill(tester, 'principal-r-factors', 'short by 500');
      await _tap(tester, 'principal-r-owner-call');
      await _tap(tester, 'principal-risk-save');
      expect(source.calls.contains('risk_create'), true);
      expect(source.payloads.last['ownerCall'], true);

      await _fill(tester, 'principal-resolve-id', _riskId);
      await _fill(tester, 'principal-resolve-note', 'Guardian contacted.');
      await _tap(tester, 'principal-risk-resolve-save');
      expect(source.calls.contains('risk_resolve'), true);

      await _fill(tester, 'principal-an-observed', '180');
      await _fill(tester, 'principal-an-baseline', '100');
      await _tap(tester, 'principal-anomaly-detect-save');
      expect(source.calls.contains('anomaly_detect'), true);

      await _fill(tester, 'principal-review-id', _anomalyId);
      await _fill(tester, 'principal-review-note', 'Reviewed with the cashier.');
      await _tap(tester, 'principal-anomaly-review-save');
      expect(source.calls.contains('anomaly_review'), true);
    });

    testWidgets('load failure with no saved snapshot shows the error and retry reloads', (tester) async {
      final source = FakePrincipalSource()..offline = true;
      await _pump(tester, PrincipalRepository(source: source));
      expect(find.byKey(const Key('principal-error')), findsOneWidget);
      source.offline = false;
      await _tap(tester, 'principal-retry');
      expect(find.byKey(const Key('principal-error')), findsNothing);
      expect(find.byKey(const Key('principal-title')), findsOneWidget);
      expect(source.loadCalls, 2);
    });
  });
}
