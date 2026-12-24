import '../outbox/canonical_json.dart';
import '../outbox/outbox_writer.dart' show OutboxExecute, OutboxSelect;

/// One accepted change from `POST /v1/sync/pull`.
class PullChange {
  PullChange({
    required this.operationId,
    required this.branchId,
    required this.entityType,
    required this.entityId,
    required this.operationType,
    required this.revision,
    required this.commitIndex,
    required this.payload,
  });

  factory PullChange.fromJson(Map<String, Object?> json) {
    final payload = json['payload'];
    return PullChange(
      operationId: _string(json, 'operationId'),
      branchId: _string(json, 'branchId'),
      entityType: _string(json, 'entityType'),
      entityId: _string(json, 'entityId'),
      operationType: _string(json, 'operationType'),
      revision: _int(json, 'revision'),
      commitIndex: _int(json, 'commitIndex'),
      payload: payload is Map
          ? Map<String, Object?>.from(payload)
          : <String, Object?>{},
    );
  }

  final String operationId;
  final String branchId;
  final String entityType;
  final String entityId;
  final String operationType;
  final int revision;
  final int commitIndex;
  final Map<String, Object?> payload;

  bool get isTombstone => operationType == 'tombstone';
}

/// One bounded page. [nextCursor] is the commit index to store after applying it.
class PullPage {
  PullPage({
    required this.changes,
    required this.nextCursor,
    required this.hasMore,
  });

  factory PullPage.fromJson(Map<String, Object?> json) {
    final rawChanges = json['changes'];
    if (rawChanges is! List) {
      throw const FormatException('pull: changes must be a list');
    }
    final changes = <PullChange>[];
    for (final row in rawChanges) {
      if (row is! Map) {
        throw const FormatException('pull: each change must be an object');
      }
      changes.add(PullChange.fromJson(Map<String, Object?>.from(row)));
    }
    final hasMore = json['hasMore'];
    return PullPage(
      changes: changes,
      nextCursor: _int(json, 'nextCursor'),
      hasMore: hasMore is bool && hasMore,
    );
  }

  final List<PullChange> changes;
  final int nextCursor;
  final bool hasMore;
}

/// The transport is injected: HTTP, LAN Edge Node or a fake in tests.
abstract interface class PullTransport {
  Future<PullPage> fetch({
    required int cursor,
    int limit = 100,
    List<String> branchIds = const <String>[],
  });
}

class PullException implements Exception {
  const PullException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'PullException($code): $message';
}

