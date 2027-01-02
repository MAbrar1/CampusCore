import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

/// First-sync priority buckets (DW-04). Today first, then fees, people, and
/// older history last.
enum FirstSyncPriority { today, fees, people, history }

const List<FirstSyncPriority> kFirstSyncPriorityOrder = <FirstSyncPriority>[
  FirstSyncPriority.today,
  FirstSyncPriority.fees,
  FirstSyncPriority.people,
  FirstSyncPriority.history,
];

/// Entity types that belong to the first-sync buckets. Unknown types are
/// history so a new entity type never blocks today's work.
FirstSyncPriority priorityForEntityType(String entityType) {
  final value = entityType.trim().toLowerCase();
  if (value.isEmpty) return FirstSyncPriority.history;
  if (value.contains('timetable') ||
      value.contains('attendance') ||
      value.contains('class') ||
      value.contains('lesson') ||
      value.contains('schedule') ||
      value.contains('today')) {
    return FirstSyncPriority.today;
  }
  if (value.contains('fee') ||
      value.contains('voucher') ||
      value.contains('payment') ||
      value.contains('receipt') ||
      value.contains('ledger') ||
      value.contains('defaulter')) {
    return FirstSyncPriority.fees;
  }
  if (value.contains('student') ||
      value.contains('guardian') ||
      value.contains('family') ||
      value.contains('staff') ||
      value.contains('teacher')) {
    return FirstSyncPriority.people;
  }
  return FirstSyncPriority.history;
}

class FirstSyncItem {
  const FirstSyncItem({
    required this.entityType,
    required this.entityId,
    required this.commitIndex,
    this.payloadBytes = 0,
  });

  final String entityType;
  final String entityId;
  final int commitIndex;
  final int payloadBytes;

  FirstSyncPriority get priority => priorityForEntityType(entityType);
}

class FirstSyncPlan {
  const FirstSyncPlan({
    required this.items,
    required this.estimatedBytes,
    required this.counts,
  });

  final List<FirstSyncItem> items;
  final int estimatedBytes;
  final Map<FirstSyncPriority, int> counts;

  List<FirstSyncPriority> get order {
    final present = counts.entries
        .where((entry) => entry.value > 0)
        .map((entry) => entry.key)
        .toSet();
    return kFirstSyncPriorityOrder
        .where(present.contains)
        .toList(growable: false);
  }
}

/// Orders first-sync items by priority, then by commit index inside a bucket.
/// The caller can show the size estimate before downloading history.
class FirstSyncPlanner {
  const FirstSyncPlanner();

  FirstSyncPlan plan(Iterable<FirstSyncItem> items) {
    final ordered = List<FirstSyncItem>.of(items);
    ordered.sort((a, b) {
      final byPriority = kFirstSyncPriorityOrder
          .indexOf(a.priority)
          .compareTo(kFirstSyncPriorityOrder.indexOf(b.priority));
      if (byPriority != 0) return byPriority;
      final byCommit = a.commitIndex.compareTo(b.commitIndex);
      if (byCommit != 0) return byCommit;
      return a.entityId.compareTo(b.entityId);
    });
    var bytes = 0;
    final counts = <FirstSyncPriority, int>{
      for (final priority in kFirstSyncPriorityOrder) priority: 0,
    };
    for (final item in ordered) {
      bytes += item.payloadBytes < 0 ? 0 : item.payloadBytes;
      counts[item.priority] = (counts[item.priority] ?? 0) + 1;
    }
    return FirstSyncPlan(
      items: List<FirstSyncItem>.unmodifiable(ordered),
      estimatedBytes: bytes,
      counts: Map<FirstSyncPriority, int>.unmodifiable(counts),
    );
  }
}

class FirstSyncProgress {
  const FirstSyncProgress({
    required this.streamKey,
    required this.cursor,
    required this.hasMore,
    required this.applied,
    required this.skipped,
    required this.estimatedBytes,
    required this.counts,
    required this.updatedAt,
    this.priority = FirstSyncPriority.today,
    this.nextPriority,
  });

  final String streamKey;
  final int cursor;
  final bool hasMore;
  final int applied;
  final int skipped;
  final int estimatedBytes;
  final Map<FirstSyncPriority, int> counts;
  final String updatedAt;

  /// The priority bucket of the saved [cursor].
  final FirstSyncPriority priority;

  /// The next priority bucket to fetch after [priority] is complete, or null
  /// while [priority] still has pages or the whole first sync is complete.
  final FirstSyncPriority? nextPriority;

