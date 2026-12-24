import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campuscore_app/features/admissions/admission_pack_screen.dart';
import 'package:campuscore_app/features/admissions/admissions_models.dart';
import 'package:campuscore_app/features/admissions/admissions_repository.dart';
import 'dart:io';

import 'package:campuscore_app/features/admissions/admissions_screen.dart';
import 'package:campuscore_app/features/admissions/contact_actions.dart';
import 'package:campuscore_app/features/admissions/quote_panel.dart';
import 'package:campuscore_app/features/fees/print/receipt_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_printer.dart';
import 'package:campuscore_app/shell/permissions.dart';
import 'package:qr_flutter/qr_flutter.dart';

AdmissionEnquiry _enquiry({
  String id = 'enq-1',
  String reference = 'ADM-0001',
  String childName = 'Sara Khan',
  String phone = '+923001234567',
  AdmissionStage stage = AdmissionStage.enquiry,
  String familyId = 'fam-1',
}) =>
    AdmissionEnquiry(
      id: id,
      reference: reference,
      childName: childName,
      guardianName: 'Guardian Khan',
      guardianPhone: phone,
      source: AdmissionSource.walkIn,
      ownerUserId: 'desk-1',
      classLabel: 'Grade 7',
      academicYear: '2026-2027',
      stage: stage,
      familyId: familyId,
      createdBy: 'desk-1',
      createdAt: DateTime.utc(2026, 4, 10),
      updatedAt: DateTime.utc(2026, 4, 10),
    );

AdmissionQuote _quote({String classLabel = 'Grade 7'}) => AdmissionQuote(
      classLabel: classLabel,
      currency: 'PKR',
      lines: const [AdmissionQuoteLine(name: 'Tuition', frequency: 'monthly', amountMinor: 500000)],
      monthlyMinor: 500000,
      oneTimeMinor: 100000,
      discountPercent: 35,
      discountMinor: 175000,
      payableMonthlyMinor: 325000,
      payableOneTimeMinor: 100000,
      whatsAppText: 'Admission quote for $classLabel: monthly PKR 3250.00 after 35% discount.',
      generatedAt: DateTime.utc(2026, 4, 10),
    );

AdmissionPack _pack() => const AdmissionPack(
      enquiryId: 'enq-1',
      reference: 'ADM-0001',
      childName: 'Sara Khan',
      guardianName: 'Guardian Khan',
      classLabel: 'Grade 7',
      formPriceMinor: 50000,
      currency: 'PKR',
      books: [AdmissionPackItem(name: 'Maths book', quantity: 1)],
      uniforms: [AdmissionPackItem(name: 'Uniform set', quantity: 2)],
      documentsChecklist: ['Birth certificate', 'B-form'],
      declaration: 'I confirm the information is correct.',
      orderText: 'Admission order ADM-0001 for Grade 7',
      returnToken: 'abc123',
      trackingPayload: 'campuscore://admissions/return/abc123',
    );

class FakeAdmissionsRepository implements AdmissionsRepository {
  List<AdmissionEnquiry> enquiries = [];
  List<AdmissionFamilyMatch> matches = [];
  List<AdmissionMeritRow> meritRows = [];
  List<AdmissionStageEvent> history = [];
  List<AdmissionScoreEntry> scores = [];

  AdmissionsRepositoryException? listError;
  bool createOffline = false;
  bool createDuplicate = false;
  bool quoteOffline = false;
  bool packError = false;
  int createCalls = 0;
  final List<AdmissionEnquiryDraft> drafts = [];
  final Map<String, AdmissionEnquiry> _byOperation = {};
  String? changedToStage;
  String? changedReason;
  List<AdmissionReminder> reminderRows = [];
  DateTime? lastFollowUpAt;
  String? lastFollowUpNote;
  int followUpCalls = 0;
  int convertCalls = 0;
  final List<Uri> launchedUris = [];

  @override
  Future<List<AdmissionEnquiry>> listEnquiries({String query = ''}) async {
    final error = listError;
    if (error != null) throw error;
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return List.of(enquiries);
    return enquiries
        .where((e) =>
            e.childName.toLowerCase().contains(needle) ||
            e.reference.toLowerCase().contains(needle) ||
            e.guardianPhone.contains(needle))
        .toList();
  }

