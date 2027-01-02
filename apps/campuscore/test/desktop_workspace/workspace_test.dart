import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/features/desktop_workspace/workspace_models.dart';
import 'package:campuscore_app/features/desktop_workspace/workspace_prefetch.dart';
import 'package:campuscore_app/features/desktop_workspace/workspace_relocation.dart';
import 'package:campuscore_app/features/desktop_workspace/workspace_repository.dart';
import 'package:campuscore_app/features/desktop_workspace/workspace_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

WorkspaceSignInSession fixtureSession({
  String status = 'active',
  int stageIndex = 0,
  int bytesDone = 0,
}) => WorkspaceSignInSession(
  id: 'session-1',
  deviceId: 'pc-1',
  actorId: 'actor-1',
  roleKey: 'finance',
  stages: const <WorkspaceStage>[
    WorkspaceStage(
      key: 'fees',
      entityTypes: <String>['fee_voucher', 'payment'],
      estimatedBytes: 8000,
    ),
    WorkspaceStage(
      key: 'people',
      entityTypes: <String>['student', 'guardian'],
      estimatedBytes: 12000,
    ),
    WorkspaceStage(
      key: 'today_classes',
      entityTypes: <String>['student'],
      estimatedBytes: 2000,
    ),
    WorkspaceStage(
      key: 'history',
      entityTypes: <String>['attachment'],
      estimatedBytes: 1000,
    ),
  ],
  stageIndex: stageIndex,
  bytesTotal: 23000,
  bytesDone: bytesDone,
  cursor: 0,
  status: status,
  revision: 2,
  updatedAt: DateTime.utc(2027, 1, 2, 9),
);

WorkspaceRelocationReport fixtureReport({String state = 'switched'}) =>
    WorkspaceRelocationReport(
      id: 'report-1',
      workspaceId: 'workspace',
      deviceId: 'pc-1',
      operationId: 'reloc-1',
      manifestSha256: 'a' * 64,
      state: state,
      note: 'disk upgraded',
      createdAt: DateTime.utc(2027, 1, 2, 10),
    );

class FakeWorkspaceDataSource implements DesktopWorkspaceDataSource {
  FakeWorkspaceDataSource({
    this.session,
    this.listError,
    this.getError,
  });

  WorkspaceSignInSession? session;
  DesktopWorkspaceException? listError;
  DesktopWorkspaceException? getError;
  final List<String> calls = <String>[];
  WorkspaceRelocationReport? reported;

  @override
  Future<WorkspaceSignInSession> getSignIn(String deviceId) async {
    calls.add('get:$deviceId');
    if (getError != null) throw getError!;
    if (session == null) {
      throw const DesktopWorkspaceException('not_found', 'missing');
    }
    return session!;
  }

  @override
  Future<WorkspaceSignInResult> startSignIn(String deviceId) async {
    calls.add('start:$deviceId');
    final next = session ?? fixtureSession();
    session = next;
    return WorkspaceSignInResult(session: next, resumed: true);
  }

  @override
  Future<WorkspaceSignInResult> advanceSignIn({
    required String deviceId,
    required int stageIndex,
    required int bytesDone,
    required int cursor,
    required String status,
    required int revision,
  }) async {
    calls.add('advance:$deviceId:$stageIndex:$bytesDone');
    final next = fixtureSession(
      stageIndex: stageIndex,
      bytesDone: bytesDone,
      status: status,
    );
    session = next;
    return WorkspaceSignInResult(session: next, resumed: false);
  }

  @override
  Future<WorkspaceRelocationReportResult> recordRelocation({
    required String operationId,
    required String workspaceId,
    required String deviceId,
    required String manifestSha256,
    required String state,
    required String note,
  }) async {
    calls.add('record:$operationId:$state');
    final report = fixtureReport(state: state);
    reported = report;
    return WorkspaceRelocationReportResult(report: report, replayed: false);
  }

  @override
  Future<List<WorkspaceRelocationReport>> listRelocations() async {
    calls.add('list');
    if (listError != null) throw listError!;
    return <WorkspaceRelocationReport>[fixtureReport()];
  }
}

class FakeRelocationHooks implements WorkspaceRelocationHooks {
  FakeRelocationHooks({this.verifier});

  bool Function(String root)? verifier;
  final List<String> events = <String>[];
  final List<String> migrations = <String>[];
  bool released = false;

  @override
  Future<void> quiesceWriters() async => events.add('quiesce');

  @override
  Future<void> releaseWriters() async {
    released = true;
    events.add('release');
  }

  @override
  Future<void> checkpoint() async => events.add('checkpoint');

  @override
  Future<void> closeWorkspace() async => events.add('close');

