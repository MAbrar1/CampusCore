import 'package:campuscore_app/features/desktop_workspace/desktop_workspace_repository.dart';
import 'package:campuscore_app/features/desktop_workspace/desktop_workspace_screen.dart';
import 'package:campuscore_app/features/desktop_workspace/prioritized_sync.dart';
import 'package:campuscore_app/features/desktop_workspace/storage_budget.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

DesktopWorkspaceSnapshot _snapshot({
  bool pending = false,
  bool restartRequired = false,
  bool shortfall = false,
  FirstSyncProgress? progress,
}) => DesktopWorkspaceSnapshot(
  currentRoot: '/data/CampusCore',
  role: 'tenant_admin',
  storageBudget: StorageBudgetReport(
    budgetBytes: 1000,
    totalBytes: shortfall ? 1400 : 800,
    protectedBytes: 200,
    reclaimableBytes: 100,
    reclaimedBytes: 0,
    shortfallBytes: shortfall ? 400 : 0,
    plannedEvictions: const <StorageEvictionCandidate>[],
    prefetchOrder: const <FirstSyncPriority>[
      FirstSyncPriority.today,
      FirstSyncPriority.fees,
      FirstSyncPriority.people,
      FirstSyncPriority.history,
    ],
  ),
  firstSyncProgress: progress,
  pendingMigration: pending
      ? const PendingWorkspaceMigration(
          migrationId: 'migration-1',
          fromPath: '/old/CampusCore',
          toPath: '/data/CampusCore',
          state: 'switched',
          startedAt: '2027-01-02T10:00:00Z',
        )
      : null,
  restartRequired: restartRequired,
);

class _FakeRepository implements DesktopWorkspaceRepository {
  _FakeRepository(this.snapshot, {this.failLoads = 0});

  DesktopWorkspaceSnapshot snapshot;
  int failLoads;
  int loadCalls = 0;
  int enforceCalls = 0;
  int finalizeCalls = 0;
  int restartCalls = 0;
  String? relocatedTo;

  @override
  Future<DesktopWorkspaceSnapshot> load() async {
    loadCalls++;
    if (failLoads > 0) {
      failLoads--;
      throw StateError('database closed');
    }
    return snapshot;
  }

  @override
  Future<DesktopWorkspaceSnapshot> enforceStorage() async {
    enforceCalls++;
    snapshot = _snapshot(progress: snapshot.firstSyncProgress);
    return snapshot;
  }

  @override
  Future<DesktopWorkspaceSnapshot> relocate(String targetPath) async {
    relocatedTo = targetPath;
    snapshot = _snapshot(restartRequired: true, progress: snapshot.firstSyncProgress);
    return snapshot;
  }

  @override
  Future<DesktopWorkspaceSnapshot> finalizeRelocation() async {
    finalizeCalls++;
    snapshot = _snapshot(progress: snapshot.firstSyncProgress);
    return snapshot;
  }

  @override
  Future<void> restartWorkspace() async {
    restartCalls++;
  }
}

FirstSyncProgress _progress() => FirstSyncProgress(
  streamKey: 'tenant:branch',
  cursor: 42,
  hasMore: false,
  applied: 10,
  skipped: 2,
  estimatedBytes: 2048,
  counts: const <FirstSyncPriority, int>{
    FirstSyncPriority.today: 4,
    FirstSyncPriority.fees: 3,
    FirstSyncPriority.people: 2,
    FirstSyncPriority.history: 1,
  },
  updatedAt: '2027-01-02T10:00:00Z',
);

Future<void> _pump(
  WidgetTester tester,
  DesktopWorkspaceRepository repository, {
  bool canWrite = true,
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = const Size(1200, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: CampusCoreTheme.light(),
    locale: locale,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: DesktopWorkspaceScreen(
        repository: repository,
        canWrite: canWrite,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows relocation storage and first-sync progress', (tester) async {
    final repo = _FakeRepository(_snapshot(progress: _progress()));
    await _pump(tester, repo);

    expect(find.byKey(const Key('desktop-workspace-content')), findsOneWidget);
    expect(find.textContaining('/data/CampusCore'), findsOneWidget);
    expect(find.byKey(const Key('workspace-storage-summary')), findsOneWidget);
    expect(find.byKey(const Key('workspace-prefetch-order')), findsOneWidget);
    expect(find.byKey(const Key('workspace-first-sync-progress')), findsOneWidget);
    expect(find.textContaining('First sync complete'), findsOneWidget);
    expect(find.textContaining('Cursor 42'), findsOneWidget);
    expect(find.byKey(const Key('workspace-first-sync-empty')), findsNothing);
  });

  testWidgets('relocates, shows restart action and calls finalize', (tester) async {
    final repo = _FakeRepository(_snapshot(pending: true));
    await _pump(tester, repo);

    expect(find.byKey(const Key('workspace-finalize')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-finalize')));
    await tester.pumpAndSettle();
    expect(repo.finalizeCalls, 1);

    await tester.enterText(
      find.byKey(const Key('workspace-target-path')),
      '/new/CampusCore',
    );
    await tester.ensureVisible(find.byKey(const Key('workspace-relocate')));
    await tester.tap(find.byKey(const Key('workspace-relocate')));
    await tester.pumpAndSettle();

    expect(repo.relocatedTo, '/new/CampusCore');
    expect(find.byKey(const Key('workspace-relocation-success')), findsOneWidget);
    expect(find.byKey(const Key('workspace-restart-card')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('workspace-restart')));
    await tester.tap(find.byKey(const Key('workspace-restart')));
    await tester.pump();
    expect(repo.restartCalls, 1);
  });

  testWidgets('shows shortfall, enforces storage and handles load retry', (tester) async {
    final repo = _FakeRepository(_snapshot(shortfall: true), failLoads: 1);
    await _pump(tester, repo);
    expect(find.byKey(const Key('desktop-workspace-error')), findsOneWidget);

    await tester.tap(find.byKey(const Key('desktop-workspace-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-storage-shortfall')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('workspace-enforce-storage')));
    await tester.tap(find.byKey(const Key('workspace-enforce-storage')));
    await tester.pumpAndSettle();
    expect(repo.enforceCalls, 1);
    expect(find.byKey(const Key('workspace-storage-shortfall')), findsNothing);
  });

  testWidgets('read-only role sees the data but not write actions', (tester) async {
    final repo = _FakeRepository(_snapshot(progress: _progress()));
    await _pump(tester, repo, canWrite: false);

    expect(find.byKey(const Key('workspace-readonly-note')), findsOneWidget);
    expect(find.byKey(const Key('workspace-relocate')), findsNothing);
    expect(find.byKey(const Key('workspace-enforce-storage')), findsNothing);
    expect(find.byKey(const Key('workspace-first-sync-progress')), findsOneWidget);
  });

  testWidgets('shows the Urdu screen in RTL', (tester) async {
    final repo = _FakeRepository(_snapshot(progress: _progress()));
    await _pump(tester, repo, locale: const Locale('ur'));

    expect(find.text('ڈیسک ٹاپ ورک اسپیس'), findsWidgets);
    expect(find.text('پہلی ہم آہنگی مکمل'), findsOneWidget);
    final direction = Directionality.of(
      tester.element(find.byKey(const Key('desktop-workspace-content'))),
    );
    expect(direction, TextDirection.rtl);
  });
}
