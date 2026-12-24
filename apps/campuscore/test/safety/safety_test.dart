import 'package:campuscore_app/features/safety/safety_models.dart';
import 'package:campuscore_app/features/safety/safety_repository.dart';
import 'package:campuscore_app/features/safety/safety_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSafetySource implements SafetyDataSource {
  bool offline = false;
  Object? failWith;
  SafetyOverview overview = const SafetyOverview(
    incidents: <SafetyIncident>[
      SafetyIncident(
        id: 'i-1', kind: 'injury', severity: 'medium', title: 'Playground fall',
        description: 'Student scraped a knee.', studentId: 's-1', status: 'follow_up',
        parentNotified: true,
        followUps: <SafetyIncidentFollowUp>[
          SafetyIncidentFollowUp(id: 'fu-1', note: 'Guardian called.', status: 'follow_up', parentNotice: true, message: 'An incident record needs your attention. Please contact the school office.'),
        ],
      ),
    ],
    protectionCases: <SafetyProtectionCase>[
      SafetyProtectionCase(
        id: 'pc-1', studentId: 's-2', concern: 'Repeated unexplained bruises', severity: 'high',
        safeguardingLead: 'Ms Safeguard', status: 'reported',
        steps: <SafetyProtectionStep>[SafetyProtectionStep(id: 'st-1', kind: 'report', note: 'Reported to authority.')],
        evidence: <SafetyEvidenceEntry>[SafetyEvidenceEntry(id: 'ev-1', caseId: 'pc-1', title: 'Photo record')],
      ),
    ],
    counsellingSessions: <SafetyCounsellingSession>[
      SafetyCounsellingSession(id: 'cs-1', studentId: 's-3', sessionAt: '2027-03-10', notes: 'Discussed exam stress.', riskLevel: 'medium', counsellor: 'wellbeing-1'),
    ],
    healthConsents: <SafetyConsentEvent>[
      SafetyConsentEvent(id: 'hc-1', studentId: 's-4', guardianId: 'g-4', granted: true),
    ],
    healthVisits: <SafetyHealthVisit>[
      SafetyHealthVisit(id: 'hv-1', studentId: 's-4', complaint: 'Headache', care: 'Rest'),
    ],
    healthCards: <SafetyEmergencyCard>[
      SafetyEmergencyCard(id: 'card-1', studentId: 's-4', bloodGroup: 'O+', allergies: 'Peanuts', emergencyContact: '0300'),
    ],
    outbreaks: <SafetyOutbreakFlag>[SafetyOutbreakFlag(id: 'ob-1', condition: 'Flu', cases: 4)],
    accessCount: 4,
    auditCount: 3,
  );

  final List<String> calls = <String>[];
  final List<String> operationIds = <String>[];
  final List<Map<String, Object?>> payloads = <Map<String, Object?>>[];
  int loadCalls = 0;

  Future<T> _guard<T>(T Function() result) async {
    if (offline) throw const SafetyRepositoryException('offline', 'This device cannot reach the server.');
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<SafetyOverview> loadOverview() async {
    loadCalls++;
    return _guard(() => overview);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) => _guard(() {
        calls.add(kind);
        operationIds.add('${payload['operationId'] ?? ''}');
        payloads.add(Map<String, Object?>.from(payload));
        switch (kind) {
          case 'incident_add':
            return <String, Object?>{'id': 'i-new', 'kind': payload['kind'], 'severity': payload['severity'], 'title': payload['title'], 'description': payload['description'], 'status': 'open', 'followUps': <Object?>[], 'parentNotified': false, 'createdBy': 'wellbeing-1', 'createdAt': '2027-03-10T08:00:00Z'};
          case 'incident_followup':
            return <String, Object?>{'id': payload['incidentId'], 'kind': 'injury', 'severity': 'medium', 'title': 'Playground fall', 'description': 'Student scraped a knee.', 'status': payload['status'] ?? 'follow_up', 'followUps': <Object?>[], 'parentNotified': payload['parentNotice'] == true, 'createdBy': 'wellbeing-1', 'createdAt': '2027-03-10T08:00:00Z'};
          case 'protection_case':
            return <String, Object?>{'id': 'pc-new', 'studentId': payload['studentId'], 'concern': payload['concern'], 'severity': payload['severity'], 'safeguardingLead': payload['safeguardingLead'], 'status': 'open', 'steps': <Object?>[], 'evidence': <Object?>[], 'createdBy': 'wellbeing-1', 'createdAt': '2027-03-10T08:00:00Z'};
          case 'protection_step':
            return <String, Object?>{'id': payload['caseId'], 'studentId': 's-2', 'concern': 'Concern', 'severity': 'high', 'safeguardingLead': 'Ms Safeguard', 'status': payload['kind'] == 'close' ? 'closed' : 'reported', 'steps': <Object?>[], 'evidence': <Object?>[], 'createdBy': 'wellbeing-1', 'createdAt': '2027-03-10T08:00:00Z'};
          case 'counselling_session':
            return <String, Object?>{'id': 'cs-new', 'studentId': payload['studentId'], 'sessionAt': payload['sessionAt'], 'notes': payload['notes'], 'riskLevel': payload['riskLevel'], 'counsellor': 'wellbeing-1', 'createdAt': '2027-03-10T08:00:00Z'};
          case 'health_consent':
            return <String, Object?>{'id': 'hc-new', 'studentId': payload['studentId'], 'guardianId': payload['guardianId'], 'granted': payload['granted'] == true, 'recordedBy': 'wellbeing-1', 'at': '2027-03-10T08:00:00Z'};
          case 'health_visit':
            return <String, Object?>{'id': 'hv-new', 'studentId': payload['studentId'], 'complaint': payload['complaint'], 'care': payload['care'], 'guardianNotified': payload['guardianNotified'] == true, 'recordedBy': 'wellbeing-1', 'at': '2027-03-10T08:00:00Z'};
          case 'health_medication':
            return <String, Object?>{'id': 'hm-new', 'studentId': payload['studentId'], 'medicine': payload['medicine'], 'dose': payload['dose'], 'guardianNotified': payload['guardianNotified'] == true, 'recordedBy': 'wellbeing-1', 'at': '2027-03-10T08:00:00Z'};
          case 'health_reminder':
            return <String, Object?>{'id': 'hr-new', 'studentId': payload['studentId'], 'kind': payload['kind'], 'label': payload['label'], 'dueAt': payload['dueAt'], 'createdBy': 'wellbeing-1', 'createdAt': '2027-03-10T08:00:00Z'};
          case 'health_card':
            return <String, Object?>{'id': 'card-new', 'studentId': payload['studentId'], 'bloodGroup': payload['bloodGroup'], 'emergencyContact': payload['emergencyContact'], 'recordedBy': 'wellbeing-1', 'createdAt': '2027-03-10T08:00:00Z'};
          case 'health_outbreak':
            return <String, Object?>{'id': 'ob-new', 'condition': payload['condition'], 'cases': payload['cases'], 'recordedBy': 'wellbeing-1', 'at': '2027-03-10T08:00:00Z'};
          default:
            return <String, Object?>{'id': 'new-id'};
        }
      });
}

