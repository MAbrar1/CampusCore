import 'dart:async';

import 'package:campuscore_app/features/lifecycle/lifecycle_models.dart';
import 'package:campuscore_app/features/lifecycle/lifecycle_repository.dart';
import 'package:campuscore_app/features/lifecycle/lifecycle_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/test_fonts.dart';

class _GoldenSource implements LifecycleDataSource {
  _GoldenSource(this.overview);

  Map<String, Object?> overview;
  bool offline = false;
  bool loadOffline = false;
  String? failKind;

  @override
  Future<LifecycleOverview> loadOverview() async {
    if (offline || loadOffline) {
      throw const LifecycleRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    return LifecycleOverview.fromJson(overview);
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async {
    if (offline) {
      throw const LifecycleRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    if (failKind == kind) {
      throw const LifecycleRepositoryException(
        'invalid_transition',
        'That transition is not legal.',
      );
    }
    return <String, Object?>{'ok': true};
  }
}

class _PendingSource implements LifecycleDataSource {
  final Completer<LifecycleOverview> _pending = Completer<LifecycleOverview>();

  @override
  Future<LifecycleOverview> loadOverview() => _pending.future;

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => <String, Object?>{'ok': true};
}

Map<String, Object?> _overview({bool empty = false}) => <String, Object?>{
  'settings': <String, Object?>{'graceDays': 30, 'undoDays': 7},
  'people': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'person-1',
            'kind': 'student',
            'reference': 'STU-1001',
            'cohort': '2026',
            'state': 'graduating',
            'effectiveDate': '2026-12-01',
            'graceUntil': '2026-12-31',
            'duesOutstandingMinor': 0,
            'clearanceHold': false,
            'history': <Object?>[
              <String, Object?>{
                'id': 'tr-1',
                'from': 'active',
                'to': 'graduating',
                'reason': 'Completed coursework',
                'effectiveDate': '2026-12-01',
              },
            ],
          },
        ],
  'graduationRuns': <Object?>[],
  'certificates': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'cert-1',
            'serial': 'CERT-000001',
            'personId': 'person-1',
            'type': 'leaving',
            'status': 'valid',
            'reason': 'Leaving school',
            'duplicate': false,
          },
        ],
  'alumni': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'alumni-1',
            'personId': 'person-1',
            'reference': 'STU-1001',
            'cohort': '2026',
            'status': 'invited',
          },
        ],
  'donations': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'don-1',
            'receiptNo': 'DON-000001',
            'alumniId': 'alumni-1',
            'personId': 'person-1',
            'amountMinor': 50000,
            'currency': 'PKR',
            'journalId': 'journal-1',
            'feeTotalsExcluded': true,
            'at': '2026-12-20T10:00:00Z',
          },
        ],
  'retention': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{'dataClass': 'certificates', 'retentionDays': 365},
        ],
  'purges': empty
      ? <Object?>[]
      : <Object?>[
          <String, Object?>{
            'id': 'purge-1',
            'dataClass': 'certificates',
            'reason': 'Retention due',
            'status': 'scheduled',
            'scheduledFor': '2026-12-30T00:00:00Z',
            'exportOffered': true,
          },
        ],
  'generatedAt': '2026-12-25T09:00:00Z',
  'auditCount': 4,
};

Widget _goldenApp({
  required String state,
  required LifecycleScreen screen,
  required bool urdu,
}) {
  final locale = Locale(urdu ? 'ur' : 'en');
  final theme = CampusCoreTheme.forLocale(CampusCoreTheme.light(), locale);
  return RepaintBoundary(
    key: const ValueKey<String>('lifecycle-golden'),
    child: MaterialApp(
      key: ValueKey<String>('lifecycle-app-$state'),
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      theme: theme,
      home: Scaffold(body: screen),
    ),
  );
}

Future<void> _pumpGolden(
  WidgetTester tester, {
  required String state,
  required LifecycleScreen screen,
  required bool urdu,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(1100, 2300);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_goldenApp(state: state, screen: screen, urdu: urdu));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
}

