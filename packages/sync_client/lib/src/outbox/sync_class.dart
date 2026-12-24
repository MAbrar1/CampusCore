/// Conflict policy for an entity type, mirrored from the server registry in
/// `server/internal/syncproc/syncproc.go` (the authoritative sync policy) and
/// `docs/architecture/SYNC_PROTOCOL.md` section 6.
///
/// The class decides how a concurrent edit is resolved. It never decides whether a
/// write is permitted: authorization, entitlement and branch scope are checked by the
/// server and by `policy` on the device.
enum SyncClass {
  /// Non-sensitive data may merge field by field. No shipped entity type uses this
  /// class yet; a caller may register one (for example a presentation preference)
  /// when the protocol allows it.
  mergeable,

  /// Immutable events (ledger, attendance, consent, stock movement, attachment
  /// blob). Corrections are new events, never an edit of an old one.
  appendOnly,

  /// Version-gated data that needs a human review when two writers collide:
  /// identity, roles, marks and settings.
  review,
}

/// Policy attached to an entity type in [EntityRegistry].
class EntityPolicy {
  const EntityPolicy(this.syncClass, {this.requiresPublishApproval = false});

  final SyncClass syncClass;

  /// True when a publish of this entity needs a second approval (settings, brand).
  final bool requiresPublishApproval;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EntityPolicy &&
          other.syncClass == syncClass &&
          other.requiresPublishApproval == requiresPublishApproval;

  @override
  int get hashCode => Object.hash(syncClass, requiresPublishApproval);

  @override
  String toString() =>
      'EntityPolicy(${syncClass.name}, approvePublish: $requiresPublishApproval)';
}

/// Thrown when a write names an entity type the registry does not know. The writer
/// fails closed: an unknown type is never queued and never stored.
class UnknownEntityException implements Exception {
  const UnknownEntityException(this.entityType);

  final String entityType;

  @override
  String toString() =>
      'UnknownEntityException: entity type "$entityType" is not in the sync registry';
}

/// Entity type to conflict-class registry.
///
/// Unknown types are refused. Add a type only together with its server policy and a
/// row in `docs/architecture/SYNC_PROTOCOL.md`, so the device can never queue an
/// operation the server will reject as `unknown_entity_type`.
class EntityRegistry {
  const EntityRegistry(this._policies);

  final Map<String, EntityPolicy> _policies;

  EntityPolicy policyFor(String entityType) {
    final key = entityType.trim();
    final policy = _policies[key];
    if (policy == null) {
      throw UnknownEntityException(key);
    }
    return policy;
  }

  bool knows(String entityType) => _policies.containsKey(entityType.trim());

  Set<String> get entityTypes => Set<String>.unmodifiable(_policies.keys);

  /// The nine canonical sync entity types and the class of each.
  static const EntityRegistry standard = EntityRegistry(_standardPolicies);

  /// `AppendOnly` in the server registry.
  static const Map<String, EntityPolicy> _standardPolicies = <String, EntityPolicy>{
    'finance_ledger': EntityPolicy(SyncClass.appendOnly),
    'attendance_event': EntityPolicy(SyncClass.appendOnly),
    'consent': EntityPolicy(SyncClass.appendOnly),
    'inventory_movement': EntityPolicy(SyncClass.appendOnly),
    'attachment': EntityPolicy(SyncClass.appendOnly),
    // `VersionGate` in the server registry: a stale base version is a conflict.
    'identity': EntityPolicy(SyncClass.review),
    'role': EntityPolicy(SyncClass.review),
    'marks': EntityPolicy(SyncClass.review),
    // `SettingGate`: a stale base version is a conflict and a publish needs approval.
    'setting': EntityPolicy(SyncClass.review, requiresPublishApproval: true),
  };
}
