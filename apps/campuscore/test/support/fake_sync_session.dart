/// Transactional SQL double for the local sync store.
///
/// It understands the statements [LocalSyncStore] and [OutboxWriter] issue, keeps real
/// snapshot/rollback semantics, and exposes the rows so a test can prove that a conflict
/// resolution appended an operation without changing the old one.
library;

class FakeSyncSession {
  final Map<String, Map<String, Object?>> entities = <String, Map<String, Object?>>{};
  final List<Map<String, Object?>> outbox = <Map<String, Object?>>[];
  final Map<String, Map<String, Object?>> conflicts = <String, Map<String, Object?>>{};
  final List<String> statements = <String>[];

  int sequence = 0;
  int commitCount = 0;
  int rollbackCount = 0;
  bool _inTransaction = false;
  _Snapshot? _snapshot;

  void seedEntity({
    required String tenant,
    required String branch,
    required String type,
    required String id,
    required int revision,
    required String payloadJson,
  }) {
    entities[_key(tenant, type, id)] = <String, Object?>{
      'tenant_id': tenant,
      'branch_id': branch,
      'entity_type': type,
      'entity_id': id,
      'revision': revision,
      'payload_json': payloadJson,
      'payload_sha256': 'seeded',
      'updated_at': '2026-12-11T09:00:00.000Z',
      'tombstone': 0,
    };
  }

  void seedOutbox({
    required String operationId,
    required String tenant,
    required String branch,
    required String type,
    required String id,
    required String operationType,
    required int baseRevision,
    required String payloadJson,
    required String state,
    required String createdAt,
    int attempts = 0,
  }) {
    outbox.add(<String, Object?>{
      'operation_id': operationId,
      'tenant_id': tenant,
      'branch_id': branch,
      'actor_id': 'actor-1',
      'entity_type': type,
      'entity_id': id,
      'operation_type': operationType,
      'base_revision': baseRevision,
      'schema_version': 1,
      'payload_json': payloadJson,
      'payload_sha256': 'seeded-$operationId',
      'created_at': createdAt,
      'hlc_physical_ms': 1,
      'hlc_logical': 0,
      'device_sequence': outbox.length + 1,
      'idempotency_key': operationId,
      'state': state,
      'attempt_count': attempts,
    });
  }

  void seedConflict({
    required String conflictId,
    required String operationId,
    required String type,
    required String id,
    required String policyCode,
    required String localPayloadJson,
    String? canonicalPayloadJson,
    String status = 'pending_review',
    String createdAt = '2026-12-11T09:05:00.000Z',
  }) {
    conflicts[conflictId] = <String, Object?>{
      'conflict_id': conflictId,
      'operation_id': operationId,
      'entity_type': type,
      'entity_id': id,
      'policy_code': policyCode,
      'local_payload_json': localPayloadJson,
      'canonical_payload_json': canonicalPayloadJson,
      'status': status,
      'created_at': createdAt,
      'resolved_at': null,
    };
  }

  void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
    statements.add(sql);
    final normalized = _normalize(sql);

    if (normalized == 'begin immediate') {
      if (_inTransaction) throw StateError('nested transaction');
      _inTransaction = true;
      _snapshot = _takeSnapshot();
      return;
    }
    if (normalized == 'commit') {
      if (!_inTransaction) throw StateError('commit without transaction');
      _inTransaction = false;
      _snapshot = null;
      commitCount++;
      return;
    }
    if (normalized == 'rollback') {
      if (!_inTransaction) throw StateError('rollback without transaction');
      _snapshot!.restore(this);
      _inTransaction = false;
      _snapshot = null;
      rollbackCount++;
      return;
    }
    if (!_inTransaction) {
      throw StateError('write outside a transaction: $sql');
    }

    if (normalized.startsWith('insert or ignore into device_counters')) return;
    if (normalized.startsWith('update device_counters')) {
      sequence++;
      return;
    }
    if (normalized.startsWith('insert into local_entities')) {
      entities[_key(parameters[0], parameters[2], parameters[3])] = <String, Object?>{
        'tenant_id': parameters[0],
        'branch_id': parameters[1],
        'entity_type': parameters[2],
        'entity_id': parameters[3],
        'revision': parameters[4],
        'payload_json': parameters[5],
        'payload_sha256': parameters[6],
        'updated_at': parameters[7],
        'tombstone': parameters[8],
      };
      return;
    }
    if (normalized.startsWith('insert into outbox')) {
      final operationId = parameters[0];
      if (outbox.any((row) => row['operation_id'] == operationId)) {
        throw StateError('UNIQUE constraint failed: outbox.operation_id');
      }
      outbox.add(<String, Object?>{
        'operation_id': parameters[0],
        'tenant_id': parameters[1],
        'branch_id': parameters[2],
        'actor_id': parameters[3],
        'entity_type': parameters[4],
        'entity_id': parameters[5],
        'operation_type': parameters[6],
        'base_revision': parameters[7],
        'schema_version': parameters[8],
        'payload_json': parameters[9],
        'payload_sha256': parameters[10],
        'created_at': parameters[11],
        'hlc_physical_ms': parameters[12],
        'hlc_logical': parameters[13],
        'device_sequence': parameters[14],
        'idempotency_key': parameters[15],
        'state': parameters[16],
        'attempt_count': 0,
      });
      return;
    }
    if (normalized.startsWith('update conflict_queue set status')) {
      final row = conflicts[parameters[1]];
      if (row == null) throw StateError('conflict not found');
      row['status'] = 'resolved';
      row['resolved_at'] = parameters[0];
      return;
    }
    if (normalized.startsWith('insert into sync_cursors')) return;

