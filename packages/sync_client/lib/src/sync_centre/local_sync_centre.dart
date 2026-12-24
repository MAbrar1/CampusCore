import 'dart:convert';

import '../outbox/outbox.dart';

/// Read model for one local outbox row. No payload is exposed here; the Sync centre
/// shows labels and state, not school data.
class LocalOutboxEntry {
  const LocalOutboxEntry({
    required this.operationId,
    required this.entityType,
    required this.entityId,
    required this.operationType,
    required this.state,
    required this.attemptCount,
    required this.createdAt,
  });

  final String operationId;
  final String entityType;
  final String entityId;
  final String operationType;
  final String state;
  final int attemptCount;
  final DateTime createdAt;
}

/// One open conflict from `conflict_queue`.
class LocalConflict {
  const LocalConflict({
    required this.conflictId,
    required this.operationId,
    required this.entityType,
    required this.entityId,
    required this.policyCode,
    required this.localPayloadJson,
    required this.canonicalPayloadJson,
    required this.createdAt,
    this.localRevision = 0,
  });

  final String conflictId;
  final String operationId;
  final String entityType;
  final String entityId;
  final String policyCode;
  final String localPayloadJson;
  final String? canonicalPayloadJson;
  final DateTime createdAt;

  /// Revision of the local projection when the conflict was read. 0 when no row exists.
  final int localRevision;
}

class LocalSyncSnapshot {
  const LocalSyncSnapshot({
    required this.queuedCount,
    required this.oldestAge,
    required this.lastSyncAt,
    required this.outbox,
    required this.conflicts,
  });

  final int queuedCount;
  final Duration oldestAge;
  final DateTime? lastSyncAt;
  final List<LocalOutboxEntry> outbox;
  final List<LocalConflict> conflicts;
}

class LocalSyncResolution {
  const LocalSyncResolution({required this.operationId, required this.revision});

  final String operationId;
  final int revision;
}

/// A local storage rule refused the request. Nothing was changed.
class LocalSyncException implements Exception {
  const LocalSyncException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'LocalSyncException($code): $message';
}

