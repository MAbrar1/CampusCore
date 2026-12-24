import 'dart:convert';

import '../outbox/canonical_json.dart';
import '../outbox/outbox_writer.dart';

/// Reserved payload key for late-entry evidence. It travels inside the normal
/// operation payload, so the server stores it unchanged and replay keeps it.
const String kBackfillPayloadKey = 'backfill';

/// Where a late record came from during an outage (W-11).
enum BackfillSource {
  paperRegister('paper_register'),
  paperReceipt('paper_receipt'),
  phoneNote('phone_note');

  const BackfillSource(this.wire);
  final String wire;

  static BackfillSource? fromWire(String raw) {
    for (final value in values) {
      if (value.wire == raw.trim()) return value;
    }
    return null;
  }
}

/// Evidence attached to a record that staff entered after the fact.
///
/// [originalOccurredAt] is the real event time and is never replaced by the
/// entry time. Every field is required: a late record without a source, reason
/// or person cannot be audited.
class BackfillRecord {
  BackfillRecord({
    required this.source,
    required this.originalOccurredAt,
    required this.enteredAt,
    required this.enteredBy,
    required this.reason,
  }) {
    final reasonText = reason.trim();
    if (reasonText.length < 4) {
      throw const BackfillException(
        'reason_required',
        'a late entry needs a short reason',
      );
    }
    if (enteredBy.trim().isEmpty) {
      throw const BackfillException(
        'entered_by_required',
        'a late entry needs the person who entered it',
      );
    }
    if (originalOccurredAt.isAfter(enteredAt)) {
      throw const BackfillException(
        'future_event',
        'the original event time cannot be after the entry time',
      );
    }
  }

  final BackfillSource source;
  final DateTime originalOccurredAt;
  final DateTime enteredAt;
  final String enteredBy;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'source': source.wire,
        'originalOccurredAt': originalOccurredAt.toUtc().toIso8601String(),
        'enteredAt': enteredAt.toUtc().toIso8601String(),
        'enteredBy': enteredBy,
        'reason': reason.trim(),
      };

  static BackfillRecord fromJson(Object? raw) {
    if (raw is! Map) {
      throw const BackfillException('invalid_backfill', 'backfill evidence is not an object');
    }
    final source = BackfillSource.fromWire('${raw['source']}');
    if (source == null) {
      throw BackfillException(
        'unknown_source',
        'unknown backfill source "${raw['source']}"',
      );
    }
    final occurred = DateTime.tryParse('${raw['originalOccurredAt']}')?.toUtc();
    final entered = DateTime.tryParse('${raw['enteredAt']}')?.toUtc();
    if (occurred == null || entered == null) {
      throw const BackfillException('invalid_time', 'backfill times must be ISO-8601');
    }
    return BackfillRecord(
      source: source,
      originalOccurredAt: occurred,
      enteredAt: entered,
      enteredBy: '${raw['enteredBy'] ?? ''}',
      reason: '${raw['reason'] ?? ''}',
    );
  }
}

/// One outbox row that carries late-entry evidence.
class LateEntry {
  const LateEntry({
    required this.operationId,
    required this.entityType,
    required this.entityId,
    required this.record,
  });

  final String operationId;
  final String entityType;
  final String entityId;
  final BackfillRecord record;
}

/// Builds the report a screen shows: late entries in original-time order, with
/// their real time intact and the entry time shown separately.
class LateEntryReport {
  const LateEntryReport(this.entries);

  final List<LateEntry> entries;

  int get lateCount => entries.length;
  bool get isEmpty => entries.isEmpty;

  /// Reads outbox rows (`operation_id`, `entity_type`, `entity_id`,
  /// `payload_json`) and keeps only those with backfill evidence. A row with
  /// malformed evidence is refused, not silently dropped.
  factory LateEntryReport.fromOutboxRows(List<Map<String, Object?>> rows) {
    final entries = <LateEntry>[];
    for (final row in rows) {
      final raw = row['payload_json'];
      if (raw is! String || raw.trim().isEmpty) continue;
      final Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } on FormatException {
        throw const BackfillException('invalid_payload', 'an outbox payload is not JSON');
      }
      if (decoded is! Map || !decoded.containsKey(kBackfillPayloadKey)) continue;
      entries.add(LateEntry(
        operationId: '${row['operation_id']}',
        entityType: '${row['entity_type']}',
        entityId: '${row['entity_id']}',
        record: BackfillRecord.fromJson(decoded[kBackfillPayloadKey]),
      ));
    }
    entries.sort((a, b) {
      final byTime = a.record.originalOccurredAt.compareTo(b.record.originalOccurredAt);
      return byTime != 0 ? byTime : a.operationId.compareTo(b.operationId);
    });
    return LateEntryReport(List<LateEntry>.unmodifiable(entries));
  }
}

/// Adds backfill evidence to a change without touching the entity's own fields.
EntityChange withBackfill(EntityChange change, BackfillRecord record) {
  if (change.payload.containsKey(kBackfillPayloadKey)) {
    throw const BackfillException(
      'backfill_exists',
      'the payload already carries backfill evidence',
    );
  }
  final payload = <String, Object?>{...change.payload, kBackfillPayloadKey: record.toJson()};
  // Round-trip through canonical JSON so a non-JSON value is refused here, not
  // by the outbox writer, and the hash is stable.
  canonicalJson(payload);
  return EntityChange(
    entityType: change.entityType,
    entityId: change.entityId,
    payload: payload,
    baseRevision: change.baseRevision,
    operationType: change.operationType,
  );
}

/// A late-entry request was refused. Nothing was written.
class BackfillException implements Exception {
  const BackfillException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'BackfillException($code): $message';
}
