import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_store.dart';

import 'sync_centre_models.dart';

/// Sync centre backed by the real local workspace tables: `outbox` and
/// `conflict_queue` (SYN-01/SYN-03). No school data is invented; an empty database shows
/// the empty state.
///
/// Device lease state and connectivity are not stored in those tables, so the caller
/// supplies them from the signed lease and the transport monitor. Until that monitor is
/// wired the defaults are "valid lease, cloud reachable", which the caller must not
/// confuse with a fresh lease.
class LocalSyncCentreRepository implements SyncCentreRepository {
  LocalSyncCentreRepository({
    required LocalSyncStore store,
    this.connectivity = SyncConnectivity.online,
    this.leaseState = DeviceLeaseState.valid,
    this.leaseExpiresIn,
    DateTime Function()? clock,
  })  : _store = store,
        _clock = clock ?? DateTime.now;

  final LocalSyncStore _store;
  final SyncConnectivity connectivity;
  final DeviceLeaseState leaseState;
  final Duration? leaseExpiresIn;
  final DateTime Function() _clock;

  @override
  Future<SyncCentreSnapshot> load() async {
    final local = _store.load();
    final now = _clock().toUtc();
    return SyncCentreSnapshot(
      queuedCount: local.queuedCount,
      oldestAge: local.oldestAge,
      lastSyncAt: local.lastSyncAt,
      connectivity: connectivity,
      leaseState: leaseState,
      leaseExpiresIn: leaseExpiresIn,
      outbox: [
        for (final entry in local.outbox)
          SyncOutboxEntry(
            operationId: entry.operationId,
            label: '${_entityLabel(entry.entityType)} · ${_shortId(entry.entityId)}',
            kind: entry.operationType,
            state: _entryState(entry.state),
            attempts: entry.attemptCount,
            age: _age(now, entry.createdAt),
          ),
      ],
      conflicts: [
        for (final conflict in local.conflicts)
          SyncConflict(
            id: conflict.conflictId,
            recordLabel:
                '${_entityLabel(conflict.entityType)} · ${_shortId(conflict.entityId)}',
            localSummary: _summarize(conflict.localPayloadJson),
            cloudSummary: conflict.canonicalPayloadJson == null
                ? ''
                : _summarize(conflict.canonicalPayloadJson!),
            localRevision: conflict.localRevision,
            cloudRevision: 0,
            age: _age(now, conflict.createdAt),
          ),
      ],
    );
  }

  @override
  Future<SyncResolution> resolveWithNewOperation({
    required String conflictId,
    required ConflictChoice choice,
  }) async {
    final result = _store.resolve(
      conflictId: conflictId,
      keepLocal: choice == ConflictChoice.keepLocal,
    );
    return SyncResolution(operationId: result.operationId, revision: result.revision);
  }

  static Duration _age(DateTime now, DateTime then) {
    final age = now.difference(then);
    return age.isNegative ? Duration.zero : age;
  }

  static String _shortId(String id) =>
      id.length <= 12 ? id : '${id.substring(0, 8)}…';

  static OutboxEntryState _entryState(String state) => switch (state) {
        'in_flight' => OutboxEntryState.sending,
        'rejected' || 'quarantined' => OutboxEntryState.rejected,
        'conflict' || 'needs_approval' => OutboxEntryState.conflict,
        _ => OutboxEntryState.queued,
      };

  static String _entityLabel(String entityType) => switch (entityType) {
        'finance_ledger' => 'Fee ledger',
        'attendance_event' => 'Attendance',
        'consent' => 'Consent',
        'inventory_movement' => 'Stock movement',
        'attachment' => 'Attachment',
        'identity' => 'Student or guardian',
        'role' => 'Role',
        'marks' => 'Marks',
        'setting' => 'Setting',
        _ => entityType,
      };

  /// Shows the payload's own fields, sorted, so the reviewer sees what differs. Values
  /// are truncated; this is a review aid, not an export.
  static String _summarize(String payloadJson) {
    try {
      final decoded = jsonDecode(payloadJson);
      if (decoded is! Map) return '';
      final keys = decoded.keys.map((key) => '$key').toList()..sort();
      final parts = <String>[
        for (final key in keys.take(3)) '$key: ${decoded[key]}',
      ];
      return parts.join(' · ');
    } on FormatException {
      return '';
    }
  }
}
