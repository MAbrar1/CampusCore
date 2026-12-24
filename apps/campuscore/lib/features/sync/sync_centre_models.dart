import 'package:flutter/foundation.dart';

/// What the Sync centre needs to read. The adapter that reads the real outbox,
/// conflict queue and device lease is injected; this file holds no school data.
enum SyncConnectivity { online, offline }

enum DeviceLeaseState { valid, expiringSoon, readOnly, expired }

enum OutboxEntryState { queued, sending, rejected, conflict }

/// A person must choose. The choice never edits the old record; it becomes a new
/// operation (SYN-04, W-03).
enum ConflictChoice { keepLocal, keepServer }

@immutable
class SyncOutboxEntry {
  const SyncOutboxEntry({
    required this.operationId,
    required this.label,
    required this.kind,
    required this.state,
    this.attempts = 0,
    this.age = Duration.zero,
  });

  final String operationId;

  /// Plain-language record, for example "Fee receipt · Ayesha K.".
  final String label;

  /// Conflict class in words: money is append-only, marks need review.
  final String kind;
  final OutboxEntryState state;
  final int attempts;
  final Duration age;

  SyncOutboxEntry copyWith({OutboxEntryState? state, int? attempts, Duration? age}) =>
      SyncOutboxEntry(
        operationId: operationId,
        label: label,
        kind: kind,
        state: state ?? this.state,
        attempts: attempts ?? this.attempts,
        age: age ?? this.age,
      );
}

@immutable
class SyncConflict {
  const SyncConflict({
    required this.id,
    required this.recordLabel,
    required this.localSummary,
    required this.cloudSummary,
    required this.localRevision,
    required this.cloudRevision,
    this.age = Duration.zero,
  });

  final String id;
  final String recordLabel;
  final String localSummary;
  final String cloudSummary;
  final int localRevision;
  final int cloudRevision;
  final Duration age;
}

@immutable
class SyncCentreSnapshot {
  const SyncCentreSnapshot({
    required this.queuedCount,
    required this.oldestAge,
    required this.connectivity,
    required this.leaseState,
    this.lastSyncAt,
    this.leaseExpiresIn,
    this.outbox = const <SyncOutboxEntry>[],
    this.conflicts = const <SyncConflict>[],
  });

  /// Honest empty state used until the local outbox adapter is wired. It is not
  /// sample data: zero queued changes and no conflict means exactly that.
  const SyncCentreSnapshot.unwired()
      : queuedCount = 0,
        oldestAge = Duration.zero,
        connectivity = SyncConnectivity.online,
        leaseState = DeviceLeaseState.valid,
        lastSyncAt = null,
        leaseExpiresIn = null,
        outbox = const <SyncOutboxEntry>[],
        conflicts = const <SyncConflict>[];

  final int queuedCount;
  final Duration oldestAge;
  final DateTime? lastSyncAt;
  final SyncConnectivity connectivity;
  final DeviceLeaseState leaseState;
  final Duration? leaseExpiresIn;
  final List<SyncOutboxEntry> outbox;
  final List<SyncConflict> conflicts;

  bool get isEmpty => queuedCount == 0 && outbox.isEmpty && conflicts.isEmpty;

  bool get isReadOnly =>
      leaseState == DeviceLeaseState.readOnly || leaseState == DeviceLeaseState.expired;

  SyncCentreSnapshot copyWith({
    int? queuedCount,
    Duration? oldestAge,
    DateTime? lastSyncAt,
    SyncConnectivity? connectivity,
    DeviceLeaseState? leaseState,
    Duration? leaseExpiresIn,
    List<SyncOutboxEntry>? outbox,
    List<SyncConflict>? conflicts,
  }) =>
      SyncCentreSnapshot(
        queuedCount: queuedCount ?? this.queuedCount,
        oldestAge: oldestAge ?? this.oldestAge,
        lastSyncAt: lastSyncAt ?? this.lastSyncAt,
        connectivity: connectivity ?? this.connectivity,
        leaseState: leaseState ?? this.leaseState,
        leaseExpiresIn: leaseExpiresIn ?? this.leaseExpiresIn,
        outbox: outbox ?? this.outbox,
        conflicts: conflicts ?? this.conflicts,
      );
}

/// A conflict was resolved into a new operation. The old operation and the old
/// record stay as they were; only an append can change state.
@immutable
class SyncResolution {
  const SyncResolution({required this.operationId, required this.revision});

  final String operationId;
  final int revision;
}

/// Thrown when the signed-in role may not read the sync centre.
class SyncCentreDeniedException implements Exception {
  const SyncCentreDeniedException();
}

/// Reads the local sync state and records a conflict choice as a new operation.
abstract interface class SyncCentreRepository {
  Future<SyncCentreSnapshot> load();

  Future<SyncResolution> resolveWithNewOperation({
    required String conflictId,
    required ConflictChoice choice,
  });
}

/// Used when the local workspace is not open (no key, no device identity). It fails
/// honestly: the screen shows its error state, never an invented queue.
class WorkspaceNotOpenException implements Exception {
  const WorkspaceNotOpenException();

  @override
  String toString() => 'WorkspaceNotOpenException: the local workspace is not open';
}

class WorkspaceNotOpenRepository implements SyncCentreRepository {
  const WorkspaceNotOpenRepository();

  @override
  Future<SyncCentreSnapshot> load() async => throw const WorkspaceNotOpenException();

  @override
  Future<SyncResolution> resolveWithNewOperation({
    required String conflictId,
    required ConflictChoice choice,
  }) async =>
      throw const WorkspaceNotOpenException();
}
