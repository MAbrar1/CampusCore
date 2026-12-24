import 'dart:math';

import 'canonical_json.dart';
import 'sync_class.dart';

/// Executes one SQL statement against the workspace database. The signature matches
/// `WorkspaceDatabase.execute`, so an app passes `db.execute` and `db.select`.
typedef OutboxExecute = void Function(String sql, [List<Object?> parameters]);

/// Reads rows from the workspace database. The signature matches
/// `WorkspaceDatabase.select`.
typedef OutboxSelect = List<Map<String, Object?>> Function(
  String sql, [
  List<Object?> parameters,
]);

/// Wire action of an operation. Matches `operationType` in
/// `contracts/sync-operation.schema.json`.
enum OutboxOperationType {
  create,
  update,
  append,
  tombstone;

  String get wire => name;

  static OutboxOperationType? fromWire(String raw) {
    final key = raw.trim().toLowerCase();
    for (final value in values) {
      if (value.wire == key) return value;
    }
    return null;
  }
}

/// Explicit actor, tenant, branch and device context for one local write.
///
/// Nothing is inferred from a token or from the device row: the caller states it, the
/// way `SYNC_PROTOCOL.md` section 3 requires.
class OutboxWriteContext {
  OutboxWriteContext({
    required this.tenantId,
    required this.branchId,
    required this.actorId,
    required this.deviceId,
    required this.schemaVersion,
    this.policySnapshotHash,
  }) {
    _require('tenantId', tenantId);
    _require('branchId', branchId);
    _require('actorId', actorId);
    _require('deviceId', deviceId);
    if (schemaVersion < 1) {
      throw ArgumentError.value(schemaVersion, 'schemaVersion', 'must be >= 1');
    }
    final policy = policySnapshotHash;
    if (policy != null && policy.trim().isEmpty) {
      throw ArgumentError.value(policy, 'policySnapshotHash', 'must be null or a hash');
    }
  }

  final String tenantId;
  final String branchId;
  final String actorId;
  final String deviceId;
  final int schemaVersion;

  /// Hash of the signed policy snapshot in force when the write happened.
  final String? policySnapshotHash;

  static void _require(String name, String value) {
    if (value.trim().isEmpty) {
      throw ArgumentError.value(value, name, 'must not be empty');
    }
  }
}

/// One local entity change and the base revision it was made against.
class EntityChange {
  EntityChange({
    required this.entityType,
    required this.entityId,
    required this.payload,
    this.baseRevision = 0,
    this.operationType,
  }) {
    if (entityType.trim().isEmpty) {
      throw ArgumentError.value(entityType, 'entityType', 'must not be empty');
    }
    if (entityId.trim().isEmpty) {
      throw ArgumentError.value(entityId, 'entityId', 'must not be empty');
    }
    if (baseRevision < 0) {
      throw ArgumentError.value(baseRevision, 'baseRevision', 'must be >= 0');
    }
  }

  final String entityType;
  final String entityId;
  final Map<String, Object?> payload;

  /// Revision the caller read before this change. 0 means "it does not exist yet".
  final int baseRevision;

  /// Defaults to [OutboxOperationType.create] at revision 0, otherwise
  /// [OutboxOperationType.update]. Append-only classes must state `append` (or
  /// `tombstone`) themselves; an `update` on them is refused.
  final OutboxOperationType? operationType;
}

/// What was committed locally: the operation id to retry with, its sequence and hash.
class OutboxWriteResult {
  const OutboxWriteResult({
    required this.operationId,
    required this.deviceSequence,
    required this.payloadHash,
    required this.syncClass,
    required this.revision,
    required this.operationType,
    required this.idempotencyKey,
  });

  final String operationId;
  final int deviceSequence;
  final String payloadHash;
  final SyncClass syncClass;
  final int revision;
  final OutboxOperationType operationType;
  final String idempotencyKey;
}

/// A local write was refused. Nothing was written.
class OutboxWriteException implements Exception {
  const OutboxWriteException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'OutboxWriteException($code): $message';
}