/// Applies pull pages and stores the cursor in the same local transaction.
///
/// Crash rule: the entity rows and the cursor commit together. A crash before the
/// commit leaves both at the old cursor, so the page is fetched again. Applying again
/// is safe: a change whose revision is not newer than the local row is skipped.
class PullApplier {
  PullApplier({
    required OutboxExecute execute,
    required OutboxSelect select,
    required String tenantId,
    required String branchId,
    required String streamKey,
    int schemaVersion = 1,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _tenantId = tenantId,
        _branchId = branchId,
        _streamKey = streamKey,
        _schemaVersion = schemaVersion,
        _clock = clock ?? DateTime.now {
    if (tenantId.trim().isEmpty || branchId.trim().isEmpty || streamKey.trim().isEmpty) {
      throw ArgumentError('tenantId, branchId and streamKey must not be empty');
    }
    if (schemaVersion < 1) {
      throw ArgumentError.value(schemaVersion, 'schemaVersion', 'must be >= 1');
    }
  }

  static const int maxPageSize = 500;

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final String _tenantId;
  final String _branchId;
  final String _streamKey;
  final int _schemaVersion;
  final DateTime Function() _clock;

  /// The last committed cursor for [streamKey], or 0 when there is none.
  int readCursor() {
    final rows = _select(
      'SELECT applied_commit_index FROM sync_cursors WHERE stream_key = ?',
      <Object?>[_streamKey],
    );
    if (rows.isEmpty) return 0;
    return (rows.first['applied_commit_index'] as num).toInt();
  }

  /// Applies one page that was fetched after [fromCursor].
  PullApplyResult apply(PullPage page, {required int fromCursor}) {
    _validate(page, fromCursor: fromCursor);

    final stored = readCursor();
    if (stored > page.nextCursor) {
      throw const PullException(
        'cursor_regression',
        'the local cursor is ahead of the page',
      );
    }

    final payloads = <PullChange, String>{};
    for (final change in page.changes) {
      if (change.branchId != _branchId) {
        throw PullException(
          'branch_scope',
          'change ${change.operationId} belongs to another branch',
        );
      }
      payloads[change] = canonicalJson(change.payload);
    }

    final now = _clock().toUtc().toIso8601String();
    var applied = 0;
    var skipped = 0;

    _execute('BEGIN IMMEDIATE');
    try {
      for (final change in page.changes) {
        final rows = _select(
          'SELECT revision FROM local_entities '
          'WHERE tenant_id = ? AND entity_type = ? AND entity_id = ?',
          <Object?>[_tenantId, change.entityType, change.entityId],
        );
        final current =
            rows.isEmpty ? 0 : (rows.first['revision'] as num).toInt();
        if (change.revision <= current) {
          skipped++;
          continue;
        }
        final payloadJson = payloads[change]!;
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
            _tenantId,
            _branchId,
            change.entityType,
            change.entityId,
            change.revision,
            payloadJson,
            payloadHash(change.payload),
            now,
            change.isTombstone ? 1 : 0,
          ],
        );
        applied++;
      }

      _execute(
        'INSERT INTO sync_cursors '
        '(stream_key, applied_commit_index, schema_version, updated_at) '
        'VALUES (?, ?, ?, ?) '
        'ON CONFLICT(stream_key) DO UPDATE SET '
        'applied_commit_index = excluded.applied_commit_index, '
        'schema_version = excluded.schema_version, '
        'updated_at = excluded.updated_at',
        <Object?>[_streamKey, page.nextCursor, _schemaVersion, now],
      );
      _execute('COMMIT');
    } catch (_) {
      try {
        _execute('ROLLBACK');
      } catch (_) {
        // The transaction is already gone; the original error is the useful one.
      }
      rethrow;
    }

    return PullApplyResult(
      applied: applied,
      skipped: skipped,
      cursor: page.nextCursor,
    );
  }

  void _validate(PullPage page, {required int fromCursor}) {
    if (fromCursor < 0) {
      throw const PullException('invalid_cursor', 'cursor must be 0 or greater');
    }
    if (page.changes.length > maxPageSize) {
      throw const PullException(
        'page_too_large',
        'the page is larger than the client limit',
      );
    }
    if (page.nextCursor < fromCursor) {
      throw const PullException(
        'cursor_regression',
        'nextCursor is behind the requested cursor',
      );
    }
    var lastCommit = fromCursor;
    for (final change in page.changes) {
      if (change.commitIndex <= lastCommit) {
        throw const PullException(
          'invalid_page',
          'changes must be in increasing commit order, after the cursor',
        );
      }
      if (change.operationType != 'create' &&
          change.operationType != 'update' &&
          change.operationType != 'append' &&
          change.operationType != 'tombstone') {
        throw PullException(
          'invalid_page',
          'unknown operationType "${change.operationType}"',
        );
      }
      lastCommit = change.commitIndex;
    }
    if (page.changes.isNotEmpty && page.nextCursor != lastCommit) {
      throw const PullException(
        'invalid_page',
        'nextCursor must equal the last returned commit index',
      );
    }
  }
}

class PullApplyResult {
  const PullApplyResult({
    required this.applied,
    required this.skipped,
    required this.cursor,
  });

  final int applied;
  final int skipped;
  final int cursor;
}

int _int(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is int) return value;
  if (value is num) return value.toInt();
  throw FormatException('pull: "$key" must be an integer');
}

String _string(Map<String, Object?> json, String key) {
  final value = json[key];
  if (value is String && value.trim().isNotEmpty) return value;
  throw FormatException('pull: "$key" must be a non-empty string');
}
