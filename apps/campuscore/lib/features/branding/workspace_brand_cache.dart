import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';

/// Caches the active brand version in `workspace_meta` so an offline start
/// shows the last brand the device saw.
class WorkspaceTenantBrandCache implements TenantBrandCache {
  WorkspaceTenantBrandCache({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  static const String key = 'tenant.brand.cache';
  static const String versionKey = 'tenant.brand.cached_at';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  @override
  TenantBrandVersion? read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return null;
    final raw = '${rows.first['value'] ?? ''}'.trim();
    if (raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final brand = TenantBrandVersion.fromJson(Map<String, Object?>.from(decoded));
      if (brand.version < 1 || brand.nameLatin.trim().isEmpty) return null;
      return brand;
    } catch (_) {
      return null;
    }
  }

  @override
  void write(TenantBrandVersion brand) {
    final encoded = jsonEncode(brand.toJson());
    _put(key, encoded);
    _put(versionKey, _clock().toUtc().toIso8601String());
  }

  @override
  void clear() {
    _execute('DELETE FROM workspace_meta WHERE key = ?', <Object?>[key]);
    _execute('DELETE FROM workspace_meta WHERE key = ?', <Object?>[versionKey]);
  }

  void _put(String name, String value) {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[name, value, _clock().toUtc().toIso8601String()],
    );
  }
}
