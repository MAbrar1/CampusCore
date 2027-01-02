import 'dart:io';

import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'prioritized_sync.dart';
import 'storage_budget.dart';
import 'workspace_relocation.dart';

/// A relocation row whose old copy is still on disk and can be removed.
class PendingWorkspaceMigration {
  const PendingWorkspaceMigration({
    required this.migrationId,
    required this.fromPath,
    required this.toPath,
    required this.state,
    required this.startedAt,
  });

  final String migrationId;
  final String fromPath;
  final String toPath;
  final String state;
  final String startedAt;
}

/// Everything the desktop workspace screen shows. It contains local paths,
/// usage sizes and sync progress only; never student or family data.
class DesktopWorkspaceSnapshot {
  const DesktopWorkspaceSnapshot({
    required this.currentRoot,
    required this.role,
    required this.storageBudget,
    required this.firstSyncProgress,
    required this.restartRequired,
    this.pendingMigration,
  });

  final String currentRoot;
  final String role;
  final StorageBudgetReport storageBudget;
  final FirstSyncProgress? firstSyncProgress;
  final PendingWorkspaceMigration? pendingMigration;
  final bool restartRequired;

  DesktopWorkspaceSnapshot copyWith({
    String? currentRoot,
    String? role,
    StorageBudgetReport? storageBudget,
    FirstSyncProgress? firstSyncProgress,
    bool? restartRequired,
    PendingWorkspaceMigration? pendingMigration,
    bool clearPendingMigration = false,
  }) => DesktopWorkspaceSnapshot(
    currentRoot: currentRoot ?? this.currentRoot,
    role: role ?? this.role,
    storageBudget: storageBudget ?? this.storageBudget,
    firstSyncProgress: firstSyncProgress ?? this.firstSyncProgress,
    pendingMigration: clearPendingMigration
        ? null
        : (pendingMigration ?? this.pendingMigration),
    restartRequired: restartRequired ?? this.restartRequired,
  );
}

abstract interface class DesktopWorkspaceRepository {
  Future<DesktopWorkspaceSnapshot> load();
  Future<DesktopWorkspaceSnapshot> enforceStorage();
  Future<DesktopWorkspaceSnapshot> relocate(String targetPath);
  Future<DesktopWorkspaceSnapshot> finalizeRelocation();
  Future<void> restartWorkspace();
}

/// Used when no workspace is open. It fails honestly instead of showing zero
/// bytes and pretending that the workspace is healthy.
class UnavailableDesktopWorkspaceRepository
    implements DesktopWorkspaceRepository {
  const UnavailableDesktopWorkspaceRepository();

  @override
  Future<DesktopWorkspaceSnapshot> load() async =>
      throw StateError('the local workspace is not open');

  @override
  Future<DesktopWorkspaceSnapshot> enforceStorage() async =>
      throw StateError('the local workspace is not open');

  @override
  Future<DesktopWorkspaceSnapshot> relocate(String targetPath) async =>
      throw StateError('the local workspace is not open');

  @override
  Future<DesktopWorkspaceSnapshot> finalizeRelocation() async =>
      throw StateError('the local workspace is not open');

  @override
  Future<void> restartWorkspace() async {}
}

/// The pointer file the app reads before it opens the workspace database.
File defaultWorkspacePointerFile() {
  const configured = String.fromEnvironment('CAMPUSCORE_WORKSPACE_POINTER');
  if (configured.trim().isNotEmpty) return File(configured.trim());
  final env = Platform.environment;
  final base =
      env['APPDATA'] ??
      env['XDG_DATA_HOME'] ??
      env['HOME'] ??
      Directory.current.path;
  final sep = Platform.pathSeparator;
  return File('$base${sep}.campuscore${sep}workspace-pointer.json');
}

int defaultWorkspaceStorageBudgetBytes() => const int.fromEnvironment(
  'CAMPUSCORE_STORAGE_BUDGET_BYTES',
  defaultValue: 5 * 1024 * 1024 * 1024,
);

String _primaryRole(Set<TenantRole> roles) {
  final wires = roles.map((role) => role.wire).toList()..sort();
  if (wires.isEmpty) return 'unknown';
  if (wires.contains('tenant_admin')) return 'tenant_admin';
  return wires.first;
}

String _normalizePath(String value) {
  final replaced = value.replaceAll('\\', '/');
  return replaced.endsWith('/') && replaced.length > 1
      ? replaced.substring(0, replaced.length - 1)
      : replaced;
}