  @override
  Future<AdmissionEnquiry> createEnquiry(AdmissionEnquiryDraft draft) async {
    if (createOffline) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    if (createDuplicate && draft.familyId.isEmpty) {
      throw const AdmissionsRepositoryException(
        'duplicate_phone',
        'guardian phone already used',
        existingReferences: ['ADM-0001'],
      );
    }
    final op = draft.operationId;
    if (op.isNotEmpty && _byOperation.containsKey(op)) return _byOperation[op]!;
    createCalls++;
    drafts.add(draft);
    final created = _enquiry(
      id: 'enq-${enquiries.length + 1}',
      reference: 'ADM-000${enquiries.length + 1}',
      childName: draft.childName,
      phone: draft.guardianPhone,
      familyId: draft.familyId.isEmpty ? 'fam-new' : draft.familyId,
    );
    enquiries = [...enquiries, created];
    _byOperation[op] = created;
    return created;
  }

  @override
  Future<AdmissionEnquiry> changeStage(String enquiryId, {required AdmissionStage toStage, required String reason}) async {
    changedToStage = toStage.wire;
    changedReason = reason;
    final index = enquiries.indexWhere((e) => e.id == enquiryId);
    final current = index >= 0 ? enquiries[index] : _enquiry();
    final updated = AdmissionEnquiry(
      id: current.id,
      reference: current.reference,
      childName: current.childName,
      guardianName: current.guardianName,
      guardianPhone: current.guardianPhone,
      source: current.source,
      ownerUserId: current.ownerUserId,
      classLabel: current.classLabel,
      stage: toStage,
      familyId: current.familyId,
      createdBy: current.createdBy,
      createdAt: current.createdAt,
      updatedAt: current.updatedAt,
    );
    history = [
      AdmissionStageEvent(
        id: 'evt-1',
        enquiryId: enquiryId,
        fromStage: current.stage.wire,
        toStage: toStage.wire,
        reason: reason,
        actorUserId: 'officer-1',
        occurredAt: DateTime.utc(2026, 4, 10, 12),
      ),
      ...history,
    ];
    if (index >= 0) enquiries = [...enquiries]..[index] = updated;
    return updated;
  }

  @override
  Future<AdmissionEnquiry> setFollowUp(String enquiryId, {DateTime? followUpAt, String note = ''}) async {
    followUpCalls++;
    lastFollowUpAt = followUpAt;
    lastFollowUpNote = note;
    final index = enquiries.indexWhere((e) => e.id == enquiryId);
    final current = index >= 0 ? enquiries[index] : _enquiry();
    final updated = AdmissionEnquiry(
      id: current.id,
      reference: current.reference,
      childName: current.childName,
      guardianName: current.guardianName,
      guardianPhone: current.guardianPhone,
      source: current.source,
      ownerUserId: current.ownerUserId,
      classLabel: current.classLabel,
      stage: current.stage,
      familyId: current.familyId,
      followUpAt: followUpAt,
      followUpNote: note,
      createdBy: current.createdBy,
      createdAt: current.createdAt,
      updatedAt: current.updatedAt,
    );
    if (index >= 0) enquiries = [...enquiries]..[index] = updated;
    return updated;
  }

  @override
  Future<AdmissionEnquiry> convertToAdmission(String enquiryId, {String reason = ''}) async {
    convertCalls++;
    return changeStage(enquiryId, toStage: AdmissionStage.admission, reason: reason.isEmpty ? 'converted from result' : reason);
  }

  @override
  Future<List<AdmissionReminder>> reminders() async => reminderRows;

  @override
  Future<List<AdmissionStageEvent>> stageHistory(String enquiryId) async => history;

  @override
  Future<List<AdmissionScoreEntry>> listScores(String enquiryId) async => scores;