/// The entity changed since the caller read it. The caller must reload and retry.
class StaleRevisionException extends OutboxWriteException {
  StaleRevisionException({
    required this.entityType,
    required this.entityId,
    required this.expectedRevision,
    required this.actualRevision,
  }) : super(
          'stale_revision',
          '$entityType/$entityId is at revision $actualRevision, '
          'the write was based on $expectedRevision',
        );

  final String entityType;
  final String entityId;
  final int expectedRevision;
  final int actualRevision;
}

/// The operation type does not fit the entity's sync class.
class EntityClassViolationException extends OutboxWriteException {
  const EntityClassViolationException(this.entityType, String message)
      : super('class_violation', message);

  final String entityType;
}

/// Writes one entity change and its outbox operation in a single transaction.
///
/// `SYNC_PROTOCOL.md` guarantees that "local T1 commit + outbox are one transaction".
/// This writer owns that boundary: it opens `BEGIN IMMEDIATE`, checks the base
/// revision, upserts the local entity, increments the device sequence, inserts the
/// outbox row and commits. Any failure rolls everything back, so a crash can never
/// leave an entity change without its operation, or an operation without its change.
///
/// The caller must not be inside a transaction, because SQLite has no nested
/// transactions and a silent `COMMIT` of someone else's work would be worse than an
/// error.
class OutboxWriter {
  OutboxWriter({
    required OutboxExecute execute,
    required OutboxSelect select,
    EntityRegistry registry = EntityRegistry.standard,
    DateTime Function()? clock,
    String Function()? newOperationId,
  })  : _execute = execute,
        _select = select,
        _registry = registry,
        _clock = clock ?? DateTime.now,
        _newOperationId = newOperationId ?? _uuidV7;

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final EntityRegistry _registry;
  final DateTime Function() _clock;
  final String Function() _newOperationId;

  /// Writes one operation.
  ///
  /// When [inTransaction] is true the caller already holds `BEGIN IMMEDIATE` and is
  /// responsible for `COMMIT`/`ROLLBACK`; the writer then only runs the statements. The
  /// conflict-resolution path uses this to append the resolution operation and mark the
  /// conflict resolved in one transaction, so a crash cannot leave one without the other.
  OutboxWriteResult write({
    required OutboxWriteContext context,
    required EntityChange change,
    bool inTransaction = false,
  }) {
    // Fail closed before the transaction: an unknown entity is never queued.
    final policy = _registry.policyFor(change.entityType);
    final operationType =
        change.operationType ??
        (change.baseRevision == 0
            ? OutboxOperationType.create
            : OutboxOperationType.update);

    if (policy.syncClass == SyncClass.appendOnly &&
        operationType == OutboxOperationType.update) {
      throw EntityClassViolationException(
        change.entityType,
        'append-only entities cannot be updated; append a new event instead',
      );
    }
    if (operationType == OutboxOperationType.create && change.baseRevision != 0) {
      throw const OutboxWriteException(
        'invalid_operation',
        'create must have baseRevision 0',
      );
    }

    final payloadJson = canonicalJson(change.payload);
    final payloadDigest = payloadHash(change.payload);
    final operationId = _newOperationId().trim();
    if (operationId.isEmpty) {
      throw const OutboxWriteException('invalid_operation', 'operation id is empty');
    }

    final now = _clock().toUtc();
    final createdAt = now.toIso8601String();

    if (!inTransaction) _execute('BEGIN IMMEDIATE');
    try {
      final currentRows = _select(
        'SELECT revision FROM local_entities '
        'WHERE tenant_id = ? AND entity_type = ? AND entity_id = ?',
        <Object?>[context.tenantId, change.entityType, change.entityId],
      );
      final currentRevision =
          currentRows.isEmpty ? 0 : (currentRows.first['revision'] as num).toInt();
      if (currentRevision != change.baseRevision) {
        throw StaleRevisionException(
          entityType: change.entityType,
          entityId: change.entityId,
          expectedRevision: change.baseRevision,
          actualRevision: currentRevision,
        );
      }

      final nextRevision = currentRevision + 1;
      final tombstone = operationType == OutboxOperationType.tombstone ? 1 : 0;

      _execute(
        'INSERT INTO local_entities '
        '(tenant_id, branch_id, entity_type, entity_id, revision, payload_json, '
        'payload_sha256, updated_at, tombstone) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) '
        'ON CONFLICT(tenant_id, entity_type, entity_id) DO UPDATE SET '
        'branch_id = excluded.branch_id, revision = excluded.revision, '
        'payload_json = excluded.payload_json, '
        'payload_sha256 = excluded.payload_sha256, '
        'updated_at = excluded.updated_at, tombstone = excluded.tombstone',
        <Object?>[
          context.tenantId,
          context.branchId,
          change.entityType,
          change.entityId,
          nextRevision,
          payloadJson,
          payloadDigest,
          createdAt,
          tombstone,
        ],
      );

      final physical = _nextHlc(context.tenantId, now);
      final sequence = _nextDeviceSequence();

      _execute(
        'INSERT INTO outbox '
        '(operation_id, tenant_id, branch_id, actor_id, entity_type, entity_id, '
        'operation_type, base_revision, schema_version, payload_json, payload_sha256, '
        'created_at, hlc_physical_ms, hlc_logical, device_sequence, idempotency_key, '
        'state) '
        'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
        <Object?>[
          operationId,
          context.tenantId,
          context.branchId,
          context.actorId,
          change.entityType,
          change.entityId,
          operationType.wire,
          change.baseRevision,
          context.schemaVersion,
          payloadJson,
          payloadDigest,
          createdAt,
          physical.physicalMs,
          physical.logical,
          sequence,
          operationId,
          'pending',
        ],
      );

      if (!inTransaction) _execute('COMMIT');

      return OutboxWriteResult(
        operationId: operationId,
        deviceSequence: sequence,
        payloadHash: payloadDigest,
        syncClass: policy.syncClass,
        revision: nextRevision,
        operationType: operationType,
        idempotencyKey: operationId,
      );
    } catch (_) {
      if (!inTransaction) {
        try {
          _execute('ROLLBACK');
        } catch (_) {
          // The transaction is already gone; the original error is the useful one.
        }
      }
      rethrow;
    }
  }

