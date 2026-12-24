import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'parent_models.dart';
import 'parent_repository.dart';

/// Keeps each cached child home in the local workspace database, under one
/// `workspace_meta` key per guardian and child. The encrypted workspace file
/// survives an app restart, so the offline view shows the same saved home and
/// its age after a restart.
class WorkspaceParentCacheStore implements ParentCacheStore {
  WorkspaceParentCacheStore({
    required OutboxExecute execute,
    required OutboxSelect select,
  })  : _execute = execute,
        _select = select;

  static const keyPrefix = 'parent.home_cache.';

  final OutboxExecute _execute;
  final OutboxSelect _select;

  String keyFor(String guardianId, String childId) => '$keyPrefix$guardianId.$childId';

  @override
  Future<ParentSnapshot?> read(String guardianId, String childId) async {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[keyFor(guardianId, childId)],
    );
    if (rows.isEmpty) return null;
    try {
      final decoded = jsonDecode('${rows.first['value'] ?? ''}');
      if (decoded is! Map) return null;
      final map = Map<String, Object?>.from(decoded);
      final homeJson = map['home'];
      final cachedAt = DateTime.tryParse('${map['cachedAt'] ?? ''}');
      if (homeJson is! Map || cachedAt == null) return null;
      final home = ParentHome.fromJson(Map<String, Object?>.from(homeJson));
      if (home.guardianId != guardianId || home.childId != childId) return null;
      return ParentSnapshot(home: home, cachedAt: cachedAt.toUtc());
    } catch (_) {
      // A damaged cache entry is treated as no cache, never as invented data.
      return null;
    }
  }

  @override
  Future<void> write(String guardianId, String childId, ParentHome home, DateTime cachedAt) async {
    final value = jsonEncode(<String, Object?>{
      'home': home.toJson(),
      'cachedAt': cachedAt.toUtc().toIso8601String(),
    });
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[
        keyFor(guardianId, childId),
        value,
        cachedAt.toUtc().toIso8601String(),
      ],
    );
  }
}
