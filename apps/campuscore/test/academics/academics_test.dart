import 'dart:async';
import 'dart:io';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:campuscore_app/features/academics/academics_models.dart';
import 'package:campuscore_app/features/academics/academics_repository.dart';
import 'package:campuscore_app/features/academics/academics_screen.dart';
import 'package:campuscore_app/features/academics/report_batch_screen.dart';
import 'package:campuscore_app/features/academics/report_card_preview_screen.dart';
import 'package:campuscore_app/features/academics/workspace_academics_outbox_store.dart';
import 'package:campuscore_app/features/fees/print/receipt_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_printer.dart';
import 'package:qr_flutter/qr_flutter.dart';

const _bands = <GradeBand>[
  GradeBand(grade: 'A+', minPercentX100: 9000, gpaX100: 400),
  GradeBand(grade: 'A', minPercentX100: 8000, gpaX100: 370),
  GradeBand(grade: 'B', minPercentX100: 7000, gpaX100: 330),
  GradeBand(grade: 'F', minPercentX100: 0, gpaX100: 0),
];

GradingView _gradingView() => GradingView(
      config: const GradingConfig(preset: 'punjab', scale: 'percentage', bands: _bands),
      presets: const <GradingPreset>[
        GradingPreset(code: 'punjab', label: 'Punjab Board', scale: 'percentage', bands: _bands),
        GradingPreset(code: 'federal', label: 'Federal Board', scale: 'percentage', bands: _bands),
        GradingPreset(code: 'custom', label: 'Custom scale', scale: 'percentage', bands: <GradeBand>[]),
      ],
    );

ReportCard _card(String id, {String template = 'en', String token = 'token-1'}) => ReportCard(
      id: id,
      operationId: 'report-op-1',
      term: 'Term 1',
      classLabel: 'Grade 9-A',
      template: template,
      studentId: 's-1',
      studentName: 'Sample Student',
      rollNumber: '1',
      subjects: const <SubjectResult>[
        SubjectResult(
          name: 'Maths', marksX100: 8500, maxMarksX100: 10000, percentageX100: 8500,
          grade: 'A', gpaX100: 370, status: 'present', reason: '', components: <ComponentResult>[],
        ),
        SubjectResult(
          name: 'Science', marksX100: 0, maxMarksX100: 0, percentageX100: 0,
          grade: '', gpaX100: 0, status: 'exempt', reason: 'Approved medical leave',
          components: <ComponentResult>[],
        ),
      ],
      totalMarksX100: 8500,
      maxMarksX100: 10000,
      percentageX100: 8500,
      grade: 'A',
      gpaX100: 370,
      rank: 1,
      attendancePresent: 18,
      attendanceTotal: 20,
      remarks: 'Good work',
      verificationToken: token,
      qrPayload: 'campuscore://academics/report-cards/verify/$token',
      issuedAt: DateTime.utc(2026, 12, 18),
      issuedBy: 'teacher-1',
    );

class FakeAcademicsSource implements AcademicsDataSource {
  bool offline = false;
  bool failReports = false;
  bool closeLoad = false;
  bool failDiary = false;
  int gradingCalls = 0;
  int diaryCalls = 0;
  int reportCalls = 0;
  int verifyCalls = 0;
  int readCalls = 0;
  final Map<String, DiaryEntry> diaryByOp = {};
  final Map<String, List<ReportCard>> reportsByOp = {};
  final List<ReportCard> cards = [];
  List<DiaryEntry> diary = [];
  List<HomeworkLoadWarning> warnings = [];
  List<DiaryReminder> reminders = [];
  GradingConfig config = const GradingConfig(preset: 'punjab', scale: 'percentage', bands: _bands);

  Future<T> _guard<T>(T Function() action) async {
    if (closeLoad) {
      await Completer<T>().future;
    }
    if (offline) {
      throw const AcademicsRepositoryException('offline', 'This device cannot reach the server.');
    }
    return action();
  }

  @override
  Future<GradingView> loadGrading() => _guard(() => GradingView(config: config, presets: _gradingView().presets));

  @override
  Future<GradingView> saveGrading(GradingConfig config, {required String operationId}) {
    return _guard(() {
      gradingCalls++;
      this.config = config;
      return GradingView(config: config, presets: _gradingView().presets);
    });
  }