  int _nextDeviceSequence() {
    _execute(
      "INSERT OR IGNORE INTO device_counters (name, value) "
      "VALUES ('device_sequence', 0)",
    );
    _execute(
      "UPDATE device_counters SET value = value + 1 WHERE name = 'device_sequence'",
    );
    final rows = _select(
      "SELECT value FROM device_counters WHERE name = 'device_sequence'",
    );
    if (rows.isEmpty) {
      throw const OutboxWriteException(
        'sequence_unavailable',
        'the device sequence counter is missing',
      );
    }
    return (rows.first['value'] as num).toInt();
  }

  ({int physicalMs, int logical}) _nextHlc(String tenantId, DateTime now) {
    var physical = now.millisecondsSinceEpoch;
    var logical = 0;
    final rows = _select(
      'SELECT hlc_physical_ms, hlc_logical FROM outbox WHERE tenant_id = ? '
      'ORDER BY hlc_physical_ms DESC, hlc_logical DESC LIMIT 1',
      <Object?>[tenantId],
    );
    if (rows.isNotEmpty) {
      final lastPhysical = (rows.first['hlc_physical_ms'] as num).toInt();
      final lastLogical = (rows.first['hlc_logical'] as num).toInt();
      if (physical < lastPhysical) {
        // The clock moved back. Keep the hybrid clock monotonic; the lease, not the
        // outbox, is what decides whether privileged writes are allowed.
        physical = lastPhysical;
        logical = lastLogical + 1;
      } else if (physical == lastPhysical) {
        logical = lastLogical + 1;
      }
    }
    return (physicalMs: physical, logical: logical);
  }
}

String _uuidV7() {
  final now = DateTime.now().millisecondsSinceEpoch;
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  var remaining = now;
  for (var i = 5; i >= 0; i--) {
    bytes[i] = remaining & 0xff;
    remaining >>= 8;
  }
  bytes[6] = (bytes[6] & 0x0f) | 0x70; // version 7
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // RFC 4122 variant
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