    throw StateError('unexpected write: $sql');
  }

  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> parameters = const <Object?>[],
  ]) {
    final normalized = _normalize(sql);
    final lower = normalized.toLowerCase();

    if (lower.startsWith('select operation_id, entity_type, entity_id') &&
        lower.contains('from outbox')) {
      final rows = outbox.map((row) => Map<String, Object?>.of(row)).toList()
        ..sort((a, b) {
          final byTime = '${a['created_at']}'.compareTo('${b['created_at']}');
          if (byTime != 0) return byTime;
          return '${a['operation_id']}'.compareTo('${b['operation_id']}');
        });
      return rows;
    }
    if (lower.startsWith('select created_at from outbox where state in')) {
      final accepted =
          outbox.where((row) => row['state'] == 'accepted' || row['state'] == 'applied').toList()
            ..sort((a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'));
      if (accepted.isEmpty) return <Map<String, Object?>>[];
      return <Map<String, Object?>>[
        <String, Object?>{'created_at': accepted.first['created_at']},
      ];
    }
    if (lower.startsWith('select conflict_id, operation_id') &&
        lower.contains("status = 'pending_review' order by")) {
      final rows = conflicts.values
          .where((row) => row['status'] == 'pending_review')
          .map((row) => Map<String, Object?>.of(row))
          .toList()
        ..sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));
      return rows;
    }
    if (lower.startsWith('select conflict_id, operation_id') &&
        lower.contains('where conflict_id = ?')) {
      final row = conflicts[parameters[0]];
      if (row == null || row['status'] != 'pending_review') {
        return <Map<String, Object?>>[];
      }
      return <Map<String, Object?>>[Map<String, Object?>.of(row)];
    }
    if (lower.startsWith('select payload_json from local_entities')) {
      final row = entities[_key(parameters[0], parameters[1], parameters[2])];
      if (row == null) return <Map<String, Object?>>[];
      return <Map<String, Object?>>[
        <String, Object?>{'payload_json': row['payload_json']},
      ];
    }
    if (lower.startsWith('select revision from local_entities')) {
      final row = entities[_key(parameters[0], parameters[1], parameters[2])];
      if (row == null) return <Map<String, Object?>>[];
      return <Map<String, Object?>>[
        <String, Object?>{'revision': row['revision']},
      ];
    }
    if (lower.startsWith('select value from device_counters')) {
      return <Map<String, Object?>>[
        <String, Object?>{'value': sequence},
      ];
    }
    if (lower.startsWith('select hlc_physical_ms')) {
      final tenant = parameters[0];
      final rows = outbox.where((row) => row['tenant_id'] == tenant).toList()
        ..sort((a, b) {
          final physical =
              (b['hlc_physical_ms']! as num).compareTo(a['hlc_physical_ms']! as num);
          if (physical != 0) return physical;
          return (b['hlc_logical']! as num).compareTo(a['hlc_logical']! as num);
        });
      if (rows.isEmpty) return <Map<String, Object?>>[];
      return <Map<String, Object?>>[
        <String, Object?>{
          'hlc_physical_ms': rows.first['hlc_physical_ms'],
          'hlc_logical': rows.first['hlc_logical'],
        },
      ];
    }
    throw StateError('unexpected read: $sql');
  }

  _Snapshot _takeSnapshot() => _Snapshot(
        entities: <String, Map<String, Object?>>{
          for (final entry in entities.entries)
            entry.key: Map<String, Object?>.of(entry.value),
        },
        outbox: outbox.map((row) => Map<String, Object?>.of(row)).toList(),
        conflicts: <String, Map<String, Object?>>{
          for (final entry in conflicts.entries)
            entry.key: Map<String, Object?>.of(entry.value),
        },
        sequence: sequence,
      );

  static String _key(Object? tenant, Object? type, Object? id) =>
      '$tenant|$type|$id';

  static String _normalize(String sql) =>
      sql.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
}

class _Snapshot {
  _Snapshot({
    required this.entities,
    required this.outbox,
    required this.conflicts,
    required this.sequence,
  });

  final Map<String, Map<String, Object?>> entities;
  final List<Map<String, Object?>> outbox;
  final Map<String, Map<String, Object?>> conflicts;
  final int sequence;

  void restore(FakeSyncSession session) {
    session.entities
      ..clear()
      ..addAll(entities.map((k, v) => MapEntry(k, Map<String, Object?>.of(v))));
    session.outbox
      ..clear()
      ..addAll(outbox.map((row) => Map<String, Object?>.of(row)));
    session.conflicts
      ..clear()
      ..addAll(conflicts.map((k, v) => MapEntry(k, Map<String, Object?>.of(v))));
    session.sequence = sequence;
  }
}
