/// Device offline capability tier for CampusCore clients.
///
/// - [t1]: Full local read/write with queued offline mutations and sync.
/// - [t2]: Local read/intent queuing where supported, without full local write authority.
/// - [t3]: Network-dependent mode; requires connectivity for authoritative operations.
enum OfflineTier {
  t1,
  t2,
  t3;

  static final Map<String, OfflineTier> _byWire = <String, OfflineTier>{
    for (final tier in values) tier.name: tier,
  };

  /// Canonical wire identifier (`t1`, `t2`, `t3`).
  String get wire => name;

  /// Parses a wire string (case-insensitive, trimmed), returning `null` if invalid.
  static OfflineTier? fromWire(String? raw) {
    if (raw == null) return null;
    final normalized = raw.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    return _byWire[normalized];
  }
}

extension OfflineTierRules on OfflineTier {
  /// Whether the client can commit authoritative writes locally while offline.
  bool get supportsLocalWrite => this == OfflineTier.t1;

  /// Whether the client can buffer/queue user intents for later submission.
  bool get mayQueueIntent => this == OfflineTier.t1 || this == OfflineTier.t2;

  /// Whether operations require an active network connection.
  bool get requiresNetwork => this == OfflineTier.t3;

  /// Whether cached/local reads remain available without network access.
  bool get supportsLocalRead => this == OfflineTier.t1 || this == OfflineTier.t2;

  /// Whether the client can replay queued mutations when connectivity returns.
  bool get supportsBackgroundSync =>
      this == OfflineTier.t1 || this == OfflineTier.t2;
}
