import 'package:campuscore_app/features/consent/consent_models.dart';
import 'package:campuscore_app/features/consent/consent_repository.dart';
import 'package:campuscore_app/features/consent/consent_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String _studentId = '44444444-4444-4444-4444-444444444444';
const String _deletionId = '88888888-8888-8888-8888-888888888888';
const String _policyId = '99999999-9999-9999-9999-999999999999';
const String _templateId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
const String _requestId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

class FakeConsentSource implements ConsentDataSource {
  bool offline = false;
  Object? failWith;
  ConsentOverview overview = const ConsentOverview(
    consents: <ConsentRecord>[
      ConsentRecord(
        id: 'c-1', subjectType: 'student', subjectId: _studentId, purpose: 'media_publication',
        scope: 'media,website', policyVersion: 'v2', decision: 'withdrawn', mediaIncluded: true,
        recordedBy: 'principal-1', recordedAt: '2027-03-10T08:00:00Z',
      ),
    ],
    effectiveConsents: <ConsentEffective>[
      ConsentEffective(
        subjectType: 'student', subjectId: _studentId, purpose: 'media_publication',
        decision: 'withdrawn', effective: false, recordedAt: '2027-03-10T08:00:00Z',
      ),
    ],
    mediaDeletions: <ConsentMediaDeletion>[
      ConsentMediaDeletion(
        id: _deletionId, subjectType: 'student', subjectId: _studentId,
        purpose: 'media_publication', status: 'queued', requestedAt: '2027-03-10T08:00:00Z',
      ),
    ],
    dsrRequests: <ConsentDataRequest>[
      ConsentDataRequest(
        id: _requestId, requester: 'Ayesha Khan', subjectType: 'student', subjectId: _studentId,
        kind: 'access', details: 'Copy of records.', status: 'open', dueAt: '2027-04-09',
        requiredExports: const <String>['student_record', 'consent_history'],
        exports: const <ConsentDSRExport>[ConsentDSRExport(id: 'e-1', name: 'student_record', note: 'Generated.')],
        events: const <ConsentDSREvent>[ConsentDSREvent(id: 'ev-1', action: 'export', note: 'Exported.', by: 'principal-1')],
        createdBy: 'principal-1', createdAt: '2027-03-10T08:00:00Z',
      ),
    ],
    policies: <ConsentPolicyVersion>[
      ConsentPolicyVersion(
        id: _policyId, policyKey: 'acceptable-use', title: 'Acceptable use', body: 'Rules.',
        version: 2, requiresAck: true, publishedBy: 'principal-1', publishedAt: '2027-03-10T08:00:00Z',
      ),
    ],
    acknowledgements: <ConsentAcknowledgement>[
      ConsentAcknowledgement(id: 'ack-1', policyVersionId: _policyId, actor: 'principal-1', at: '2027-03-10T08:05:00Z', digest: 'abcdef0123456789'),
    ],
    unacknowledged: <ConsentPolicyVersion>[
      ConsentPolicyVersion(id: _policyId, policyKey: 'acceptable-use', title: 'Acceptable use', body: 'Rules.', version: 2, requiresAck: true),
    ],
    legalTemplates: <ConsentLegalTemplate>[
      ConsentLegalTemplate(
        id: _templateId, kind: 'privacy_notice', title: 'Privacy notice', body: 'Draft.', version: 1,
        mergeFields: const <String>['student_name', 'purpose'], status: 'draft',
        reviews: const <ConsentLegalReview>[], createdBy: 'principal-1', createdAt: '2027-03-10T08:00:00Z',
      ),
    ],
    accessCount: 2,
    auditCount: 3,
  );

  final List<String> calls = <String>[];
  final List<String> operationIds = <String>[];
  final List<Map<String, Object?>> payloads = <Map<String, Object?>>[];
  int loadCalls = 0;

