import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:test/test.dart';

import 'support/fake_sql_session.dart';

OutboxWriteContext _context({int schemaVersion = 1}) => OutboxWriteContext(
      tenantId: 'tenant-1',
      branchId: 'branch-1',
      actorId: 'actor-1',
      deviceId: 'device-1',
      schemaVersion: schemaVersion,
    );

OutboxWriter _writer(
  FakeSqlSession session, {
  EntityRegistry registry = EntityRegistry.standard,
  DateTime Function()? clock,
  String Function()? newOperationId,
}) =>
    OutboxWriter(
      execute: session.execute,
      select: session.select,
      registry: registry,
      clock: clock,
      newOperationId: newOperationId,
    );

void main() {
  test('entity change and outbox row commit together', () {
    final session = FakeSqlSession();
    final result = _writer(session).write(
      context: _context(),
      change: EntityChange(
        entityType: 'attendance_event',
        entityId: 'event-1',
        baseRevision: 0,
        operationType: OutboxOperationType.append,
        payload: <String, Object?>{'status': 'present', 'student': 's-1'},
      ),
    );

    expect(session.beginCount, 1);
    expect(session.commitCount, 1);
    expect(session.rollbackCount, 0);
    expect(session.entities, hasLength(1));
    expect(session.outbox, hasLength(1));

    final row = session.outbox.single;
    expect(row['operation_id'], result.operationId);
    expect(row['idempotency_key'], result.operationId);
    expect(row['state'], 'pending');
    expect(row['entity_type'], 'attendance_event');
    expect(row['operation_type'], 'append');
    expect(row['base_revision'], 0);
    expect(row['schema_version'], 1);
    expect(row['payload_sha256'], result.payloadHash);
    expect(row['payload_json'], '{"status":"present","student":"s-1"}');
    expect(row['device_sequence'], 1);
    expect(result.revision, 1);
    expect(result.syncClass, SyncClass.appendOnly);
  });

  test('an unknown entity type never reaches the database', () {
    final session = FakeSqlSession();
    expect(
      () => _writer(session).write(
        context: _context(),
        change: EntityChange(
          entityType: 'report_card',
          entityId: 'card-1',
          payload: <String, Object?>{},
        ),
      ),
      throwsA(isA<UnknownEntityException>()),
    );
    expect(session.statements, isEmpty);
    expect(session.entities, isEmpty);
    expect(session.outbox, isEmpty);
  });

  test('a failed outbox insert rolls the entity write back', () {
    final session = FakeSqlSession();
    session.failNextOutboxInsert = StateError('disk full');

    expect(
      () => _writer(session).write(
        context: _context(),
        change: EntityChange(
          entityType: 'finance_ledger',
          entityId: 'entry-1',
          payload: <String, Object?>{'amount_minor': 125000},
        ),
      ),
      throwsA(isA<StateError>()),
    );

    expect(session.rollbackCount, 1);
    expect(session.commitCount, 0);
    expect(session.entities, isEmpty, reason: 'the entity write must not survive');
    expect(session.outbox, isEmpty);
    expect(session.sequence, 0, reason: 'the sequence must not advance');
  });

  test('a stale base revision is refused and nothing changes', () {
    final session = FakeSqlSession();
    final writer = _writer(session);
    writer.write(
      context: _context(),
      change: EntityChange(
        entityType: 'identity',
        entityId: 'student-1',
        payload: <String, Object?>{'name': 'First'},
      ),
    );

    expect(
      () => writer.write(
        context: _context(),
        change: EntityChange(
          entityType: 'identity',
          entityId: 'student-1',
          payload: <String, Object?>{'name': 'Second'},
        ),
      ),
      throwsA(isA<StaleRevisionException>()),
    );

    expect(session.rollbackCount, 1);
    expect(session.entities, hasLength(1));
    expect(session.entities.values.single['payload_json'], '{"name":"First"}');
    expect(session.outbox, hasLength(1));
  });

  test('append-only entities cannot be updated', () {
    final session = FakeSqlSession();
    expect(
      () => _writer(session).write(
        context: _context(),
        change: EntityChange(
          entityType: 'attendance_event',
          entityId: 'event-1',
          baseRevision: 1,
          operationType: OutboxOperationType.update,
          payload: <String, Object?>{'status': 'late'},
        ),
      ),
      throwsA(isA<EntityClassViolationException>()),
    );
    expect(session.statements, isEmpty);
  });

  test('review entities may be updated on the exact base revision', () {
    final session = FakeSqlSession();
    final writer = _writer(session);
    writer.write(
      context: _context(),
      change: EntityChange(
        entityType: 'marks',
        entityId: 'mark-1',
        payload: <String, Object?>{'score': 40},
      ),
    );
    final second = writer.write(
      context: _context(),
      change: EntityChange(
        entityType: 'marks',
        entityId: 'mark-1',
        baseRevision: 1,
        payload: <String, Object?>{'score': 42},
      ),
    );
    expect(second.revision, 2);
    expect(second.operationType, OutboxOperationType.update);
    expect(session.outbox.last['base_revision'], 1);
  });

  test('the device sequence and hybrid clock increase', () {
    final session = FakeSqlSession();
    final fixed = DateTime.utc(2026, 12, 11, 10);
    final writer = _writer(session, clock: () => fixed);

    final first = writer.write(
      context: _context(),
      change: EntityChange(
        entityType: 'consent',
        entityId: 'c-1',
        operationType: OutboxOperationType.append,
        payload: <String, Object?>{'state': 'granted'},
      ),
    );
    final second = writer.write(
      context: _context(),
      change: EntityChange(
        entityType: 'consent',
        entityId: 'c-2',
        operationType: OutboxOperationType.append,
        payload: <String, Object?>{'state': 'revoked'},
      ),
    );

    expect(first.deviceSequence, 1);
    expect(second.deviceSequence, 2);
    expect(session.outbox[0]['hlc_physical_ms'], fixed.millisecondsSinceEpoch);
    expect(session.outbox[0]['hlc_logical'], 0);
    expect(session.outbox[1]['hlc_physical_ms'], fixed.millisecondsSinceEpoch);
    expect(session.outbox[1]['hlc_logical'], 1);
  });

  test('a tombstone keeps the record and queues the deletion event', () {
    final session = FakeSqlSession();
    final writer = _writer(session);
    writer.write(
      context: _context(),
      change: EntityChange(
        entityType: 'attachment',
        entityId: 'file-1',
        operationType: OutboxOperationType.append,
        payload: <String, Object?>{'sha256': 'abc'},
      ),
    );
    final result = writer.write(
      context: _context(),
      change: EntityChange(
        entityType: 'attachment',
        entityId: 'file-1',
        baseRevision: 1,
        operationType: OutboxOperationType.tombstone,
        payload: <String, Object?>{'sha256': 'abc'},
      ),
    );

    expect(result.operationType, OutboxOperationType.tombstone);
    expect(session.entities.values.single['tombstone'], 1);
    expect(session.outbox.last['operation_type'], 'tombstone');
  });

  test('a generated operation id is a UUID version 7', () {
    final session = FakeSqlSession();
    final result = _writer(session).write(
      context: _context(),
      change: EntityChange(
        entityType: 'setting',
        entityId: 'brand',
        payload: <String, Object?>{'version': 3},
      ),
    );
    expect(
      result.operationId,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
  });
}
