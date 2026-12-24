/// A tiny transactional SQL double for outbox tests.
///
/// It understands only the statements [OutboxWriter] issues, and it gives them real
/// transaction semantics: writes go to the live state, `ROLLBACK` restores the
/// snapshot taken at `BEGIN IMMEDIATE`, so an atomicity test proves the rollback path
/// and not just that an exception was thrown.
library;

class FakeSqlSession {
  final Map<String, Map<String, Object?>> entities = <String, Map<String, Object?>>{};
  final List<Map<String, Object?>> outbox = <Map<String, Object?>>[];
  final Map<String, Map<String, Object?>> cursors = <String, Map<String, Object?>>{};
  final List<String> statements = <String>[];

  int sequence = 0;
  int beginCount = 0;
  int commitCount = 0;
  int rollbackCount = 0;

  /// Set to an error to make the next outbox insert fail, like a real constraint or
  /// a full disk would.
  Object? failNextOutboxInsert;
  Object? failNextCursorInsert;

  bool _inTransaction = false;
  _Snapshot? _snapshot;

  void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
    statements.add(sql);
    final normalized = _normalize(sql).toLowerCase();

    if (normalized == 'begin immediate') {
      if (_inTransaction) {
        throw StateError('nested transaction');
      }
      _inTransaction = true;
      beginCount++;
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

    if (normalized.startsWith('insert or ignore into device_counters')) {
      return;
    }
    if (normalized.startsWith('update device_counters')) {
      sequence++;
      return;
    }
    if (normalized.startsWith('insert into local_entities')) {
      _upsertEntity(parameters);
      return;
    }
    if (normalized.startsWith('insert into outbox')) {
      final failure = failNextOutboxInsert;
      if (failure != null) {
        failNextOutboxInsert = null;
        throw failure;
      }
      _insertOutbox(parameters);
      return;
    }
    if (normalized.startsWith('insert into sync_cursors')) {
      final failure = failNextCursorInsert;
      if (failure != null) {
        failNextCursorInsert = null;
        throw failure;
      }
      cursors[parameters[0]! as String] = <String, Object?>{
        'stream_key': parameters[0],
        'applied_commit_index': parameters[1],
        'schema_version': parameters[2],
        'updated_at': parameters[3],
      };
      return;
    }

    throw StateError('unexpected write: $sql');
  }

  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> parameters = const <Object?>[],
  ]) {
    final normalized = _normalize(sql).toLowerCase();
    if (normalized.startsWith('select value from device_counters')) {
      return <Map<String, Object?>>[
        <String, Object?>{'value': sequence},
      ];
    }
    if (normalized.startsWith('select applied_commit_index from sync_cursors')) {
      final row = cursors[parameters[0]! as String];
      return row == null
          ? <Map<String, Object?>>[]
          : <Map<String, Object?>>[
              <String, Object?>{
                'applied_commit_index': row['applied_commit_index'],
              },
            ];
    }
    if (normalized.startsWith('select revision from local_entities')) {
      final key = _entityKey(parameters[0], parameters[1], parameters[2]);
      final row = entities[key];
      return row == null
          ? <Map<String, Object?>>[]
          : <Map<String, Object?>>[
              <String, Object?>{'revision': row['revision']},
            ];
    }
    if (normalized.startsWith('select hlc_physical_ms')) {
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

  void _upsertEntity(List<Object?> p) {
    final key = _entityKey(p[0], p[2], p[3]);
    entities[key] = <String, Object?>{
      'tenant_id': p[0],
      'branch_id': p[1],
      'entity_type': p[2],
      'entity_id': p[3],
      'revision': p[4],
      'payload_json': p[5],
      'payload_sha256': p[6],
      'updated_at': p[7],
      'tombstone': p[8],
    };
  }

  void _insertOutbox(List<Object?> p) {
    final operationId = p[0];
    if (outbox.any((row) => row['operation_id'] == operationId)) {
      throw StateError('UNIQUE constraint failed: outbox.operation_id');
    }
    outbox.add(<String, Object?>{
      'operation_id': p[0],
      'tenant_id': p[1],
      'branch_id': p[2],
      'actor_id': p[3],
      'entity_type': p[4],
      'entity_id': p[5],
      'operation_type': p[6],
      'base_revision': p[7],
      'schema_version': p[8],
      'payload_json': p[9],
      'payload_sha256': p[10],
      'created_at': p[11],
      'hlc_physical_ms': p[12],
      'hlc_logical': p[13],
      'device_sequence': p[14],
      'idempotency_key': p[15],
      'state': p[16],
    });
  }

  _Snapshot _takeSnapshot() => _Snapshot(
        entities: <String, Map<String, Object?>>{
          for (final entry in entities.entries)
            entry.key: Map<String, Object?>.of(entry.value),
        },
        outbox: outbox
            .map((row) => Map<String, Object?>.of(row))
            .toList(growable: false),
        cursors: cursors.map(
          (key, row) => MapEntry(key, Map<String, Object?>.of(row)),
        ),
        sequence: sequence,
      );

  static String _entityKey(Object? tenant, Object? type, Object? id) =>
      '$tenant|$type|$id';

  static String _normalize(String sql) =>
      sql.trim().replaceAll(RegExp(r'\s+'), ' ');
}

class _Snapshot {
  _Snapshot({
    required this.entities,
    required this.outbox,
    required this.cursors,
    required this.sequence,
  });

  final Map<String, Map<String, Object?>> entities;
  final List<Map<String, Object?>> outbox;
  final Map<String, Map<String, Object?>> cursors;
  final int sequence;

  void restore(FakeSqlSession session) {
    session.entities
      ..clear()
      ..addAll(entities.map((k, v) => MapEntry(k, Map<String, Object?>.of(v))));
    session.outbox
      ..clear()
      ..addAll(outbox.map((row) => Map<String, Object?>.of(row)));
    session.cursors
      ..clear()
      ..addAll(cursors.map(
        (key, row) => MapEntry(key, Map<String, Object?>.of(row)),
      ));
    session.sequence = sequence;
  }
}