  @override
  Future<GradePreview> previewGrade({required int percentageX100}) {
    return _guard(() {
      final band = gradeForBands(config.bands, percentageX100);
      return GradePreview(
        percentageX100: percentageX100,
        grade: band.grade,
        gpaX100: band.gpaX100,
        preset: config.preset,
        scale: config.scale,
      );
    });
  }

  @override
  Future<DiaryPage> loadDiary({String? classLabel}) =>
      _guard(() => DiaryPage(items: List<DiaryEntry>.from(diary), loadWarnings: List<HomeworkLoadWarning>.from(warnings)));

  @override
  Future<DiaryEntry> postDiary(DiaryEntryDraft draft) {
    return _guard(() {
      if (failDiary) {
        throw const AcademicsRepositoryException('refused', 'The diary post was refused.');
      }
      final existing = diaryByOp[draft.operationId];
      if (existing != null) return existing;
      diaryCalls++;
      final entry = DiaryEntry(
        id: 'diary-${diaryCalls}',
        classLabel: draft.classLabel,
        subject: draft.subject,
        title: draft.title,
        body: draft.body,
        dueDate: draft.dueDate,
        attachments: draft.attachments,
        voiceNoteRef: draft.voiceNoteRef,
        postedBy: 'teacher-1',
        postedAt: DateTime.utc(2026, 12, 18),
        operationId: draft.operationId,
      );
      diaryByOp[draft.operationId] = entry;
      diary.add(entry);
      return entry;
    });
  }

  @override
  Future<DiaryEntry> markDiaryRead(String entryId, {required String studentId, required String operationId}) {
    return _guard(() {
      final index = diary.indexWhere((entry) => entry.id == entryId);
      if (index < 0) {
        throw const AcademicsRepositoryException('not_found', 'Diary entry not found.');
      }
      final current = diary[index];
      if (current.reads.any((read) => read.studentId == studentId)) return current;
      final updated = DiaryEntry(
        id: current.id,
        classLabel: current.classLabel,
        subject: current.subject,
        title: current.title,
        body: current.body,
        dueDate: current.dueDate,
        attachments: current.attachments,
        voiceNoteRef: current.voiceNoteRef,
        postedBy: current.postedBy,
        postedAt: current.postedAt,
        operationId: current.operationId,
        reads: [...current.reads, DiaryRead(studentId: studentId, readAt: DateTime.utc(2026, 12, 18), readBy: 'teacher-1')],
      );
      readCalls++;
      diary = [...diary]..[index] = updated;
      return updated;
    });
  }

  @override
  Future<List<DiaryReminder>> loadDiaryReminders({String? date}) =>
      _guard(() => List<DiaryReminder>.from(reminders));

  @override
  Future<List<ReportCard>> listReportCards({String? classLabel, String? term}) {
    if (failReports) {
      return Future<List<ReportCard>>.error(
        const AcademicsRepositoryException(
          'offline',
          'This device cannot reach the server.',
        ),
      );
    }
    return _guard(() => List<ReportCard>.from(cards));
  }

  @override
  Future<List<ReportCard>> generateReportCards(ReportCardBatchInput input) {
    return _guard(() {
      final existing = reportsByOp[input.operationId];
      if (existing != null) return existing;
      reportCalls++;
      final generated = <ReportCard>[];
      for (final student in input.students) {
        final card = ReportCard(
          id: 'card-$reportCalls-${student.studentId}',
          operationId: input.operationId,
          term: input.term,
          classLabel: input.classLabel,
          template: input.template,
          studentId: student.studentId,
          studentName: student.studentName,
          rollNumber: student.rollNumber,
          subjects: const <SubjectResult>[],
          totalMarksX100: 8500,
          maxMarksX100: 10000,
          percentageX100: 8500,
          grade: 'A',
          gpaX100: 370,
          rank: 1,
          attendancePresent: student.attendancePresent,
          attendanceTotal: student.attendanceTotal,
          remarks: student.remarks,
          verificationToken: '',
          qrPayload: '',
          issuedAt: DateTime.utc(2026, 12, 18),
          issuedBy: 'teacher-1',
          status: 'draft',
          version: 1,
        );
        generated.add(card);
      }
      reportsByOp[input.operationId] = generated;
      cards.addAll(generated);
      return generated;
    });
  }

