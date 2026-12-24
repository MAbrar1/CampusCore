import 'dart:async';

import 'package:campuscore_app/features/sync/sync_centre_models.dart';
import 'package:campuscore_app/features/sync/sync_centre_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _now = DateTime.utc(2026, 12, 11, 10);

class FakeSyncRepository implements SyncCentreRepository {
  FakeSyncRepository(this.snapshot);

  SyncCentreSnapshot snapshot;
  Object? error;
  Completer<SyncCentreSnapshot>? gate;
  int loads = 0;
  final List<(String, ConflictChoice)> resolutions = <(String, ConflictChoice)>[];

  @override
  Future<SyncCentreSnapshot> load() {
    loads++;
    if (gate != null) return gate!.future;
    if (error != null) return Future<SyncCentreSnapshot>.error(error!);
    return Future<SyncCentreSnapshot>.value(snapshot);
  }

  @override
  Future<SyncResolution> resolveWithNewOperation({
    required String conflictId,
    required ConflictChoice choice,
  }) async {
    resolutions.add((conflictId, choice));
    return const SyncResolution(operationId: 'op-new', revision: 9);
  }
}

Widget harness(SyncCentreRepository repository) => MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: CampusCoreTheme.light(),
      home: Scaffold(
        body: SyncCentreScreen(repository: repository, now: _now),
      ),
    );

SyncCentreSnapshot ready({SyncConnectivity connectivity = SyncConnectivity.online}) =>
    SyncCentreSnapshot(
      queuedCount: 2,
      oldestAge: const Duration(minutes: 38),
      lastSyncAt: _now.subtract(const Duration(minutes: 2)),
      connectivity: connectivity,
      leaseState: DeviceLeaseState.valid,
      leaseExpiresIn: const Duration(days: 6),
      outbox: const [
        SyncOutboxEntry(
          operationId: 'op-1',
          label: 'Fee receipt · Sample One',
          kind: 'Money · append-only',
          state: OutboxEntryState.queued,
          attempts: 0,
          age: Duration(minutes: 38),
        ),
        SyncOutboxEntry(
          operationId: 'op-2',
          label: 'Attendance · 7-B',
          kind: 'Needs review rule',
          state: OutboxEntryState.sending,
          attempts: 1,
          age: Duration(minutes: 4),
        ),
      ],
    );

SyncCentreSnapshot withConflict() => ready().copyWith(
      conflicts: const [
        SyncConflict(
          id: 'c1',
          recordLabel: 'Attendance · 7-B · 2 Dec',
          localSummary: 'Hassan: Late',
          cloudSummary: 'Hassan: Absent',
          localRevision: 4,
          cloudRevision: 5,
          age: Duration(minutes: 12),
        ),
      ],
    );

void main() {
  testWidgets('loading state shows a progress indicator', (tester) async {
    final repo = FakeSyncRepository(ready())..gate = Completer<SyncCentreSnapshot>();
    await tester.pumpWidget(harness(repo));
    await tester.pump();
    expect(find.byKey(const Key('sync-loading')), findsOneWidget);

    repo.gate!.complete(ready());
    await tester.pumpAndSettle();
    expect(find.text('Sync centre'), findsOneWidget);
  });

  testWidgets('error state offers a retry', (tester) async {
    final repo = FakeSyncRepository(ready())..error = StateError('disk');
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync-error')), findsOneWidget);
    expect(find.text('Something went wrong'), findsOneWidget);

    await tester.tap(find.byKey(const Key('sync-retry')));
    await tester.pumpAndSettle();
    expect(repo.loads, 2);
  });

  testWidgets('denied state names the problem without data', (tester) async {
    final repo = FakeSyncRepository(ready())..error = const SyncCentreDeniedException();
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();
    expect(find.text('You do not have access'), findsOneWidget);
    expect(find.byKey(const Key('sync-metric-queued')), findsNothing);
  });

  testWidgets('empty state is honest when nothing is queued', (tester) async {
    final repo = FakeSyncRepository(const SyncCentreSnapshot.unwired());
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync-empty')), findsOneWidget);
    expect(find.text('All changes are in'), findsOneWidget);
  });

  testWidgets('ready state shows queued count, oldest age, last sync and outbox', (tester) async {
    final repo = FakeSyncRepository(ready());
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();

    expect(find.text('Queued changes'), findsOneWidget);
    expect(find.text('Oldest 38 minutes ago'), findsOneWidget);
    expect(find.text('2 minutes ago'), findsOneWidget);
    expect(find.text('Cloud reachable'), findsOneWidget);
    expect(find.text('Valid'), findsOneWidget);
    expect(find.byKey(const Key('sync-outbox-op-1')), findsOneWidget);
    expect(find.text('Queued'), findsOneWidget);
    expect(find.text('Sending'), findsOneWidget);
    expect(find.text('1 attempt'), findsOneWidget);
  });

  testWidgets('offline banner names what still works', (tester) async {
    final repo = FakeSyncRepository(ready(connectivity: SyncConnectivity.offline));
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('sync-offline-banner')), findsOneWidget);
    expect(find.text('No internet'), findsWidgets);
    expect(
      find.textContaining('Attendance, fee collection, gate scans and marks still work'),
      findsOneWidget,
    );
  });

  testWidgets('expired lease shows the read-only notice', (tester) async {
    final repo = FakeSyncRepository(
      ready().copyWith(leaseState: DeviceLeaseState.readOnly),
    );
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync-readonly-banner')), findsOneWidget);
    expect(find.text('Read only'), findsWidgets);
  });

  testWidgets('conflict card shows both versions and the choice appends a new operation',
      (tester) async {
    final repo = FakeSyncRepository(withConflict());
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('sync-conflict-c1')), findsOneWidget);
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('Hassan: Late'), findsOneWidget);
    expect(find.text('Cloud'), findsOneWidget);
    expect(find.text('Hassan: Absent'), findsOneWidget);
    expect(find.textContaining('never edited'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('sync-keep-local-c1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sync-keep-local-c1')));
    await tester.pumpAndSettle();

    expect(repo.resolutions, [('c1', ConflictChoice.keepLocal)]);
    expect(find.text('Saved as a new change.'), findsOneWidget);
    expect(find.byKey(const Key('sync-conflict-c1')), findsNothing);
  });

  testWidgets('keeping the cloud version also sends a new operation', (tester) async {
    final repo = FakeSyncRepository(withConflict());
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('sync-keep-server-c1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sync-keep-server-c1')));
    await tester.pumpAndSettle();
    expect(repo.resolutions, [('c1', ConflictChoice.keepServer)]);
  });

  testWidgets('a failed resolution keeps the conflict visible', (tester) async {
    final repo = _FailingResolutionRepository(withConflict());
    await tester.pumpWidget(harness(repo));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('sync-keep-local-c1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sync-keep-local-c1')));
    await tester.pumpAndSettle();

    expect(find.text('The choice could not be saved. Try again.'), findsOneWidget);
    expect(find.byKey(const Key('sync-conflict-c1')), findsOneWidget);
  });
}

class _FailingResolutionRepository extends FakeSyncRepository {
  _FailingResolutionRepository(super.snapshot);

  @override
  Future<SyncResolution> resolveWithNewOperation({
    required String conflictId,
    required ConflictChoice choice,
  }) async {
    throw StateError('outbox full');
  }
}
