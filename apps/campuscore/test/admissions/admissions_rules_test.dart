import 'dart:convert';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campuscore_app/features/admissions/admission_rules_screen.dart';
import 'package:campuscore_app/features/admissions/admissions_models.dart';
import 'package:campuscore_app/features/admissions/admissions_repository.dart';
import 'package:campuscore_app/features/admissions/workspace_admissions_queue_store.dart';

AdmissionEnquiry _enquiry() => AdmissionEnquiry(
      id: 'enq-1',
      reference: 'ADM-0001',
      childName: 'Ayesha Khan',
      guardianName: 'Imran Khan',
      guardianPhone: '+923001234501',
      source: AdmissionSource.walkIn,
      ownerUserId: 'desk-1',
      classLabel: 'Grade 1',
      familyId: 'fam-1',
      stage: AdmissionStage.enquiry,
      createdBy: 'desk-1',
      createdAt: DateTime.utc(2026, 4, 10),
      updatedAt: DateTime.utc(2026, 4, 10),
    );

class FakeRulesRepository implements AdmissionsRulesRepository {
  AdmissionMeritRule rule = const AdmissionMeritRule();
  AdmissionPublishedMerit? published;
  List<AdmissionMeritRow> meritRows = [];
  List<AdmissionDocumentRecord> documents = [];
  List<AdmissionSeatSummary> seatRows = [];
  List<AdmissionScreeningResult> screeningRows = [];
  final List<String> notes = [];
  final List<List<AdmissionOcrField>> confirmedOcr = [];
  int publishCalls = 0;
  bool offline = false;
  final List<String> documentOps = [];
  final List<String> waitlistOps = [];
  final List<String> screenOps = [];
  final List<String> callOrder = [];
  final List<String> acceptedEntryIds = [];
  final List<String> declinedEntryIds = [];
  final Map<String, AdmissionDocumentRecord> _documentsByOperation = {};
  final Map<String, AdmissionWaitlistEntry> _waitlistByOperation = {};
  final Map<String, AdmissionScreeningResult> _screenByOperation = {};
  int documentCreates = 0;
  int waitlistCreates = 0;
  int screenCreates = 0;

  @override
  Future<AdmissionDocumentChecklist> documentChecklist(String enquiryId) async => AdmissionDocumentChecklist(
        enquiryId: enquiryId,
        items: const [
          AdmissionChecklistItem(kind: 'b_form', present: false),
          AdmissionChecklistItem(kind: 'cnic_front', present: false),
        ],
        documents: documents,
        complete: false,
      );

  @override
  Future<AdmissionDocumentRecord> confirmDocument(
    String enquiryId, {
    required String kind,
    required String fileName,
    required String fileHash,
    required List<AdmissionOcrField> ocrFields,
    required bool checked,
    String operationId = '',
  }) async {
    documentOps.add(operationId);
    callOrder.add('doc:$operationId');
    if (offline) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    final existing = _documentsByOperation[operationId];
    if (existing != null) return existing;
    documentCreates++;
    confirmedOcr.add(ocrFields);
    final rec = AdmissionDocumentRecord(
      id: 'doc-$documentCreates',
      enquiryId: enquiryId,
      kind: kind,
      fileName: fileName,
      fileHash: fileHash,
      ocrFields: ocrFields,
      checked: checked,
      confirmedBy: 'officer-1',
      confirmedAt: DateTime.utc(2026, 4, 10),
    );
    _documentsByOperation[operationId] = rec;
    documents = [rec];
    return rec;
  }

  @override
  Future<AdmissionMeritRule> meritRule() async => rule;

  @override
  Future<List<AdmissionMeritRow>> merit() async => meritRows;

  @override
  Future<AdmissionMeritRule> saveMeritRule(AdmissionMeritRule next) async {
    rule = AdmissionMeritRule(
      testWeight: next.testWeight,
      interviewWeight: next.interviewWeight,
      tieBreak: next.tieBreak,
      blindMarking: next.blindMarking,
      revision: rule.revision + 1,
    );
    return rule;
  }