Future<void> _pump(
  WidgetTester tester,
  SafetyRepository repository, {
  bool incidents = true,
  bool incidentsWrite = true,
  bool protection = true,
  bool protectionWrite = true,
  bool counselling = true,
  bool counsellingWrite = true,
  bool health = true,
  bool healthWrite = true,
  bool urdu = false,
}) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: SafetyScreen(
        key: UniqueKey(),
        repository: repository,
        canIncidents: incidents,
        canIncidentsWrite: incidentsWrite,
        canProtection: protection,
        canProtectionWrite: protectionWrite,
        canCounselling: counselling,
        canCounsellingWrite: counsellingWrite,
        canHealth: health,
        canHealthWrite: healthWrite,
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

void main() {
  group('SafetyRepository outbox', () {
    test('queues an offline incident under one operation id and replays the same id', () async {
      final source = FakeSafetySource()..offline = true;
      final repository = SafetyRepository(source: source);
      await expectLater(
        repository.recordIncident(operationId: 'op-inc-1', title: 'Fall', description: 'Knee scrape', kind: 'injury', severity: 'low'),
        throwsA(isA<SafetyRepositoryException>()),
      );
      expect(repository.pending().pendingCount, 1);
      source.offline = false;
      final result = await repository.flush();
      expect(result.sent, 1);
      expect(result.pending, 0);
      expect(source.operationIds, <String>['op-inc-1']);
      expect(source.calls, <String>['incident_add']);
    });

    test('a consent rule conflict leaves the queue and reports conflict', () async {
      final source = FakeSafetySource()..offline = true;
      final repository = SafetyRepository(source: source);
      await expectLater(
        repository.recordHealthVisit(operationId: 'op-hv-1', studentId: 's-4', complaint: 'Fever', care: 'Rest'),
        throwsA(isA<SafetyRepositoryException>()),
      );
      expect(repository.pending().pendingCount, 1);
      source.offline = false;
      source.failWith = const SafetyRepositoryException('consent_required', 'Guardian consent is required for health room records.');
      final result = await repository.flush();
      expect(result.sent, 0);
      expect(result.pending, 0);
      expect(result.hasConflict, isTrue);
      expect(result.lastErrorCode, 'consent_required');
    });

    test('same operation id with a different payload is refused', () async {
      final source = FakeSafetySource()..offline = true;
      final repository = SafetyRepository(source: source);
      await expectLater(
        repository.recordHealthConsent(operationId: 'op-hc-1', studentId: 's-4', guardianId: 'g-4', granted: true),
        throwsA(isA<SafetyRepositoryException>()),
      );
      source.offline = false;
      await expectLater(
        repository.recordHealthConsent(operationId: 'op-hc-1', studentId: 's-4', guardianId: 'g-4', granted: false),
        throwsA(predicate((error) => error is SafetyRepositoryException && error.code == 'operation_conflict')),
      );
      expect(source.calls, isEmpty);
    });

    test('follow-up and protection step create no new local fields and carry ids', () async {
      final source = FakeSafetySource();
      final repository = SafetyRepository(source: source);
      await repository.addIncidentFollowUp(incidentId: 'i-1', operationId: 'op-fu-1', note: 'Called guardian.', parentNotice: true);
      expect(source.payloads.single['incidentId'], 'i-1');
      expect(source.payloads.single['parentNotice'], isTrue);
      await repository.addProtectionStep(caseId: 'pc-1', operationId: 'op-step-1', kind: 'evidence', title: 'Photo record');
      expect(source.payloads.last['caseId'], 'pc-1');
      expect(source.payloads.last['kind'], 'evidence');
    });
  });

  group('SafetyScreen', () {
    testWidgets('shows all four sections with records in English', (tester) async {
      final repository = SafetyRepository(source: FakeSafetySource());
      await _pump(tester, repository);
      expect(find.byKey(const Key('safety-title')), findsOneWidget);
      expect(find.text('Playground fall · injury · medium · follow_up'), findsOneWidget);
      expect(find.textContaining('Repeated unexplained bruises'), findsOneWidget);
      expect(find.textContaining('Discussed exam stress.'), findsOneWidget);
      expect(find.textContaining('O+ · Peanuts · 0300'), findsOneWidget);
      expect(find.byKey(const Key('safety-incident-save')), findsOneWidget);
      expect(find.byKey(const Key('safety-case-save')), findsOneWidget);
      expect(find.byKey(const Key('safety-counselling-save')), findsOneWidget);
      expect(find.byKey(const Key('safety-visit-save')), findsOneWidget);
    });

    testWidgets('shows Urdu labels in RTL', (tester) async {
      final repository = SafetyRepository(source: FakeSafetySource());
      await _pump(tester, repository, urdu: true);
      expect(find.text('حفاظت اور بہبود'), findsOneWidget);
      final direction = tester.widget<Directionality>(find.ancestor(of: find.byKey(const Key('safety-title')), matching: find.byType(Directionality)).first);
      expect(direction.textDirection, TextDirection.rtl);
    });

    testWidgets('principal with incidents read only sees no restricted sections or forms', (tester) async {
      final repository = SafetyRepository(source: FakeSafetySource());
      await _pump(tester, repository, incidentsWrite: false, protection: false, protectionWrite: false, counselling: false, counsellingWrite: false, health: false, healthWrite: false);
      expect(find.byKey(const Key('safety-read-only')), findsOneWidget);
      expect(find.text('Incident register'), findsOneWidget);
      expect(find.textContaining('Playground fall'), findsOneWidget);
      expect(find.textContaining('Child-protection cases'), findsNothing);
      expect(find.textContaining('Counsellor workspace'), findsNothing);
      expect(find.textContaining('Health room'), findsNothing);
      expect(find.textContaining('Repeated unexplained bruises'), findsNothing);
      expect(find.byKey(const Key('safety-incident-save')), findsNothing);
    });

    testWidgets('wellbeing officer opens full incident, protection, counselling and health sections', (tester) async {
      final repository = SafetyRepository(source: FakeSafetySource());
      await _pump(tester, repository);
      expect(find.byKey(const Key('safety-read-only')), findsNothing);
      expect(find.text('Child-protection cases (restricted)'), findsOneWidget);
      expect(find.text('Counsellor workspace (confidential)'), findsOneWidget);
      expect(find.text('Health room (consent-based)'), findsOneWidget);
    });

    testWidgets('offline incident queues, shows pending banner, then syncs with the same operation id', (tester) async {
      final source = FakeSafetySource();
      final repository = SafetyRepository(source: source);
      await _pump(tester, repository);
      await tester.enterText(find.byKey(const Key('safety-inc-title')), 'Lab injury');
      await tester.enterText(find.byKey(const Key('safety-inc-description')), 'Minor burn in lab.');
      source.offline = true;
      await _tap(tester, 'safety-incident-save');

      expect(find.byKey(const Key('safety-pending-banner')), findsOneWidget);
      expect(find.text('Sync (1)'), findsOneWidget);
      expect(repository.pending().pendingCount, 1);

      source.offline = false;
      await _tap(tester, 'safety-sync');
      expect(repository.pending().pendingCount, 0);
      expect(find.text('Sync (0)'), findsOneWidget);
      expect(source.operationIds.toSet().length, 1);
      expect(source.calls, <String>['incident_add']);
    });

    testWidgets('a health visit without consent shows the error and conflict banners', (tester) async {
      final source = FakeSafetySource();
      final repository = SafetyRepository(source: source);
      await _pump(tester, repository);
      await tester.enterText(find.byKey(const Key('safety-hv-student')), 's-9');
      await tester.enterText(find.byKey(const Key('safety-hv-complaint')), 'Fever');
      await tester.enterText(find.byKey(const Key('safety-hv-care')), 'Rest');
      source.failWith = const SafetyRepositoryException('consent_required', 'Guardian consent is required for health room records.');
      await _tap(tester, 'safety-visit-save');

      expect(find.byKey(const Key('safety-action-error')), findsOneWidget);
      expect(find.byKey(const Key('safety-conflict')), findsOneWidget);
      expect(find.text('Guardian consent is required for health room records.'), findsOneWidget);
      expect(repository.pending().pendingCount, 0);
    });

    testWidgets('consent toggle sends granted false when withdrawn', (tester) async {
      final source = FakeSafetySource();
      final repository = SafetyRepository(source: source);
      await _pump(tester, repository);
      await tester.enterText(find.byKey(const Key('safety-hc-student')), 's-4');
      await tester.enterText(find.byKey(const Key('safety-hc-guardian')), 'g-4');
      await _tap(tester, 'safety-hc-granted');
      await _tap(tester, 'safety-consent-save');
      expect(source.payloads.single['granted'], isFalse);
      expect(source.payloads.single['studentId'], 's-4');
    });
  });
}
