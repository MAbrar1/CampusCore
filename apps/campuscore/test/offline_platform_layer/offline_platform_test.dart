import 'package:campuscore_app/features/offline_platform_layer/offline_platform_repository.dart';
import 'package:campuscore_app/features/offline_platform_layer/offline_platform_screen.dart';
import 'package:campuscore_app/features/offline_platform_layer/offline_self_test.dart';
import 'package:campuscore_app/features/offline_platform_layer/offline_tier_registry.dart';
import 'package:campuscore_app/features/offline_platform_layer/offline_tier_registry.g.dart';
import 'package:campuscore_app/features/offline_platform_layer/urdu_ocr.dart';
import 'package:campuscore_app/features/offline_platform_layer/urdu_search.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Call {
  const _Call(this.kind, this.payload);
  final String kind;
  final Map<String, Object?> payload;
}

class _FakeSource implements OfflinePlatformDataSource {
  Map<String, Object?>? latest;
  bool offline = false;
  bool loadOffline = false;
  String? failKind;
  final List<_Call> accepted = <_Call>[];

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async {
    if (offline) {
      throw const OfflinePlatformException('offline', 'This device cannot reach the server.');
    }
    if (failKind == kind) {
      throw const OfflinePlatformException('conflict', 'The server refused this record.');
    }
    accepted.add(_Call(kind, payload));
    return <String, Object?>{'ok': true};
  }

  @override
  Future<Map<String, Object?>?> latestSelfTest(String branchId) async {
    if (offline || loadOffline) {
      throw const OfflinePlatformException('offline', 'This device cannot reach the server.');
    }
    return latest;
  }
}

OcrConfirmationDraft _draft() {
  final extraction = UrduOcrParser.parse(OcrDocumentKind.register, const <OcrLine>[
    OcrLine('نام: محمد احمد', confidence: 92),
  ]);
  return extraction.confirm(confirmations: <String, bool>{'name': true});
}

OfflineSelfTest _allPassSelfTest() => OfflineSelfTest(
      probes: <OfflineProbe>[
        for (final name in requiredOfflineProbes)
          CallbackOfflineProbe(
            name: name,
            check: () async => OfflineProbeResult(
              name: name,
              status: OfflineProbeStatus.pass,
              detail: 'Probe $name answered.',
              checkedAt: DateTime.utc(2027, 4, 10),
            ),
          ),
      ],
    );

