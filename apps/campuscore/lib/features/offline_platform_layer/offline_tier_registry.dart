import 'package:campuscore_domain/campuscore_domain.dart';

import 'offline_tier_registry.g.dart';

/// One catalogue feature and its single offline tier.
class FeatureTierEntry {
  const FeatureTierEntry({
    required this.id,
    required this.module,
    required this.name,
    required this.tier,
  });

  final String id;
  final String module;
  final String name;
  final OfflineTier tier;
}

/// What the app wants to do with a feature while offline.
enum OfflineCapability { cachedRead, queueIntent, localWrite, replay, networkOnly }

/// The decision for one feature and capability. Unknown features fail closed.
class OfflineTierDecision {
  const OfflineTierDecision({
    required this.allowed,
    required this.reason,
    this.tier,
  });

  final bool allowed;
  final String reason;
  final OfflineTier? tier;
}

/// OF-03: one generated tier per feature from the catalogue. The app reads the
/// bundled registry offline and refuses an unknown feature instead of guessing.
class OfflineTierRegistry {
  OfflineTierRegistry(List<List<String>> rows)
      : features = <FeatureTierEntry>[
          for (final row in rows)
            if (row.length == 4)
              FeatureTierEntry(
                id: row[0].trim(),
                module: row[1].trim(),
                name: row[2].trim(),
                tier: _parseTier(row[3], row[0]),
              )
            else
              throw StateError('Offline tier row must have four cells: $row'),
        ] {
    for (final entry in features) {
      if (entry.id.isEmpty || entry.name.isEmpty) {
        throw StateError('Offline tier entry has no id or name: $entry');
      }
      if (_byId.containsKey(entry.id)) {
        throw StateError('Duplicate feature tier for ${entry.id}');
      }
      _byId[entry.id] = entry;
    }
  }

  static final OfflineTierRegistry catalogue = OfflineTierRegistry(offlineTierRows);

  final List<FeatureTierEntry> features;
  final Map<String, FeatureTierEntry> _byId = <String, FeatureTierEntry>{};

  static OfflineTier _parseTier(String raw, String id) {
    final tier = OfflineTier.fromWire(raw);
    if (tier == null) {
      throw StateError('Feature $id has no valid offline tier: "$raw"');
    }
    return tier;
  }

  FeatureTierEntry? entryOf(String featureId) => _byId[featureId.trim()];

  OfflineTier? tierOf(String featureId) => entryOf(featureId)?.tier;

  int countOf(OfflineTier tier) =>
      features.where((entry) => entry.tier == tier).length;

  /// OF-03 enforcement: an app asks this before an offline action. A missing
  /// tier is denied, never treated as T1. T2 cannot commit local writes and T3
  /// needs the network.
  OfflineTierDecision check(String featureId, OfflineCapability capability) {
    final entry = entryOf(featureId);
    if (entry == null) {
      return const OfflineTierDecision(
        allowed: false,
        reason: 'unknown_feature_tier',
      );
    }
    final tier = entry.tier;
    final allowed = switch (capability) {
      OfflineCapability.cachedRead => tier.supportsLocalRead,
      OfflineCapability.queueIntent => tier.mayQueueIntent,
      OfflineCapability.localWrite => tier.supportsLocalWrite,
      OfflineCapability.replay => tier.supportsBackgroundSync,
      OfflineCapability.networkOnly => tier.requiresNetwork,
    };
    return OfflineTierDecision(
      allowed: allowed,
      reason: allowed ? 'allowed' : 'tier_${tier.wire}_refuses_${capability.name}',
      tier: tier,
    );
  }

  bool allows(String featureId, OfflineCapability capability) =>
      check(featureId, capability).allowed;
}
