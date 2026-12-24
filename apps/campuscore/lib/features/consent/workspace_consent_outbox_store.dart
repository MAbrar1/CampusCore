import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'consent_repository.dart';

/// Persists the consent and governance operation outbox in `workspace_meta` so
/// offline T1 registry, request-desk, policy and legal changes survive restart.
class WorkspaceConsentOutboxStore implements ConsentOutboxStore {
  WorkspaceConsentOutboxStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  static const String key = 'consent.outbox';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  @override
  Map<String, Object?> read() {
    final rows = _select('SELECT value FROM workspace_meta WHERE key = ?', <Object?>[key]);
    if (rows.isEmpty) return <String, Object?>{};
    final raw = '${rows.first['value'] ?? ''}'.trim();
    if (raw.isEmpty) return <String, Object?>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, Object?>{};
      return Map<String, Object?>.from(decoded);
    } catch (_) {
      return <String, Object?>{};
    }
  }

  @override
  void write(Map<String, Object?> value) {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      <Object?>[key, jsonEncode(value), _clock().toUtc().toIso8601String()],
    );
  }
}
