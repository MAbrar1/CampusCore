/// Gate scan and release models for DAY-07 (D-01).
///
/// A scan carries the device time, the age of the offline revocation cache and
/// a freshness result. A stale cache keeps a warning; it never claims fresh.
enum GateFreshness {
  verifiedFresh('verified_fresh', 'Verified fresh'),
  stale('verified_stale', 'Stale cache'),
  revoked('revoked', 'Revoked');

  const GateFreshness(this.wire, this.label);

  final String wire;
  final String label;

  static GateFreshness fromWire(String value) => switch (value) {
        'verified_fresh' => GateFreshness.verifiedFresh,
        'revoked' => GateFreshness.revoked,
        _ => GateFreshness.stale,
      };
}

class GateScan {
  const GateScan({
    required this.id,
    required this.credentialRef,
    required this.studentId,
    required this.deviceTime,
    required this.cacheAgeSeconds,
    required this.verifiedFresh,
    required this.freshness,
    required this.warning,
    required this.operationId,
  });

  final String id;
  final String credentialRef;
  final String studentId;
  final DateTime deviceTime;
  final int cacheAgeSeconds;
  final bool verifiedFresh;
  final GateFreshness freshness;
  final String warning;
  final String operationId;

  factory GateScan.fromJson(Map<String, Object?> raw) => GateScan(
        id: _text(raw['id']),
        credentialRef: _text(raw['credentialRef']),
        studentId: _text(raw['studentId']),
        deviceTime: _date(raw['deviceTime']),
        cacheAgeSeconds: _int(raw['cacheAgeSeconds']),
        verifiedFresh: raw['verifiedFresh'] == true,
        freshness: GateFreshness.fromWire(_text(raw['freshness'])),
        warning: _text(raw['warning']),
        operationId: _text(raw['operationId']),
      );
}

class GateCollector {
  const GateCollector({
    required this.id,
    required this.displayName,
    required this.relationship,
    required this.approved,
  });

  final String id;
  final String displayName;
  final String relationship;
  final bool approved;

  factory GateCollector.fromJson(Map<String, Object?> raw) => GateCollector(
        id: _text(raw['id']),
        displayName: _text(raw['displayName']),
        relationship: _text(raw['relationship']),
        approved: raw['approved'] == true,
      );
}

class GateCollectorList {
  const GateCollectorList({required this.studentId, required this.collectors});

  final String studentId;
  final List<GateCollector> collectors;

  factory GateCollectorList.fromJson(Map<String, Object?> raw) {
    final rows = raw['collectors'];
    return GateCollectorList(
      studentId: _text(raw['studentId']),
      collectors: <GateCollector>[
        if (rows is List)
          for (final item in rows)
            if (item is Map) GateCollector.fromJson(Map<String, Object?>.from(item)),
      ],
    );
  }
}

class GatePickup {
  const GatePickup({
    required this.id,
    required this.scanId,
    required this.studentId,
    required this.collectorId,
    required this.collectorName,
    required this.status,
    required this.reason,
    required this.escalated,
    required this.freshness,
    required this.warning,
    required this.deviceTime,
    required this.cacheAgeSeconds,
  });

  final String id;
  final String scanId;
  final String studentId;
  final String collectorId;
  final String collectorName;
  final String status;
  final String reason;
  final bool escalated;
  final GateFreshness freshness;
  final String warning;
  final DateTime deviceTime;
  final int cacheAgeSeconds;

  bool get released => status == 'released';
  bool get blocked => status == 'blocked';

  factory GatePickup.fromJson(Map<String, Object?> raw) => GatePickup(
        id: _text(raw['id']),
        scanId: _text(raw['scanId']),
        studentId: _text(raw['studentId']),
        collectorId: _text(raw['collectorId']),
        collectorName: _text(raw['collectorName']),
        status: _text(raw['status']),
        reason: _text(raw['reason']),
        escalated: raw['escalated'] == true,
        freshness: GateFreshness.fromWire(_text(raw['freshness'])),
        warning: _text(raw['warning']),
        deviceTime: _date(raw['deviceTime']),
        cacheAgeSeconds: _int(raw['cacheAgeSeconds']),
      );
}

String _text(Object? value) => value == null ? '' : '$value';

int _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(_text(value)) ?? 0;
}

DateTime _date(Object? value) {
  final text = _text(value).trim();
  if (text.isEmpty) return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  return DateTime.tryParse(text)?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}