Widget _app(Widget home, {bool urdu = false}) => MaterialApp(
      locale: Locale(urdu ? 'ur' : 'en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: appLocalizationsDelegates,
      home: Scaffold(body: home),
    );

Future<void> _pump(
  WidgetTester tester,
  OfflinePlatformScreen screen, {
  bool urdu = false,
}) async {
  tester.view.physicalSize = const Size(1500, 7000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(_app(screen, urdu: urdu));
  await tester.pumpAndSettle();
}

void main() {
  group('OF-03 tier registry', () {
    test('has one valid tier per catalogue feature and never guesses unknown tiers', () {
      final registry = OfflineTierRegistry.catalogue;
      expect(registry.features.length, offlineTierRows.length);
      expect(registry.features.length, greaterThan(500));
      expect(
        registry.countOf(OfflineTier.t1) +
            registry.countOf(OfflineTier.t2) +
            registry.countOf(OfflineTier.t3),
        registry.features.length,
      );
      expect(registry.tierOf('OF-03'), OfflineTier.t1);
      expect(registry.tierOf('OF-08'), OfflineTier.t1);
      expect(registry.tierOf('OF-15'), OfflineTier.t1);
      final unknown = registry.check('ZZ-999', OfflineCapability.cachedRead);
      expect(unknown.allowed, isFalse);
      expect(unknown.reason, 'unknown_feature_tier');
      expect(registry.entryOf('ZZ-999'), isNull);
    });

    test('T1 works offline, T2 queues only and T3 needs the network', () {
      final registry = OfflineTierRegistry.catalogue;
      expect(registry.allows('OF-03', OfflineCapability.localWrite), isTrue);
      expect(registry.allows('OF-03', OfflineCapability.networkOnly), isFalse);

      final t2 = registry.features.firstWhere((entry) => entry.tier == OfflineTier.t2);
      expect(registry.allows(t2.id, OfflineCapability.cachedRead), isTrue);
      expect(registry.allows(t2.id, OfflineCapability.queueIntent), isTrue);
      expect(registry.allows(t2.id, OfflineCapability.replay), isTrue);
      expect(registry.allows(t2.id, OfflineCapability.localWrite), isFalse);

      final t3 = registry.features.firstWhere((entry) => entry.tier == OfflineTier.t3);
      expect(registry.allows(t3.id, OfflineCapability.networkOnly), isTrue);
      expect(registry.allows(t3.id, OfflineCapability.cachedRead), isFalse);
      expect(registry.allows(t3.id, OfflineCapability.queueIntent), isFalse);
      expect(registry.allows(t3.id, OfflineCapability.localWrite), isFalse);
    });
  });

  group('OF-08 Urdu search', () {
    final index = UrduSearchIndex(const <UrduSearchDocument>[
      UrduSearchDocument(
        id: 'student-1',
        title: 'فاطمہ بیگم',
        subtitle: 'کلاس ہشتم',
        keywords: 'کلاس ۸ طالبہ',
      ),
      UrduSearchDocument(
        id: 'student-2',
        title: 'محمد احمد خان',
        subtitle: 'کلاس پنجم',
      ),
    ]);

    test('matches exact text, prefixes, diacritics and Urdu digits', () {
      final exact = index.search('فاطمہ بیگم');
      expect(exact.first.document.id, 'student-1');
      expect(exact.first.confidence, 100);
      expect(index.search('فَاطِمَہ').first.document.id, 'student-1');
      expect(index.search('کلاس 8').map((hit) => hit.document.id), contains('student-1'));
      expect(index.search('احمد').first.document.id, 'student-2');
    });

    test('tolerates one-letter Urdu typos with lower confidence', () {
      final exact = index.search('فاطمہ بیگم').first;
      final fuzzy = index.search('فاطمہ بیگن').first;
      expect(fuzzy.document.id, 'student-1');
      expect(fuzzy.confidence, lessThan(exact.confidence));
      expect(fuzzy.confidence, greaterThanOrEqualTo(UrduSearchIndex.minConfidence));
    });

    test('returns nothing for an empty or unrelated query', () {
      expect(index.search('   '), isEmpty);
      expect(index.search('زید'), isEmpty);
      expect(UrduText.normalize('عَلَی'), 'علی');
      expect(UrduText.normalize('کلاس ۸'), 'کلاس 8');
    });
  });

  group('OF-08 register and CNIC OCR', () {
    test('extracts labelled register fields, flags low confidence and requires human confirmation', () {
      final extraction = UrduOcrParser.parse(OcrDocumentKind.register, const <OcrLine>[
        OcrLine('نام: محمد احمد', confidence: 92),
        OcrLine('والد کا نام: عبداللہ', confidence: 65),
        OcrLine('داخلہ نمبر 1042', confidence: 88),
        OcrLine('کلاس ہشتم', confidence: 80),
        OcrLine('غیر متعلق سطر', confidence: 99),
      ]);
      expect(extraction.fields.map((field) => field.key), <String>[
        'name',
        'guardian',
        'admission_no',
        'class',
      ]);
      expect(extraction.fields.first.confidence, 92);
      expect(extraction.fields[1].needsReview, isTrue);
      expect(extraction.needsReview, isTrue);
      expect(
        () => extraction.confirm(confirmations: <String, bool>{
          'name': true,
          'guardian': false,
          'admission_no': true,
          'class': true,
        }),
        throwsA(isA<OcrReviewException>()),
      );
      final draft = extraction.confirm(
        confirmations: <String, bool>{
          'name': true,
          'guardian': true,
          'admission_no': true,
          'class': true,
        },
        edits: const <String, String>{'class': 'نہم'},
      );
      expect(draft.toFieldsJson(), hasLength(4));
      expect(draft.toFieldsJson().every((field) => field['confirmed'] == true), isTrue);
      expect(draft.toFieldsJson().last['value'], 'نہم');
    });

    test('validates CNIC and reports an empty extraction', () {
      final extraction = UrduOcrParser.parse(OcrDocumentKind.cnic, const <OcrLine>[
        OcrLine('نام: سارہ', confidence: 95),
        OcrLine('شناختی کارڈ نمبر: 35202-1234567-8', confidence: 91),
      ]);
      final cnic = extraction.fields.firstWhere((field) => field.key == 'cnic');
      expect(isValidCnic(cnic.value), isTrue);
      expect(cnic.needsReview, isFalse);
      final draft = extraction.confirm(confirmations: <String, bool>{
        'name': true,
        'cnic': true,
      });
      expect(draft.toFieldsJson().firstWhere((field) => field['key'] == 'cnic')['value'],
          '35202-1234567-8');
      final invalid = UrduOcrParser.parse(OcrDocumentKind.cnic, const <OcrLine>[
        OcrLine('شناختی کارڈ: 12345', confidence: 90),
      ]);
      expect(invalid.fields.single.needsReview, isTrue);
      expect(
        () => invalid.confirm(confirmations: <String, bool>{'cnic': true}),
        throwsA(isA<OcrReviewException>()),
      );
      expect(
        UrduOcrParser.parse(OcrDocumentKind.register, const <OcrLine>[
          OcrLine('کوئی لیبل نہیں', confidence: 90),
        ]).isEmpty,
        isTrue,
      );
    });
  });

  group('OF-15 self-test', () {
    test('a pass needs all eight observed probes and does not upgrade T2 or T3', () async {
      final report = await _allPassSelfTest().run();
      expect(report.checks, hasLength(8));
      expect(report.healthy, isTrue);
      expect(report.overall, OfflineProbeStatus.pass);
      expect(report.allObserved, isTrue);
      expect(report.tierCounts['T1'], OfflineTierRegistry.catalogue.countOf(OfflineTier.t1));
      expect(report.tierCounts['T2'], OfflineTierRegistry.catalogue.countOf(OfflineTier.t2));
      expect(report.tierCounts['T3'], OfflineTierRegistry.catalogue.countOf(OfflineTier.t3));
      final t2 = OfflineTierRegistry.catalogue.features
          .firstWhere((entry) => entry.tier == OfflineTier.t2);
      final t3 = OfflineTierRegistry.catalogue.features
          .firstWhere((entry) => entry.tier == OfflineTier.t3);
      expect(OfflineTierRegistry.catalogue.allows(t2.id, OfflineCapability.localWrite), isFalse);
      expect(OfflineTierRegistry.catalogue.allows(t3.id, OfflineCapability.localWrite), isFalse);
    });

    test('missing, unobserved or failing probes block and are never healthy', () async {
      final missing = await OfflineSelfTest(probes: <OfflineProbe>[]).run();
      expect(missing.healthy, isFalse);
      expect(missing.overall, OfflineProbeStatus.block);
      expect(missing.allObserved, isFalse);
      expect(missing.checks, hasLength(8));
      expect(missing.checks.every((check) => check.remediation.isNotEmpty), isTrue);

      final unobserved = await OfflineSelfTest(
        probes: <OfflineProbe>[
          for (final name in requiredOfflineProbes)
            CallbackOfflineProbe(
              name: name,
              check: () async => OfflineProbeResult(
                name: name,
                status: OfflineProbeStatus.pass,
                detail: 'Claimed without a probe.',
                observed: false,
                checkedAt: DateTime.utc(2027, 4, 10),
              ),
            ),
        ],
      ).run();
      expect(unobserved.healthy, isFalse);
      expect(unobserved.checks.firstWhere((check) => check.name == 'keys').observed, isFalse);

      final throwing = await OfflineSelfTest(
        probes: <OfflineProbe>[
          for (final name in requiredOfflineProbes)
            CallbackOfflineProbe(
              name: name,
              check: () async {
                if (name == 'local_database') throw StateError('database closed');
                return OfflineProbeResult(
                  name: name,
                  status: OfflineProbeStatus.pass,
                  detail: 'Probe $name answered.',
                  checkedAt: DateTime.utc(2027, 4, 10),
                );
              },
            ),
        ],
      ).run();
      expect(throwing.healthy, isFalse);
      final db = throwing.checks.firstWhere((check) => check.name == 'local_database');
      expect(db.status, OfflineProbeStatus.block);
      expect(db.observed, isFalse);
      expect(db.remediation, isNotEmpty);
    });

    test('a warning is reported with remediation and is not healthy', () async {
      final report = await OfflineSelfTest(
        probes: <OfflineProbe>[
          for (final name in requiredOfflineProbes)
            CallbackOfflineProbe(
              name: name,
              check: () async => OfflineProbeResult(
                name: name,
                status: name == 'edge_node'
                    ? OfflineProbeStatus.warn
                    : OfflineProbeStatus.pass,
                detail: 'Probe $name answered.',
                checkedAt: DateTime.utc(2027, 4, 10),
              ),
            ),
        ],
      ).run();
      expect(report.overall, OfflineProbeStatus.warn);
      expect(report.healthy, isFalse);
      final edge = report.checks.firstWhere((check) => check.name == 'edge_node');
      expect(edge.status, OfflineProbeStatus.warn);
      expect(edge.remediation, isNotEmpty);
    });
  });

  group('offline T1 outbox', () {
    test('queues offline and replays the same operation id and payload in order', () async {
      final store = MemoryOfflinePlatformOutboxStore();
      final source = _FakeSource()..offline = true;
      final repo = OfflinePlatformRepository(source: source, outbox: store);
      final queued = await repo.confirmOcr(
        operationId: 'ocr-op-1',
        branchId: 'branch-1',
        draft: _draft(),
      );
      expect(queued.queued, isTrue);
      expect(repo.queuedCount, 1);
      expect((store.read()['entries'] as List).single['opId'], 'ocr-op-1');

      source.offline = false;
      final replay = OfflinePlatformRepository(source: source, outbox: store);
      await replay.flushQueued();
      expect(replay.queuedCount, 0);
      expect(source.accepted.single.kind, 'ocr_confirm');
      expect(source.accepted.single.payload['operationId'], 'ocr-op-1');
      expect(source.accepted.single.payload['branchId'], 'branch-1');
      expect(source.accepted.single.payload['documentKind'], 'register');
      final fields = source.accepted.single.payload['fields'] as List;
      expect(fields.single['confirmed'], isTrue);
    });

    test('a conflict drops the failing entry and throws', () async {
      final store = MemoryOfflinePlatformOutboxStore();
      final source = _FakeSource()..failKind = 'self_test';
      final repo = OfflinePlatformRepository(source: source, outbox: store);
      final report = await _allPassSelfTest().run();
      await expectLater(
        repo.submitSelfTest(
          operationId: 'st-op-1',
          branchId: 'branch-1',
          deviceId: 'device-1',
          report: report,
        ),
        throwsA(isA<OfflinePlatformException>()),
      );
      expect(repo.queuedCount, 0);
    });
  });

  group('offline platform screen', () {
    testWidgets('shows denied without read permission', (tester) async {
      final repo = OfflinePlatformRepository(source: _FakeSource());
      await _pump(
        tester,
        OfflinePlatformScreen(repository: repo, branchId: 'b1', canRead: false),
      );
      expect(find.byKey(const Key('offline-denied')), findsOneWidget);
    });

    testWidgets('shows offline with retry, then loads ready', (tester) async {
      final source = _FakeSource()..loadOffline = true;
      final repo = OfflinePlatformRepository(source: source);
      await _pump(tester, OfflinePlatformScreen(repository: repo, branchId: 'b1'));
      expect(find.byKey(const Key('offline-offline')), findsOneWidget);
      source.loadOffline = false;
      await tester.tap(find.byKey(const Key('offline-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('offline-selftest-empty')), findsOneWidget);
      expect(find.byKey(const Key('offline-tier-counts')), findsOneWidget);
    });

    testWidgets('searches tiers, confirms OCR fields and saves a self-test report', (tester) async {
      final source = _FakeSource();
      final repo = OfflinePlatformRepository(source: source);
      await _pump(
        tester,
        OfflinePlatformScreen(
          repository: repo,
          branchId: 'branch-1',
          selfTest: _allPassSelfTest(),
          captureOcr: () async => const <OcrLine>[
            OcrLine('نام: محمد احمد', confidence: 92),
            OcrLine('کلاس ہشتم', confidence: 78),
          ],
        ),
      );
      expect(find.byKey(const Key('offline-tier-A-01')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('offline-tier-search')), 'offline tier');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('offline-tier-OF-03')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('offline-tier-search')), 'zzzz');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('offline-tier-empty')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('offline-tier-search')), '');
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('offline-ocr-scan')));
      await tester.tap(find.byKey(const Key('offline-ocr-scan')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('offline-ocr-confidence-name')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('offline-ocr-confirm')));
      await tester.tap(find.byKey(const Key('offline-ocr-confirm')));
      await tester.pumpAndSettle();
      expect(find.text('Confirm every field before saving.'), findsOneWidget);
      expect(source.accepted, isEmpty);

      await tester.ensureVisible(find.byKey(const Key('offline-ocr-confirm-name')));
      await tester.tap(find.byKey(const Key('offline-ocr-confirm-name')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('offline-ocr-confirm-class')));
      await tester.tap(find.byKey(const Key('offline-ocr-confirm-class')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('offline-ocr-confirm')));
      await tester.tap(find.byKey(const Key('offline-ocr-confirm')));
      await tester.pumpAndSettle();
      expect(source.accepted.single.kind, 'ocr_confirm');
      expect(find.text('OCR fields confirmed and saved.'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('offline-selftest-run')));
      await tester.tap(find.byKey(const Key('offline-selftest-run')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('offline-selftest-summary')), findsOneWidget);
      expect(find.byKey(const Key('offline-probe-local_database')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('offline-selftest-submit')));
      await tester.tap(find.byKey(const Key('offline-selftest-submit')));
      await tester.pumpAndSettle();
      expect(source.accepted.last.kind, 'self_test');
      expect((source.accepted.last.payload['checks'] as List), hasLength(8));
      expect(find.text('Self-test report saved.'), findsOneWidget);
    });

    testWidgets('read-only role cannot confirm OCR or submit a report', (tester) async {
      final repo = OfflinePlatformRepository(source: _FakeSource());
      await _pump(
        tester,
        OfflinePlatformScreen(
          repository: repo,
          branchId: 'branch-1',
          canWrite: false,
          selfTest: _allPassSelfTest(),
          captureOcr: () async => const <OcrLine>[
            OcrLine('نام: محمد احمد', confidence: 92),
          ],
        ),
      );
      expect(find.byKey(const Key('offline-read-only')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('offline-ocr-scan')));
      await tester.tap(find.byKey(const Key('offline-ocr-scan')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('offline-ocr-confirm')));
      final confirm = tester.widget<FilledButton>(
        find.byKey(const Key('offline-ocr-confirm')),
      );
      expect(confirm.onPressed, isNull);
      await tester.ensureVisible(find.byKey(const Key('offline-selftest-submit')));
      final submit = tester.widget<OutlinedButton>(
        find.byKey(const Key('offline-selftest-submit')),
      );
      expect(submit.onPressed, isNull);
    });

    testWidgets('renders Urdu strings', (tester) async {
      final repo = OfflinePlatformRepository(source: _FakeSource());
      await _pump(
        tester,
        OfflinePlatformScreen(repository: repo, branchId: 'branch-1'),
        urdu: true,
      );
      expect(find.text('آف لائن پلیٹ فارم'), findsOneWidget);
      expect(find.textContaining('T1 آف لائن'), findsOneWidget);
    });
  });
}