/// Reads the real outbox and conflict queue and appends conflict resolutions.
///
/// The SQL matches `database/local/001_device_workspace.sql`. The caller supplies the
/// `execute`/`select` functions of an open `WorkspaceDatabase`, so this class stays free
/// of native dependencies and can run in tests against a transactional double.
///
/// A conflict choice never edits the old operation. It appends a new operation through
/// [OutboxWriter] and marks the conflict `resolved`, both inside one transaction.
class LocalSyncStore {
  LocalSyncStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    required OutboxWriteContext context,
    EntityRegistry registry = EntityRegistry.standard,
    DateTime Function()? clock,
    String Function()? newOperationId,
  })  : _execute = execute,
        _select = select,
        _context = context,
        _registry = registry,
        _clock = clock ?? DateTime.now,
        _writer = OutboxWriter(
          execute: execute,
          select: select,
          registry: registry,
          clock: clock,
          newOperationId: newOperationId,
        );

  static const Set<String> queuedStates = <String>{
    'pending',
    'in_flight',
    'conflict',
    'needs_approval',
  };

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final OutboxWriteContext _context;
  final EntityRegistry _registry;
  final DateTime Function() _clock;
  final OutboxWriter _writer;

  LocalSyncSnapshot load() {
    final now = _clock().toUtc();
    final rows = _select(
      'SELECT operation_id, entity_type, entity_id, operation_type, state, '
      'attempt_count, created_at FROM outbox '
      'ORDER BY created_at ASC, operation_id ASC',
    );
    final outbox = <LocalOutboxEntry>[];
    for (final row in rows) {
      final createdAt = DateTime.tryParse('${row['created_at']}')?.toUtc();
      if (createdAt == null) continue;
      outbox.add(LocalOutboxEntry(
        operationId: '${row['operation_id']}',
        entityType: '${row['entity_type']}',
        entityId: '${row['entity_id']}',
        operationType: '${row['operation_type']}',
        state: '${row['state']}',
        attemptCount: (row['attempt_count'] as num?)?.toInt() ?? 0,
        createdAt: createdAt,
      ));
    }

    final queued = outbox.where((entry) => queuedStates.contains(entry.state)).toList();
    var oldest = Duration.zero;
    if (queued.isNotEmpty) {
      final first = queued
          .map((entry) => entry.createdAt)
          .reduce((a, b) => a.isBefore(b) ? a : b);
      oldest = now.difference(first);
      if (oldest.isNegative) oldest = Duration.zero;
    }

    final lastRows = _select(
      'SELECT created_at FROM outbox WHERE state IN (\'accepted\', \'applied\') '
      'ORDER BY created_at DESC LIMIT 1',
    );

    final conflictRows = _select(
      'SELECT conflict_id, operation_id, entity_type, entity_id, policy_code, '
      'local_payload_json, canonical_payload_json, created_at '
      'FROM conflict_queue WHERE status = \'pending_review\' '
      'ORDER BY created_at ASC, conflict_id ASC',
    );
    final conflicts = <LocalConflict>[];
    for (final row in conflictRows) {
      final createdAt = DateTime.tryParse('${row['created_at']}')?.toUtc();
      if (createdAt == null) continue;
      final canonical = row['canonical_payload_json'];
      final entityId = '${row['entity_id']}';
      final types = '${row['entity_type']}';
      final revisionRows = _select(
        'SELECT revision FROM local_entities '
        'WHERE tenant_id = ? AND entity_type = ? AND entity_id = ?',
        <Object?>[_context.tenantId, types, entityId],
      );
      conflicts.add(LocalConflict(
        conflictId: '${row['conflict_id']}',
        operationId: '${row['operation_id']}',
        entityType: '${row['entity_type']}',
        entityId: entityId,
        policyCode: '${row['policy_code']}',
        localPayloadJson: '${row['local_payload_json']}',
        canonicalPayloadJson: canonical == null ? null : '$canonical',
        createdAt: createdAt,
        localRevision: revisionRows.isEmpty
            ? 0
            : (revisionRows.first['revision'] as num).toInt(),
      ));
    }

    return LocalSyncSnapshot(
      queuedCount: queued.length,
      oldestAge: oldest,
      lastSyncAt: lastRows.isEmpty ? null : DateTime.tryParse('${lastRows.first['created_at']}')?.toUtc(),
      outbox: List<LocalOutboxEntry>.unmodifiable(outbox),
      conflicts: List<LocalConflict>.unmodifiable(conflicts),
    );
  }

  /// Appends the chosen version as a new operation and marks the conflict resolved.
  ///
  /// The old operation row and its payload are read, never written. Both the new
  /// operation and the conflict status commit together.
  LocalSyncResolution resolve({
    required String conflictId,
    required bool keepLocal,
  }) {
    final id = conflictId.trim();
    if (id.isEmpty) {
      throw const LocalSyncException('invalid_conflict', 'conflict id is empty');
    }

    _execute('BEGIN IMMEDIATE');
    try {
      final rows = _select(
        'SELECT conflict_id, operation_id, entity_type, entity_id, policy_code, '
        'local_payload_json, canonical_payload_json FROM conflict_queue '
        'WHERE conflict_id = ? AND status = \'pending_review\'',
        <Object?>[id],
      );
      if (rows.isEmpty) {
        throw const LocalSyncException(
          'conflict_not_open',
          'the conflict is not waiting for review',
        );
      }
      final row = rows.first;
      final entityType = '${row['entity_type']}';
      final entityId = '${row['entity_id']}';
      final payloadJson = keepLocal
          ? '${row['local_payload_json']}'
          : row['canonical_payload_json'] == null
              ? null
              : '${row['canonical_payload_json']}';
      if (payloadJson == null || payloadJson.trim().isEmpty) {
        throw const LocalSyncException(
          'canonical_missing',
          'the cloud version is not stored for this conflict',
        );
      }

      final decoded = jsonDecode(payloadJson);
      if (decoded is! Map) {
        throw const LocalSyncException(
          'invalid_payload',
          'the stored version is not a JSON object',
        );
      }
      final payload = <String, Object?>{
        for (final entry in decoded.entries) '${entry.key}': entry.value,
      };

      final currentRows = _select(
        'SELECT revision FROM local_entities '
        'WHERE tenant_id = ? AND entity_type = ? AND entity_id = ?',
        <Object?>[_context.tenantId, entityType, entityId],
      );
      final baseRevision =
          currentRows.isEmpty ? 0 : (currentRows.first['revision'] as num).toInt();

      final policy = _registry.policyFor(entityType);
      final operationType = baseRevision == 0
          ? OutboxOperationType.create
          : policy.syncClass == SyncClass.appendOnly
              ? OutboxOperationType.append
              : OutboxOperationType.update;

      final written = _writer.write(
        context: _context,
        change: EntityChange(
          entityType: entityType,
          entityId: entityId,
          payload: payload,
          baseRevision: baseRevision,
          operationType: operationType,
        ),
        inTransaction: true,
      );

      _execute(
        'UPDATE conflict_queue SET status = \'resolved\', resolved_at = ? '
        'WHERE conflict_id = ? AND status = \'pending_review\'',
        <Object?>[_clock().toUtc().toIso8601String(), id],
      );
      _execute('COMMIT');
      return LocalSyncResolution(
        operationId: written.operationId,
        revision: written.revision,
      );
    } catch (_) {
      try {
        _execute('ROLLBACK');
      } catch (_) {
        // The transaction is already gone; the original error is the useful one.
      }
      rethrow;
    }
  }
}