  @override
  Future<AdmissionScoreEntry> addScore(String enquiryId, {required String kind, required int scoreX100, String deviceId = '', String operationId = ''}) async {
    final entry = AdmissionScoreEntry(
      id: 'score-1',
      enquiryId: enquiryId,
      kind: kind,
      scoreX100: scoreX100,
      deviceId: deviceId,
      enteredBy: 'officer-1',
      operationId: operationId,
      enteredAt: DateTime.utc(2026, 4, 10, 13),
    );
    scores = [...scores, entry];
    return entry;
  }

  @override
  Future<List<AdmissionMeritRow>> merit() async => meritRows;

  @override
  Future<List<AdmissionFamilyMatch>> familyMatches({String phone = '', String cnic = '', String address = ''}) async => matches;

  @override
  Future<AdmissionFamily?> getFamily(String familyId) async => null;

  @override
  Future<AdmissionQuote> quote({required String classLabel, required bool sibling, required int scholarshipPercent}) async {
    if (quoteOffline) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    return _quote(classLabel: classLabel);
  }

  @override
  Future<AdmissionPack> admissionPack({String classLabel = '', String enquiryId = ''}) async {
    if (packError) {
      throw const AdmissionsRepositoryException('offline', 'No connection');
    }
    return _pack();
  }

  @override
  Future<AdmissionPackConfig> savePackConfig(AdmissionPackConfig config) async => config;
}