  @override
  Future<AdmissionPublishedMerit> publishMerit() async {
    publishCalls++;
    final snap = AdmissionPublishedMerit(
      version: 1,
      publishedBy: 'officer-1',
      publishedAt: DateTime.utc(2026, 4, 10),
      rule: rule,
      rows: const [
        AdmissionMeritRow(
          enquiryId: 'enq-1',
          reference: 'ADM-0001',
          childName: 'Ayesha Khan',
          classLabel: 'Grade 1',
          testAvgX100: 9000,
          interviewAvgX100: 6000,
          totalX100: 16200,
          entries: 2,
        ),
      ],
    );
    published = snap;
    return snap;
  }

  @override
  Future<AdmissionPublishedMerit?> publishedMerit() async => published;

  @override
  Future<List<AdmissionSeatSummary>> seats() async => seatRows;

  @override
  Future<AdmissionSeatSummary> setSeatCapacity(String classLabel, int seats) async {
    final existing = seatRows.where((s) => s.classLabel == classLabel).toList();
    final summary = AdmissionSeatSummary(
      classLabel: classLabel,
      capacity: seats,
      occupied: existing.isEmpty ? 0 : existing.first.occupied,
      available: seats - (existing.isEmpty ? 0 : existing.first.occupied),
      waitlist: existing.isEmpty ? const [] : existing.first.waitlist,
    );
    seatRows = [...seatRows.where((s) => s.classLabel != classLabel), summary];
    return summary;
  }

  @override
  Future<AdmissionWaitlistEntry> addToWaitlist(String enquiryId, {String operationId = ''}) async {
    waitlistOps.add(operationId);
    callOrder.add('waitlist:$operationId');
    if (offline) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    final existing = _waitlistByOperation[operationId];
    if (existing != null) return existing;
    waitlistCreates++;
    final entry = AdmissionWaitlistEntry(
      id: waitlistCreates == 1 ? 'wl-1' : 'wl-$waitlistCreates',
      enquiryId: enquiryId,
      reference: 'ADM-0001',
      childName: 'Ayesha Khan',
      classLabel: 'Grade 1',
      status: 'offered',
      offeredAt: DateTime.utc(2026, 4, 10),
      expiresAt: DateTime.utc(2026, 4, 11),
    );
    _waitlistByOperation[operationId] = entry;
    seatRows = [
      AdmissionSeatSummary(classLabel: 'Grade 1', capacity: 1, occupied: 1, available: 0, waitlist: [entry]),
    ];
    return entry;
  }

  AdmissionWaitlistEntry? _findWaitlist(String entryId) {
    for (final summary in seatRows) {
      for (final entry in summary.waitlist) {
        if (entry.id == entryId) return entry;
      }
    }
    return null;
  }

  @override
  Future<AdmissionWaitlistEntry> acceptOffer(String entryId) async {
    acceptedEntryIds.add(entryId);
    callOrder.add('accept:$entryId');
    if (offline) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    final current = _findWaitlist(entryId);
    if (current != null && current.status == 'accepted') return current;
    final base = current ??
        AdmissionWaitlistEntry(
          id: entryId,
          enquiryId: 'enq-1',
          reference: 'ADM-0001',
          childName: 'Ayesha Khan',
          classLabel: 'Grade 1',
          status: 'offered',
          offeredAt: DateTime.utc(2026, 4, 10),
          expiresAt: DateTime.utc(2026, 4, 11),
        );
    final accepted = AdmissionWaitlistEntry(
      id: base.id,
      enquiryId: base.enquiryId,
      reference: base.reference,
      childName: base.childName,
      classLabel: base.classLabel,
      status: 'accepted',
      offeredAt: base.offeredAt,
      expiresAt: base.expiresAt,
      acceptedAt: DateTime.utc(2026, 4, 10),
    );
    seatRows = [
      AdmissionSeatSummary(classLabel: 'Grade 1', capacity: 1, occupied: 1, available: 0, waitlist: [accepted]),
    ];
    return accepted;
  }

