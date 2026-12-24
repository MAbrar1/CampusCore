import 'package:campuscore_app/features/parent/parent_app_screen.dart';
import 'package:campuscore_app/features/parent/parent_models.dart';
import 'package:campuscore_app/features/parent/parent_repository.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeParentSource implements ParentDataSource {
  _FakeParentSource({
    required this.activations,
    required this.homes,
  });

  final Map<String, ParentSession> activations;
  final Map<String, ParentHome> homes;
  Map<String, ParentQuranSummary> quran = <String, ParentQuranSummary>{};
  final Set<String> usedCodes = <String>{};
  bool offline = false;

  @override
  Future<ParentSession> activate({
    required String schoolCode,
    required String activationCode,
    required String pin,
  }) async {
    if (offline) throw const ParentRepositoryException('offline', 'No connection.');
    if (pin != '1234') {
      throw const ParentRepositoryException('pin_invalid', 'The PIN does not match.');
    }
    final session = activations[activationCode];
    if (session == null) {
      throw const ParentRepositoryException('activation_invalid', 'The activation code is not valid.');
    }
    if (!usedCodes.add(activationCode)) {
      throw const ParentRepositoryException('activation_invalid', 'This activation code is already used.');
    }
    return session;
  }

  @override
  Future<ParentHome> loadHome({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async {
    if (offline) throw const ParentRepositoryException('offline', 'No connection.');
    final home = homes['$guardianId|$childId'];
    if (home == null) {
      throw const ParentRepositoryException('not_found', 'No data for this child.');
    }
    return home;
  }

  @override
  Future<ParentQuranSummary> loadQuranSummary({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async {
    if (offline) throw const ParentRepositoryException('offline', 'No connection.');
    return quran['$guardianId|$childId'] ?? ParentQuranSummary(studentId: childId);
  }
}

ParentSession _guardianOne() => const ParentSession(
      guardianId: 'g1',
      guardianName: 'Mr. Raza',
      children: <ParentChild>[
        ParentChild(
          id: 'c1', legalName: 'Hassan Raza', callName: 'Hassan',
          classLabel: '7', sectionLabel: 'B', admissionNumber: 'GR-2042',
        ),
        ParentChild(
          id: 'c2', legalName: 'Ayesha Raza', callName: 'Ayesha',
          classLabel: '4', sectionLabel: 'A', admissionNumber: 'GR-2101',
        ),
      ],
    );

ParentSession _guardianTwo() => const ParentSession(
      guardianId: 'g2',
      guardianName: 'Ms. Khan',
      children: <ParentChild>[
        ParentChild(
          id: 'c3', legalName: 'Bilal Khan', callName: 'Bilal',
          classLabel: '2', sectionLabel: 'C', admissionNumber: 'GR-3011',
        ),
      ],
    );

ParentHome _home({
  required String guardianId,
  required String childId,
  required int feeMinor,
  required String notice,
  int percent = 91,
  int estimatedBytes = 14000,
}) =>
    ParentHome(
      guardianId: guardianId,
      childId: childId,
      feeItems: <ParentFeeItem>[
        ParentFeeItem(
          id: 'fee-$childId', title: 'November tuition', childId: childId,
          amountMinor: feeMinor, currency: 'PKR', dueOn: '2026-12-10',
          paymentId: 'PAY-$childId',
        ),
      ],
      attendance: ParentAttendanceSummary(
        percent: percent, presentDays: 20, absentDays: 2, lateDays: 1,
      ),
      notice: ParentNotice(title: 'Notice', body: notice),
      estimatedBytes: estimatedBytes,
    );

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _wrap(Widget child) => MaterialApp(
      theme: CampusCoreTheme.light(),
      home: child,
    );

void main() {
  test('guardian scope refuses another guardian child before any request', () async {
    final source = _FakeParentSource(
      activations: {'ACT-123456': _guardianOne()},
      homes: {
        'g1|c1': _home(guardianId: 'g1', childId: 'c1', feeMinor: 1200000, notice: 'Hassan notice'),
        'g2|c3': _home(guardianId: 'g2', childId: 'c3', feeMinor: 500000, notice: 'Bilal notice'),
      },
    );
    final repository = ParentRepository(source: source);
    final session = await repository.activate(
      schoolCode: 'SCH-1',
      activationCode: 'ACT-123456',
      pin: '1234',
    );
    expect(session.children.map((child) => child.id), <String>['c1', 'c2']);
    expect(session.ownsChild('c3'), isFalse);

    await expectLater(
      repository.loadHome(session: session, childId: 'c3'),
      throwsA(isA<ParentRepositoryException>().having((error) => error.code, 'code', 'scope_denied')),
    );

    // A source that returns a different guardian's child is also refused.
    final wrongSource = _FakeParentSource(
      activations: const <String, ParentSession>{},
      homes: {
        'g1|c1': _home(guardianId: 'g2', childId: 'c1', feeMinor: 100, notice: 'Wrong'),
      },
    );
    final wrongRepository = ParentRepository(source: wrongSource);
    await expectLater(
      wrongRepository.loadHome(session: session, childId: 'c1'),
      throwsA(isA<ParentRepositoryException>().having((error) => error.code, 'code', 'scope_denied')),
    );
  });

  test('activation code is single use and short PIN is refused', () async {
    final source = _FakeParentSource(
      activations: {'ACT-123456': _guardianOne()},
      homes: {
        'g1|c1': _home(guardianId: 'g1', childId: 'c1', feeMinor: 1200000, notice: 'Hassan notice'),
      },
    );
    final repository = ParentRepository(source: source);
    await expectLater(
      repository.activate(schoolCode: 'SCH-1', activationCode: 'ACT-123456', pin: '12'),
      throwsA(isA<ParentRepositoryException>().having((error) => error.code, 'code', 'pin_invalid')),
    );
    await repository.activate(schoolCode: 'SCH-1', activationCode: 'ACT-123456', pin: '1234');
    await expectLater(
      repository.activate(schoolCode: 'SCH-1', activationCode: 'ACT-123456', pin: '1234'),
      throwsA(isA<ParentRepositoryException>().having((error) => error.code, 'code', 'activation_invalid')),
    );
  });

  testWidgets('offline cache shows its age, fee items and low-data usage', (tester) async {
    _tallWindow(tester);
    final now = DateTime.utc(2026, 12, 15, 10, 0);
    final cache = MemoryParentCacheStore();
    await cache.write(
      'g1',
      'c1',
      _home(guardianId: 'g1', childId: 'c1', feeMinor: 1200000, notice: 'Winter break starts 22 December.'),
      now.subtract(const Duration(hours: 2)),
    );
    final source = _FakeParentSource(activations: const {}, homes: const {})..offline = true;
    final repository = ParentRepository(
      source: source,
      cache: cache,
      clock: () => now,
      online: false,
    );
    await tester.pumpWidget(_wrap(ParentAppScreen(
      repository: repository,
      initialSession: _guardianOne(),
      clock: () => now,
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('parent-offline-banner')), findsOneWidget);
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('parent-offline-banner')),
        matching: find.byType(Text),
      )).data,
      contains('2 h ago'),
    );
    expect(find.text('Rs 12,000'), findsOneWidget);
    expect(find.text('Winter break starts 22 December.'), findsOneWidget);

    await tester.tap(find.byKey(const Key('parent-tab-fees')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('parent-fees-list')), findsOneWidget);
    expect(find.text('November tuition'), findsOneWidget);
    expect(find.textContaining('2 h ago'), findsOneWidget);

    await tester.tap(find.byKey(const Key('parent-pay-item-fee-c1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('parent-pay-dialog')), findsOneWidget);
    expect(find.text('PAY-c1'), findsOneWidget);
    await tester.tap(find.byKey(const Key('parent-pay-close')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('parent-low-data')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('parent-low-data-note')), findsOneWidget);
    expect(
      tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('parent-low-data-note')),
        matching: find.byType(Text),
      )).data,
      contains('KB'),
    );
  });

  testWidgets('activation, child switcher and shared-phone profiles keep children scoped', (tester) async {
    _tallWindow(tester);
    final source = _FakeParentSource(
      activations: {
        'ACT-123456': _guardianOne(),
        'ACT-654321': _guardianTwo(),
      },
      homes: {
        'g1|c1': _home(guardianId: 'g1', childId: 'c1', feeMinor: 1200000, notice: 'Hassan notice'),
        'g1|c2': _home(guardianId: 'g1', childId: 'c2', feeMinor: 400000, notice: 'Ayesha notice', percent: 96),
        'g2|c3': _home(guardianId: 'g2', childId: 'c3', feeMinor: 700000, notice: 'Bilal notice'),
      },
    );
    final repository = ParentRepository(source: source);
    await tester.pumpWidget(_wrap(ParentAppScreen(repository: repository)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('parent-school-code')), 'SCH-1');
    await tester.enterText(find.byKey(const Key('parent-activation-code')), 'ACT-123456');
    await tester.enterText(find.byKey(const Key('parent-pin')), '1234');
    await tester.tap(find.byKey(const Key('parent-activate-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('parent-guardian-name')), findsOneWidget);
    expect(find.text('Mr. Raza'), findsOneWidget);
    expect(find.byKey(const Key('parent-child-c1')), findsOneWidget);
    expect(find.byKey(const Key('parent-child-c2')), findsOneWidget);
    expect(find.byKey(const Key('parent-child-c3')), findsNothing);
    expect(find.text('Rs 12,000'), findsOneWidget);

    await tester.tap(find.byKey(const Key('parent-child-c2')));
    await tester.pumpAndSettle();
    expect(find.text('Rs 4,000'), findsOneWidget);
    expect(find.text('Ayesha notice'), findsOneWidget);

    await tester.tap(find.byKey(const Key('parent-add-profile')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('parent-school-code')), 'SCH-1');
    await tester.enterText(find.byKey(const Key('parent-activation-code')), 'ACT-654321');
    await tester.enterText(find.byKey(const Key('parent-pin')), '1234');
    await tester.tap(find.byKey(const Key('parent-activate-button')));
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('parent-guardian-name'))).data,
      'Ms. Khan',
    );
    expect(find.byKey(const Key('parent-child-c3')), findsOneWidget);
    expect(find.byKey(const Key('parent-child-c1')), findsNothing);
    expect(find.byKey(const Key('parent-profile-switcher')), findsOneWidget);

    await tester.tap(find.byKey(const Key('parent-profile-switcher')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mr. Raza').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('parent-child-c1')), findsOneWidget);
    expect(find.byKey(const Key('parent-child-c3')), findsNothing);
  });

  testWidgets('home shows the approved Quran summary and hides one marked off', (tester) async {
    _tallWindow(tester);
    const arabic = 'بِسْمِ اللَّهِ الرَّحْمَٰنِ الرَّحِيمِ';
    final source = _FakeParentSource(
      activations: const {},
      homes: {
        'g1|c1': _home(guardianId: 'g1', childId: 'c1', feeMinor: 1200000, notice: 'Hassan notice'),
        'g1|c2': _home(guardianId: 'g1', childId: 'c2', feeMinor: 400000, notice: 'Ayesha notice'),
      },
    );
    source.quran = {
      'g1|c1': const ParentQuranSummary(
        studentId: 'c1', visibility: 'detailed', visible: true, track: 'hifz',
        progressPercent: 60, streakDays: 3, sabaqCount: 2, sabqiCount: 1, manzilCount: 0,
        revisionDebt: 1, remark: 'Keep the madd',
        logs: <ParentQuranLog>[ParentQuranLog(kind: 'sabaq', portion: 'Al-Mulk', entryDate: '2027-03-10', arabicText: arabic)],
      ),
      'g1|c2': const ParentQuranSummary(studentId: 'c2', visibility: 'off', visible: false),
    };
    final repository = ParentRepository(source: source);
    final session = ParentSession(
      guardianId: 'g1',
      guardianName: 'Mr. Raza',
      sessionToken: 'sess-1',
      children: _guardianOne().children,
    );
    await tester.pumpWidget(_wrap(ParentAppScreen(
      repository: repository,
      initialSession: session,
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('parent-quran-card')), findsOneWidget);
    expect(find.byKey(const Key('parent-quran-summary')), findsOneWidget);
    expect(find.text('hifz · 60%'), findsOneWidget);
    expect(find.textContaining('Keep the madd'), findsOneWidget);
    expect(find.text(arabic), findsOneWidget);

    await tester.tap(find.byKey(const Key('parent-child-c2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('parent-quran-hidden')), findsOneWidget);
    expect(find.byKey(const Key('parent-quran-summary')), findsNothing);
  });

  testWidgets('Urdu switches the parent view to right-to-left with the same data', (tester) async {
    _tallWindow(tester);
    final source = _FakeParentSource(
      activations: const {},
      homes: {
        'g1|c1': _home(guardianId: 'g1', childId: 'c1', feeMinor: 1200000, notice: 'Winter break'),
      },
    );
    final repository = ParentRepository(source: source);
    await tester.pumpWidget(_wrap(ParentAppScreen(
      repository: repository,
      initialSession: _guardianOne(),
    )));
    await tester.pumpAndSettle();
    expect(
      Directionality.of(tester.element(find.byKey(const Key('parent-title')))),
      TextDirection.ltr,
    );

    await tester.tap(find.byKey(const Key('parent-language-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('والدین ایپ'), findsOneWidget);
    expect(
      Directionality.of(tester.element(find.byKey(const Key('parent-title')))),
      TextDirection.rtl,
    );
    expect(find.text('Rs 12,000'), findsOneWidget);
  });
}