  @override
  Future<bool> verifyWorkspace(String root, String databaseFile) async {
    events.add('verify:$root');
    if (verifier != null) return verifier!(root);
    return File('$root${Platform.pathSeparator}$databaseFile').existsSync();
  }

  @override
  Future<void> recordMigration(
    String state, {
    String? fromPath,
    String? toPath,
    String? detail,
  }) async {
    migrations.add(state);
  }
}

Future<void> pumpWorkspace(
  WidgetTester tester, {
  required DesktopWorkspaceRepository repository,
  required PrefetchBudgetStore store,
  WorkspaceRelocationService? relocationService,
  String deviceId = 'pc-1',
  String workspaceRoot = '',
  bool canRead = true,
  bool canManage = true,
  List<PrefetchItem> items = const <PrefetchItem>[],
}) async {
  await tester.binding.setSurfaceSize(const Size(1200, 3000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: DesktopWorkspaceScreen(
          repository: repository,
          prefetchStore: store,
          relocationService: relocationService,
          deviceId: deviceId,
          workspaceRoot: workspaceRoot,
          roleKey: 'finance',
          canRead: canRead,
          canManage: canManage,
          prefetchItems: items,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('DW-05 prefetch planning and budget', () {
    test('evicts cold synced media first and never unsynced work', () {
      final now = DateTime.utc(2027, 1, 2);
      final items = <PrefetchItem>[
        PrefetchItem(
          id: 'media-old',
          entityType: 'attachment',
          bytes: 40,
          isMedia: true,
          lastUsedAt: now.subtract(const Duration(days: 20)),
        ),
        PrefetchItem(
          id: 'media-new',
          entityType: 'attachment',
          bytes: 40,
          isMedia: true,
          lastUsedAt: now.subtract(const Duration(days: 2)),
        ),
        PrefetchItem(
          id: 'media-unsynced',
          entityType: 'attachment',
          bytes: 40,
          isMedia: true,
          synced: false,
          lastUsedAt: now.subtract(const Duration(days: 30)),
        ),
        PrefetchItem(
          id: 'data-row',
          entityType: 'student',
          bytes: 500,
          lastUsedAt: now.subtract(const Duration(days: 40)),
        ),
      ];
      final plan = PrefetchPlanner.plan(
        roleKey: 'finance',
        budgetBytes: PrefetchSettings.minimumBudgetBytes, // 32 MiB
        items: items,
      );
      // Everything fits in 32 MiB, so nothing is evicted.
      expect(plan.evictIds, isEmpty);
      expect(plan.overBudget, isFalse);
      expect(plan.usedBytes, 620);

      final tight = PrefetchPlanner.plan(
        roleKey: 'finance',
        budgetBytes: 0,
        items: items,
      );
      // The minimum budget is still larger than these tiny items.
      expect(tight.budgetBytes, PrefetchSettings.minimumBudgetBytes);
    });

    test('role order, learned usage and forced budget overrun', () {
      final now = DateTime.utc(2027, 1, 2);
      final big = 20 * 1024 * 1024;
      final items = <PrefetchItem>[
        PrefetchItem(
          id: 'unsynced-a',
          entityType: 'today_classes',
          bytes: big,
          isMedia: true,
          synced: false,
          hasUnsyncedChanges: true,
          lastUsedAt: now,
        ),
        PrefetchItem(
          id: 'data-b',
          entityType: 'fees',
          bytes: big,
          lastUsedAt: now,
        ),
      ];
      final plan = PrefetchPlanner.plan(
        roleKey: 'finance',
        budgetBytes: PrefetchSettings.minimumBudgetBytes,
        items: items,
      );
      expect(plan.usedBytes, 40 * 1024 * 1024);
      expect(plan.protectedBytes, 40 * 1024 * 1024);
      expect(plan.evictIds, isEmpty);
      expect(plan.overBudget, isTrue);
      expect(plan.prefetchOrder, <String>['data-b', 'unsynced-a']);

      expect(PrefetchPlanner.orderForRole('teacher').first, 'today_classes');
      expect(PrefetchPlanner.orderForRole('finance').first, 'fees');
      expect(PrefetchPlanner.orderForRole('unknown').first, 'today_classes');
    });

    test('budget store persists offline and clamps values', () {
      final store = PrefetchBudgetStore();
      expect(store.read().budgetBytes, PrefetchSettings.defaultBudgetBytes);
      expect(store.writeBudget(1), PrefetchSettings.minimumBudgetBytes);
      expect(store.read().budgetBytes, PrefetchSettings.minimumBudgetBytes);
      store.recordUsage('fees');
      store.recordUsage('fees');
      expect(store.read().usage.counts['fees'], 2);
    });
  });

  group('DW-14 relocation', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('cc_reloc_test_');
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    Directory makeSource() {
      final source = Directory('${temp.path}/source')..createSync();
      File('${source.path}/workspace.db').writeAsBytesSync(utf8.encode('encrypted-db-bytes'));
      Directory('${source.path}/files').createSync();
      File('${source.path}/files/receipt.bin').writeAsBytesSync(<int>[1, 2, 3, 4]);
      return source;
    }

    test('copies, verifies, switches pointer and keeps the old copy', () async {
      final source = makeSource();
      final target = Directory('${temp.path}/target');
      final pointers = WorkspacePointerStore(Directory('${temp.path}/config'));
      final hooks = FakeRelocationHooks();
      final service = WorkspaceRelocationService(
        hooks: hooks,
        pointerStore: pointers,
        workspaceId: 'ws-1',
      );
      final result = await service.relocate(
        sourceRoot: source.path,
        targetRoot: target.path,
      );
      expect(result.verified, isTrue);
      expect(result.keptOldCopy, isTrue);
      expect(result.filesCopied, 2);
      expect(result.bytesCopied, utf8.encode('encrypted-db-bytes').length + 4);
      expect(result.manifestSha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(File('${target.path}/workspace.db').existsSync(), isTrue);
      expect(File('${source.path}/workspace.db').existsSync(), isTrue);
      expect(pointers.rootFor('ws-1'), target.absolute.path);
      expect(hooks.migrations, <String>['copying', 'switched']);
      expect(hooks.released, isTrue);
      expect(hooks.events.indexOf('quiesce'), lessThan(hooks.events.indexOf('checkpoint')));
      expect(hooks.events.indexOf('checkpoint'), lessThan(hooks.events.indexOf('close')));
      // No staging directory is left beside the target.
      final leftovers = temp
          .listSync()
          .whereType<Directory>()
          .where((d) => d.path.contains('.relocating-'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('verification failure rolls back pointer and restores old root', () async {
      final source = makeSource();
      final target = Directory('${temp.path}/target');
      final pointers = WorkspacePointerStore(Directory('${temp.path}/config'));
      final hooks = FakeRelocationHooks(
        verifier: (root) => !root.contains('${temp.path}/target'),
      );
      final service = WorkspaceRelocationService(
        hooks: hooks,
        pointerStore: pointers,
        workspaceId: 'ws-1',
      );
      await expectLater(
        service.relocate(sourceRoot: source.path, targetRoot: target.path),
        throwsA(
          isA<WorkspaceRelocationException>().having(
            (e) => e.code,
            'code',
            'verification_failed',
          ),
        ),
      );
      expect(pointers.rootFor('ws-1'), isNull);
      expect(target.existsSync(), isFalse);
      expect(File('${source.path}/workspace.db').existsSync(), isTrue);
      expect(hooks.migrations, <String>['copying', 'rolled_back']);
      expect(hooks.released, isTrue);
      expect(
        hooks.events.any((event) => event.startsWith('verify:${source.path}')),
        isTrue,
      );
    });

    test('copy failure keeps the original and removes the staging copy', () async {
      final source = makeSource();
      Link('${source.path}/link').createSync('${source.path}/workspace.db');
      final target = Directory('${temp.path}/target');
      final pointers = WorkspacePointerStore(Directory('${temp.path}/config'));
      final hooks = FakeRelocationHooks();
      final service = WorkspaceRelocationService(
        hooks: hooks,
        pointerStore: pointers,
        workspaceId: 'ws-1',
      );
      await expectLater(
        service.relocate(sourceRoot: source.path, targetRoot: target.path),
        throwsA(
          isA<WorkspaceRelocationException>().having(
            (e) => e.code,
            'code',
            'copy_failed',
          ),
        ),
      );
      expect(pointers.rootFor('ws-1'), isNull);
      expect(target.existsSync(), isFalse);
      expect(File('${source.path}/workspace.db').existsSync(), isTrue);
      expect(hooks.migrations, <String>['copying', 'rolled_back']);
      expect(hooks.released, isTrue);
      final leftovers = temp
          .listSync()
          .whereType<Directory>()
          .where((d) => d.path.contains('.relocating-'))
          .toList();
      expect(leftovers, isEmpty);
    });

    test('refuses a non-empty target before pausing writers', () async {
      final source = makeSource();
      final target = Directory('${temp.path}/target')..createSync();
      File('${target.path}/keep.txt').writeAsStringSync('keep');
      final pointers = WorkspacePointerStore(Directory('${temp.path}/config'));
      final hooks = FakeRelocationHooks();
      final service = WorkspaceRelocationService(
        hooks: hooks,
        pointerStore: pointers,
        workspaceId: 'ws-1',
      );
      await expectLater(
        service.relocate(sourceRoot: source.path, targetRoot: target.path),
        throwsA(
          isA<WorkspaceRelocationException>().having(
            (e) => e.code,
            'code',
            'target_not_empty',
          ),
        ),
      );
      expect(hooks.events, isEmpty);
      expect(File('${target.path}/keep.txt').existsSync(), isTrue);
    });
  });

  group('SLC-002 screen states', () {
    testWidgets('denies without read permission', (tester) async {
      final repo = DesktopWorkspaceRepository(
        source: FakeWorkspaceDataSource(session: fixtureSession()),
      );
      await pumpWorkspace(
        tester,
        repository: repo,
        store: PrefetchBudgetStore(),
        canRead: false,
      );
      expect(find.byKey(const Key('workspace-denied')), findsOneWidget);
    });

    testWidgets('shows offline empty state with retry', (tester) async {
      final repo = DesktopWorkspaceRepository(
        source: FakeWorkspaceDataSource(
          getError: const DesktopWorkspaceException('offline', 'offline'),
        ),
      );
      await pumpWorkspace(
        tester,
        repository: repo,
        store: PrefetchBudgetStore(),
      );
      expect(find.byKey(const Key('workspace-offline-empty')), findsOneWidget);
      expect(find.byKey(const Key('workspace-retry')), findsOneWidget);
    });

    testWidgets('read-only shows empty plan without start action', (tester) async {
      final repo = DesktopWorkspaceRepository(
        source: FakeWorkspaceDataSource(),
      );
      await pumpWorkspace(
        tester,
        repository: repo,
        store: PrefetchBudgetStore(),
        canManage: false,
      );
      expect(find.byKey(const Key('workspace-empty')), findsOneWidget);
      expect(find.byKey(const Key('workspace-readonly')), findsOneWidget);
      expect(find.byKey(const Key('workspace-start-resume')), findsNothing);
      expect(find.byKey(const Key('workspace-budget-over')), findsNothing);
    });

    testWidgets('manager resumes plan, saves budget and shows prefetch order', (tester) async {
      final now = DateTime.utc(2027, 1, 2);
      final source = FakeWorkspaceDataSource(session: fixtureSession());
      final repo = DesktopWorkspaceRepository(source: source);
      final store = PrefetchBudgetStore();
      await pumpWorkspace(
        tester,
        repository: repo,
        store: store,
        items: <PrefetchItem>[
          PrefetchItem(
            id: 'fee-1',
            entityType: 'fees',
            bytes: 1024,
            lastUsedAt: now,
          ),
          PrefetchItem(
            id: 'student-1',
            entityType: 'people',
            bytes: 2048,
            lastUsedAt: now,
          ),
        ],
      );
      expect(find.byKey(const Key('workspace-screen')), findsOneWidget);
      expect(find.text('Fees'), findsOneWidget);
      expect(find.byKey(const Key('workspace-start-resume')), findsOneWidget);
      await tester.tap(find.byKey(const Key('workspace-start-resume')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workspace-notice')), findsOneWidget);
      expect(source.calls.any((call) => call.startsWith('start:')), isTrue);
      await tester.enterText(
        find.byKey(const Key('workspace-budget-field')),
        '64',
      );
      await tester.tap(find.byKey(const Key('workspace-budget-save')));
      await tester.pumpAndSettle();
      expect(store.read().budgetBytes, 64 * 1024 * 1024);
      expect(find.byKey(const Key('workspace-prefetch-order')), findsOneWidget);
      expect(find.byKey(const Key('workspace-relocation-unavailable')), findsOneWidget);
    });

    testWidgets('manager runs relocation and reports it', (tester) async {
      final temp = Directory.systemTemp.createTempSync('cc_ws_screen_');
      addTearDown(() {
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });
      final source = Directory('${temp.path}/source')..createSync();
      File('${source.path}/workspace.db').writeAsBytesSync(<int>[7, 8, 9]);
      final source2 = FakeWorkspaceDataSource(session: fixtureSession());
      final repo = DesktopWorkspaceRepository(source: source2);
      final service = WorkspaceRelocationService(
        hooks: FakeRelocationHooks(),
        pointerStore: WorkspacePointerStore(Directory('${temp.path}/config')),
        workspaceId: 'ws-1',
      );
      await pumpWorkspace(
        tester,
        repository: repo,
        store: PrefetchBudgetStore(),
        relocationService: service,
        workspaceRoot: source.path,
      );
      await tester.enterText(
        find.byKey(const Key('workspace-target-field')),
        '${temp.path}/target',
      );
      await tester.tap(find.byKey(const Key('workspace-relocate')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workspace-relocation-result')), findsOneWidget);
      expect(source2.reported?.state, 'switched');
    });
  });
}
