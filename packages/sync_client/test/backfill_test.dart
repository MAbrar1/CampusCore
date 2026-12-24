import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:test/test.dart';

import 'support/fake_sql_session.dart';

OutboxWriteContext _context() => OutboxWriteContext(
      tenantId: 'tenant-1',
      branchId: 'branch-1',
      actorId: 'actor-1',
      deviceId: 'device-1',
      schemaVersion: 1,
    );

BackfillRecord _record({
  BackfillSource source = BackfillSource.paperRegister,
  DateTime? occurred,
  DateTime? entered,
}) =>
    BackfillRecord(
      source: source,
      originalOccurredAt: occurred ?? DateTime.utc(2026, 12, 9, 8),
      enteredAt: entered ?? DateTime.utc(2026, 12, 12, 10),
      enteredBy: 'actor-1',
      reason: 'internet outage',
    );

void main() {
  test('a late entry keeps its real time and carries the flag into the outbox', () {
    final session = FakeSqlSession();
    final writer = OutboxWriter(
      execute: session.execute,
      select: session.select,
      clock: () => DateTime.utc(2026, 12, 12, 10, 5),
      newOperationId: () => 'op-late-1',
    );
    final record = _record();

    final result = writer.write(
      context: _context(),
      change: withBackfill(
        EntityChange(
          entityType: 'attendance_event',
          entityId: 'event-1',
          operationType: OutboxOperationType.append,
          payload: <String, Object?>{'studentId': 'student-1', 'status': 'present'},
        ),
        record,
      ),
    );

    final row = session.outbox.single;
    expect(row['operation_id'], result.operationId);
    expect(row['created_at'], '2026-12-12T10:05:00.000Z');
    final payload = jsonDecode(row['payload_json']! as String) as Map<String, Object?>;
    expect(payload['status'], 'present');
    final backfill = payload[kBackfillPayloadKey]! as Map<String, Object?>;
    expect(backfill['source'], 'paper_register');
    expect(backfill['originalOccurredAt'], '2026-12-09T08:00:00.000Z');
    expect(backfill['enteredAt'], '2026-12-12T10:00:00.000Z');
    expect(backfill['enteredBy'], 'actor-1');
    expect(backfill['reason'], 'internet outage');
    expect(row['payload_sha256'], result.payloadHash);
  });

  test('the late flag survives a pull into the local projection', () {
    final session = FakeSqlSession();
    final applier = PullApplier(
      execute: session.execute,
      select: session.select,
      tenantId: 'tenant-1',
      branchId: 'branch-1',
      streamKey: 'branch-1',
    );
    final payload = <String, Object?>{
      'studentId': 'student-1',
      'status': 'present',
      kBackfillPayloadKey: _record().toJson(),
    };
    final page = PullPage(
      changes: <PullChange>[
        PullChange(
          operationId: 'op-late-1',
          branchId: 'branch-1',
          entityType: 'attendance_event',
          entityId: 'event-1',
          operationType: 'append',
          revision: 1,
          commitIndex: 1,
          payload: payload,
        ),
      ],
      nextCursor: 1,
      hasMore: false,
    );

    applier.apply(page, fromCursor: 0);

    final stored = session.entities.values.single['payload_json']! as String;
    final decoded = jsonDecode(stored) as Map<String, Object?>;
    final backfill = decoded[kBackfillPayloadKey]! as Map<String, Object?>;
    expect(backfill['originalOccurredAt'], '2026-12-09T08:00:00.000Z');
  });

  test('the report lists late entries by real time without changing it', () {
    final rows = <Map<String, Object?>>[
      <String, Object?>{
        'operation_id': 'op-2',
        'entity_type': 'attendance_event',
        'entity_id': 'event-2',
        'payload_json': jsonEncode(<String, Object?>{
          'status': 'late',
          kBackfillPayloadKey: _record(occurred: DateTime.utc(2026, 12, 10, 9)).toJson(),
        }),
      },
      <String, Object?>{
        'operation_id': 'op-1',
        'entity_type': 'attendance_event',
        'entity_id': 'event-1',
        'payload_json': jsonEncode(<String, Object?>{
          'status': 'present',
          kBackfillPayloadKey: _record().toJson(),
        }),
      },
      <String, Object?>{
        'operation_id': 'op-3',
        'entity_type': 'attendance_event',
        'entity_id': 'event-3',
        'payload_json': '{"status":"present"}',
      },
    ];

    final report = LateEntryReport.fromOutboxRows(rows);
    expect(report.lateCount, 2);
    expect(report.entries.first.operationId, 'op-1');
    expect(report.entries.first.record.originalOccurredAt, DateTime.utc(2026, 12, 9, 8));
    expect(report.entries.first.record.enteredAt, DateTime.utc(2026, 12, 12, 10));
    expect(report.entries.last.operationId, 'op-2');
  });

  test('invalid late-entry evidence is refused', () {
    expect(
      () => BackfillRecord(
        source: BackfillSource.phoneNote,
        originalOccurredAt: DateTime.utc(2026, 12, 13),
        enteredAt: DateTime.utc(2026, 12, 12),
        enteredBy: 'actor-1',
        reason: 'outage',
      ),
      throwsA(isA<BackfillException>()),
    );
    expect(
      () => BackfillRecord(
        source: BackfillSource.phoneNote,
        originalOccurredAt: DateTime.utc(2026, 12, 9),
        enteredAt: DateTime.utc(2026, 12, 12),
        enteredBy: 'actor-1',
        reason: '',
      ),
      throwsA(isA<BackfillException>()),
    );
    expect(
      () => withBackfill(
        EntityChange(
          entityType: 'setting',
          entityId: 'brand',
          payload: <String, Object?>{kBackfillPayloadKey: <String, Object?>{}},
        ),
        _record(),
      ),
      throwsA(isA<BackfillException>()),
    );
  });

  test('a 10k-operation replay stays inside 60 per minute', () {
    final plan = ReplayRateLimiter(
      maxPerWindow: 60,
      window: const Duration(minutes: 1),
    ).plan(10000);

    expect(plan.total, 10000);
    expect(plan.batches.fold<int>(0, (sum, batch) => sum + batch.count), 10000);
    expect(plan.peakPerWindow, lessThanOrEqualTo(60));
    expect(plan.batches, hasLength(167));
    expect(plan.span, const Duration(minutes: 166));
    expect(plan.batches.first.notBefore, Duration.zero);
    for (var i = 1; i < plan.batches.length; i++) {
      expect(plan.batches[i].notBefore, plan.batches[i - 1].notBefore + plan.window);
      expect(plan.batches[i].count, lessThanOrEqualTo(60));
    }
  });
}
