import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'admissions_models.dart';
import 'admissions_repository.dart';

/// Keeps enquiries captured offline in `workspace_meta` so a restart does not
/// lose them and replay keeps each operation id.
class WorkspaceAdmissionsQueueStore implements AdmissionsQueueStore {
  WorkspaceAdmissionsQueueStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  static const String key = 'admissions.enquiry.queue';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  @override
  List<AdmissionEnquiryDraft> read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return const [];
    final raw = '${rows.first['value'] ?? ''}'.trim();
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map) AdmissionEnquiryDraft.fromJson(Map<String, Object?>.from(item)),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  void write(List<AdmissionEnquiryDraft> drafts) {
    final encoded = jsonEncode([for (final draft in drafts) draft.toJson()]);
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[key, encoded, _clock().toUtc().toIso8601String()],
    );
  }
}

/// Keeps FAM-02 rule actions waiting for the server in `workspace_meta`, so a
/// restart keeps each operation id and a replay cannot create a duplicate.
class WorkspaceAdmissionsRuleOutboxStore implements AdmissionsRuleOutboxStore {
  WorkspaceAdmissionsRuleOutboxStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  static const String key = 'admissions.rules.outbox';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  @override
  List<AdmissionQueuedRuleAction> read() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[key],
    );
    if (rows.isEmpty) return const [];
    final raw = '${rows.first['value'] ?? ''}'.trim();
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final actions = <AdmissionQueuedRuleAction>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          actions.add(AdmissionQueuedRuleAction.fromJson(Map<String, Object?>.from(item)));
        } catch (_) {
          // Skip an unreadable row; the other queued actions stay valid.
        }
      }
      return actions;
    } catch (_) {
      return const [];
    }
  }

  @override
  void write(List<AdmissionQueuedRuleAction> actions) {
    final encoded = jsonEncode([for (final action in actions) action.toJson()]);
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, '
      'updated_at = excluded.updated_at',
      <Object?>[key, encoded, _clock().toUtc().toIso8601String()],
    );
  }
}