  @override
  Future<AdmissionWaitlistEntry> declineOffer(String entryId) async {
    declinedEntryIds.add(entryId);
    callOrder.add('decline:$entryId');
    if (offline) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    final current = _findWaitlist(entryId);
    if (current != null && current.status == 'declined') return current;
    final base = current ??
        AdmissionWaitlistEntry(
          id: entryId,
          enquiryId: 'enq-1',
          reference: 'ADM-0001',
          childName: 'Ayesha Khan',
          classLabel: 'Grade 1',
          status: 'offered',
          offeredAt: DateTime.utc(2026, 4, 10),
          expiresAt: DateTime.utc(2026, 4, 11),
        );
    final declined = AdmissionWaitlistEntry(
      id: base.id,
      enquiryId: base.enquiryId,
      reference: base.reference,
      childName: base.childName,
      classLabel: base.classLabel,
      status: 'declined',
    );
    seatRows = [
      AdmissionSeatSummary(classLabel: 'Grade 1', capacity: 1, occupied: 0, available: 1, waitlist: [declined]),
    ];
    return declined;
  }

  @override
  Future<AdmissionScreeningResult> screen({
    String enquiryId = '',
    String childName = '',
    String childDob = '',
    String guardianPhone = '',
    String familyId = '',
    String address = '',
    List<String> documentHashes = const [],
    String operationId = '',
  }) async {
    screenOps.add(operationId);
    callOrder.add('screen:$operationId');
    if (offline) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    final existing = _screenByOperation[operationId];
    if (existing != null) return existing;
    screenCreates++;
    final result = AdmissionScreeningResult(
      id: 'scr-$screenCreates',
      enquiryId: enquiryId,
      childName: childName,
      childDob: childDob,
      guardianPhone: guardianPhone,
      flags: const [
        AdmissionScreeningFlag(
          code: 'repeat_applicant',
          severity: 'medium',
          message: 'Possible existing applicant ADM-0002',
          score: 70,
          matchedEnquiryIds: ['enq-2'],
        ),
      ],
      riskScore: 70,
      checkedBy: 'officer-1',
      checkedAt: DateTime.utc(2026, 4, 10),
    );
    _screenByOperation[operationId] = result;
    screeningRows = [result];
    return result;
  }

  @override
  Future<List<AdmissionScreeningResult>> listScreenings() async => screeningRows;

  @override
  Future<void> addSchoolNote({
    required String childName,
    String childDob = '',
    String guardianPhone = '',
    required String kind,
    required String detail,
  }) async {
    notes.add('$kind:$childName:$detail');
  }
}

class FakeRulesQueueRepository extends FakeRulesRepository implements AdmissionsRepository {
  final List<AdmissionEnquiryDraft> enquiryDrafts = [];
  int enquiryCreates = 0;
  bool refuseEnquiry = false;
  bool offlineEnquiry = false;