  @override
  Future<List<ReportCard>> actOnReportCard(String cardId, String action, {required String operationId}) {
    return _guard(() {
      final index = cards.indexWhere((card) => card.id == cardId);
      if (index < 0) {
        throw const AcademicsRepositoryException('not_found', 'Report card not found.');
      }
      final target = cards[index];
      const next = <String, String>{
        'submit': 'submitted',
        'moderate': 'moderated',
        'approve': 'approved',
        'publish': 'published',
      };
      final status = next[action];
      if (status == null) {
        throw const AcademicsRepositoryException('invalid_request', 'Unknown report card action.');
      }
      final updated = <ReportCard>[];
      for (final card in cards) {
        if (card.operationId != target.operationId) {
          updated.add(card);
          continue;
        }
        if (action == 'publish') {
          updated.add(ReportCard(
            id: card.id, operationId: card.operationId, term: card.term,
            classLabel: card.classLabel, template: card.template, studentId: card.studentId,
            studentName: card.studentName, rollNumber: card.rollNumber, subjects: card.subjects,
            totalMarksX100: card.totalMarksX100, maxMarksX100: card.maxMarksX100,
            percentageX100: card.percentageX100, grade: card.grade, gpaX100: card.gpaX100,
            rank: card.rank, attendancePresent: card.attendancePresent,
            attendanceTotal: card.attendanceTotal, remarks: card.remarks,
            verificationToken: 'token-pub-${card.id}',
            qrPayload: 'campuscore://academics/report-cards/verify/token-pub-${card.id}',
            issuedAt: card.issuedAt, issuedBy: card.issuedBy, status: status,
            version: card.version, reason: card.reason, revisionOf: card.revisionOf,
            verificationExpiresAt: DateTime.utc(2027, 12, 18),
          ));
        } else {
          updated.add(card.copyWith(status: status));
        }
      }
      cards
        ..clear()
        ..addAll(updated);
      return cards.where((card) => card.operationId == target.operationId).toList(growable: false);
    });
  }

  @override
  Future<ReportCard> reviseReportCard(String cardId, {required String operationId, required String reason, required StudentReportInput student, String? template}) {
    return _guard(() {
      if (reason.trim().isEmpty) {
        throw const AcademicsRepositoryException('invalid_request', 'A revision reason is required.');
      }
      final old = cards.firstWhere(
        (card) => card.id == cardId,
        orElse: () => throw const AcademicsRepositoryException('not_found', 'Report card not found.'),
      );
      final revised = ReportCard(
        id: 'card-rev-${cards.length + 1}', operationId: operationId, term: old.term,
        classLabel: old.classLabel, template: template == null || template.isEmpty ? old.template : template,
        studentId: old.studentId, studentName: old.studentName, rollNumber: old.rollNumber,
        subjects: old.subjects, totalMarksX100: old.totalMarksX100, maxMarksX100: old.maxMarksX100,
        percentageX100: old.percentageX100, grade: old.grade, gpaX100: old.gpaX100, rank: old.rank,
        attendancePresent: student.attendancePresent, attendanceTotal: student.attendanceTotal,
        remarks: student.remarks, verificationToken: '', qrPayload: '',
        issuedAt: old.issuedAt, issuedBy: old.issuedBy, status: 'draft',
        version: old.version + 1, reason: reason.trim(), revisionOf: old.id,
      );
      cards.add(revised);
      return revised;
    });
  }

