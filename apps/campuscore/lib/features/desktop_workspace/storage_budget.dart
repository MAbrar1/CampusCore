import 'dart:convert';
import 'dart:io';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'prioritized_sync.dart';

class StorageBudgetException implements Exception {
  const StorageBudgetException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'StorageBudgetException($code): $message';
}

class StorageBudgetReport {
  const StorageBudgetReport({
    required this.budgetBytes,
    required this.totalBytes,
    required this.protectedBytes,
    required this.reclaimableBytes,
    required this.reclaimedBytes,
    required this.shortfallBytes,
    required this.plannedEvictions,
    required this.prefetchOrder,
  });

  final int budgetBytes;
  final int totalBytes;
  final int protectedBytes;
  final int reclaimableBytes;
  final int reclaimedBytes;
  final int shortfallBytes;
  final List<StorageEvictionCandidate> plannedEvictions;
  final List<FirstSyncPriority> prefetchOrder;

  bool get withinBudget => shortfallBytes == 0;
  int get bytesAfterEviction => totalBytes - reclaimedBytes;
}

class StorageEvictionCandidate {
  const StorageEvictionCandidate({
    required this.relativePath,
    required this.file,
    required this.byteLength,
    required this.modifiedAt,
    required this.protected,
  });

  final String relativePath;
  final File file;
  final int byteLength;
  final DateTime modifiedAt;
  final bool protected;
}

/// Role-aware prefetch order and storage budget (DW-05).
///
/// The service learns which priority categories a role uses and persists the
/// counts in `workspace_meta`. It measures the workspace folder, treats old
/// media as cold, and plans eviction oldest first. Files referenced by an
/// unsynced attachment (`local_only` or `queued`) and every non-media folder
/// are never evicted.
class StorageBudgetService {
  StorageBudgetService({
    required this.paths,
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  }) : _execute = execute,
       _select = select,
       _clock = clock ?? DateTime.now;

  static const String usageKey = 'desktop_workspace.usage.v1';

  final WorkspacePaths paths;
  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  /// Records one use of [entityType] by [role]. Counts are bounded and stored
  /// in the local workspace, never sent to the server.
  void learnUsage(String role, String entityType, {int amount = 1}) {
    final cleanedRole = role.trim();
    final cleanedType = entityType.trim();
    if (cleanedRole.isEmpty || cleanedType.isEmpty || amount < 1) {
      throw const StorageBudgetException(
        'invalid_usage',
        'role, entityType and a positive amount are required',
      );
    }
    final usage = _readUsage();
    final roleMap = Map<String, Object?>.from(
      usage[cleanedRole] is Map
          ? Map<String, Object?>.from(usage[cleanedRole]! as Map)
          : <String, Object?>{},
    );
    final current = roleMap[cleanedType];
    final next = (current is num ? current.toInt() : 0) + amount;
    roleMap[cleanedType] = next > 1000000 ? 1000000 : next;
    usage[cleanedRole] = roleMap;
    _writeUsage(usage);
  }

  /// Priority order for [role]: categories used most come first, then the
  /// default order today's classes, fees, people, history.
  List<FirstSyncPriority> prefetchOrder(String role) {
    final usage = _readUsage();
    final roleMap = usage[role.trim()] is Map
        ? Map<String, Object?>.from(usage[role.trim()]! as Map)
        : <String, Object?>{};
    final counts = <FirstSyncPriority, int>{
      for (final priority in _defaultPrefetchOrder) priority: 0,
    };
    for (final entry in roleMap.entries) {
      final priority = priorityForEntityType(entry.key);
      final value = entry.value;
      counts[priority] =
          (counts[priority] ?? 0) + (value is num ? value.toInt() : 0);
    }
    final order = List<FirstSyncPriority>.of(_defaultPrefetchOrder);
    order.sort((a, b) {
      final byCount = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
      if (byCount != 0) return byCount;
      return _defaultPrefetchOrder
          .indexOf(a)
          .compareTo(_defaultPrefetchOrder.indexOf(b));
    });
    return List<FirstSyncPriority>.unmodifiable(order);
  }

  /// Measures the workspace and plans evictions to stay within [budgetBytes].
  /// It does not delete files. [coldAfterDays] decides which media is cold.
  Future<StorageBudgetReport> evaluate({
    required String role,
    required int budgetBytes,
    int coldAfterDays = 30,
  }) async {
    if (budgetBytes < 1) {
      throw const StorageBudgetException(
        'invalid_budget',
        'the storage budget must be positive',
      );
    }
    if (coldAfterDays < 0) {
      throw const StorageBudgetException(
        'invalid_cold_days',
        'coldAfterDays must not be negative',
      );
    }
    final cutoff = _clock().toUtc().subtract(Duration(days: coldAfterDays));
    final protectedPaths = _protectedLocalMediaPaths();
    final mediaPrefix = _mediaPrefix();
    final allFiles = await _scanFiles();
    var totalBytes = 0;
    var protectedBytes = 0;
    final candidates = <StorageEvictionCandidate>[];
    for (final file in allFiles) {
      final relative = _relativePath(paths.root.path, file.path);
      final length = await file.length();
      totalBytes += length;
      final isMedia = relative.startsWith(mediaPrefix);
      final isProtected = protectedPaths.contains(relative);
      if (isProtected) protectedBytes += length;
      if (!isMedia || isProtected) continue;
      final modified = (await file.lastModified()).toUtc();
      if (modified.isAfter(cutoff)) continue;
      candidates.add(
        StorageEvictionCandidate(
          relativePath: relative,
          file: file,
          byteLength: length,
          modifiedAt: modified,
          protected: false,
        ),
      );
    }
    candidates.sort((a, b) {
      final byTime = a.modifiedAt.compareTo(b.modifiedAt);
      if (byTime != 0) return byTime;
      return a.relativePath.compareTo(b.relativePath);
    });
    final reclaimable = candidates.fold<int>(
      0,
      (sum, candidate) => sum + candidate.byteLength,
    );
    final planned = <StorageEvictionCandidate>[];
    var reclaimed = 0;
    for (final candidate in candidates) {
      if (totalBytes - reclaimed <= budgetBytes) break;
      planned.add(candidate);
      reclaimed += candidate.byteLength;
    }
    final shortfall = totalBytes - reclaimed > budgetBytes
        ? totalBytes - reclaimed - budgetBytes
        : 0;
    return StorageBudgetReport(
      budgetBytes: budgetBytes,
      totalBytes: totalBytes,
      protectedBytes: protectedBytes,
      reclaimableBytes: reclaimable,
      reclaimedBytes: reclaimed,
      shortfallBytes: shortfall,
      plannedEvictions: List<StorageEvictionCandidate>.unmodifiable(planned),
      prefetchOrder: prefetchOrder(role),
    );
  }