  @override
  Future<AdmissionEnquiry> createEnquiry(AdmissionEnquiryDraft draft) async {
    callOrder.add('enquiry:${draft.operationId}');
    if (offline || offlineEnquiry) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    if (refuseEnquiry) {
      throw const AdmissionsRepositoryException('duplicate_phone', 'guardian phone already used');
    }
    enquiryCreates++;
    enquiryDrafts.add(draft);
    return AdmissionEnquiry(
      id: 'enq-${enquiryCreates + 1}',
      reference: 'ADM-000${enquiryCreates + 1}',
      childName: draft.childName,
      guardianName: draft.guardianName,
      guardianPhone: draft.guardianPhone,
      source: draft.source,
      ownerUserId: 'desk-1',
      classLabel: draft.classLabel,
      stage: AdmissionStage.enquiry,
      familyId: draft.familyId,
      createdBy: 'desk-1',
      createdAt: DateTime.utc(2026, 4, 10),
      updatedAt: DateTime.utc(2026, 4, 10),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWorkspaceMeta {
  final Map<String, String> values = {};

  void execute(String sql, [List<Object?> params = const []]) {
    if (sql.startsWith('INSERT INTO workspace_meta')) values['${params[0]}'] = '${params[1]}';
  }

  List<Map<String, Object?>> select(String sql, [List<Object?> params = const []]) {
    if (sql.startsWith('SELECT value FROM workspace_meta')) {
      final value = values['${params[0]}'];
      return value == null ? <Map<String, Object?>>[] : <Map<String, Object?>>[{'value': value}];
    }
    return <Map<String, Object?>>[];
  }
}

Widget _host(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      theme: CampusCoreTheme.light(),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

Future<void> _fillDocumentForm(WidgetTester tester) async {
  await tester.enterText(find.byKey(const ValueKey('admission-doc-hash')), 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
  for (final key in ['admission-doc-confirm-checked', 'admission-doc-confirm-name', 'admission-doc-confirm-guardian']) {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(find.byKey(const ValueKey('admission-doc-save')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('documents checklist requires a person to confirm every OCR field', (tester) async {
    final repo = FakeRulesRepository();
    await tester.pumpWidget(_host(AdmissionRulesPanel(
      repository: repo,
      enquiries: [_enquiry()],
      canWrite: true,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admission-doc-item-b_form')), findsOneWidget);
    expect(find.byKey(const ValueKey('admission-doc-save')), findsOneWidget);
    final save = tester.widget<FilledButton>(find.byKey(const ValueKey('admission-doc-save')));
    expect(save.onPressed, isNull);
    await tester.enterText(find.byKey(const ValueKey('admission-doc-hash')), 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
    await tester.ensureVisible(find.byKey(const ValueKey('admission-doc-confirm-checked')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-doc-confirm-checked')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('admission-doc-confirm-name')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-doc-confirm-name')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('admission-doc-confirm-guardian')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-doc-confirm-guardian')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('admission-doc-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-doc-save')));
    await tester.pumpAndSettle();
    expect(repo.confirmedOcr, hasLength(1));
    expect(repo.confirmedOcr.single.every((f) => f.confirmed), isTrue);
    expect(repo.documents.single.kind, 'b_form');
    expect(find.byKey(const ValueKey('admission-rules-status')), findsOneWidget);
  });

  testWidgets('merit rule can be edited, saved and published with blind marking', (tester) async {
    final repo = FakeRulesRepository()
      ..rule = const AdmissionMeritRule(testWeight: 70, interviewWeight: 30, blindMarking: true, revision: 2)
      ..meritRows = const [
        AdmissionMeritRow(
          enquiryId: 'enq-1',
          reference: 'ADM-0001',
          childName: 'Candidate ADM-0001',
          classLabel: 'Grade 1',
          testAvgX100: 9000,
          interviewAvgX100: 6000,
          totalX100: 16200,
          entries: 2,
          blind: true,
        ),
      ];
    await tester.pumpWidget(_host(AdmissionRulesPanel(repository: repo, enquiries: [_enquiry()], canWrite: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-rules-section-1')));
    await tester.pumpAndSettle();
    expect(find.text('Candidate ADM-0001'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('admission-merit-test-weight')), '60');
    await tester.enterText(find.byKey(const ValueKey('admission-merit-interview-weight')), '40');
    await tester.ensureVisible(find.byKey(const ValueKey('admission-merit-save')));
    await tester.tap(find.byKey(const ValueKey('admission-merit-save')));
    await tester.pumpAndSettle();
    expect(repo.rule.testWeight, 60);
    expect(repo.rule.revision, 3);
    await tester.ensureVisible(find.byKey(const ValueKey('admission-merit-publish')));
    await tester.tap(find.byKey(const ValueKey('admission-merit-publish')));
    await tester.pumpAndSettle();
    expect(repo.publishCalls, 1);
    expect(find.byKey(const ValueKey('admission-merit-published')), findsOneWidget);
  });

  testWidgets('seats set capacity, add to waitlist and accept an offer', (tester) async {
    final repo = FakeRulesRepository();
    await tester.pumpWidget(_host(AdmissionRulesPanel(repository: repo, enquiries: [_enquiry()], canWrite: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-rules-section-2')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('admission-seat-class')), 'Grade 1');
    await tester.enterText(find.byKey(const ValueKey('admission-seat-count')), '1');
    await tester.tap(find.byKey(const ValueKey('admission-seat-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admission-seat-Grade 1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admission-waitlist-add')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admission-waitlist-wl-1')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('admission-offer-accept-wl-1')));
    await tester.tap(find.byKey(const ValueKey('admission-offer-accept-wl-1')));
    await tester.pumpAndSettle();
    expect(repo.seatRows.single.waitlist.first.status, 'accepted');
  });

  testWidgets('screening shows flags and saves a verified school note', (tester) async {
    final repo = FakeRulesRepository();
    await tester.pumpWidget(_host(AdmissionRulesPanel(repository: repo, enquiries: [_enquiry()], canWrite: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-rules-section-3')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('admission-screen-run')));
    await tester.tap(find.byKey(const ValueKey('admission-screen-run')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admission-screen-flag-repeat_applicant')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('admission-note-name')));
    await tester.enterText(find.byKey(const ValueKey('admission-note-name')), 'Dues Child');
    await tester.enterText(find.byKey(const ValueKey('admission-note-detail')), 'Two months outstanding');
    await tester.ensureVisible(find.byKey(const ValueKey('admission-note-save')));
    await tester.tap(find.byKey(const ValueKey('admission-note-save')));
    await tester.pumpAndSettle();
    expect(repo.notes, ['expulsion:Dues Child:Two months outstanding']);
  });

  testWidgets('Urdu rules panel shows right-to-left labels', (tester) async {
    final repo = FakeRulesRepository();
    await tester.pumpWidget(_host(
      AdmissionRulesPanel(repository: repo, enquiries: [_enquiry()], canWrite: true),
      locale: const Locale('ur'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('دستاویزات'), findsOneWidget);
    expect(find.text('میرٹ قواعد'), findsOneWidget);
  });

  test('offline FAM-02 rule actions queue and replay with the same operation ids', () async {
    final repo = FakeRulesQueueRepository()..offline = true;
    final store = MemoryAdmissionsQueueStore();
    final outbox = MemoryAdmissionsRuleOutboxStore();
    final queue = AdmissionsQueue(repository: repo, store: store, rulesStore: outbox);

    final document = await queue.confirmDocument(
      'enq-1',
      kind: 'b_form',
      fileName: 'b_form.jpg',
      fileHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      ocrFields: const [
        AdmissionOcrField(field: 'childName', value: 'Ayesha Khan', confidence: 82, confirmed: true),
        AdmissionOcrField(field: 'guardianName', value: 'Imran Khan', confidence: 58, confirmed: true),
      ],
      checked: true,
      operationId: 'doc-op-1',
    );
    expect(document, isNull);
    final waitlist = await queue.addToWaitlist('enq-1', operationId: 'wl-op-1');
    expect(waitlist, isNull);
    final accept = await queue.acceptOffer('wl-1', operationId: 'wl-accept-op-1');
    expect(accept, isNull);
    final decline = await queue.declineOffer('wl-2', operationId: 'wl-decline-op-1');
    expect(decline, isNull);
    final screening = await queue.screen(
      enquiryId: 'enq-1',
      childName: 'Ayesha Khan',
      childDob: '2016-01-01',
      guardianPhone: '+923001234501',
      operationId: 'screen-op-1',
    );
    expect(screening, isNull);

    expect(queue.pendingCount, 5);
    expect(
      queue.pendingRules.map((action) => action.operationId),
      ['doc-op-1', 'wl-op-1', 'wl-accept-op-1', 'wl-decline-op-1', 'screen-op-1'],
    );
    expect(repo.documentCreates, 0);
    expect(repo.waitlistCreates, 0);
    expect(repo.screenCreates, 0);

    final decoded = AdmissionQueuedRuleAction.fromJson(
      Map<String, Object?>.from(jsonDecode(jsonEncode(queue.pendingRules.first.toJson())) as Map),
    );
    expect(decoded.kind, AdmissionQueuedActionKind.confirmDocument);
    expect(decoded.operationId, 'doc-op-1');
    expect(decoded.ocrFields, hasLength(2));
    expect(decoded.checked, isTrue);

    // A new queue over the same stores keeps each queued action and its id.
    final restarted = AdmissionsQueue(repository: repo, store: store, rulesStore: outbox);
    expect(restarted.pendingCount, 5);

    repo.offline = false;
    final flush = await restarted.flush();
    expect(flush.sent, 5);
    expect(flush.pending, 0);
    expect(flush.lastError, isNull);
    expect(restarted.pendingRules, isEmpty);

    expect(repo.documentOps, ['doc-op-1', 'doc-op-1']);
    expect(repo.waitlistOps, ['wl-op-1', 'wl-op-1']);
    expect(repo.screenOps, ['screen-op-1', 'screen-op-1']);
    expect(repo.acceptedEntryIds, ['wl-1', 'wl-1']);
    expect(repo.declinedEntryIds, ['wl-2', 'wl-2']);
    expect(repo.documentCreates, 1);
    expect(repo.waitlistCreates, 1);
    expect(repo.screenCreates, 1);

    // A second flush sends nothing; replaying the same ids creates nothing new.
    final again = await restarted.flush();
    expect(again.sent, 0);
    expect(again.pending, 0);
    final replay = await repo.confirmDocument(
      'enq-1',
      kind: 'b_form',
      fileName: 'b_form.jpg',
      fileHash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      ocrFields: const [],
      checked: true,
      operationId: 'doc-op-1',
    );
    expect(replay.id, 'doc-1');
    expect(repo.documentCreates, 1);
  });

  testWidgets('offline screening queues with its operation id and replays once', (tester) async {
    final repo = FakeRulesQueueRepository()..offline = true;
    final queue = AdmissionsQueue(
      repository: repo,
      store: MemoryAdmissionsQueueStore(),
      rulesStore: MemoryAdmissionsRuleOutboxStore(),
    );
    await tester.pumpWidget(_host(AdmissionRulesPanel(
      repository: repo,
      enquiries: [_enquiry()],
      canWrite: true,
      queue: queue,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-rules-section-3')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('admission-screen-run')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-screen-run')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-screen-run')));
    await tester.pumpAndSettle();

    expect(queue.pendingCount, 1);
    final queued = queue.pendingRules.single;
    expect(queued.kind, AdmissionQueuedActionKind.screen);
    expect(queued.operationId, isNotEmpty);
    expect(repo.screenOps, [queued.operationId, queued.operationId]);
    expect(find.byKey(const ValueKey('admission-rules-status')), findsOneWidget);
    expect(find.byKey(const ValueKey('admission-rules-error')), findsNothing);

    repo.offline = false;
    final flush = await queue.flush();
    expect(flush.sent, 1);
    expect(flush.pending, 0);
    expect(repo.screenOps, [queued.operationId, queued.operationId, queued.operationId]);
    expect(repo.screenCreates, 1);
  });

  testWidgets('repeated offline document taps keep one operation id and one queued action', (tester) async {
    final repo = FakeRulesQueueRepository()..offline = true;
    final queue = AdmissionsQueue(
      repository: repo,
      store: MemoryAdmissionsQueueStore(),
      rulesStore: MemoryAdmissionsRuleOutboxStore(),
    );
    await tester.pumpWidget(_host(AdmissionRulesPanel(
      repository: repo,
      enquiries: [_enquiry()],
      canWrite: true,
      queue: queue,
    )));
    await tester.pumpAndSettle();
    await _fillDocumentForm(tester);
    await tester.tap(find.byKey(const ValueKey('admission-doc-save')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('admission-doc-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-doc-save')));
    await tester.pumpAndSettle();

    expect(queue.pendingCount, 1);
    final queued = queue.pendingRules.single;
    expect(queued.kind, AdmissionQueuedActionKind.confirmDocument);
    expect(queued.operationId, isNotEmpty);
    expect(repo.documentOps, [queued.operationId, queued.operationId]);
    expect(repo.documentCreates, 0);

    repo.offline = false;
    final flush = await queue.flush();
    expect(flush.sent, 1);
    expect(flush.pending, 0);
    expect(repo.documentOps, [queued.operationId, queued.operationId, queued.operationId]);
    expect(repo.documentCreates, 1);
  });

  testWidgets('repeated offline waitlist taps keep one operation id and one queued action', (tester) async {
    final repo = FakeRulesQueueRepository()..offline = true;
    final queue = AdmissionsQueue(
      repository: repo,
      store: MemoryAdmissionsQueueStore(),
      rulesStore: MemoryAdmissionsRuleOutboxStore(),
    );
    await tester.pumpWidget(_host(AdmissionRulesPanel(
      repository: repo,
      enquiries: [_enquiry()],
      canWrite: true,
      queue: queue,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-rules-section-2')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('admission-waitlist-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-waitlist-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-waitlist-add')));
    await tester.pumpAndSettle();

    expect(queue.pendingCount, 1);
    final add = queue.pendingRules.single;
    expect(add.kind, AdmissionQueuedActionKind.waitlistAdd);
    expect(repo.waitlistOps, [add.operationId, add.operationId]);

    repo.seatRows = [
      AdmissionSeatSummary(
        classLabel: 'Grade 1',
        capacity: 1,
        occupied: 0,
        available: 1,
        waitlist: [
          AdmissionWaitlistEntry(
            id: 'wl-9',
            enquiryId: 'enq-1',
            reference: 'ADM-0001',
            childName: 'Ayesha Khan',
            classLabel: 'Grade 1',
            status: 'offered',
            offeredAt: DateTime.utc(2026, 4, 10),
            expiresAt: DateTime.utc(2026, 4, 11),
          ),
        ],
      ),
    ];
    await tester.tap(find.byKey(const ValueKey('admission-rules-refresh')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('admission-offer-accept-wl-9')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-offer-accept-wl-9')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-offer-accept-wl-9')));
    await tester.pumpAndSettle();

    expect(queue.pendingCount, 2);
    final accept = queue.pendingRules.last;
    expect(accept.kind, AdmissionQueuedActionKind.waitlistAccept);
    expect(accept.entryId, 'wl-9');
    expect(repo.acceptedEntryIds, ['wl-9', 'wl-9']);

    repo.offline = false;
    final flush = await queue.flush();
    expect(flush.sent, 2);
    expect(flush.pending, 0);
    expect(repo.waitlistOps, [add.operationId, add.operationId, add.operationId]);
    expect(repo.acceptedEntryIds, ['wl-9', 'wl-9', 'wl-9']);
    expect(repo.waitlistCreates, 1);
  });

  test('queue deduplicates repeated offline actions without an operation id', () async {
    final repo = FakeRulesQueueRepository()..offline = true;
    final queue = AdmissionsQueue(
      repository: repo,
      store: MemoryAdmissionsQueueStore(),
      rulesStore: MemoryAdmissionsRuleOutboxStore(),
    );
    await queue.confirmDocument(
      'enq-1',
      kind: 'b_form',
      fileName: 'b_form.jpg',
      fileHash: 'hash-1',
      ocrFields: const [],
      checked: true,
    );
    await queue.confirmDocument(
      'enq-1',
      kind: 'b_form',
      fileName: 'b_form.jpg',
      fileHash: 'hash-1',
      ocrFields: const [],
      checked: true,
    );
    await queue.acceptOffer('wl-9');
    await queue.acceptOffer('wl-9');
    await queue.screen(enquiryId: 'enq-1', childName: 'Ayesha Khan');
    await queue.screen(enquiryId: 'enq-1', childName: 'Ayesha Khan');

    expect(queue.pendingCount, 3);
    final rules = queue.pendingRules;
    expect(rules[0].operationId, repo.documentOps.first);
    expect(rules[1].operationId, isNotEmpty);
    expect(rules[2].operationId, repo.screenOps.first);
  });

  test('workspace_meta rule outbox store keeps actions and operation ids', () {
    final meta = _FakeWorkspaceMeta();
    final store = WorkspaceAdmissionsRuleOutboxStore(
      execute: meta.execute,
      select: meta.select,
      clock: () => DateTime.utc(2026, 12, 18),
    );
    store.write(const [
      AdmissionQueuedRuleAction(
        kind: AdmissionQueuedActionKind.confirmDocument,
        operationId: 'doc-op-1',
        enquiryId: 'enq-1',
        documentKind: 'b_form',
        fileName: 'b_form.jpg',
        fileHash: 'hash-1',
        ocrFields: [
          AdmissionOcrField(field: 'childName', value: 'Ayesha Khan', confidence: 82, confirmed: true),
        ],
        checked: true,
      ),
    ]);
    expect(meta.values.containsKey(WorkspaceAdmissionsRuleOutboxStore.key), isTrue);
    final reloaded = WorkspaceAdmissionsRuleOutboxStore(execute: meta.execute, select: meta.select).read();
    expect(reloaded, hasLength(1));
    expect(reloaded.single.operationId, 'doc-op-1');
    expect(reloaded.single.kind, AdmissionQueuedActionKind.confirmDocument);
    expect(reloaded.single.ocrFields.single.field, 'childName');
    expect(reloaded.single.ocrFields.single.confirmed, isTrue);
  });

  test('flush sends rule actions after a refused enquiry draft keeps its place', () async {
    final repo = FakeRulesQueueRepository()..offline = true;
    final queue = AdmissionsQueue(
      repository: repo,
      store: MemoryAdmissionsQueueStore(),
      rulesStore: MemoryAdmissionsRuleOutboxStore(),
      idGenerator: () => 'enq-op-1',
    );
    const draft = AdmissionEnquiryDraft(
      childName: 'Offline Child',
      guardianName: 'Guardian',
      guardianPhone: '+923001112223',
      source: AdmissionSource.walkIn,
      classLabel: 'Grade 4',
    );
    expect((await queue.submit(draft)).queued, isTrue);
    await queue.confirmDocument(
      'enq-1',
      kind: 'b_form',
      fileName: 'b_form.jpg',
      fileHash: 'hash-1',
      ocrFields: const [
        AdmissionOcrField(field: 'childName', value: 'Ayesha Khan', confidence: 82, confirmed: true),
      ],
      checked: true,
      operationId: 'doc-op-1',
    );
    await queue.addToWaitlist('enq-1', operationId: 'wl-op-1');
    await queue.screen(enquiryId: 'enq-1', childName: 'Ayesha Khan', operationId: 'screen-op-1');

    repo.offline = false;
    repo.refuseEnquiry = true;
    repo.callOrder.clear();
    final flush = await queue.flush();

    expect(flush.sent, 3);
    expect(flush.pending, 1);
    expect(flush.lastError, isNotNull);
    expect(queue.pending.single.operationId, 'enq-op-1');
    expect(queue.pendingRules, isEmpty);
    expect(repo.enquiryDrafts, isEmpty);
    expect(repo.callOrder, [
      'enquiry:enq-op-1',
      'doc:doc-op-1',
      'waitlist:wl-op-1',
      'screen:screen-op-1',
    ]);
    expect(repo.documentCreates, 1);
    expect(repo.waitlistCreates, 1);
    expect(repo.screenCreates, 1);
  });

  test('flush sends rule actions after an offline enquiry draft keeps its place', () async {
    final repo = FakeRulesQueueRepository()..offline = true;
    final queue = AdmissionsQueue(
      repository: repo,
      store: MemoryAdmissionsQueueStore(),
      rulesStore: MemoryAdmissionsRuleOutboxStore(),
      idGenerator: () => 'enq-op-2',
    );
    const draft = AdmissionEnquiryDraft(
      childName: 'Offline Child',
      guardianName: 'Guardian',
      guardianPhone: '+923001112223',
      source: AdmissionSource.walkIn,
      classLabel: 'Grade 4',
    );
    expect((await queue.submit(draft)).queued, isTrue);
    await queue.screen(enquiryId: 'enq-1', childName: 'Ayesha Khan', operationId: 'screen-op-2');

    repo.offline = false;
    repo.offlineEnquiry = true;
    repo.callOrder.clear();
    final flush = await queue.flush();

    expect(flush.sent, 1);
    expect(flush.pending, 1);
    expect(flush.lastError, isNotNull);
    expect(queue.pending.single.operationId, 'enq-op-2');
    expect(queue.pendingRules, isEmpty);
    expect(repo.callOrder, ['enquiry:enq-op-2', 'screen:screen-op-2']);
    expect(repo.screenCreates, 1);
  });
}