  @override
  Future<Verification> verifyReportCard(String token) {
    return _guard(() {
      verifyCalls++;
      final match = cards.firstWhere(
        (card) => card.verificationToken == token,
        orElse: () => throw const AcademicsRepositoryException('not_found', 'Report card not found.'),
      );
      if (match.status != 'published' || match.verificationToken.isEmpty) {
        throw const AcademicsRepositoryException('not_found', 'Report card not found.');
      }
      return Verification(
        valid: true,
        reportCardId: match.id,
        studentName: match.studentName,
        classLabel: match.classLabel,
        term: match.term,
        grade: match.grade,
        percentageX100: match.percentageX100,
        issuedAt: match.issuedAt,
      );
    });
  }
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

Widget _host(Widget child) => MaterialApp(
      theme: CampusCoreTheme.light(),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );

DiaryEntryDraft _draft(String operationId) => DiaryEntryDraft(
      operationId: operationId,
      classLabel: 'Grade 5-A',
      subject: 'Science',
      title: 'Homework 1',
      body: 'Read chapter 2',
      dueDate: '2026-12-20',
      attachments: const <String>['asset://photo-1'],
      voiceNoteRef: 'asset://voice-1',
    );

void main() {
  test('repeated offline diary taps keep one operation and sync once', () async {
    final source = FakeAcademicsSource()..offline = true;
    final repository = AcademicsRepository(source: source);
    final draft = _draft('diary-op-stable');
    await repository.queueDiary(draft);
    await repository.queueDiary(draft);
    expect(repository.pending().diary.length, 1);
    expect(repository.pending().diary.single.operationId, 'diary-op-stable');
    expect(source.diaryCalls, 0);

    source.offline = false;
    final result = await repository.syncPending();
    expect(result.sent, 1);
    expect(result.pending, 0);
    expect(source.diaryCalls, 1);
    expect(source.diary.single.operationId, 'diary-op-stable');
    expect(source.diary.single.attachments, <String>['asset://photo-1']);
    expect(source.diary.single.voiceNoteRef, 'asset://voice-1');
  });

  test('repeated offline grading taps reuse the queued save', () async {
    final source = FakeAcademicsSource()..offline = true;
    final repository = AcademicsRepository(source: source);
    final config = GradingConfig(preset: 'custom', scale: 'gpa', bands: _bands);
    await repository.queueGrading(config, operationId: 'grading-op-stable');
    await repository.queueGrading(config, operationId: 'grading-op-stable');
    expect(repository.pending().grading.length, 1);
    expect(source.gradingCalls, 0);

    source.offline = false;
    final result = await repository.syncPending();
    expect(result.sent, 1);
    expect(result.pending, 0);
    expect(source.gradingCalls, 1);
    expect(source.config.preset, 'custom');
    expect(source.config.bands.length, _bands.length);
  });

  test('weighted components and exempt subjects share one deterministic rounding rule', () async {
    expect(academicsPercentageX100(5600, 7000), 8000);
    expect(academicsPercentageX100(3600, 4000), 9000);
    expect(academicsPercentageX100(7000, 10000), 7000);
    expect(gradeForBands(_bands, 8450).grade, 'A');
    expect(gradeForBands(_bands, 9000).grade, 'A+');
    expect(gradeForBands(_bands, 0).grade, 'F');

    final source = FakeAcademicsSource()..offline = true;
    final repository = AcademicsRepository(source: source);
    final input = ReportCardBatchInput(
      term: 'Term 1',
      classLabel: 'Grade 9-A',
      template: 'ur',
      operationId: 'report-op-stable',
      students: const <StudentReportInput>[
        StudentReportInput(
          studentId: 's-1',
          studentName: 'Sample Student',
          rollNumber: '1',
          attendancePresent: 18,
          attendanceTotal: 20,
          remarks: 'Good',
          subjects: <SubjectInput>[
            SubjectInput(name: 'Maths', maxMarksX100: 10000, marksX100: 8500),
            SubjectInput(
              name: 'Science',
              components: <SubjectComponentInput>[
                SubjectComponentInput(name: 'Theory', weightPercent: 60, maxMarksX100: 7000, marksX100: 5600),
                SubjectComponentInput(name: 'Practical', weightPercent: 40, maxMarksX100: 4000, marksX100: 3600),
              ],
            ),
          ],
        ),
        StudentReportInput(
          studentId: 's-2',
          studentName: 'Second Student',
          subjects: <SubjectInput>[
            SubjectInput(name: 'Maths', maxMarksX100: 10000, marksX100: 7000),
            SubjectInput(name: 'Science', status: 'exempt', reason: 'Approved medical leave'),
          ],
        ),
      ],
    );
    await repository.queueReportCards(input);
    await repository.queueReportCards(input);
    expect(repository.pending().reportCards.length, 1);
    expect(source.reportCalls, 0);

    source.offline = false;
    final result = await repository.syncPending();
    expect(result.sent, 1);
    expect(result.pending, 0);
    expect(source.reportCalls, 1);
    expect(source.cards.length, 2);
    expect(source.cards.first.template, 'ur');
    expect(source.cards.first.status, 'draft');
    expect(source.cards.first.verificationToken, isEmpty);
  });

  test('mixed outbox keeps a failed diary queue while unrelated work syncs', () async {
    final source = FakeAcademicsSource()..offline = true;
    final repository = AcademicsRepository(source: source);
    await repository.queueGrading(
      const GradingConfig(preset: 'federal', scale: 'percentage', bands: _bands),
      operationId: 'grading-op-1',
    );
    await repository.queueDiary(_draft('diary-op-fail'));
    await repository.queueReportCards(const ReportCardBatchInput(
      term: 'Term 1',
      classLabel: 'Grade 9-A',
      operationId: 'report-op-1',
      students: <StudentReportInput>[
        StudentReportInput(
          studentId: 's-1',
          studentName: 'Sample Student',
          subjects: <SubjectInput>[SubjectInput(name: 'Maths', maxMarksX100: 10000, marksX100: 8000)],
        ),
      ],
    ));
    expect(repository.pending().pendingCount, 3);
    source.offline = false;
    source.failDiary = true;
    final result = await repository.syncPending();
    expect(result.sent, 2);
    expect(result.pending, 1);
    expect(repository.pending().diary.single.operationId, 'diary-op-fail');
    expect(repository.pending().grading, isEmpty);
    expect(repository.pending().reportCards, isEmpty);
    expect(result.lastError, 'The diary post was refused.');
  });

  test('workspace_meta outbox survives a new store instance', () async {
    final meta = _FakeWorkspaceMeta();
    final store = WorkspaceAcademicsOutboxStore(execute: meta.execute, select: meta.select);
    final source = FakeAcademicsSource()..offline = true;
    final repository = AcademicsRepository(source: source, outbox: store);
    await repository.queueDiary(_draft('diary-op-workspace'));
    await repository.queueGrading(
      const GradingConfig(preset: 'punjab', scale: 'percentage', bands: _bands),
      operationId: 'grading-op-workspace',
    );
    await repository.queueReportCards(const ReportCardBatchInput(
      term: 'Term 1',
      classLabel: 'Grade 9-A',
      operationId: 'report-op-workspace',
      students: <StudentReportInput>[
        StudentReportInput(
          studentId: 's-1',
          studentName: 'Sample Student',
          subjects: <SubjectInput>[SubjectInput(name: 'Maths', maxMarksX100: 10000, marksX100: 8000)],
        ),
      ],
    ));
    expect(meta.values.containsKey(WorkspaceAcademicsOutboxStore.key), isTrue);
    final reloaded = WorkspaceAcademicsOutboxStore(execute: meta.execute, select: meta.select).read();
    expect(reloaded.diary.single.operationId, 'diary-op-workspace');
    expect(reloaded.grading.single.operationId, 'grading-op-workspace');
    expect(reloaded.reportCards.single.operationId, 'report-op-workspace');
  });

  testWidgets('academics screen shows loading, error and retry states', (tester) async {
    final loadingSource = FakeAcademicsSource()..closeLoad = true;
    await tester.pumpWidget(_host(AcademicsScreen(
      key: UniqueKey(),
      repository: AcademicsRepository(source: loadingSource),
    )));
    expect(find.byKey(const Key('academics-loading')), findsOneWidget);

    final offlineSource = FakeAcademicsSource()..offline = true;
    await tester.pumpWidget(_host(AcademicsScreen(
      key: UniqueKey(),
      repository: AcademicsRepository(source: offlineSource),
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academics-load-error')), findsOneWidget);
    expect(find.byKey(const Key('academics-retry')), findsOneWidget);
  });

  testWidgets('academics screen handles offline diary taps and syncs once', (tester) async {
    final source = FakeAcademicsSource();
    final repository = AcademicsRepository(source: source);
    await tester.pumpWidget(_host(AcademicsScreen(repository: repository)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academics-empty-diary')), findsOneWidget);

    source.offline = true;
    await tester.enterText(find.byKey(const Key('academics-diary-class')), 'Grade 5-A');
    await tester.enterText(find.byKey(const Key('academics-diary-subject')), 'Science');
    await tester.enterText(find.byKey(const Key('academics-diary-title')), 'Homework 1');
    await tester.ensureVisible(find.byKey(const Key('academics-diary-post')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-diary-post')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academics-pending-banner')), findsOneWidget);
    expect(repository.pending().diary.length, 1);
    final op = repository.pending().diary.single.operationId;

    await tester.ensureVisible(find.byKey(const Key('academics-diary-post')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-diary-post')));
    await tester.pumpAndSettle();
    expect(repository.pending().diary.length, 1);
    expect(repository.pending().diary.single.operationId, op);

    source.offline = false;
    await tester.tap(find.byKey(const Key('academics-sync')));
    await tester.pumpAndSettle();
    expect(repository.pending().pendingCount, 0);
    expect(source.diaryCalls, 1);
    expect(find.byKey(const Key('academics-pending-banner')), findsNothing);
    expect(find.byKey(const Key('academics-diary-diary-1')), findsOneWidget);
  });

  testWidgets('academics screen previews grading bands and shows report cards with verification', (tester) async {
    final source = FakeAcademicsSource();
    final card = _card('card-1');
    source.cards.add(card);
    final repository = AcademicsRepository(source: source);
    await tester.pumpWidget(_host(AcademicsScreen(repository: repository)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('academics-tab-grading')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academics-band-A')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('academics-preview-input')), '85');
    await tester.tap(find.byKey(const Key('academics-preview-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academics-notice')), findsOneWidget);
    expect(find.textContaining('grade A'), findsOneWidget);

    await tester.tap(find.byKey(const Key('academics-tab-reports')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academics-report-card-1')), findsOneWidget);
    expect(find.textContaining('Exempt'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('academics-verify-card-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-verify-card-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academics-verification-result')), findsOneWidget);
    expect(source.verifyCalls, 1);
  });

  testWidgets('deep-link verification opens reports and shows one result for many cards', (tester) async {
    final source = FakeAcademicsSource();
    source.cards.addAll(<ReportCard>[
      _card('card-1', token: 'token-1'),
      _card('card-2', token: 'token-deep'),
    ]);
    await tester.pumpWidget(_host(AcademicsScreen(
      repository: AcademicsRepository(source: source),
      initialVerificationToken: 'token-deep',
    )));
    await tester.pumpAndSettle();

    expect(source.verifyCalls, 1);
    expect(find.byKey(const Key('academics-report-card-1')), findsOneWidget);
    expect(find.byKey(const Key('academics-report-card-2')), findsOneWidget);
    expect(find.byKey(const Key('academics-verification-result')), findsOneWidget);
    expect(find.textContaining('Verified:'), findsOneWidget);
  });

  testWidgets('deep-link verification stays visible when the report list fails', (tester) async {
    final source = FakeAcademicsSource()..failReports = true;
    source.cards.add(_card('card-1', token: 'token-deep'));
    await tester.pumpWidget(_host(AcademicsScreen(
      repository: AcademicsRepository(source: source),
      initialVerificationToken: 'token-deep',
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('academics-load-error')), findsOneWidget);
    expect(find.byKey(const Key('academics-verification-result')), findsOneWidget);
    expect(find.textContaining('Verified:'), findsOneWidget);
  });

  testWidgets('changing deep-link verification token re-verifies', (tester) async {
    final source = FakeAcademicsSource();
    source.cards.addAll(<ReportCard>[
      _card('card-1', token: 'token-1'),
      _card('card-2', token: 'token-2'),
    ]);
    final repository = AcademicsRepository(source: source);
    await tester.pumpWidget(_host(AcademicsScreen(
      repository: repository,
      initialVerificationToken: 'token-1',
    )));
    await tester.pumpAndSettle();
    expect(source.verifyCalls, 1);

    await tester.pumpWidget(_host(AcademicsScreen(
      repository: repository,
      initialVerificationToken: 'token-2',
    )));
    await tester.pumpAndSettle();
    expect(source.verifyCalls, 2);
    expect(find.byKey(const Key('academics-verification-result')), findsOneWidget);
  });

  testWidgets('diary screen shows load warning, reminders and records a read receipt', (tester) async {
    final source = FakeAcademicsSource();
    source.diary = [
      DiaryEntry(
        id: 'diary-1',
        classLabel: 'Grade 5-A',
        subject: 'Science',
        title: 'Homework 1',
        body: 'Read chapter 2',
        dueDate: '2026-12-20',
        attachments: const <String>[],
        voiceNoteRef: '',
        postedBy: 'teacher-1',
        postedAt: DateTime.utc(2026, 12, 18),
        operationId: 'diary-op-1',
      ),
    ];
    source.warnings = const <HomeworkLoadWarning>[
      HomeworkLoadWarning(
        classLabel: 'Grade 5-A', dueDate: '2026-12-20', count: 4, limit: 3,
        message: 'too much homework',
      ),
    ];
    source.reminders = const <DiaryReminder>[
      DiaryReminder(
        id: 'diary-1', classLabel: 'Grade 5-A', subject: 'Science', title: 'Homework 1',
        dueDate: '2026-12-20', daysUntilDue: 2, overdue: false, readCount: 0,
      ),
    ];
    await tester.pumpWidget(_host(AcademicsScreen(repository: AcademicsRepository(source: source))));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('academics-load-warning')), findsOneWidget);
    expect(find.textContaining('4 homework posts due on 2026-12-20'), findsOneWidget);
    expect(find.byKey(const Key('academics-reminders')), findsOneWidget);
    expect(find.byKey(const Key('academics-reminder-diary-1')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('academics-mark-read-diary-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-mark-read-diary-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('academics-read-student')), 's-1');
    await tester.tap(find.byKey(const Key('academics-read-confirm')));
    await tester.pumpAndSettle();
    expect(source.readCalls, 1);
    expect(find.textContaining('Read by: 1'), findsOneWidget);
  });

  testWidgets('report card preview renders Urdu layout and prints a branded PDF', (tester) async {
    final card = _card('card-1', template: 'ur', token: 'token-ur');
    final spooler = _RecordingSpooler();
    final service = ReceiptPrintService(spooler: spooler, pixelRatio: 0.25);
    const tenant = TenantIdentity(
      name: 'Al Noor Public School',
      nameUr: 'النور پبلک سکول',
      branchName: 'Main Campus',
      addressLines: <String>['12 Mall Road, Lahore'],
      phone: '+92421112233',
    );
    await tester.pumpWidget(_host(ReportCardPreviewScreen(
      card: card,
      tenant: tenant,
      printService: service,
      forceUrdu: true,
    )));
    await tester.pumpAndSettle();

    final document = find.byKey(const Key('academics-report-document'));
    expect(document, findsOneWidget);
    expect(Directionality.of(tester.element(document)), TextDirection.rtl);
    expect(find.byKey(const Key('academics-report-brand')), findsOneWidget);
    expect(find.text('النور پبلک سکول'), findsOneWidget);
    expect(find.text('رپورٹ کارڈ'), findsOneWidget);
    expect(find.text('مستثنیٰ'), findsOneWidget);
    expect(find.textContaining('Approved medical leave'), findsOneWidget);
    final title = tester.widget<Text>(find.byKey(const Key('academics-report-title')));
    expect(title.style?.fontFamily, 'Noto Nastaliq Urdu');
    final qr = tester.widget<QrImageView>(find.byKey(const Key('academics-report-qr')));
    expect(qr.semanticsLabel, contains('campuscore://academics/report-cards/verify/token-ur'));

    await tester.tap(find.byKey(const Key('academics-report-print')));
    final status = find.byKey(const Key('academics-report-print-status'));
    for (var i = 0; i < 60 && (spooler.bytes.isEmpty || status.evaluate().isEmpty); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(spooler.fileNames.single, 'report_card_s-1.pdf');
    final pdf = String.fromCharCodes(spooler.bytes.single);
    expect(pdf, startsWith('%PDF-'));
    expect(pdf, contains('(Report card)'));
    expect(pdf, contains('/Lang (ur-PK)'));
    expect(pdf, contains('/Direction /R2L'));
    final content = RegExp(r'4 0 obj\n<< /Length \d+ >>\nstream\n([\s\S]*?)\nendstream')
        .firstMatch(pdf)!
        .group(1)!;
    expect(content, contains('/Im0 Do'));
    expect(content, isNot(contains('Tj')));
    expect(pdf, isNot(contains('/Type /Font')));
    expect(pdf, isNot(contains('/FontFile2')));
    expect(status, findsOneWidget);
  });

  testWidgets('report card draft moves through workflow and revision needs a reason', (tester) async {
    final source = FakeAcademicsSource();
    source.cards.add(_card('card-wf', token: '').copyWith(status: 'draft', verificationToken: '', qrPayload: ''));
    final repository = AcademicsRepository(source: source);
    await tester.pumpWidget(_host(AcademicsScreen(repository: repository)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-tab-reports')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('academics-verify-card-wf')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('academics-report-submit-card-wf')));
    await tester.tap(find.byKey(const Key('academics-report-submit-card-wf')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Status: submitted'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('academics-report-moderate-card-wf')));
    await tester.tap(find.byKey(const Key('academics-report-moderate-card-wf')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Status: moderated'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('academics-report-approve-card-wf')));
    await tester.tap(find.byKey(const Key('academics-report-approve-card-wf')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Status: approved'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('academics-report-publish-card-wf')));
    await tester.tap(find.byKey(const Key('academics-report-publish-card-wf')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Status: published'), findsOneWidget);
    expect(find.byKey(const Key('academics-verify-card-wf')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('academics-report-revise-card-wf')));
    await tester.tap(find.byKey(const Key('academics-report-revise-card-wf')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-revise-confirm')));
    await tester.pumpAndSettle();
    expect(find.text('A revision reason is required.'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('academics-revise-reason')), 'Marks recheck');
    await tester.enterText(find.byKey(const Key('academics-revise-remarks')), 'Updated remarks');
    await tester.tap(find.byKey(const Key('academics-revise-confirm')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Status: draft · v2 · Reason: Marks recheck'), findsOneWidget);
    expect(source.cards.where((card) => card.status == 'draft' && card.version == 2).length, 1);
    expect(find.byKey(const Key('academics-verify-card-wf')), findsOneWidget);
  });

  testWidgets('bulk report card screen generates a batch and refreshes reports', (tester) async {
    final source = FakeAcademicsSource();
    final repository = AcademicsRepository(source: source);
    await tester.pumpWidget(_host(AcademicsScreen(repository: repository)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-tab-reports')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-new-batch')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('academics-batch-term')), 'Term 1');
    await tester.enterText(find.byKey(const Key('academics-batch-class')), 'Grade 9-A');
    await tester.enterText(find.byKey(const Key('academics-batch-student-0-id')), 's-1');
    await tester.enterText(find.byKey(const Key('academics-batch-student-0-name')), 'Sample Student');
    await tester.enterText(find.byKey(const Key('academics-batch-student-0-att-present')), '18');
    await tester.enterText(find.byKey(const Key('academics-batch-student-0-att-total')), '20');
    await tester.enterText(find.byKey(const Key('academics-batch-subject-0-0-name')), 'Maths');
    await tester.enterText(find.byKey(const Key('academics-batch-subject-0-0-marks')), '8500');
    await tester.ensureVisible(find.byKey(const Key('academics-batch-generate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-batch-generate')));
    await tester.pumpAndSettle();

    expect(source.reportCalls, 1);
    expect(repository.pending().reportCards, isEmpty);
    expect(find.byKey(const Key('academics-report-card-1-s-1')), findsOneWidget);
  });

  testWidgets('bulk report card screen keeps one offline batch across repeated taps', (tester) async {
    final source = FakeAcademicsSource()..offline = true;
    final repository = AcademicsRepository(source: source);
    await tester.pumpWidget(_host(ReportBatchScreen(repository: repository)));

    await tester.enterText(find.byKey(const Key('academics-batch-term')), 'Term 1');
    await tester.enterText(find.byKey(const Key('academics-batch-class')), 'Grade 9-A');
    await tester.enterText(find.byKey(const Key('academics-batch-student-0-id')), 's-1');
    await tester.enterText(find.byKey(const Key('academics-batch-student-0-name')), 'Sample Student');
    await tester.enterText(find.byKey(const Key('academics-batch-subject-0-0-name')), 'Maths');
    await tester.enterText(find.byKey(const Key('academics-batch-subject-0-0-marks')), '8500');
    await tester.ensureVisible(find.byKey(const Key('academics-batch-generate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-batch-generate')));
    await tester.pumpAndSettle();
    expect(repository.pending().reportCards.length, 1);
    final op = repository.pending().reportCards.single.operationId;
    expect(find.byKey(const Key('academics-batch-notice')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('academics-batch-generate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('academics-batch-generate')));
    await tester.pumpAndSettle();
    expect(repository.pending().reportCards.length, 1);
    expect(repository.pending().reportCards.single.operationId, op);
    expect(source.reportCalls, 0);

    source.offline = false;
    final result = await repository.syncPending();
    expect(result.sent, 1);
    expect(source.reportCalls, 1);
  });

  testWidgets('academics screen is read-only without marks.write and switches to Urdu RTL', (tester) async {
    final source = FakeAcademicsSource();
    await tester.pumpWidget(_host(AcademicsScreen(
      repository: AcademicsRepository(source: source),
      canWrite: false,
      forceUrdu: true,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('academics-readonly')), findsOneWidget);
    expect(find.byKey(const Key('academics-diary-post')), findsNothing);
    expect(find.text('تعلیمات'), findsOneWidget);
    expect(find.text('ڈائری'), findsOneWidget);
    final element = tester.element(find.byKey(const Key('academics-title')));
    expect(Directionality.of(element), TextDirection.rtl);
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
