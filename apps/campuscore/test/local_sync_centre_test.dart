import 'package:campuscore_app/features/sync/local_sync_centre_repository.dart';
import 'package:campuscore_app/features/sync/sync_centre_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_sync_client/campuscore_sync_store.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_sync_session.dart';

const _tenant = 'tenant-fake-1';
const _branch = 'branch-fake-1';
const _actor = 'actor-fake-1';
const _device = 'device-fake-1';
const _entity = 'attendance-fake-1';
final DateTime _now = DateTime.utc(2026, 12, 11, 10);
final DateTime _conflictAt = DateTime.utc(2026, 12, 11, 9, 48);

FakeSyncSession seeded() {
  final session = FakeSyncSession()
    ..seedEntity(
      tenant: _tenant,
      branch: _branch,
      type: 'attendance_event',
      id: _entity,
      revision: 3,
      payloadJson: '{"status":"late"}',
    )
    ..seedOutbox(
      operationId: 'op-old',
      tenant: _tenant,
      branch: _branch,
      type: 'attendance_event',
      id: _entity,
      operationType: 'append',
      baseRevision: 2,
      payloadJson: '{"status":"late"}',
      state: 'conflict',
      createdAt: '2026-12-11T09:22:00.000Z',
    )
    ..seedOutbox(
      operationId: 'op-done',
      tenant: _tenant,
      branch: _branch,
      type: 'attendance_event',
      id: _entity,
      operationType: 'append',
      baseRevision: 1,
      payloadJson: '{"status":"present"}',
      state: 'accepted',
      createdAt: '2026-12-11T09:30:00.000Z',
    )
    ..seedConflict(
      conflictId: 'conflict-1',
      operationId: 'op-old',
      type: 'attendance_event',
      id: _entity,
      policyCode: 'attendance',
      localPayloadJson: '{"status":"late"}',
      canonicalPayloadJson: '{"status":"absent"}',
      createdAt: _conflictAt.toIso8601String(),
    );
  return session;
}

LocalSyncStore storeOver(FakeSyncSession session, {String Function()? newOperationId}) =>
    LocalSyncStore(
      execute: session.execute,
      select: session.select,
      context: OutboxWriteContext(
        tenantId: _tenant,
        branchId: _branch,
        actorId: _actor,
        deviceId: _device,
        schemaVersion: 1,
      ),
      clock: () => _now,
      newOperationId: newOperationId ?? () => 'op-new-1',
    );

void main() {
  test('load reads the real outbox and open conflicts', () {
    final session = seeded();
    final snapshot = storeOver(session).load();

    expect(snapshot.queuedCount, 1); // op-old is conflict; op-done is accepted
    expect(snapshot.oldestAge, const Duration(minutes: 38));
    expect(snapshot.lastSyncAt, DateTime.utc(2026, 12, 11, 9, 30));
    expect(snapshot.outbox.map((entry) => entry.operationId), ['op-old', 'op-done']);
    expect(snapshot.conflicts.single.conflictId, 'conflict-1');
    expect(snapshot.conflicts.single.canonicalPayloadJson, '{"status":"absent"}');
  });

  test('choosing this device appends a new operation and never edits the old row', () {
    final session = seeded();
    final before = Map<String, Object?>.of(session.outbox.first);

    final result = storeOver(session).resolve(conflictId: 'conflict-1', keepLocal: true);

    expect(result.operationId, 'op-new-1');
    expect(result.revision, 4);
    expect(session.commitCount, 1);
    expect(session.rollbackCount, 0);

    // The old operation is byte-for-byte the row it was before the choice.
    expect(session.outbox.first, equals(before));
    expect(session.outbox, hasLength(3)); // two seeded rows + one appended

    final appended = session.outbox.last;
    expect(appended['operation_id'], 'op-new-1');
    expect(appended['operation_type'], 'append'); // append-only class
    expect(appended['base_revision'], 3);
    expect(appended['payload_json'], '{"status":"late"}');
    expect(appended['state'], 'pending');
    expect(appended['actor_id'], _actor);

    expect(session.entities['$_tenant|attendance_event|$_entity']!['revision'], 4);
    expect(session.conflicts['conflict-1']!['status'], 'resolved');
    expect(session.conflicts['conflict-1']!['resolved_at'], isNotNull);
  });

  test('choosing the cloud version appends the canonical payload', () {
    final session = seeded();
    final before = Map<String, Object?>.of(session.outbox.first);

    storeOver(session).resolve(conflictId: 'conflict-1', keepLocal: false);

    expect(session.outbox.first, equals(before));
    expect(session.outbox.last['payload_json'], '{"status":"absent"}');
    expect(session.conflicts['conflict-1']!['status'], 'resolved');
  });

  test('a resolved conflict cannot be resolved twice', () {
    final session = seeded();
    storeOver(session).resolve(conflictId: 'conflict-1', keepLocal: true);

    expect(
      () => storeOver(session).resolve(conflictId: 'conflict-1', keepLocal: false),
      throwsA(
        isA<LocalSyncException>()
            .having((error) => error.code, 'code', 'conflict_not_open'),
      ),
    );
    expect(session.outbox, hasLength(3));
  });

  testWidgets('the screen resolves against real tables and leaves the old row alone',
      (tester) async {
    final session = seeded();
    final before = Map<String, Object?>.of(session.outbox.first);
    final repository = LocalSyncCentreRepository(
      store: storeOver(session),
      clock: () => _now,
    );

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: CampusCoreTheme.light(),
      home: Scaffold(body: SyncCentreScreen(repository: repository, now: _now)),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Queued changes'), findsOneWidget);
    expect(find.byKey(const Key('sync-conflict-conflict-1')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('sync-keep-local-conflict-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sync-keep-local-conflict-1')));
    await tester.pumpAndSettle();

    expect(find.text('Saved as a new change.'), findsOneWidget);
    expect(find.byKey(const Key('sync-conflict-conflict-1')), findsNothing);
    expect(session.outbox.first, equals(before));
    expect(session.outbox.last['operation_id'], 'op-new-1');
    expect(session.conflicts['conflict-1']!['status'], 'resolved');
  });
}