  /// Deletes only the planned cold-media files and returns the report. The
  /// plan is recomputed just before deletion so a newly queued attachment is
  /// protected.
  Future<StorageBudgetReport> enforce({
    required String role,
    required int budgetBytes,
    int coldAfterDays = 30,
  }) async {
    final report = await evaluate(
      role: role,
      budgetBytes: budgetBytes,
      coldAfterDays: coldAfterDays,
    );
    final cutoff = _clock().toUtc().subtract(Duration(days: coldAfterDays));
    final deleted = <StorageEvictionCandidate>[];
    var reclaimed = 0;
    for (final candidate in report.plannedEvictions) {
      // Re-check protections before every delete. A file can become queued
      // after the plan was made, and then it must not be evicted.
      if (_protectedLocalMediaPaths().contains(candidate.relativePath)) {
        continue;
      }
      if (!await candidate.file.exists()) continue;
      // Skip a file that changed after the plan; it is no longer the cold file
      // the report described.
      if (await candidate.file.length() != candidate.byteLength) continue;
      final modified = (await candidate.file.lastModified()).toUtc();
      if (modified.isAfter(cutoff)) continue;
      try {
        await candidate.file.delete();
      } catch (_) {
        throw const StorageBudgetException(
          'eviction_failed',
          'a cold media file could not be removed',
        );
      }
      reclaimed += candidate.byteLength;
      deleted.add(candidate);
    }
    final remaining = report.totalBytes - reclaimed;
    return StorageBudgetReport(
      budgetBytes: report.budgetBytes,
      totalBytes: report.totalBytes,
      protectedBytes: report.protectedBytes,
      reclaimableBytes: report.reclaimableBytes,
      reclaimedBytes: reclaimed,
      shortfallBytes: remaining > report.budgetBytes
          ? remaining - report.budgetBytes
          : 0,
      plannedEvictions: List<StorageEvictionCandidate>.unmodifiable(deleted),
      prefetchOrder: report.prefetchOrder,
    );
  }

  String _mediaPrefix() {
    final segments = paths.mediaDir.uri.pathSegments
        .where((segment) => segment.trim().isNotEmpty)
        .toList();
    final name = segments.isEmpty ? 'media' : segments.last;
    return '$name/';
  }

  Map<String, Object?> _readUsage() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[usageKey],
    );
    if (rows.isEmpty) return <String, Object?>{};
    final raw = '${rows.first['value'] ?? ''}'.trim();
    if (raw.isEmpty) return <String, Object?>{};
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, Object?>.from(decoded) : <String, Object?>{};
    } catch (_) {
      return <String, Object?>{};
    }
  }

  void _writeUsage(Map<String, Object?> usage) {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[
        usageKey,
        jsonEncode(usage),
        _clock().toUtc().toIso8601String(),
      ],
    );
  }

  Set<String> _protectedLocalMediaPaths() {
    final rows = _select(
      'SELECT local_path FROM attachment_manifest '
      'WHERE upload_state IN (?, ?) AND local_path IS NOT NULL',
      <Object?>['local_only', 'queued'],
    );
    final rootPath = _trimTrailingSlash(_normalize(paths.root.absolute.path));
    final protected = <String>{};
    for (final row in rows) {
      final raw = '${row['local_path'] ?? ''}'.trim();
      if (raw.isEmpty) continue;
      final normalized = _normalize(raw);
      var relative = normalized;
      if (normalized.startsWith('$rootPath/')) {
        relative = normalized.substring(rootPath.length + 1);
      }
      relative = relative.replaceFirst(RegExp(r'^/+'), '');
      if (relative.isNotEmpty) protected.add(relative);
    }
    return protected;
  }

  Future<List<File>> _scanFiles() async {
    final root = paths.root.absolute;
    if (!await root.exists()) return const <File>[];
    final files = <File>[];
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is File) files.add(entity);
    }
    return files;
  }
}

const List<FirstSyncPriority> _defaultPrefetchOrder = <FirstSyncPriority>[
  FirstSyncPriority.today,
  FirstSyncPriority.fees,
  FirstSyncPriority.people,
  FirstSyncPriority.history,
];

String _normalize(String path) => path.replaceAll('\\', '/');

String _trimTrailingSlash(String path) =>
    path.endsWith('/') ? path.substring(0, path.length - 1) : path;

String _relativePath(String root, String path) {
  final rootPath = _trimTrailingSlash(_normalize(Directory(root).absolute.path));
  final normalized = _normalize(path);
  if (!normalized.startsWith('$rootPath/')) {
    throw const StorageBudgetException(
      'path_outside_workspace',
      'a scanned file is outside the workspace',
    );
  }
  return normalized.substring(rootPath.length + 1);
}
