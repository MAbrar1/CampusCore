import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:test/test.dart';

import 'support/fake_sql_session.dart';

PullChange change({
  required String operationId,
  required String entityId,
  required int revision,
  required int commitIndex,
  String entityType = 'attendance_event',
  String operationType = 'append',
  String branchId = 'branch-1',
  Map<String, Object?> payload = const <String, Object?>{'status': 'present'},
}) =>
    PullChange(
      operationId: operationId,
      branchId: branchId,
      entityType: entityType,
      entityId: entityId,
      operationType: operationType,
      revision: revision,
      commitIndex: commitIndex,
      payload: payload,
    );

PullApplier applier(FakeSqlSession session) => PullApplier(
      execute: session.execute,
      select: session.select,
      tenantId: 'tenant-1',
      branchId: 'branch-1',
      streamKey: 'tenant-1:branch-1',
      clock: () => DateTime.utc(2026, 12, 11, 10),
    );

void main() {
  test('applies a page and moves the cursor in one transaction', () {
    final session = FakeSqlSession();
    final result = applier(session).apply(
      PullPage(
        changes: <PullChange>[
          change(operationId: 'op-1', entityId: 'e-1', revision: 1, commitIndex: 1),
          change(operationId: 'op-2', entityId: 'e-2', revision: 1, commitIndex: 2),
        ],
        nextCursor: 2,
        hasMore: false,
      ),
      fromCursor: 0,
    );

    expect(result.applied, 2);
    expect(result.skipped, 0);
    expect(result.cursor, 2);
    expect(session.entities, hasLength(2));
    expect(session.cursors['tenant-1:branch-1']!['applied_commit_index'], 2);
    expect(session.beginCount, 1);
    expect(session.commitCount, 1);
  });

  test('replaying the same page applies nothing', () {
    final session = FakeSqlSession();
    final page = PullPage(
      changes: <PullChange>[
        change(operationId: 'op-1', entityId: 'e-1', revision: 1, commitIndex: 1),
      ],
      nextCursor: 1,
      hasMore: false,
    );
    applier(session).apply(page, fromCursor: 0);
    final again = applier(session).apply(page, fromCursor: 0);

    expect(again.applied, 0);
    expect(again.skipped, 1);
    expect(session.entities, hasLength(1));
  });

  test('a crash before the cursor write leaves no applied change', () {
    final session = FakeSqlSession()..failNextCursorInsert = StateError('disk full');
    final page = PullPage(
      changes: <PullChange>[
        change(operationId: 'op-1', entityId: 'e-1', revision: 1, commitIndex: 1),
      ],
      nextCursor: 1,
      hasMore: false,
    );

    expect(() => applier(session).apply(page, fromCursor: 0), throwsStateError);
    expect(session.entities, isEmpty);
    expect(session.cursors, isEmpty);
    expect(session.rollbackCount, 1);

    // The retry applies the page exactly once.
    final retried = applier(session).apply(page, fromCursor: 0);
    expect(retried.applied, 1);
    expect(session.entities, hasLength(1));
    expect(session.cursors['tenant-1:branch-1']!['applied_commit_index'], 1);
  });

  test('an out-of-order page is refused before any SQL runs', () {
    final session = FakeSqlSession();
    expect(
      () => applier(session).apply(
        PullPage(
          changes: <PullChange>[
            change(operationId: 'op-2', entityId: 'e-2', revision: 1, commitIndex: 2),
            change(operationId: 'op-1', entityId: 'e-1', revision: 1, commitIndex: 1),
          ],
          nextCursor: 2,
          hasMore: false,
        ),
        fromCursor: 0,
      ),
      throwsA(isA<PullException>()),
    );
    expect(session.statements, isEmpty);
  });

  test('a cursor that does not match the page is refused', () {
    final session = FakeSqlSession();
    expect(
      () => applier(session).apply(
        PullPage(
          changes: <PullChange>[
            change(operationId: 'op-1', entityId: 'e-1', revision: 1, commitIndex: 1),
          ],
          nextCursor: 5,
          hasMore: false,
        ),
        fromCursor: 0,
      ),
      throwsA(isA<PullException>()),
    );
    expect(session.statements, isEmpty);
  });

  test('a change for another branch is refused', () {
    final session = FakeSqlSession();
    expect(
      () => applier(session).apply(
        PullPage(
          changes: <PullChange>[
            change(
              operationId: 'op-1',
              entityId: 'e-1',
              revision: 1,
              commitIndex: 1,
              branchId: 'branch-2',
            ),
          ],
          nextCursor: 1,
          hasMore: false,
        ),
        fromCursor: 0,
      ),
      throwsA(isA<PullException>()),
    );
    expect(session.statements, isEmpty);
  });

  test('a tombstone deletes locally without removing the row', () {
    final session = FakeSqlSession();
    applier(session).apply(
      PullPage(
        changes: <PullChange>[
          change(
            operationId: 'op-1',
            entityId: 'e-1',
            revision: 2,
            commitIndex: 1,
            operationType: 'tombstone',
            payload: const <String, Object?>{},
          ),
        ],
        nextCursor: 1,
        hasMore: false,
      ),
      fromCursor: 0,
    );
    expect(session.entities.values.single['revision'], 2);
    expect(session.entities.values.single['tombstone'], 1);
  });

  test('readCursor returns 0 before the first page and then the stored value', () {
    final session = FakeSqlSession();
    expect(applier(session).readCursor(), 0);
    applier(session).apply(
      PullPage(
        changes: <PullChange>[
          change(operationId: 'op-1', entityId: 'e-1', revision: 1, commitIndex: 4),
        ],
        nextCursor: 4,
        hasMore: true,
      ),
      fromCursor: 0,
    );
    expect(applier(session).readCursor(), 4);
  });
}