  /// A saved progress is complete when no later page is expected. A stream
  /// that had zero changes and cursor 0 is complete too.
  bool get completed => !hasMore;

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': 1,
    'streamKey': streamKey,
    'cursor': cursor,
    'priority': priority.name,
    'nextPriority': nextPriority?.name,
    'hasMore': hasMore,
    'applied': applied,
    'skipped': skipped,
    'estimatedBytes': estimatedBytes,
    'counts': <String, int>{
      for (final entry in counts.entries) entry.key.name: entry.value,
    },
    'updatedAt': updatedAt,
  };

  static FirstSyncProgress? fromJson(
    String raw, {
    required String expectedStreamKey,
  }) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, Object?>.from(decoded);
      if (map['schemaVersion'] != 1 ||
          map['streamKey'] != expectedStreamKey) {
        return null;
      }
      final cursor = map['cursor'];
      final applied = map['applied'];
      final skipped = map['skipped'];
      final estimatedBytes = map['estimatedBytes'];
      if (cursor is! num ||
          cursor < 0 ||
          applied is! num ||
          applied < 0 ||
          skipped is! num ||
          skipped < 0 ||
          estimatedBytes is! num ||
          estimatedBytes < 0) {
        return null;
      }
      final rawPriority = '${map['priority'] ?? ''}'.trim();
      final priority = rawPriority.isEmpty
          ? FirstSyncPriority.today
          : FirstSyncPriority.values.firstWhere(
              (value) => value.name == rawPriority,
              orElse: () => FirstSyncPriority.today,
            );
      final rawNext = '${map['nextPriority'] ?? ''}'.trim();
      FirstSyncPriority? nextPriority;
      if (rawNext.isNotEmpty) {
        for (final value in FirstSyncPriority.values) {
          if (value.name == rawNext) {
            nextPriority = value;
            break;
          }
        }
      }
      final rawCounts = map['counts'];
      final counts = <FirstSyncPriority, int>{
        for (final priority in kFirstSyncPriorityOrder) priority: 0,
      };
      if (rawCounts is Map) {
        for (final entry in rawCounts.entries) {
          for (final priority in FirstSyncPriority.values) {
            if (priority.name == '${entry.key}' && entry.value is num) {
              final value = (entry.value! as num).toInt();
              if (value >= 0) counts[priority] = value;
            }
          }
        }
      }
      return FirstSyncProgress(
        streamKey: expectedStreamKey,
        cursor: cursor.toInt(),
        priority: priority,
        nextPriority: nextPriority,
        hasMore: map['hasMore'] == true,
        applied: applied.toInt(),
        skipped: skipped.toInt(),
        estimatedBytes: estimatedBytes.toInt(),
        counts: Map<FirstSyncPriority, int>.unmodifiable(counts),
        updatedAt: '${map['updatedAt'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }
}

/// Persists resumable first-sync progress in `workspace_meta`.
///
/// The pull cursor itself still advances in `PullApplier`; this stores the
/// user-visible per-priority counts, size estimate and resume cursor so a new
/// PC can stop and continue without starting over.
class PrioritizedFirstSync {
  PrioritizedFirstSync({
    required OutboxExecute execute,
    required OutboxSelect select,
    required this.streamKey,
    DateTime Function()? clock,
  }) : _execute = execute,
       _select = select,
       _clock = clock ?? DateTime.now {
    if (streamKey.trim().isEmpty) {
      throw ArgumentError.value(
        streamKey,
        'streamKey',
        'stream key must not be empty',
      );
    }
  }

  final String streamKey;
  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  String get key => 'desktop_workspace.first_sync.v1.$streamKey';

  FirstSyncProgress? readProgress() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return null;
    return FirstSyncProgress.fromJson(
      '${rows.first['value'] ?? ''}',
      expectedStreamKey: streamKey,
    );
  }

  /// Records one applied page and saves the progress. If the process stops
  /// after this call, [readProgress] returns the same cursor and estimates.
  FirstSyncProgress recordPage({
    required PullPage page,
    required PullApplyResult result,
    required int cursor,
    required bool hasMore,
    FirstSyncPriority priority = FirstSyncPriority.today,
    FirstSyncPriority? nextPriority,
  }) {
    if (cursor != page.nextCursor) {
      throw ArgumentError.value(
        cursor,
        'cursor',
        'cursor must equal page.nextCursor',
      );
    }
    final previous = readProgress();
    // A page replay after a crash must not count the same records twice or
    // move the saved cursor backwards. Each priority has its own cursor, so
    // compare the priority too: the first fees page may start below the today
    // cursor.
    if (previous != null &&
        previous.priority == priority &&
        cursor <= previous.cursor) {
      return previous;
    }
    final counts = <FirstSyncPriority, int>{
      for (final priority in kFirstSyncPriorityOrder)
        priority: previous?.counts[priority] ?? 0,
    };
    var estimatedBytes = previous?.estimatedBytes ?? 0;
    for (final change in page.changes) {
      final priority = priorityForEntityType(change.entityType);
      counts[priority] = (counts[priority] ?? 0) + 1;
      final bytes = utf8
          .encode(canonicalJson(change.payload))
          .length;
      estimatedBytes += bytes;
    }
    final progress = FirstSyncProgress(
      streamKey: streamKey,
      cursor: cursor,
      priority: priority,
      nextPriority: hasMore ? null : nextPriority,
      hasMore: hasMore,
      applied: (previous?.applied ?? 0) + result.applied,
      skipped: (previous?.skipped ?? 0) + result.skipped,
      estimatedBytes: estimatedBytes,
      counts: Map<FirstSyncPriority, int>.unmodifiable(counts),
      updatedAt: _clock().toUtc().toIso8601String(),
    );
    _write(progress);
    return progress;
  }

  void reset() {
    _execute('DELETE FROM workspace_meta WHERE key = ?', <Object?>[key]);
  }

  void _write(FirstSyncProgress progress) {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[key, jsonEncode(progress.toJson()), progress.updatedAt],
    );
  }
}