  Future<T> _guard<T>(T Function() result) async {
    if (offline) throw const ConsentRepositoryException('offline', 'This device cannot reach the server.');
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<ConsentOverview> loadOverview() async {
    loadCalls++;
    return _guard(() => overview);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) => _guard(() {
        calls.add(kind);
        operationIds.add('${payload['operationId'] ?? ''}');
        payloads.add(Map<String, Object?>.from(payload));
        switch (kind) {
          case 'consent_record':
            return <String, Object?>{
              'id': 'c-new', 'subjectType': payload['subjectType'], 'subjectId': payload['subjectId'],
              'purpose': payload['purpose'], 'scope': payload['scope'] ?? '', 'policyVersion': payload['policyVersion'],
              'decision': payload['decision'], 'proof': payload['proof'] ?? '', 'mediaIncluded': payload['mediaIncluded'] == true,
              'recordedBy': 'principal-1', 'recordedAt': '2027-03-10T08:00:00Z',
            };
          case 'media_complete':
            return <String, Object?>{'id': payload['deletionId'], 'status': 'completed', 'requestedAt': '2027-03-10T08:00:00Z', 'completedBy': 'principal-1'};
          case 'dsr_create':
            return <String, Object?>{
              'id': 'r-new', 'requester': payload['requester'], 'subjectType': payload['subjectType'],
              'subjectId': payload['subjectId'], 'kind': payload['kind'], 'details': payload['details'],
              'status': 'open', 'dueAt': '2027-04-09', 'requiredExports': <String>['student_record'],
              'exports': <Object?>[], 'events': <Object?>[], 'createdBy': 'principal-1', 'createdAt': '2027-03-10T08:00:00Z',
            };
          case 'dsr_event':
            return <String, Object?>{
              'id': payload['requestId'], 'requester': 'Ayesha', 'subjectType': 'student', 'subjectId': _studentId,
              'kind': 'access', 'details': 'Copy', 'status': payload['action'] == 'close' ? 'closed' : 'in_progress',
              'dueAt': '2027-04-09', 'requiredExports': <String>['student_record'],
              'exports': <Object?>[], 'events': <Object?>[], 'createdBy': 'principal-1', 'createdAt': '2027-03-10T08:00:00Z',
            };
          case 'policy_publish':
            return <String, Object?>{
              'id': 'p-new', 'policyKey': payload['policyKey'], 'title': payload['title'], 'body': payload['body'],
              'version': 3, 'requiresAck': payload['requiresAck'] == true, 'publishedBy': 'principal-1',
              'publishedAt': '2027-03-10T08:00:00Z',
            };
          case 'policy_ack':
            return <String, Object?>{
              'id': 'ack-new', 'policyVersionId': payload['policyVersionId'], 'actor': 'principal-1',
              'at': '2027-03-10T08:10:00Z', 'digest': '0123456789abcdef',
            };
          case 'legal_create':
            return <String, Object?>{
              'id': 'l-new', 'kind': payload['kind'], 'title': payload['title'], 'body': payload['body'],
              'version': 2, 'mergeFields': payload['mergeFields'] ?? <String>[], 'status': 'draft',
              'reviews': <Object?>[], 'createdBy': 'principal-1', 'createdAt': '2027-03-10T08:00:00Z',
            };
          case 'legal_review':
            return <String, Object?>{
              'id': payload['templateId'], 'kind': 'privacy_notice', 'title': 'Privacy notice', 'body': 'Draft.',
              'version': 1, 'mergeFields': <String>[], 'status': payload['decision'],
              'reviews': <Object?>[], 'createdBy': 'principal-1', 'createdAt': '2027-03-10T08:00:00Z',
            };
          default:
            return <String, Object?>{'id': 'new-id'};
        }
      });
}

Future<void> _pump(
  WidgetTester tester,
  ConsentRepository repository, {
  bool consent = true,
  bool consentWrite = true,
  bool dsr = true,
  bool dsrWrite = true,
  bool policy = true,
  bool policyWrite = true,
  bool legal = true,
  bool legalWrite = true,
  bool urdu = false,
}) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: ConsentScreen(
        key: UniqueKey(),
        repository: repository,
        canConsent: consent,
        canConsentWrite: consentWrite,
        canDSR: dsr,
        canDSRWrite: dsrWrite,
        canPolicy: policy,
        canPolicyWrite: policyWrite,
        canLegal: legal,
        canLegalWrite: legalWrite,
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
  group('consent repository outbox', () {
    test('recordConsent queues offline, keeps the operation id and replays the same payload', () async {
      final source = FakeConsentSource()..offline = true;
      final repo = ConsentRepository(source: source);
      await expectLater(
        repo.recordConsent(
          operationId: 'op-1', subjectType: 'student', subjectId: _studentId,
          purpose: 'media_publication', policyVersion: 'v2', decision: 'granted', mediaIncluded: true,
        ),
        throwsA(isA<ConsentRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      expect(repo.pending().pendingCount, 1);
      expect(repo.pending().items.single.operationId, 'op-1');
      expect(repo.pending().items.single.kind, 'consent_record');

      source.offline = false;
      final result = await repo.flush();
      expect(result.sent, 1);
      expect(result.pending, 0);
      expect(source.operationIds, <String>['op-1']);
      expect(source.calls.single, 'consent_record');
      expect(source.payloads.single['mediaIncluded'], true);
    });

    test('a different payload with the same operation id is refused before sending', () async {
      final source = FakeConsentSource()..offline = true;
      final repo = ConsentRepository(source: source);
      await expectLater(
        repo.publishPolicy(operationId: 'op-same', policyKey: 'k', title: 'T', body: 'B', requiresAck: true),
        throwsA(isA<ConsentRepositoryException>()),
      );
      source.offline = false;
      await expectLater(
        repo.publishPolicy(operationId: 'op-same', policyKey: 'k', title: 'Changed', body: 'B', requiresAck: true),
        throwsA(isA<ConsentRepositoryException>().having((e) => e.code, 'code', 'operation_conflict')),
      );
      expect(source.calls, isEmpty);
      expect(repo.pending().pendingCount, 1);
    });

    test('flush drops a queued change that the server refuses with a rule conflict', () async {
      final source = FakeConsentSource()..offline = true;
      final repo = ConsentRepository(source: source);
      await expectLater(
        repo.acknowledgePolicy(operationId: 'ack-op', policyVersionId: _policyId),
        throwsA(isA<ConsentRepositoryException>()),
      );
      expect(repo.pending().pendingCount, 1);
      source.offline = false;
      source.failWith = const ConsentRepositoryException('already_acknowledged', 'Already acknowledged.');
      final result = await repo.flush();
      expect(result.sent, 0);
      expect(result.pending, 0);
      expect(result.hasConflict, true);
      expect(repo.pending().pendingCount, 0);
    });

    test('an online rule refusal does not leave a queued operation behind', () async {
      final source = FakeConsentSource()
        ..failWith = const ConsentRepositoryException('already_acknowledged', 'Already acknowledged.');
      final repo = ConsentRepository(source: source);
      await expectLater(
        repo.acknowledgePolicy(operationId: 'ack-online', policyVersionId: _policyId),
        throwsA(isA<ConsentRepositoryException>()),
      );
      expect(repo.pending().pendingCount, 0);
    });
  });

  group('consent screen', () {
    testWidgets('English full view lists every section with data', (tester) async {
      final source = FakeConsentSource();
      await _pump(tester, ConsentRepository(source: source));
      expect(find.byKey(const Key('consent-title')), findsOneWidget);
      expect(find.text('Consent registry (append-only)'), findsOneWidget);
      expect(find.text('Data-subject requests (access logged)'), findsOneWidget);
      expect(find.text('Policy library and acknowledgements'), findsOneWidget);
      expect(find.text('Legal pack templates (counsel review)'), findsOneWidget);
      expect(find.byKey(const Key('consent-read-only')), findsNothing);
      expect(find.byKey(const Key('consent-record-save')), findsOneWidget);
      expect(find.byKey(const Key('consent-media-complete-$_deletionId')), findsOneWidget);
      expect(find.textContaining('student_record, consent_history'), findsOneWidget);
      expect(find.textContaining('Acceptable use (acceptable-use v2)'), findsOneWidget);
      expect(find.byKey(const Key('consent-legal-card-$_templateId')), findsOneWidget);
    });

    testWidgets('Urdu view shows right-to-left label and Urdu sections', (tester) async {
      final source = FakeConsentSource();
      await _pump(tester, ConsentRepository(source: source), urdu: true);
      expect(find.text('رضامیت اور گورننس'), findsOneWidget);
      expect(find.text('رضامت کا رجسٹر (صرف اضافہ)'), findsOneWidget);
      expect(find.text('Consent registry (append-only)'), findsNothing);
    });

    testWidgets('read-only role sees every readable section, no forms and a read-only banner', (tester) async {
      final source = FakeConsentSource();
      await _pump(
        tester, ConsentRepository(source: source),
        consentWrite: false, dsrWrite: false, policyWrite: false, legalWrite: false,
      );
      expect(find.byKey(const Key('consent-read-only')), findsOneWidget);
      expect(find.byKey(const Key('consent-record-save')), findsNothing);
      expect(find.byKey(const Key('consent-media-complete-$_deletionId')), findsNothing);
      expect(find.byKey(const Key('consent-dsr-create-save')), findsNothing);
      expect(find.byKey(const Key('consent-policy-save')), findsNothing);
      expect(find.byKey(const Key('consent-legal-create-save')), findsNothing);
      expect(find.text('Data-subject requests (access logged)'), findsOneWidget);
      expect(find.text('Legal pack templates (counsel review)'), findsOneWidget);
      expect(find.byKey(const Key('consent-ack-$_policyId')), findsOneWidget);
    });

    testWidgets('role without consent read sees no consent section', (tester) async {
      final source = FakeConsentSource();
      await _pump(
        tester, ConsentRepository(source: source),
        consent: false, dsr: false, policy: false, legal: false,
        consentWrite: false, dsrWrite: false, policyWrite: false, legalWrite: false,
      );
      expect(find.byKey(const Key('consent-read-only')), findsOneWidget);
      expect(find.text('Consent registry (append-only)'), findsNothing);
      expect(find.text('No consent section is available for your role.'), findsOneWidget);
    });

    testWidgets('policy-only staff member can acknowledge and cannot see restricted sections', (tester) async {
      final source = FakeConsentSource();
      await _pump(
        tester, ConsentRepository(source: source),
        consent: false, dsr: false, legal: false, consentWrite: false, dsrWrite: false, policyWrite: false, legalWrite: false,
      );
      expect(find.text('Consent registry (append-only)'), findsNothing);
      expect(find.text('Data-subject requests (access logged)'), findsNothing);
      expect(find.byKey(const Key('consent-ack-$_policyId')), findsOneWidget);
      await _tap(tester, 'consent-ack-$_policyId');
      expect(source.calls, <String>['policy_ack']);
      expect(find.text('Policy acknowledged.'), findsOneWidget);
    });

    testWidgets('recording a consent while offline shows the pending banner and queues one change', (tester) async {
      final source = FakeConsentSource();
      final repo = ConsentRepository(source: source);
      await _pump(tester, repo);
      source.offline = true;
      await _fill(tester, 'consent-c-subject-id', _studentId);
      await _fill(tester, 'consent-c-purpose', 'trips');
      await _tap(tester, 'consent-record-save');
      expect(find.byKey(const Key('consent-pending')), findsOneWidget);
      expect(find.byKey(const Key('consent-action-error')), findsOneWidget);
      expect(repo.pending().pendingCount, 1);
      expect(repo.pending().items.single.kind, 'consent_record');

      source.offline = false;
      await _tap(tester, 'consent-sync');
      expect(repo.pending().pendingCount, 0);
      expect(source.calls, <String>['consent_record']);
    });

    testWidgets('a rule conflict shows the conflict banner and keeps the form for review', (tester) async {
      final source = FakeConsentSource();
      await _pump(tester, ConsentRepository(source: source));
      source.failWith = const ConsentRepositoryException('already_acknowledged', 'You have already acknowledged this policy version.');
      await _tap(tester, 'consent-ack-$_policyId');
      expect(find.byKey(const Key('consent-conflict')), findsOneWidget);
      expect(find.text('You have already acknowledged this policy version.'), findsOneWidget);
      expect(find.byKey(const Key('consent-action-error')), findsOneWidget);
    });

    testWidgets('DSR create, export and legal review send the expected commands', (tester) async {
      final source = FakeConsentSource();
      await _pump(tester, ConsentRepository(source: source));
      await _fill(tester, 'consent-dsr-requester', 'Ayesha Khan');
      await _fill(tester, 'consent-dsr-subject-id', _studentId);
      await _fill(tester, 'consent-dsr-details', 'Copy of records.');
      await _tap(tester, 'consent-dsr-create-save');
      expect(source.calls.contains('dsr_create'), true);
      expect(find.text('Data-subject request logged.'), findsOneWidget);

      await _fill(tester, 'consent-dsr-event-request', _requestId);
      await _fill(tester, 'consent-dsr-event-action', 'export');
      await _fill(tester, 'consent-dsr-event-export', 'student_record');
      await _fill(tester, 'consent-dsr-event-note', 'Generated.');
      await _tap(tester, 'consent-dsr-event-save');
      expect(source.calls.contains('dsr_event'), true);

      await _fill(tester, 'consent-legal-review-template', _templateId);
      await _fill(tester, 'consent-legal-review-note', 'Approved for use.');
      await _tap(tester, 'consent-legal-review-save');
      expect(source.calls.contains('legal_review'), true);
    });

    testWidgets('load failure shows the error banner and retry reloads', (tester) async {
      final source = FakeConsentSource()..offline = true;
      await _pump(tester, ConsentRepository(source: source));
      expect(find.byKey(const Key('consent-error')), findsOneWidget);
      source.offline = false;
      await _tap(tester, 'consent-retry');
      expect(find.byKey(const Key('consent-error')), findsNothing);
      expect(find.byKey(const Key('consent-title')), findsOneWidget);
      expect(source.loadCalls, 2);
    });
  });
}
