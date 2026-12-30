import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/customisation_studio/setup_readiness_models.dart';
import 'package:campuscore_app/features/customisation_studio/setup_readiness_repository.dart';
import 'package:campuscore_app/features/customisation_studio/setup_readiness_screen.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeSource implements SetupReadinessDataSource {
  _FakeSource(this.meter);

  Map<String, Object?> meter;
  bool offline = false;
  bool loadOffline = false;
  String? failStep;
  String failCode = 'dependency_incomplete';
  String failMessage = 'Finish campus first. classes and sections needs it.';
  String? failConfigCode;
  String failConfigMessage = 'The numbering pattern is invalid.';
  final List<Map<String, Object?>> attempts = <Map<String, Object?>>[];
  final List<Map<String, Object?>> accepted = <Map<String, Object?>>[];
  final List<Map<String, Object?>> configAttempts = <Map<String, Object?>>[];
  final List<Map<String, Object?>> configAccepted = <Map<String, Object?>>[];

  @override
  Future<SetupMeter> loadMeter() async {
    if (offline || loadOffline) {
      throw const SetupReadinessRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    return SetupMeter.fromJson(meter);
  }

  @override
  Future<Map<String, Object?>> saveStep(Map<String, Object?> payload) async {
    attempts.add(Map<String, Object?>.from(payload));
    if (offline) {
      throw const SetupReadinessRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    if (failStep != null && payload['step'] == failStep) {
      throw SetupReadinessRepositoryException(failCode, failMessage);
    }
    accepted.add(Map<String, Object?>.from(payload));
    _apply(payload);
    return payload;
  }

  @override
  Future<Map<String, Object?>> saveConfig(Map<String, Object?> payload) async {
    configAttempts.add(Map<String, Object?>.from(payload));
    if (offline) {
      throw const SetupReadinessRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    }
    if (failConfigCode != null) {
      throw SetupReadinessRepositoryException(
        failConfigCode!,
        failConfigMessage,
      );
    }
    configAccepted.add(Map<String, Object?>.from(payload));
    final formats = <Object?>[];
    for (final item in payload['numbering'] as List<Object?>) {
      final format = Map<String, Object?>.from(item as Map);
      final next = format['nextNumber'] as int? ?? 1;
      formats.add(<String, Object?>{
        ...format,
        'example': setupNumberingExample(
          '${format['pattern'] ?? ''}',
          next,
        ),
      });
    }
    meter = <String, Object?>{
      ...meter,
      'numbering': formats,
      'lateFee': payload['lateFee'],
      'receiptHeader': payload['receiptHeader'],
      'started': true,
      'auditCount': (meter['auditCount'] as int? ?? 0) + 1,
    };
    return Map<String, Object?>.from(payload);
  }

  void _apply(Map<String, Object?> payload) {
    final steps = <Object?>[
      for (final item in meter['steps'] as List<Object?>)
        Map<String, Object?>.from(item as Map),
    ];
    final step = '${payload['step']}';
    final status = '${payload['status']}';
    for (final item in steps.cast<Map<String, Object?>>()) {
      if (item['kind'] != step) continue;
      item['status'] = status;
      item['note'] = status == 'todo' ? '' : '${payload['note'] ?? ''}';
      item['updatedBy'] = status == 'todo' ? '' : 'admin-1';
      item['updatedAt'] = status == 'todo' ? '' : '2027-06-01T09:00:00Z';
    }
    var resolved = 0;
    var next = '';
    for (final item in steps.cast<Map<String, Object?>>()) {
      final statusValue = '${item['status']}';
      if (statusValue == 'done' || statusValue == 'skipped') {
        resolved++;
      } else if (next.isEmpty) {
        next = '${item['kind']}';
      }
    }
    meter = <String, Object?>{
      ...meter,
      'steps': steps,
      'resolved': resolved,
      'readinessPercent': resolved * 100 ~/ 9,
      'complete': resolved == 9,
      'nextStep': next,
      'started': true,
      'auditCount': (meter['auditCount'] as int? ?? 0) + 1,
    };
  }
}

class _PendingSource implements SetupReadinessDataSource {
  final Completer<SetupMeter> _pending = Completer<SetupMeter>();

  @override
  Future<SetupMeter> loadMeter() => _pending.future;

  @override
  Future<Map<String, Object?>> saveStep(Map<String, Object?> payload) async =>
      <String, Object?>{'ok': true};

  @override
  Future<Map<String, Object?>> saveConfig(Map<String, Object?> payload) async =>
      <String, Object?>{'ok': true};
}

Map<String, Object?> _step(
  String kind, {
  String status = 'todo',
  String note = '',
  List<String> dependsOn = const <String>[],
  List<String> unlocks = const <String>[],
}) => <String, Object?>{
  'kind': kind,
  'status': status,
  'note': note,
  'updatedBy': status == 'todo' ? '' : 'admin-1',
  'updatedAt': status == 'todo' ? '' : '2027-06-01T09:00:00Z',
  'dependsOn': dependsOn,
  'unlocks': unlocks,
};

Map<String, Object?> _meter({
  bool started = true,
  Set<String> done = const <String>{},
  Set<String> skipped = const <String>{},
  Map<String, Object?>? lateFee,
  Map<String, Object?>? receiptHeader,
}) {
  final steps = <Object?>[];
  var resolved = 0;
  var next = '';
  for (final kind in setupStepKinds) {
    final status = done.contains(kind)
        ? 'done'
        : skipped.contains(kind)
        ? 'skipped'
        : 'todo';
    if (status != 'todo') {
      resolved++;
    } else if (next.isEmpty) {
      next = kind;
    }
    final index = setupStepKinds.indexOf(kind);
    steps.add(
      _step(
        kind,
        status: status,
        note: kind == 'campus' && status == 'done' ? 'Main campus saved' : '',
        dependsOn: switch (kind) {
          'classes' => <String>['campus'],
          'subjects' || 'fee_plans' || 'students' => <String>['classes'],
          'teachers' => <String>['campus'],
          'id_cards' || 'communication' => <String>['students'],
          'attendance' => <String>['students', 'teachers'],
          _ => const <String>[],
        },
        unlocks: switch (kind) {
          'campus' => <String>['classes', 'teachers'],
          'classes' => <String>['subjects', 'fee_plans', 'students'],
          'teachers' => <String>['attendance'],
          'students' => <String>['id_cards', 'attendance', 'communication'],
          _ => const <String>[],
        },
      ),
    );
    if (index < 0) break;
  }
  return <String, Object?>{
    'generatedAt': '2027-06-01T09:00:00Z',
    'steps': steps,
    'resolved': resolved,
    'total': 9,
    'readinessPercent': resolved * 100 ~/ 9,
    'complete': resolved == 9,
    'nextStep': next,
    'started': started,
    'auditCount': resolved,
    if (lateFee != null) 'lateFee': lateFee,
    if (receiptHeader != null) 'receiptHeader': receiptHeader,
  };
}

Widget _wrap(Widget child, {bool urdu = false}) {
  final locale = Locale(urdu ? 'ur' : 'en');
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: appLocalizationsDelegates,
    theme: CampusCoreTheme.forLocale(CampusCoreTheme.light(), locale),
    home: Scaffold(body: child),
  );
}

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 6000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pump(
  WidgetTester tester,
  SetupReadinessRepository repository, {
  bool canRead = true,
  bool canWrite = true,
  bool urdu = false,
}) async {
  _tallWindow(tester);
  await tester.pumpWidget(
    _wrap(
      SetupReadinessScreen(
        key: UniqueKey(),
        repository: repository,
        canRead: canRead,
        canWrite: canWrite,
      ),
      urdu: urdu,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the meter, next best step, dependencies and steps', (
    tester,
  ) async {
    final source = _FakeSource(
      _meter(done: <String>{'campus'}, skipped: <String>{'subjects'}),
    );
    await _pump(tester, SetupReadinessRepository(source: source));
    expect(find.byKey(const Key('setup-title')), findsOneWidget);
    expect(find.byKey(const Key('setup-percent')), findsOneWidget);
    expect(find.byKey(const Key('setup-meter')), findsOneWidget);
    expect(
      find.textContaining('Next best step: Classes and sections'),
      findsWidgets,
    );
    expect(find.byKey(const Key('setup-step-campus')), findsOneWidget);
    expect(find.byKey(const Key('setup-step-communication')), findsOneWidget);
    expect(find.byKey(const Key('setup-empty')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('setup-depends-classes'))).data,
      contains('Needs: Campus'),
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('setup-unlocks-campus'))).data,
      contains('Unlocks: Classes and sections'),
    );
    expect(find.text('Main campus saved'), findsOneWidget);
    expect(find.byKey(const Key('setup-reopen-campus')), findsOneWidget);
    expect(find.byKey(const Key('setup-done-classes')), findsOneWidget);
    expect(find.byKey(const Key('setup-skip-classes')), findsOneWidget);
  });

  testWidgets('marks a step done, reopens it and skips another', (
    tester,
  ) async {
    final source = _FakeSource(_meter(done: <String>{'campus'}));
    final repo = SetupReadinessRepository(source: source);
    await _pump(tester, repo);
    await tester.enterText(
      find.byKey(const Key('setup-note-classes')),
      'Nursery to Grade 10',
    );
    await tester.tap(find.byKey(const Key('setup-done-classes')));
    await tester.pumpAndSettle();
    expect(source.accepted.last['step'], 'classes');
    expect(source.accepted.last['status'], 'done');
    expect(source.accepted.last['note'], 'Nursery to Grade 10');
    expect(find.byKey(const Key('setup-notice')), findsOneWidget);
    expect(find.byKey(const Key('setup-reopen-classes')), findsOneWidget);

    await tester.tap(find.byKey(const Key('setup-reopen-classes')));
    await tester.pumpAndSettle();
    expect(source.accepted.last['status'], 'todo');
    expect(find.byKey(const Key('setup-done-classes')), findsOneWidget);

    await tester.tap(find.byKey(const Key('setup-skip-subjects')));
    await tester.pumpAndSettle();
    expect(source.accepted.last['step'], 'subjects');
    expect(source.accepted.last['status'], 'skipped');
  });

  testWidgets('shows a dependency refusal and retries after it clears', (
    tester,
  ) async {
    final source = _FakeSource(_meter(done: <String>{'campus'}))
      ..failStep = 'classes';
    await _pump(tester, SetupReadinessRepository(source: source));
    await tester.tap(find.byKey(const Key('setup-done-classes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setup-conflict')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('setup-conflict')),
        matching: find.textContaining('Finish campus first'),
      ),
      findsOneWidget,
    );
    final firstOp = source.attempts.single['operationId'];

    source.failStep = null;
    await tester.tap(find.byKey(const Key('setup-done-classes')));
    await tester.pumpAndSettle();
    expect(source.accepted.single['step'], 'classes');
    expect(source.accepted.single['operationId'], isNot(firstOp));
    expect(find.byKey(const Key('setup-conflict')), findsNothing);
  });

  testWidgets('queues a step offline and replays it with the same op id', (
    tester,
  ) async {
    final source = _FakeSource(_meter());
    final repo = SetupReadinessRepository(source: source);
    await repo.loadMeter();
    source.offline = true;
    await _pump(tester, repo);
    await tester.tap(find.byKey(const Key('setup-skip-campus')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setup-queued')), findsOneWidget);
    expect(find.byKey(const Key('setup-flush')), findsOneWidget);
    expect(repo.queuedCount, 1);
    final queuedOp = source.attempts.single['operationId'];

    source.offline = false;
    await tester.tap(find.byKey(const Key('setup-flush')));
    await tester.pumpAndSettle();
    expect(source.accepted.single['operationId'], queuedOp);
    expect(source.accepted.single['step'], 'campus');
    expect(repo.queuedCount, 0);
    expect(find.byKey(const Key('setup-queued')), findsNothing);
  });

  testWidgets('shows loading, empty, error with retry, denied and read-only', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        SetupReadinessScreen(
          repository: SetupReadinessRepository(source: _PendingSource()),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('setup-title')), findsOneWidget);

    final emptySource = _FakeSource(_meter(started: false));
    await _pump(tester, SetupReadinessRepository(source: emptySource));
    expect(find.byKey(const Key('setup-empty')), findsOneWidget);

    final errorSource = _FakeSource(_meter())..loadOffline = true;
    await _pump(tester, SetupReadinessRepository(source: errorSource));
    expect(find.byKey(const Key('setup-error')), findsOneWidget);
    errorSource.loadOffline = false;
    await tester.tap(find.byKey(const Key('setup-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('setup-error')), findsNothing);
    expect(find.byKey(const Key('setup-percent')), findsOneWidget);

    await _pump(
      tester,
      SetupReadinessRepository(source: _FakeSource(_meter())),
      canRead: false,
    );
    expect(find.byKey(const Key('setup-denied')), findsOneWidget);

    await _pump(
      tester,
      SetupReadinessRepository(source: _FakeSource(_meter())),
      canWrite: false,
    );
    expect(find.byKey(const Key('setup-read-only')), findsOneWidget);
    expect(find.byKey(const Key('setup-done-campus')), findsNothing);
    expect(find.byKey(const Key('setup-skip-campus')), findsNothing);
    expect(find.byKey(const Key('setup-config-save')), findsNothing);
    expect(
      tester.widget<TextField>(
        find.byKey(const Key('setup-receipt-name-latin')),
      ).enabled,
      isFalse,
    );
    expect(find.byKey(const Key('setup-receipt-preview')), findsOneWidget);
  });

  testWidgets('shows the saved snapshot when offline after a good load', (
    tester,
  ) async {
    final source = _FakeSource(_meter(done: <String>{'campus'}));
    final repo = SetupReadinessRepository(source: source);
    await repo.loadMeter();
    source.offline = true;
    await _pump(tester, repo);
    expect(find.byKey(const Key('setup-cached')), findsOneWidget);
    expect(find.byKey(const Key('setup-percent')), findsOneWidget);
    expect(find.byKey(const Key('setup-step-campus')), findsOneWidget);
  });

  testWidgets(
    'numbering examples, late-fee summary and receipt preview update live',
    (tester) async {
      final source = _FakeSource(
        _meter(
          done: <String>{'campus'},
          receiptHeader: <String, Object?>{
            'nameLatin': 'Old School',
            'nameUrdu': 'پرانا اسکول',
            'address': 'Old Road',
            'footer': 'Old footer',
          },
        ),
      );
      await _pump(tester, SetupReadinessRepository(source: source));
      expect(find.byKey(const Key('setup-config-title')), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('setup-receipt-preview-name-latin')),
            )
            .data,
        'Old School',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('setup-receipt-preview-footer')))
            .data,
        'Old footer',
      );

      await tester.enterText(
        find.byKey(const Key('setup-numbering-admission-pattern')),
        'INV-{seq}/{year}',
      );
      await tester.enterText(
        find.byKey(const Key('setup-numbering-admission-next')),
        '15',
      );
      await tester.pump();
      final year = DateTime.now().year.toString().padLeft(4, '0');
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('setup-numbering-admission-example')),
            )
            .data,
        contains('INV-0015/$year'),
      );

      await tester.enterText(
        find.byKey(const Key('setup-receipt-name-latin')),
        'Al Noor School',
      );
      await tester.enterText(
        find.byKey(const Key('setup-receipt-name-urdu')),
        'النور اسکول',
      );
      await tester.enterText(
        find.byKey(const Key('setup-receipt-address')),
        'Main Road, Lahore',
      );
      await tester.enterText(
        find.byKey(const Key('setup-receipt-footer')),
        'Thank you',
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('setup-receipt-preview-name-latin')),
            )
            .data,
        'Al Noor School',
      );
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('setup-receipt-preview-name-urdu')),
            )
            .data,
        'النور اسکول',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('setup-receipt-preview-address')))
            .data,
        'Main Road, Lahore',
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('setup-receipt-preview-footer')))
            .data,
        'Thank you',
      );

      await tester.tap(find.byKey(const Key('setup-late-fee-enabled')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('setup-late-fee-grace')),
        '4',
      );
      await tester.enterText(
        find.byKey(const Key('setup-late-fee-amount')),
        '150.50',
      );
      await tester.pump();
      expect(
        tester
            .widget<Text>(find.byKey(const Key('setup-late-fee-summary')))
            .data,
        contains('PKR 150.50'),
      );
      expect(
        tester
            .widget<Text>(find.byKey(const Key('setup-late-fee-summary')))
            .data,
        contains('After 4 grace days'),
      );
    },
  );

  testWidgets('saves config, validates numbering and replays offline', (
    tester,
  ) async {
    final source = _FakeSource(_meter(done: <String>{'campus'}));
    final repo = SetupReadinessRepository(source: source);
    await _pump(tester, repo);
    await tester.enterText(
      find.byKey(const Key('setup-receipt-name-latin')),
      'Al Noor School',
    );
    await tester.tap(find.byKey(const Key('setup-config-save')));
    await tester.pumpAndSettle();
    expect(source.configAccepted, hasLength(1));
    expect(source.configAccepted.single['numbering'], hasLength(3));
    expect(
      (source.configAccepted.single['receiptHeader'] as Map)['nameLatin'],
      'Al Noor School',
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('setup-notice')),
        matching: find.text('Numbering, late fee and receipt header saved.'),
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('setup-numbering-admission-pattern')),
      'ADM-{year}',
    );
    await tester.tap(find.byKey(const Key('setup-config-save')));
    await tester.pumpAndSettle();
    expect(source.configAccepted, hasLength(1));
    expect(
      find.descendant(
        of: find.byKey(const Key('setup-action-error')),
        matching: find.textContaining('needs {seq} once'),
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('setup-numbering-admission-pattern')),
      '${'A' * 28}{year}{seq}',
    );
    await tester.tap(find.byKey(const Key('setup-config-save')));
    await tester.pumpAndSettle();
    expect(source.configAccepted, hasLength(1));
    expect(
      find.descendant(
        of: find.byKey(const Key('setup-action-error')),
        matching: find.textContaining('40 characters or fewer'),
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.byKey(const Key('setup-numbering-admission-pattern')),
      'ADM-{year}-{seq}',
    );
    source.offline = true;
    await tester.tap(find.byKey(const Key('setup-config-save')));
    await tester.pumpAndSettle();
    expect(repo.queuedCount, 1);
    expect(find.byKey(const Key('setup-queued')), findsOneWidget);
    expect(find.byKey(const Key('setup-config-save')), findsOneWidget);
    final queuedOp = source.configAttempts.last['operationId'];

    source.offline = false;
    await tester.tap(find.byKey(const Key('setup-flush')));
    await tester.pumpAndSettle();
    expect(repo.queuedCount, 0);
    expect(source.configAccepted, hasLength(2));
    expect(source.configAccepted.last['operationId'], queuedOp);
  });

  testWidgets('narrow Urdu RTL layout has no overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = _FakeSource(_meter(done: <String>{'campus'}));
    await tester.pumpWidget(
      _wrap(
        SetupReadinessScreen(
          repository: SetupReadinessRepository(source: source),
          canWrite: true,
        ),
        urdu: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('سیٹ اپ کی تیاری'), findsWidgets);
    expect(find.byKey(const Key('setup-done-classes')), findsOneWidget);
    expect(find.text('مکمل نشان زد کریں'), findsWidgets);
    expect(find.byKey(const Key('setup-config-title')), findsOneWidget);
    expect(find.byKey(const Key('setup-receipt-preview')), findsOneWidget);
  });

  testWidgets(
    'the route opens for tenant admin and branch manager, hidden from teacher',
    (tester) async {
      _tallWindow(tester);
      final source = _FakeSource(_meter(done: <String>{'campus'}));
      final repo = SetupReadinessRepository(source: source);

      await tester.pumpWidget(
        CampusCoreApp(
          initialLocation: '/setup-readiness',
          roles: const <TenantRole>{TenantRole.tenantAdmin},
          setupReadinessRepository: repo,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('setup-title')), findsOneWidget);
      expect(find.byKey(const Key('setup-done-classes')), findsOneWidget);

      await tester.pumpWidget(
        CampusCoreApp(
          key: UniqueKey(),
          initialLocation: '/setup-readiness',
          roles: const <TenantRole>{TenantRole.branchManager},
          setupReadinessRepository: repo,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('setup-title')), findsOneWidget);
      expect(find.byKey(const Key('setup-read-only')), findsOneWidget);
      expect(find.byKey(const Key('setup-done-classes')), findsNothing);

      await tester.pumpWidget(
        CampusCoreApp(
          key: UniqueKey(),
          initialLocation: '/setup-readiness',
          roles: const <TenantRole>{TenantRole.teacher},
          setupReadinessRepository: repo,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('setup-title')), findsNothing);
    },
  );

  test(
    'repository queues config offline, dedupes fresh op ids and refuses reused op ids across kinds',
    () async {
      final source = _FakeSource(_meter())..offline = true;
      final repo = SetupReadinessRepository(source: source);
      final numbering = <SetupNumberingFormat>[
        const SetupNumberingFormat(
          kind: 'admission',
          pattern: 'ADM-{year}-{seq}',
          nextNumber: 1,
        ),
        const SetupNumberingFormat(
          kind: 'receipt',
          pattern: 'RCP-{year}-{seq}',
          nextNumber: 1,
        ),
        const SetupNumberingFormat(
          kind: 'voucher',
          pattern: 'VCH-{year}-{seq}',
          nextNumber: 1,
        ),
      ];
      await repo.saveConfig(
        operationId: 'cfg-1',
        numbering: numbering,
        lateFee: const SetupLateFeeRule(),
        receiptHeader: const SetupReceiptHeader(nameLatin: 'Al Noor'),
      );
      expect(repo.queuedCount, 1);
      await repo.saveConfig(
        operationId: 'cfg-2',
        numbering: numbering,
        lateFee: const SetupLateFeeRule(),
        receiptHeader: const SetupReceiptHeader(nameLatin: 'Al Noor'),
      );
      expect(repo.queuedCount, 1);
      await expectLater(
        repo.saveStep(operationId: 'cfg-1', step: 'campus', status: 'done'),
        throwsA(
          isA<SetupReadinessRepositoryException>().having(
            (error) => error.code,
            'code',
            'operation_conflict',
          ),
        ),
      );
      await expectLater(
        repo.saveConfig(
          operationId: 'cfg-1',
          numbering: numbering,
          lateFee: const SetupLateFeeRule(),
          receiptHeader: const SetupReceiptHeader(nameLatin: 'Other'),
        ),
        throwsA(
          isA<SetupReadinessRepositoryException>().having(
            (error) => error.code,
            'code',
            'operation_conflict',
          ),
        ),
      );
    },
  );

  test(
    'repository refuses a reused operation id with different data',
    () async {
      final source = _FakeSource(_meter())..offline = true;
      final repo = SetupReadinessRepository(source: source);
      await repo.saveStep(
        operationId: 'op-1',
        step: 'campus',
        status: 'skipped',
      );
      await expectLater(
        repo.saveStep(operationId: 'op-1', step: 'campus', status: 'done'),
        throwsA(
          isA<SetupReadinessRepositoryException>().having(
            (error) => error.code,
            'code',
            'operation_conflict',
          ),
        ),
      );
    },
  );

  test('HTTP source maps GET meter and POST step with branch scope', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    String? auth;
    Map<String, Object?>? received;
    Uri? path;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      auth = request.headers.value(HttpHeaders.authorizationHeader);
      path = request.uri;
      if (request.method == 'POST') {
        received = Map<String, Object?>.from(
          jsonDecode(await utf8.decoder.bind(request).join()) as Map,
        );
      }
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(_meter(done: <String>{'campus'})));
      await request.response.close();
    });

    final source = HttpSetupReadinessDataSource(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
      branchId: 'branch-1',
      token: () => 'token-1',
    );
    final meter = await source.loadMeter();
    expect(meter.complete, isFalse);
    expect(meter.steps.length, 9);
    expect(auth, 'Bearer token-1');
    expect(path?.path, '/v1/setup/readiness');
    expect(path?.queryParameters['branchId'], 'branch-1');

    await source.saveStep(<String, Object?>{
      'operationId': 'op-1',
      'step': 'campus',
      'status': 'done',
      'note': 'Saved',
    });
    expect(path?.path, '/v1/setup/readiness/steps');
    expect(received?['branchId'], 'branch-1');
    expect(received?['step'], 'campus');
    expect(received?['status'], 'done');

    await source.saveConfig(<String, Object?>{
      'operationId': 'op-2',
      'numbering': <Map<String, Object?>>[
        <String, Object?>{
          'kind': 'admission',
          'pattern': 'ADM-{year}-{seq}',
          'nextNumber': 1,
        },
        <String, Object?>{
          'kind': 'receipt',
          'pattern': 'RCP-{year}-{seq}',
          'nextNumber': 1,
        },
        <String, Object?>{
          'kind': 'voucher',
          'pattern': 'VCH-{year}-{seq}',
          'nextNumber': 1,
        },
      ],
      'lateFee': <String, Object?>{
        'enabled': true,
        'graceDays': 3,
        'amountMinor': 25000,
        'frequency': 'monthly',
      },
      'receiptHeader': <String, Object?>{
        'nameLatin': 'Al Noor School',
        'nameUrdu': 'النور اسکول',
        'address': 'Main Road',
        'footer': 'Thank you',
      },
    });
    expect(path?.path, '/v1/setup/readiness/config');
    expect(received?['branchId'], 'branch-1');
    expect((received?['lateFee'] as Map)['amountMinor'], 25000);
  });
}
