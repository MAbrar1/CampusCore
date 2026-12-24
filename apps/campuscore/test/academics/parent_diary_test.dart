import 'package:campuscore_app/features/academics/academics_models.dart';
import 'package:campuscore_app/features/academics/academics_repository.dart';
import 'package:campuscore_app/features/parent/parent_app_screen.dart';
import 'package:campuscore_app/features/parent/parent_models.dart';
import 'package:campuscore_app/features/parent/parent_repository.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeParentSource implements ParentDataSource {
  _FakeParentSource(this.homes);
  final Map<String, ParentHome> homes;

  @override
  Future<ParentSession> activate({required String schoolCode, required String activationCode, required String pin}) async =>
      throw const ParentRepositoryException('not_used', 'not used');

  @override
  Future<ParentHome> loadHome({required String guardianId, required String childId, required String sessionToken}) async {
    final home = homes['$guardianId|$childId'];
    if (home == null) throw const ParentRepositoryException('not_found', 'No home.');
    return home;
  }

  @override
  Future<ParentQuranSummary> loadQuranSummary({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async =>
      const ParentQuranSummary(studentId: 'c1', visibility: 'hidden', visible: false);
}

class _FakeDiarySource implements ParentDiaryDataSource {
  _FakeDiarySource({required this.links, required this.entries});
  final Set<String> links;
  final Map<String, List<ParentDiaryEntry>> entries;
  final Map<String, bool> reads = <String, bool>{};
  final List<String> loadedChildren = <String>[];
  String? lastToken;
  String? lastReadChild;
  String? lastReadGuardian;

  ParentDiaryEntry _withRead(ParentDiaryEntry entry, String childId) {
    final read = reads['$childId|${entry.id}'] ?? false;
    return entry.copyWith(read: read, readAt: read ? DateTime.utc(2026, 12, 18) : null);
  }

  @override
  Future<ParentDiaryPage> loadDiary({required String guardianId, required String childId, required String sessionToken}) async {
    if (sessionToken != 'session-token') {
      throw const AcademicsRepositoryException('parent_session_invalid', 'The parent session is not valid.');
    }
    if (!links.contains('$guardianId|$childId')) {
      throw const AcademicsRepositoryException('parent_scope_denied', 'This child is not linked.');
    }
    loadedChildren.add(childId);
    lastToken = sessionToken;
    return ParentDiaryPage(
      child: ParentDiaryChild(id: childId, displayName: childId == 'c1' ? 'Hassan' : 'Ayesha', classLabel: '7', sectionLabel: 'B'),
      items: [for (final entry in entries[childId] ?? const <ParentDiaryEntry>[]) _withRead(entry, childId)],
      loadWarnings: const <HomeworkLoadWarning>[],
    );
  }

  @override
  Future<ParentDiaryEntry> markRead(String entryId, {required String guardianId, required String childId, required String sessionToken, required String operationId}) async {
    if (sessionToken != 'session-token') {
      throw const AcademicsRepositoryException('parent_session_invalid', 'The parent session is not valid.');
    }
    if (!links.contains('$guardianId|$childId')) {
      throw const AcademicsRepositoryException('parent_scope_denied', 'This child is not linked.');
    }
    final entry = (entries[childId] ?? const <ParentDiaryEntry>[]).firstWhere((item) => item.id == entryId);
    reads['$childId|$entryId'] = true;
    lastReadChild = childId;
    lastReadGuardian = guardianId;
    return entry.copyWith(read: true, readAt: DateTime.utc(2026, 12, 18));
  }
}

ParentDiaryEntry _entry(String id) => ParentDiaryEntry(
      id: id,
      classLabel: '7-B',
      subject: 'Science',
      title: 'Title $id',
      body: 'Read chapter 2',
      dueDate: '2026-12-20',
      attachments: const <String>[],
      voiceNoteRef: '',
      postedBy: 'teacher-1',
      postedAt: DateTime.utc(2026, 12, 18),
      operationId: 'op-$id',
    );

ParentSession _session() => const ParentSession(
      guardianId: 'g1',
      guardianName: 'Mr. Raza',
      sessionToken: 'session-token',
      children: <ParentChild>[
        ParentChild(id: 'c1', legalName: 'Hassan Raza', callName: 'Hassan', classLabel: '7', sectionLabel: 'B', admissionNumber: '1'),
        ParentChild(id: 'c2', legalName: 'Ayesha Raza', callName: 'Ayesha', classLabel: '7', sectionLabel: 'B', admissionNumber: '2'),
      ],
    );

ParentHome _home(String childId) => ParentHome(
      guardianId: 'g1',
      childId: childId,
      feeItems: const <ParentFeeItem>[],
      attendance: const ParentAttendanceSummary(percent: 90, presentDays: 18, absentDays: 2, lateDays: 0),
      notice: const ParentNotice(title: 'Notice', body: 'School notice'),
      estimatedBytes: 1000,
    );

void main() {
  test('parent repository refuses an unlinked child before any request', () async {
    final diary = _FakeDiarySource(links: {'g1|c1'}, entries: {'c1': [_entry('d1')]});
    final repository = ParentRepository(
      source: _FakeParentSource({'g1|c1': _home('c1')}),
      diarySource: diary,
    );
    await expectLater(
      repository.loadDiary(session: _session(), childId: 'other'),
      throwsA(isA<ParentRepositoryException>().having((error) => error.code, 'code', 'scope_denied')),
    );
    expect(diary.loadedChildren, isEmpty);
  });

  testWidgets('parent diary shows linked child entries and keeps read state per child', (tester) async {
    tester.view.physicalSize = const Size(1400, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final diary = _FakeDiarySource(
      links: {'g1|c1', 'g1|c2'},
      entries: {
        'c1': [_entry('d1')],
        'c2': [_entry('d1')],
      },
    );
    final repository = ParentRepository(
      source: _FakeParentSource({'g1|c1': _home('c1'), 'g1|c2': _home('c2')}),
      diarySource: diary,
    );
    await tester.pumpWidget(MaterialApp(
      theme: CampusCoreTheme.light(),
      home: ParentAppScreen(repository: repository, initialSession: _session()),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('parent-tab-diary')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('parent-diary-view')), findsOneWidget);
    expect(find.byKey(const Key('parent-diary-item-d1')), findsOneWidget);
    expect(find.text('Not read yet'), findsOneWidget);
    expect(diary.lastToken, 'session-token');

    await tester.tap(find.byKey(const Key('parent-diary-read-d1')));
    await tester.pumpAndSettle();
    expect(find.text('Read'), findsOneWidget);
    expect(diary.lastReadChild, 'c1');
    expect(diary.lastReadGuardian, 'g1');
    expect(diary.reads['c1|d1'], isTrue);
    expect(diary.reads['c2|d1'], isNull);

    await tester.tap(find.byKey(const Key('parent-child-c2')));
    await tester.pumpAndSettle();
    expect(find.text('Not read yet'), findsOneWidget);
    expect(find.byKey(const Key('parent-diary-read-d1')), findsOneWidget);
  });
}