Widget _host(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      theme: CampusCoreTheme.light(),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

Future<void> _fillFormToReview(WidgetTester tester) async {
  await tester.enterText(find.byKey(const ValueKey('admissions-child-name')), 'Ali Raza');
  await tester.enterText(find.byKey(const ValueKey('admissions-class')), 'Grade 7');
  await tester.tap(find.byKey(const ValueKey('admissions-next')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('admissions-guardian-name')), 'Raza Ahmed');
  await tester.enterText(find.byKey(const ValueKey('admissions-phone')), '+923001112223');
  await tester.tap(find.byKey(const ValueKey('admissions-next')));
  await tester.pumpAndSettle();
}

void main() {
  test('offline enquiry is queued with a stable operation id and replays once', () async {
    final repository = FakeAdmissionsRepository()..createOffline = true;
    final store = MemoryAdmissionsQueueStore();
    final queue = AdmissionsQueue(
      repository: repository,
      store: store,
      idGenerator: () => 'op-fixed-1',
    );
    final draft = const AdmissionEnquiryDraft(
      childName: 'Offline Child',
      guardianName: 'Guardian',
      guardianPhone: '+923001112223',
      source: AdmissionSource.walkIn,
      classLabel: 'Grade 4',
    );
    final queued = await queue.submit(draft);
    expect(queued.queued, isTrue);
    expect(queue.pending, hasLength(1));
    expect(queue.pending.first.operationId, 'op-fixed-1');
    expect(repository.createCalls, 0);

    repository.createOffline = false;
    final first = await queue.flush();
    expect(first.sent, 1);
    expect(first.pending, 0);
    expect(repository.createCalls, 1);
    expect(repository.drafts.single.operationId, 'op-fixed-1');

    // A second flush has nothing to send; a replay of the same operation id
    // would also return the original row rather than a second enquiry.
    final second = await queue.flush();
    expect(second.sent, 0);
    expect(repository.createCalls, 1);
    final replay = await repository.createEnquiry(draft.copyWith(operationId: 'op-fixed-1'));
    expect(replay.reference, 'ADM-0001');
    expect(repository.createCalls, 1);
  });

  testWidgets('offline capture in the form shows the waiting banner and sends on retry', (tester) async {
    final repository = FakeAdmissionsRepository()..createOffline = true;
    final queue = AdmissionsQueue(
      repository: repository,
      store: MemoryAdmissionsQueueStore(),
      idGenerator: () => 'op-widget-1',
    );
    await tester.pumpWidget(_host(AdmissionsScreen(
      repository: repository,
      queue: queue,
      canWrite: true,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-new-enquiry')));
    await tester.pumpAndSettle();
    await _fillFormToReview(tester);
    await tester.tap(find.byKey(const ValueKey('admissions-submit')));
    await tester.pumpAndSettle();

    expect(find.text('Saved on this device. It will send when the connection returns.'), findsOneWidget);
    expect(find.byKey(const ValueKey('admissions-pending-count')), findsOneWidget);
    expect(queue.pending, hasLength(1));
    expect(queue.pending.first.operationId, 'op-widget-1');

    repository.createOffline = false;
    await tester.tap(find.byKey(const ValueKey('admissions-send-waiting')));
    await tester.pumpAndSettle();
    expect(queue.pending, isEmpty);
    expect(repository.createCalls, 1);
    expect(find.byKey(const ValueKey('admissions-enquiry-card-ADM-0001')), findsOneWidget);
  });

  testWidgets('duplicate phone is flagged and linking the matching family saves the sibling', (tester) async {
    final repository = FakeAdmissionsRepository()
      ..createDuplicate = true
      ..matches = [
        const AdmissionFamilyMatch(
          family: AdmissionFamily(id: 'fam-1', name: 'Existing Family', phoneE164: '+923001112223'),
          reasons: ['phone'],
          score: 1,
        ),
      ];
    await tester.pumpWidget(_host(AdmissionsScreen(repository: repository, canWrite: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-new-enquiry')));
    await tester.pumpAndSettle();
    await _fillFormToReview(tester);

    expect(find.byKey(const ValueKey('admissions-family-match-fam-1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admissions-submit')));
    await tester.pumpAndSettle();
    expect(find.text('This phone is already used by an enquiry'), findsOneWidget);
    expect(find.text('ADM-0001'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('admissions-link-family-fam-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-submit')));
    await tester.pumpAndSettle();
    expect(repository.drafts, hasLength(1));
    expect(repository.drafts.single.familyId, 'fam-1');
    expect(find.byKey(const ValueKey('admissions-enquiry-card-ADM-0001')), findsOneWidget);
  });

  testWidgets('quote is cached and still readable when offline', (tester) async {
    final repository = FakeAdmissionsRepository();
    final cache = AdmissionsQuoteCache();
    await tester.pumpWidget(_host(Scaffold(
      body: AdmissionsQuotePanel(repository: repository, initialClass: 'Grade 7', cache: cache),
    )));
    await tester.tap(find.byKey(const ValueKey('admissions-quote-get')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admissions-quote-text')), findsOneWidget);
    expect(find.textContaining('monthly PKR 3250.00 after 35% discount'), findsOneWidget);

    repository.quoteOffline = true;
    await tester.pumpWidget(_host(
      Scaffold(
        body: AdmissionsQuotePanel(
          key: const ValueKey('offline-panel'),
          repository: repository,
          initialClass: 'Grade 7',
          cache: cache,
        ),
      ),
      locale: const Locale('ur'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-quote-get')));
    await tester.pumpAndSettle();
    expect(find.text('آف لائن۔ اس کلاس کا آخری تخمینہ دکھایا جا رہا ہے۔'), findsOneWidget);
    expect(find.byKey(const ValueKey('admissions-quote-text')), findsOneWidget);
    expect(find.textContaining('monthly PKR 3250.00'), findsOneWidget);
  });

  testWidgets('admission pack preview shows photo box, price, lists, checklist and declaration', (tester) async {
    final repository = FakeAdmissionsRepository();
    await tester.pumpWidget(_host(AdmissionPackScreen(
      repository: repository,
      classLabel: 'Grade 7',
      enquiryId: 'enq-1',
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admissions-pack-photo-box')), findsOneWidget);
    expect(find.text('PKR 500.00'), findsOneWidget);
    expect(find.text('Maths book'), findsOneWidget);
    expect(find.text('× 2'), findsOneWidget);
    expect(find.text('Birth certificate'), findsOneWidget);
    expect(find.text('I confirm the information is correct.'), findsOneWidget);
    expect(find.text('Admission order ADM-0001 for Grade 7'), findsOneWidget);

    repository.packError = true;
    await tester.pumpWidget(_host(AdmissionPackScreen(
      key: const ValueKey('pack-2'),
      repository: repository,
      classLabel: 'Grade 7',
    )));
    await tester.pumpAndSettle();
    expect(find.text('Admissions did not load'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('Urdu locale uses RTL and localized titles; read-only hides write actions', (tester) async {
    final repository = FakeAdmissionsRepository();
    await tester.pumpWidget(_host(
      AdmissionsScreen(repository: repository, canWrite: false),
      locale: const Locale('ur'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('داخلے'), findsAtLeastNWidgets(1));
    expect(find.text('صرف پڑھنے کی اجازت'), findsOneWidget);
    expect(find.byKey(const ValueKey('admissions-new-enquiry')), findsNothing);
    final direction = Directionality.of(tester.element(find.text('داخلے').first));
    expect(direction, TextDirection.rtl);
  });

  testWidgets('error state retries to the empty inbox', (tester) async {
    final repository = FakeAdmissionsRepository()
      ..listError = const AdmissionsRepositoryException('offline', 'No connection');
    await tester.pumpWidget(_host(AdmissionsScreen(repository: repository, canWrite: true)));
    await tester.pumpAndSettle();
    expect(find.text('Admissions did not load'), findsOneWidget);
    repository.listError = null;
    await tester.tap(find.byKey(const ValueKey('admissions-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admissions-empty')), findsOneWidget);
  });

  testWidgets('pipeline shows stage counts and changing stage requires a reason', (tester) async {
    final repository = FakeAdmissionsRepository()..enquiries = [_enquiry()];
    await tester.pumpWidget(_host(AdmissionsScreen(repository: repository, canWrite: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-tab-pipeline')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(const ValueKey('admissions-stage-count-enquiry')),
        matching: find.byType(Text),
      )).data,
      '1',
    );
    await tester.tap(find.byKey(const ValueKey('admissions-board-card-ADM-0001')));
    await tester.pumpAndSettle();
    expect(find.text('Stage history'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('admissions-stage-change')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-stage-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('Add a reason before changing the stage.'), findsOneWidget);
    expect(repository.changedToStage, isNull);

    await tester.enterText(find.byKey(const ValueKey('admissions-stage-reason')), 'test booked');
    await tester.tap(find.byKey(const ValueKey('admissions-stage-confirm')));
    await tester.pumpAndSettle();
    expect(repository.changedToStage, 'test');
    expect(repository.changedReason, 'test booked');
    expect(find.text('test booked · officer-1 · '), findsNothing); // time follows actor
    expect(find.textContaining('test booked · officer-1'), findsOneWidget);
  });

  testWidgets('merit list shows ranked rows with deterministic totals', (tester) async {
    final repository = FakeAdmissionsRepository()
      ..enquiries = [_enquiry()]
      ..meritRows = const [
        AdmissionMeritRow(
          enquiryId: 'enq-1',
          reference: 'ADM-0001',
          childName: 'Sara Khan',
          classLabel: 'Grade 7',
          testAvgX100: 8500,
          interviewAvgX100: 0,
          totalX100: 8500,
          entries: 2,
        ),
      ];
    await tester.pumpWidget(_host(AdmissionsScreen(repository: repository, canWrite: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-tab-merit')));
    await tester.pumpAndSettle();
    expect(find.text('Sara Khan'), findsOneWidget);
    expect(find.text('85.00'), findsOneWidget);
  });

  test('shell permission holders match the admissions roles', () {
    expect(permissionsForRoles({TenantRole.teacher}).allows(ShellPermission.admissionsRead), isFalse);
    expect(permissionsForRoles({TenantRole.admissionsOfficer}).allows(ShellPermission.admissionsRead), isTrue);
    expect(permissionsForRoles({TenantRole.admissionsOfficer}).allows(ShellPermission.admissionsWrite), isTrue);
    expect(permissionsForRoles({TenantRole.auditor}).allows(ShellPermission.admissionsRead), isTrue);
    expect(permissionsForRoles({TenantRole.auditor}).allows(ShellPermission.admissionsWrite), isFalse);
    expect(permissionsForRoles({TenantRole.frontDesk}).allows(ShellPermission.admissionsWrite), isTrue);
  });

  testWidgets('admission pack shows the return-tracking QR, tenant brand letterhead and prints a branded PDF', (tester) async {
    final repository = FakeAdmissionsRepository();
    final spooler = _RecordingSpooler();
    final service = ReceiptPrintService(spooler: spooler, pixelRatio: 0.25);
    const tenant = TenantIdentity(
      name: 'Al Noor Public School',
      nameUr: 'النور پبلک سکول',
      branchName: 'Main Campus',
      addressLines: ['12 Mall Road, Lahore'],
      phone: '+92421112233',
    );
    await tester.pumpWidget(_host(
      AdmissionPackScreen(
        repository: repository,
        classLabel: 'Grade 7',
        enquiryId: 'enq-1',
        printService: service,
        tenant: tenant,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('admissions-pack-brand')), findsOneWidget);
    expect(find.text('Al Noor Public School'), findsOneWidget);
    expect(find.text('12 Mall Road, Lahore'), findsOneWidget);
    final qr = tester.widget<QrImageView>(find.byKey(const ValueKey('admissions-pack-qr')));
    expect(qr.semanticsLabel, contains('campuscore://admissions/return/abc123'));
    expect(qr.semanticsLabel, isNot(contains('+92')));

    await tester.tap(find.byKey(const ValueKey('admissions-pack-print')));
    final packStatus = find.byKey(const ValueKey('admissions-pack-print-status'));
    for (var i = 0; i < 60 && (spooler.bytes.isEmpty || packStatus.evaluate().isEmpty); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(spooler.fileNames.single, 'admission_pack.pdf');
    final packPdf = String.fromCharCodes(spooler.bytes.single);
    expect(packPdf, startsWith('%PDF-'));
    expect(packPdf, contains('(Admission pack)'));
    expect(find.byKey(const ValueKey('admissions-pack-print-status')), findsOneWidget);
  });

  testWidgets('Urdu quote preview is RTL, shares on WhatsApp and prints an Urdu PDF', (tester) async {
    final repository = FakeAdmissionsRepository();
    final spooler = _RecordingSpooler();
    final service = ReceiptPrintService(spooler: spooler, pixelRatio: 0.25);
    final contact = AdmissionsContactActions(launcher: (uri) async => repository.launchedUris.add(uri));
    const tenant = TenantIdentity(name: 'Al Noor Public School', nameUr: 'النور پبلک سکول');
    await tester.pumpWidget(_host(Scaffold(
      body: AdmissionsQuotePanel(
        repository: repository,
        initialClass: 'Grade 7',
        printService: service,
        contactActions: contact,
        tenant: tenant,
        phone: '+923001234567',
        childName: 'Sara Khan',
        reference: 'ADM-0001',
      ),
    )));
    await tester.tap(find.byKey(const ValueKey('admissions-quote-get')));
    await tester.pumpAndSettle();
    final preview = find.byKey(const ValueKey('admissions-urdu-quote-preview'));
    expect(preview, findsOneWidget);
    expect(Directionality.of(tester.element(preview)), TextDirection.rtl);
    expect(find.text('النور پبلک سکول'), findsOneWidget);
    expect(find.text('فیس کا تخمینہ'), findsOneWidget);
    expect(find.text('ماہانہ فیس'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('admissions-quote-whatsapp')));
    await tester.tap(find.byKey(const ValueKey('admissions-quote-whatsapp')));
    await tester.pumpAndSettle();
    expect(repository.launchedUris.single.toString(), startsWith('https://wa.me/923001234567'));

    await tester.ensureVisible(find.byKey(const ValueKey('admissions-quote-print')));
    await tester.tap(find.byKey(const ValueKey('admissions-quote-print')));
    final quoteStatus = find.byKey(const ValueKey('admissions-quote-print-status'));
    for (var i = 0; i < 60 && (spooler.bytes.isEmpty || quoteStatus.evaluate().isEmpty); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(spooler.fileNames.single, 'fee_quote.pdf');
    final quotePdf = String.fromCharCodes(spooler.bytes.single);
    expect(quotePdf, startsWith('%PDF-'));
    expect(quotePdf, contains('(Fee quote)'));
    expect(find.byKey(const ValueKey('admissions-quote-print-status')), findsOneWidget);
  });

  testWidgets('reminders, follow-up column, follow-up save and one-tap call/WhatsApp work', (tester) async {
    final repository = FakeAdmissionsRepository();
    final contact = AdmissionsContactActions(launcher: (uri) async => repository.launchedUris.add(uri));
    var updated = await repository.setFollowUp(
      'enq-1',
      followUpAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      note: 'Call parent after test',
    );
    repository.enquiries = [updated];
    repository.reminderRows = [
      AdmissionReminder(
        enquiryId: 'enq-1',
        reference: 'ADM-0001',
        childName: 'Sara Khan',
        classLabel: 'Grade 7',
        stage: AdmissionStage.enquiry,
        dueAt: DateTime.now().toUtc().subtract(const Duration(hours: 2)),
        overdue: true,
        reason: 'sla_due',
        message: 'enquiry overdue',
        followUpAt: updated.followUpAt,
        followUpNote: updated.followUpNote,
      ),
    ];
    await tester.pumpWidget(_host(AdmissionsScreen(
      repository: repository,
      canWrite: true,
      contactActions: contact,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admissions-reminders-summary')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admissions-tab-pipeline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admissions-column-follow-up')), findsOneWidget);
    expect(find.text('Call parent after test', findRichText: true), findsNothing);
    expect(find.byKey(const ValueKey('admissions-followup-card-ADM-0001')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('admissions-board-card-ADM-0001')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-followup-open')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('admissions-followup-note')), 'Bring fee slip');
    await tester.tap(find.byKey(const ValueKey('admissions-followup-save')));
    await tester.pumpAndSettle();
    expect(repository.lastFollowUpNote, 'Bring fee slip');
    expect(repository.lastFollowUpAt, isNotNull);
    expect(find.byKey(const ValueKey('admissions-followup-current')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('admissions-call')));
    await tester.pumpAndSettle();
    expect(repository.launchedUris.last.scheme, 'tel');
    expect(repository.launchedUris.last.path, '+923001234567');
    await tester.tap(find.byKey(const ValueKey('admissions-whatsapp')));
    await tester.pumpAndSettle();
    expect(repository.launchedUris.last.toString(), startsWith('https://wa.me/923001234567'));
    expect(repository.launchedUris.last.queryParameters['text'], contains('Sara Khan'));
  });

  testWidgets('drag and drop moves a card to the next stage only after a reason', (tester) async {
    final repository = FakeAdmissionsRepository()..enquiries = [_enquiry()];
    await tester.pumpWidget(_host(AdmissionsScreen(repository: repository, canWrite: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-tab-pipeline')));
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('admissions-board-card-ADM-0001'));
    final target = find.byKey(const ValueKey('admissions-drop-test'));
    final gesture = await tester.startGesture(tester.getCenter(card));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveTo(tester.getCenter(target));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admissions-stage-reason')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('admissions-stage-reason')), 'dragged to test');
    await tester.tap(find.byKey(const ValueKey('admissions-stage-confirm')));
    await tester.pumpAndSettle();
    expect(repository.changedToStage, 'test');
    expect(repository.changedReason, 'dragged to test');
  });

  testWidgets('convert to admission is offered on the result stage and updates the enquiry', (tester) async {
    final repository = FakeAdmissionsRepository()
      ..enquiries = [_enquiry(stage: AdmissionStage.result)];
    await tester.pumpWidget(_host(AdmissionsScreen(repository: repository, canWrite: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admissions-enquiry-card-ADM-0001')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admissions-convert')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admissions-convert')));
    await tester.pumpAndSettle();
    expect(repository.convertCalls, 1);
    expect(repository.changedToStage, 'admission');
    expect(find.text('Converted to admission'), findsOneWidget);
  });

}

class _RecordingSpooler implements ReceiptSpooler {
  final List<String> fileNames = [];
  final List<List<int>> bytes = [];

  @override
  Future<void> spool(String pdfPath, {String? printerName}) async {
    fileNames.add(pdfPath.split(Platform.pathSeparator).last);
    bytes.add(await File(pdfPath).readAsBytes());
  }
}
