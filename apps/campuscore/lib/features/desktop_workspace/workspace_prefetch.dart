import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

/// A cached or downloadable item considered by the local storage budget.
class PrefetchItem {
  const PrefetchItem({
    required this.id,
    required this.entityType,
    required this.bytes,
    this.isMedia = false,
    this.synced = true,
    this.hasUnsyncedChanges = false,
    required this.lastUsedAt,
  });

  final String id;
  final String entityType;
  final int bytes;
  final bool isMedia;
  final bool synced;
  final bool hasUnsyncedChanges;
  final DateTime lastUsedAt;

  bool get evictable =>
      isMedia && synced && !hasUnsyncedChanges && bytes > 0;
}

/// Learned per-entity open/download counts. A higher count moves that entity
/// type earlier in the prefetch order without overriding the role order.
class PrefetchUsage {
  const PrefetchUsage([this.counts = const <String, int>{}]);

  final Map<String, int> counts;

  PrefetchUsage record(String entityType) {
    final next = Map<String, int>.from(counts);
    next[entityType] = (next[entityType] ?? 0) + 1;
    return PrefetchUsage(next);
  }
}

class PrefetchSettings {
  const PrefetchSettings({
    this.budgetBytes = defaultBudgetBytes,
    this.usage = const PrefetchUsage(),
  });

  static const int defaultBudgetBytes = 512 * 1024 * 1024;
  static const int minimumBudgetBytes = 32 * 1024 * 1024;
  static const int maximumBudgetBytes = 100 * 1024 * 1024 * 1024;

  final int budgetBytes;
  final PrefetchUsage usage;
}

class PrefetchPlan {
  const PrefetchPlan({
    required this.budgetBytes,
    required this.usedBytes,
    required this.usedAfterEvictionBytes,
    required this.overBudget,
    required this.prefetchOrder,
    required this.evictIds,
    required this.protectedBytes,
  });

  final int budgetBytes;
  final int usedBytes;
  final int usedAfterEvictionBytes;
  final bool overBudget;
  final List<String> prefetchOrder;
  final List<String> evictIds;
  final int protectedBytes;
}

class PrefetchPlanner {
  static const Map<String, List<String>> roleOrder = <String, List<String>>{
    'teacher': <String>['today_classes', 'people', 'fees', 'history'],
    'finance': <String>['fees', 'people', 'today_classes', 'history'],
    'general': <String>['today_classes', 'people', 'fees', 'history'],
  };

  static List<String> orderForRole(String roleKey) =>
      roleOrder[roleKey] ?? roleOrder['general']!;

  /// Builds the local prefetch order and chooses cold, synced media to evict
  /// until the budget fits. Unsynchronised data and unsynced media are never
  /// eviction candidates; if the budget still does not fit, the plan reports
  /// `overBudget` instead of deleting protected work.
  static PrefetchPlan plan({
    required String roleKey,
    required int budgetBytes,
    required List<PrefetchItem> items,
    PrefetchUsage usage = const PrefetchUsage(),
  }) {
    final safeBudget = budgetBytes < PrefetchSettings.minimumBudgetBytes
        ? PrefetchSettings.minimumBudgetBytes
        : budgetBytes;
    var used = 0;
    var protectedBytes = 0;
    final evictable = <PrefetchItem>[];
    for (final item in items) {
      if (item.bytes <= 0) continue;
      used += item.bytes;
      if (item.evictable) {
        evictable.add(item);
      } else {
        protectedBytes += item.bytes;
      }
    }
    final evictIds = <String>[];
    var after = used;
    evictable.sort((a, b) {
      final byTime = a.lastUsedAt.compareTo(b.lastUsedAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    for (final item in evictable) {
      if (after <= safeBudget) break;
      evictIds.add(item.id);
      after -= item.bytes;
    }
    final order = orderForRole(roleKey);
    final rank = <String, int>{
      for (var i = 0; i < order.length; i++) order[i]: i,
    };
    final counts = usage.counts;
    final candidates = items
        .where((item) => !evictIds.contains(item.id))
        .toList(growable: false)
      ..sort((a, b) {
        final rankA = rank[a.entityType] ?? order.length;
        final rankB = rank[b.entityType] ?? order.length;
        if (rankA != rankB) return rankA.compareTo(rankB);
        final usageA = counts[a.entityType] ?? 0;
        final usageB = counts[b.entityType] ?? 0;
        if (usageA != usageB) return usageB.compareTo(usageA);
        final byTime = b.lastUsedAt.compareTo(a.lastUsedAt);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      });
    return PrefetchPlan(
      budgetBytes: safeBudget,
      usedBytes: used,
      usedAfterEvictionBytes: after,
      overBudget: after > safeBudget,
      prefetchOrder: candidates.map((item) => item.id).toList(growable: false),
      evictIds: evictIds,
      protectedBytes: protectedBytes,
    );
  }
}

/// Persists the local budget and usage counters in `workspace_meta`. It works
/// offline and never sends the usage counters to the server.
class PrefetchBudgetStore {
  PrefetchBudgetStore({
    OutboxExecute? execute,
    OutboxSelect? select,
  }) : _execute = execute,
       _select = select;

  static const String budgetKey = 'desktop.prefetch.budget_bytes';
  static const String usageKey = 'desktop.prefetch.usage';

  final OutboxExecute? _execute;
  final OutboxSelect? _select;
  final Map<String, String> _memory = <String, String>{};

  List<Map<String, Object?>> _readRows(String key) {
    if (_select != null) {
      return _select('SELECT value FROM workspace_meta WHERE key = ?', <Object?>[
        key,
      ]);
    }
    final value = _memory[key];
    return value == null
        ? const <Map<String, Object?>>[]
        : <Map<String, Object?>>[
            <String, Object?>{'value': value},
          ];
  }

  PrefetchSettings read() {
    final budgetRows = _readRows(budgetKey);
    final budget = int.tryParse(
      budgetRows.isEmpty ? '' : '${budgetRows.first['value'] ?? ''}'.trim(),
    );
    final usageRows = _readRows(usageKey);
    var counts = const <String, int>{};
    if (usageRows.isNotEmpty) {
      try {
        final decoded = jsonDecode('${usageRows.first['value'] ?? ''}');
        if (decoded is Map) {
          counts = <String, int>{
            for (final entry in decoded.entries)
              if (entry.value is num)
                '${entry.key}': (entry.value as num).toInt(),
          };
        }
      } catch (_) {
        counts = const <String, int>{};
      }
    }
    return PrefetchSettings(
      budgetBytes: (budget == null || budget <= 0)
          ? PrefetchSettings.defaultBudgetBytes
          : budget,
      usage: PrefetchUsage(counts),
    );
  }

  int writeBudget(int bytes) {
    final clamped = bytes.clamp(
      PrefetchSettings.minimumBudgetBytes,
      PrefetchSettings.maximumBudgetBytes,
    );
    _write(budgetKey, '$clamped');
    return clamped;
  }

  PrefetchSettings recordUsage(String entityType) {
    final current = read();
    final next = current.usage.record(entityType);
    _write(usageKey, jsonEncode(next.counts));
    return PrefetchSettings(budgetBytes: current.budgetBytes, usage: next);
  }

  void _write(String key, String value) {
    final timestamp = DateTime.now().toUtc().toIso8601String();
    if (_execute != null) {
      _execute(
        'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
        'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
        <Object?>[key, value, timestamp],
      );
      return;
    }
    _memory[key] = value;
  }
}