Future<void> _expectGolden(String locale, String state) async {
  await expectLater(
    find.byKey(const ValueKey<String>('lifecycle-golden')),
    matchesGoldenFile('goldens/lifecycle_${locale}_${state}.png'),
  );
}

void main() {
  setUpAll(() async {
    expectAppRootHasBundledFonts();
    await loadBundledTestFonts();
  });

  for (final urdu in <bool>[false, true]) {
    final locale = urdu ? 'ur' : 'en';
    group('$locale lifecycle golden', () {
      testWidgets('loading', (tester) async {
        await _pumpGolden(
          tester,
          state: 'loading',
          urdu: urdu,
          settle: false,
          screen: LifecycleScreen(
            repository: LifecycleRepository(source: _PendingSource()),
          ),
        );
        await _expectGolden(locale, 'loading');
      });

      testWidgets('empty', (tester) async {
        await _pumpGolden(
          tester,
          state: 'empty',
          urdu: urdu,
          screen: LifecycleScreen(
            repository: LifecycleRepository(
              source: _GoldenSource(_overview(empty: true)),
            ),
            canWrite: true,
          ),
        );
        await _expectGolden(locale, 'empty');
      });

      testWidgets('error', (tester) async {
        final source = _GoldenSource(_overview())..loadOffline = true;
        await _pumpGolden(
          tester,
          state: 'error',
          urdu: urdu,
          screen: LifecycleScreen(
            repository: LifecycleRepository(source: source),
          ),
        );
        await _expectGolden(locale, 'error');
      });

      testWidgets('read-only', (tester) async {
        await _pumpGolden(
          tester,
          state: 'read-only',
          urdu: urdu,
          screen: LifecycleScreen(
            repository: LifecycleRepository(source: _GoldenSource(_overview())),
            canWrite: false,
          ),
        );
        await _expectGolden(locale, 'read-only');
      });

      testWidgets('offline', (tester) async {
        final source = _GoldenSource(_overview());
        final repository = LifecycleRepository(source: source);
        await repository.loadOverview();
        source.offline = true;
        tester.view.physicalSize = const Size(1100, 2300);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          _goldenApp(
            state: 'offline',
            urdu: urdu,
            screen: LifecycleScreen(repository: repository, canWrite: true),
          ),
        );
        await tester.pumpAndSettle();
        await _expectGolden(locale, 'offline');
      });

      testWidgets('conflict', (tester) async {
        final source = _GoldenSource(_overview())
          ..failKind = 'person_transition';
        await _pumpGolden(
          tester,
          state: 'conflict',
          urdu: urdu,
          screen: LifecycleScreen(
            repository: LifecycleRepository(source: source),
            canWrite: true,
          ),
        );
        await tester.enterText(
          find.byKey(const Key('lifecycle-t-person')),
          'person-1',
        );
        await tester.enterText(
          find.byKey(const Key('lifecycle-t-state')),
          'archived',
        );
        await tester.enterText(
          find.byKey(const Key('lifecycle-t-reason')),
          'Retired',
        );
        await tester.tap(find.byKey(const Key('lifecycle-t-save')));
        await tester.pumpAndSettle();
        await _expectGolden(locale, 'conflict');
      });

      testWidgets('pending', (tester) async {
        final source = _GoldenSource(_overview());
        final repository = LifecycleRepository(
          source: source,
          outbox: MemoryLifecycleOutboxStore(),
        );
        await _pumpGolden(
          tester,
          state: 'pending',
          urdu: urdu,
          screen: LifecycleScreen(repository: repository, canWrite: true),
        );
        source.offline = true;
        await tester.enterText(
          find.byKey(const Key('lifecycle-p-kind')),
          'student',
        );
        await tester.enterText(
          find.byKey(const Key('lifecycle-p-ref')),
          'STU-2002',
        );
        await tester.enterText(
          find.byKey(const Key('lifecycle-p-cohort')),
          '2027',
        );
        await tester.tap(find.byKey(const Key('lifecycle-p-save')));
        await tester.pumpAndSettle();
        await _expectGolden(locale, 'pending');
      });
    });
  }
}