/// Production desktop workspace repository over the open workspace database.
///
/// Relocation closes the live database in the quiesce hook. After that the
/// injected [onRestart] callback rebuilds the app over the path named by the
/// pointer. A failed attempt also keeps the database closed, so the restart
/// reopens the old workspace and `resume` does not pretend the old connections
/// are alive.
class WorkspaceDesktopWorkspaceRepository
    implements DesktopWorkspaceRepository {
  WorkspaceDesktopWorkspaceRepository({
    required WorkspaceDatabase database,
    required WorkspacePaths paths,
    required WorkspaceRelocationService relocation,
    required StorageBudgetService storageBudget,
    required PrioritizedFirstSync firstSync,
    required Set<TenantRole> roles,
    int? budgetBytes,
    Future<void> Function()? onRestart,
  }) : _database = database,
       _paths = paths,
       _relocation = relocation,
       _storage = storageBudget,
       _firstSync = firstSync,
       _role = _primaryRole(roles),
       _budgetBytes = budgetBytes ?? defaultWorkspaceStorageBudgetBytes(),
       _onRestart = onRestart;

  final WorkspaceDatabase _database;
  final WorkspacePaths _paths;
  final WorkspaceRelocationService _relocation;
  final StorageBudgetService _storage;
  final PrioritizedFirstSync _firstSync;
  final String _role;
  final int _budgetBytes;
  final Future<void> Function()? _onRestart;
  bool _databaseClosed = false;
  bool _restartRequired = false;
  DesktopWorkspaceSnapshot? _last;

  @override
  Future<DesktopWorkspaceSnapshot> load() async {
    if (_databaseClosed) {
      final last = _last;
      if (last == null) throw StateError('the workspace database is closed');
      return last.copyWith(restartRequired: true);
    }
    final report = await _storage.evaluate(
      role: _role,
      budgetBytes: _budgetBytes,
    );
    final progress = _firstSync.readProgress();
    final pending = _pendingMigration();
    final snapshot = DesktopWorkspaceSnapshot(
      currentRoot: _paths.root.absolute.path,
      role: _role,
      storageBudget: report,
      firstSyncProgress: progress,
      pendingMigration: pending,
      restartRequired: _restartRequired,
    );
    _last = snapshot;
    return snapshot;
  }

  PendingWorkspaceMigration? _pendingMigration() {
    final rows = _database.select(
      'SELECT migration_id, from_path, to_path, state, started_at '
      'FROM workspace_migration WHERE state = ? '
      'ORDER BY started_at DESC LIMIT 5',
      <Object?>['switched'],
    );
    final current = _normalizePath(_paths.root.absolute.path);
    for (final row in rows) {
      final toPath = '${row['to_path'] ?? ''}';
      if (_normalizePath(toPath) != current) continue;
      return PendingWorkspaceMigration(
        migrationId: '${row['migration_id'] ?? ''}',
        fromPath: '${row['from_path'] ?? ''}',
        toPath: toPath,
        state: '${row['state'] ?? ''}',
        startedAt: '${row['started_at'] ?? ''}',
      );
    }
    return null;
  }

  @override
  Future<DesktopWorkspaceSnapshot> enforceStorage() async {
    if (_databaseClosed) return load();
    final report = await _storage.enforce(
      role: _role,
      budgetBytes: _budgetBytes,
    );
    final base = await load();
    final updated = base.copyWith(storageBudget: report);
    _last = updated;
    return updated;
  }

  @override
  Future<DesktopWorkspaceSnapshot> relocate(String targetPath) async {
    if (_databaseClosed) return load();
    final trimmed = targetPath.trim();
    if (trimmed.isEmpty) {
      throw const WorkspaceRelocationException(
        'target_required',
        'enter a target folder for the workspace',
      );
    }
    final target = Directory(trimmed).absolute;
    // Load the real sizes before the database closes, so the screen still has
    // a complete snapshot after a successful move.
    _last ??= await load();
    try {
      final result = await _relocation.relocate(
        sourceRoot: _paths.root,
        targetRoot: target,
        quiesce: () async {
          await _database.close();
          _databaseClosed = true;
          _restartRequired = true;
        },
        resume: () async {
          // The live database stays closed. The restart button reopens the
          // workspace named by the pointer, or the old root after a failure.
          _restartRequired = true;
        },
      );
      final base = _last!;
      final snapshot = DesktopWorkspaceSnapshot(
        currentRoot: result.targetRoot.absolute.path,
        role: _role,
        storageBudget: base.storageBudget,
        firstSyncProgress: base.firstSyncProgress,
        pendingMigration: PendingWorkspaceMigration(
          migrationId: result.migrationId,
          fromPath: result.sourceRoot.absolute.path,
          toPath: result.targetRoot.absolute.path,
          state: 'switched',
          startedAt: '',
        ),
        restartRequired: true,
      );
      _last = snapshot;
      return snapshot;
    } catch (_) {
      if (_databaseClosed) {
        _restartRequired = true;
        final last = _last;
        if (last != null) _last = last.copyWith(restartRequired: true);
      }
      rethrow;
    }
  }

  @override
  Future<DesktopWorkspaceSnapshot> finalizeRelocation() async {
    if (_databaseClosed) {
      throw const WorkspaceRelocationException(
        'restart_required',
        'restart the app before removing the old workspace copy',
      );
    }
    final pending = _pendingMigration();
    if (pending == null) {
      throw const WorkspaceRelocationException(
        'no_pending_migration',
        'there is no old workspace copy to remove',
      );
    }
    await _relocation.finalize(
      migrationId: pending.migrationId,
      sourceRoot: Directory(pending.fromPath),
      targetRoot: _paths.root,
    );
    _last = null;
    return load();
  }

  @override
  Future<void> restartWorkspace() async {
    await _onRestart?.call();
  }
}
