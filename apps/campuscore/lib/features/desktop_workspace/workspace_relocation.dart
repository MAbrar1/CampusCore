import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

/// A workspace relocation refused or failed. The previous workspace stays in
/// place and openable unless a later rollback step says otherwise.
class WorkspaceRelocationException implements Exception {
  const WorkspaceRelocationException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'WorkspaceRelocationException($code): $message';
}

/// Copies the complete workspace tree into [staging]. Tests can replace it to
/// simulate a failed or partial copy.
typedef WorkspaceFileCopier =
    Future<void> Function(Directory source, Directory staging);

class RelocationManifestEntry {
  const RelocationManifestEntry({
    required this.sha256,
    required this.byteLength,
  });

  final String sha256;
  final int byteLength;

  String get token => '$sha256:$byteLength';
}

class WorkspaceRelocationResult {
  const WorkspaceRelocationResult({
    required this.migrationId,
    required this.sourceRoot,
    required this.targetRoot,
    required this.pointerFile,
    required this.manifest,
    required this.manifestChecksum,
    required this.fileCount,
    required this.totalBytes,
  });

  final String migrationId;
  final Directory sourceRoot;
  final Directory targetRoot;
  final File pointerFile;
  final Map<String, RelocationManifestEntry> manifest;
  final String manifestChecksum;
  final int fileCount;
  final int totalBytes;

  /// The old copy is retained until [WorkspaceRelocationService.finalize] is
  /// called after the app reopens the new path successfully.
  bool get oldCopyRetained => true;
}

/// The small pointer file the app reads at start-up to find the active
/// workspace. It holds paths, a migration id and a time only, never school data.
class WorkspacePointer {
  const WorkspacePointer({
    required this.schemaVersion,
    required this.migrationId,
    required this.workspaceRoot,
    required this.updatedAt,
  });

  final int schemaVersion;
  final String migrationId;
  final String workspaceRoot;
  final String updatedAt;

  /// Returns null when the file is missing, is not JSON or does not match the
  /// pointer schema. Callers then keep the configured workspace root.
  static Future<WorkspacePointer?> read(File file) async {
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return null;
      final map = Map<String, Object?>.from(decoded);
      final version = map['schemaVersion'];
      final migrationId = '${map['migrationId'] ?? ''}'.trim();
      final workspaceRoot = '${map['workspaceRoot'] ?? ''}'.trim();
      final updatedAt = '${map['updatedAt'] ?? ''}'.trim();
      if (version != 1 ||
          migrationId.isEmpty ||
          workspaceRoot.isEmpty ||
          updatedAt.isEmpty) {
        return null;
      }
      return WorkspacePointer(
        schemaVersion: 1,
        migrationId: migrationId,
        workspaceRoot: workspaceRoot,
        updatedAt: updatedAt,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Reads the relocation pointer at start-up. The pointer target wins only when
/// its workspace database exists; otherwise the configured root is used, so a
/// missing or broken pointer never opens an empty workspace silently.
Future<String> resolveWorkspaceRoot(
  String configuredRoot, {
  required File pointerFile,
}) async {
  final configured = configuredRoot.trim();
  final pointer = await WorkspacePointer.read(pointerFile);
  if (pointer != null) {
    final candidate = Directory(pointer.workspaceRoot);
    if (await WorkspacePaths(candidate).databaseFile.exists()) {
      return pointer.workspaceRoot;
    }
  }
  return configured;
}

/// Crash-safe workspace relocation (DW-14).
///
/// The order is fixed: quiesce writers, checkpoint the WAL, record the
/// migration in `workspace_migration`, copy to a sibling staging folder,
/// compare the complete file manifest and checksums, reopen the staged
/// database, switch the staging folder into place, reopen and verify the new
/// database, then atomically swap the pointer file. The old workspace is kept
/// until [finalize] removes it. Any failure removes staging and leaves the old
/// workspace and pointer in place.
class WorkspaceRelocationService {
  WorkspaceRelocationService({
    required List<int> key,
    required this.pointerFile,
    this.requireEncryption = true,
    DateTime Function()? clock,
    String Function()? newMigrationId,
    WorkspaceFileCopier? copier,
  }) : _key = Uint8List.fromList(key),
       _clock = clock ?? DateTime.now,
       _newMigrationId = newMigrationId ?? _defaultMigrationId,
       _copier = copier ?? _copyWorkspace {
    requireWorkspaceKey(_key);
    if (pointerFile.path.trim().isEmpty) {
      throw ArgumentError.value(
        pointerFile.path,
        'pointerFile',
        'workspace pointer path must not be empty',
      );
    }
  }

  final File pointerFile;
  final bool requireEncryption;
  final Uint8List _key;
  final DateTime Function() _clock;
  final String Function() _newMigrationId;
  final WorkspaceFileCopier _copier;

  Future<WorkspaceRelocationResult> relocate({
    required Directory sourceRoot,
    required Directory targetRoot,
    required Future<void> Function() quiesce,
    required Future<void> Function() resume,
  }) async {
    final source = sourceRoot.absolute;
    final target = targetRoot.absolute;
    final sourcePath = _trimTrailingSlash(_normalize(source.path));
    final targetPath = _trimTrailingSlash(_normalize(target.path));
    if (sourcePath == targetPath) {
      throw const WorkspaceRelocationException(
        'same_path',
        'the target workspace path must differ from the current path',
      );
    }
    if (_isInside(targetPath, sourcePath) || _isInside(sourcePath, targetPath)) {
      throw const WorkspaceRelocationException(
        'nested_path',
        'the source and target workspace paths must not contain each other',
      );
    }
    if (!await source.exists()) {
      throw const WorkspaceRelocationException(
        'source_missing',
        'the current workspace folder does not exist',
      );
    }
    final sourcePaths = WorkspacePaths(source);
    final sourceDatabase = sourcePaths.databaseFile;
    if (!await sourceDatabase.exists()) {
      throw const WorkspaceRelocationException(
        'database_missing',
        'the current workspace database does not exist',
      );
    }
    // A crash after the staged copy was renamed but before the pointer swap
    // leaves a target folder with an unfinished migration row. The pointer
    // still names the old workspace, so this folder is abandoned and can be
    // removed before the new attempt checks for an empty target.
    await _cleanupAbandonedTarget(
      target: target,
      sourcePath: sourcePath,
      targetPath: targetPath,
      sourceDatabase: sourceDatabase,
    );
    if (await target.exists()) {
      final existing = await target.list().toList();
      if (existing.isNotEmpty) {
        throw const WorkspaceRelocationException(
          'target_not_empty',
          'the target workspace folder must be new or empty',
        );
      }
      await target.delete();
    }
    final targetParent = target.parent;
    await targetParent.create(recursive: true);
    final migrationId = _newMigrationId();
    final startedAt = _clock().toUtc().toIso8601String();
    final staging = Directory(
      '${targetParent.path}${Platform.pathSeparator}'
      '.${_baseName(targetPath)}.relocate-$migrationId',
    );
    final temporaryPointer = File('${pointerFile.path}.tmp.$migrationId');
    var switched = false;
    var pointerSwapped = false;
    var quiesced = false;
    try {
      await quiesce();
      quiesced = true;

      var database = await WorkspaceDatabase.open(
        file: sourceDatabase,
        key: _key,
        requireEncryption: requireEncryption,
      );
      try {
        database.select('PRAGMA wal_checkpoint(TRUNCATE)');
        database.execute(
          'INSERT INTO workspace_migration '
          '(migration_id, from_path, to_path, state, started_at) '
          'VALUES (?, ?, ?, ?, ?)',
          <Object?>[migrationId, sourcePath, targetPath, 'quiescing', startedAt],
        );
        database.execute(
          'UPDATE workspace_migration SET state = ? WHERE migration_id = ?',
          <Object?>['copying', migrationId],
        );
      } finally {
        await database.close();
      }

      await _copier(source, staging);

      final stagedDatabase = File(
        '${staging.path}${Platform.pathSeparator}data'
        '${Platform.pathSeparator}workspace.db',
      );
      if (!await stagedDatabase.exists()) {
        throw const WorkspaceRelocationException(
          'copy_incomplete',
          'the staged workspace database is missing',
        );
      }
      final sourceManifest = await _manifest(source);
      final stagedManifest = await _manifest(staging);
      if (!_sameManifest(sourceManifest, stagedManifest)) {
        throw const WorkspaceRelocationException(
          'checksum_mismatch',
          'the copied workspace files do not match the source checksums',
        );
      }

      database = await WorkspaceDatabase.open(
        file: stagedDatabase,
        key: _key,
        requireEncryption: requireEncryption,
      );
      try {
        database.execute(
          'UPDATE workspace_migration SET state = ? WHERE migration_id = ?',
          <Object?>['verifying', migrationId],
        );
        final row = database.select(
          'SELECT state FROM workspace_migration WHERE migration_id = ?',
          <Object?>[migrationId],
        );
        if (row.isEmpty) {
          throw const WorkspaceRelocationException(
            'migration_row_missing',
            'the copied database did not keep the migration record',
          );
        }
      } finally {
        await database.close();
      }

      await staging.rename(target.path);
      switched = true;

      final targetDatabase = File(
        '${target.path}${Platform.pathSeparator}data'
        '${Platform.pathSeparator}workspace.db',
      );
      database = await WorkspaceDatabase.open(
        file: targetDatabase,
        key: _key,
        requireEncryption: requireEncryption,
      );
      try {
        database.execute(
          'UPDATE workspace_migration SET state = ?, finished_at = ? '
          'WHERE migration_id = ?',
          <Object?>[
            'switched',
            _clock().toUtc().toIso8601String(),
            migrationId,
          ],
        );
        final check = database.select(
          'SELECT state, from_path, to_path FROM workspace_migration '
          'WHERE migration_id = ?',
          <Object?>[migrationId],
        );
        if (check.isEmpty ||
            check.first['state'] != 'switched' ||
            check.first['from_path'] != sourcePath ||
            check.first['to_path'] != targetPath) {
          throw const WorkspaceRelocationException(
            'target_verify_failed',
            'the new workspace database did not confirm the move',
          );
        }
      } finally {
        await database.close();
      }

      final targetManifest = await _manifest(target, omitDatabase: true);
      final expected = Map<String, RelocationManifestEntry>.of(sourceManifest)
        ..remove('data/workspace.db');
      if (!_sameManifest(expected, targetManifest)) {
        throw const WorkspaceRelocationException(
          'target_manifest_mismatch',
          'the new workspace files changed after the switch',
        );
      }

      await pointerFile.parent.create(recursive: true);
      await temporaryPointer.writeAsString(
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'migrationId': migrationId,
          'workspaceRoot': targetPath,
          'updatedAt': _clock().toUtc().toIso8601String(),
        }),
        flush: true,
      );
      await temporaryPointer.rename(pointerFile.path);
      pointerSwapped = true;

      // Mark the old copy as completed only after the pointer commits. The
      // abandoned-target cleanup accepts only a source row still in copying or
      // verifying, so a moved and used workspace is never deleted when the
      // pointer file later goes missing or becomes unreadable.
      try {
        final sourceDatabaseHandle = await WorkspaceDatabase.open(
          file: sourceDatabase,
          key: _key,
          requireEncryption: requireEncryption,
        );
        try {
          sourceDatabaseHandle.execute(
            'UPDATE workspace_migration SET state = ?, finished_at = ? '
            'WHERE migration_id = ?',
            <Object?>[
              'switched',
              _clock().toUtc().toIso8601String(),
              migrationId,
            ],
          );
        } finally {
          await sourceDatabaseHandle.close();
        }
      } catch (_) {
        // The pointer already names the target. The target must stay active;
        // a later start will use the pointer, and cleanup will not touch the
        // target while the pointer names it.
      }

      return WorkspaceRelocationResult(
        migrationId: migrationId,
        sourceRoot: source,
        targetRoot: target,
        pointerFile: pointerFile,
        manifest: Map<String, RelocationManifestEntry>.unmodifiable(
          sourceManifest,
        ),
        manifestChecksum: _manifestChecksum(sourceManifest),
        fileCount: sourceManifest.length,
        totalBytes: sourceManifest.values.fold<int>(
          0,
          (sum, entry) => sum + entry.byteLength,
        ),
      );
    } catch (error) {
      try {
        if (await staging.exists()) await staging.delete(recursive: true);
      } catch (_) {}
      try {
        if (await temporaryPointer.exists()) await temporaryPointer.delete();
      } catch (_) {}
      // Once the pointer commits, the target is the active workspace. A late
      // error must never delete it and leave the pointer naming a missing root.
      if (!pointerSwapped && switched && await target.exists()) {
        try {
          await target.delete(recursive: true);
        } catch (_) {}
      }
      try {
        if (await sourceDatabase.exists()) {
          final database = await WorkspaceDatabase.open(
            file: sourceDatabase,
            key: _key,
            requireEncryption: requireEncryption,
          );
          try {
            database.execute(
              'UPDATE workspace_migration SET state = ?, finished_at = ? '
              'WHERE migration_id = ?',
              <Object?>[
                'rolled_back',
                _clock().toUtc().toIso8601String(),
                migrationId,
              ],
            );
          } finally {
            await database.close();
          }
        }
      } catch (_) {}
      if (error is WorkspaceRelocationException) rethrow;
      throw WorkspaceRelocationException(
        'relocation_failed',
        'workspace relocation failed: $error',
      );
    } finally {
      if (quiesced) {
        try {
          await resume();
        } catch (_) {}
      }
    }
  }

  /// Removes an abandoned target folder left by a crash between the staging
  /// rename and the pointer swap. The target must carry a `verifying` or
  /// `switched` migration row for this source and target, the pointer must not
  /// name it, and the source database must still hold the same migration row in
  /// copying or verifying. A completed relocation marks the source row
  /// switched, so cleanup refuses a moved workspace even when the pointer file
  /// is missing or broken.
  Future<void> _cleanupAbandonedTarget({
    required Directory target,
    required String sourcePath,
    required String targetPath,
    required File sourceDatabase,
  }) async {
    if (!await target.exists()) return;
    final pointer = await WorkspacePointer.read(pointerFile);
    if (pointer != null &&
        _trimTrailingSlash(_normalize(pointer.workspaceRoot)) == targetPath) {
      return;
    }
    final targetDatabase = WorkspacePaths(target).databaseFile;
    if (!await targetDatabase.exists()) return;

    String migrationId;
    try {
      final handle = await WorkspaceDatabase.open(
        file: targetDatabase,
        key: _key,
        requireEncryption: requireEncryption,
      );
      try {
        final rows = handle.select(
          'SELECT migration_id, from_path, to_path FROM workspace_migration '
          "WHERE state IN ('verifying', 'switched') "
          'AND from_path = ? AND to_path = ? '
          'ORDER BY started_at DESC LIMIT 1',
          <Object?>[sourcePath, targetPath],
        );
        if (rows.isEmpty) return;
        migrationId = '${rows.first['migration_id'] ?? ''}'.trim();
        if (migrationId.isEmpty) return;
      } finally {
        await handle.close();
      }
    } catch (_) {
      // Not a workspace database from this relocation; leave the folder alone
      // and let the normal non-empty target check refuse it.
      return;
    }

    var sourceMatches = false;
    try {
      final handle = await WorkspaceDatabase.open(
        file: sourceDatabase,
        key: _key,
        requireEncryption: requireEncryption,
      );
      try {
        final rows = handle.select(
          'SELECT state, from_path, to_path FROM workspace_migration '
          'WHERE migration_id = ?',
          <Object?>[migrationId],
        );
        final state = rows.isEmpty ? '' : '${rows.first['state'] ?? ''}';
        sourceMatches =
            rows.isNotEmpty &&
            (state == 'copying' || state == 'verifying') &&
            _trimTrailingSlash(_normalize('${rows.first['from_path'] ?? ''}')) ==
                sourcePath &&
            _trimTrailingSlash(_normalize('${rows.first['to_path'] ?? ''}')) ==
                targetPath;
      } finally {
        await handle.close();
      }
    } catch (_) {
      return;
    }
    if (!sourceMatches) return;

    try {
      await target.delete(recursive: true);
    } catch (error) {
      throw WorkspaceRelocationException(
        'abandoned_target_cleanup_failed',
        'could not remove the abandoned target folder: $error',
      );
    }
    try {
      final handle = await WorkspaceDatabase.open(
        file: sourceDatabase,
        key: _key,
        requireEncryption: requireEncryption,
      );
      try {
        handle.execute(
          'UPDATE workspace_migration SET state = ?, finished_at = ? '
          'WHERE migration_id = ? '
          "AND state IN ('quiescing', 'copying', 'verifying', 'switched')",
          <Object?>[
            'rolled_back',
            _clock().toUtc().toIso8601String(),
            migrationId,
          ],
        );
      } finally {
        await handle.close();
      }
    } catch (_) {
      // The abandoned folder is gone; marking the old row is best effort.
    }
  }

  /// Removes the retained old copy after the caller confirms the new workspace
  /// opens and works. The pointer must already name [targetRoot].
  Future<void> finalize({
    required String migrationId,
    required Directory sourceRoot,
    required Directory targetRoot,
  }) async {
    final source = sourceRoot.absolute;
    final target = targetRoot.absolute;
    final sourcePath = _trimTrailingSlash(_normalize(source.path));
    final targetPath = _trimTrailingSlash(_normalize(target.path));
    if (sourcePath == targetPath ||
        _isInside(sourcePath, targetPath) ||
        _isInside(targetPath, sourcePath)) {
      throw const WorkspaceRelocationException(
        'invalid_finalize_path',
        'the old copy and the new workspace must be separate folders',
      );
    }
    final pointer = await _readPointer();
    if (pointer['workspaceRoot'] != targetPath ||
        pointer['migrationId'] != migrationId) {
      throw const WorkspaceRelocationException(
        'pointer_mismatch',
        'the workspace pointer does not name this relocation',
      );
    }
    final targetDatabase = WorkspacePaths(target).databaseFile;
    if (!await targetDatabase.exists()) {
      throw const WorkspaceRelocationException(
        'target_missing',
        'the new workspace database does not exist',
      );
    }
    final database = await WorkspaceDatabase.open(
      file: targetDatabase,
      key: _key,
      requireEncryption: requireEncryption,
    );
    try {
      final row = database.select(
        'SELECT state FROM workspace_migration WHERE migration_id = ?',
        <Object?>[migrationId],
      );
      final state = row.isEmpty ? '' : '${row.first['state'] ?? ''}';
      if (state != 'switched' && state != 'cleaned') {
        throw const WorkspaceRelocationException(
          'migration_not_switched',
          'this relocation is not ready to clean up its old copy',
        );
      }
      // Remove the old copy before marking the migration cleaned. If the
      // delete fails, the state stays switched and the user can retry.
      if (await source.exists()) {
        await source.delete(recursive: true);
      }
      database.execute(
        'UPDATE workspace_migration SET state = ?, finished_at = ? '
        'WHERE migration_id = ?',
        <Object?>[
          'cleaned',
          _clock().toUtc().toIso8601String(),
          migrationId,
        ],
      );
    } finally {
      await database.close();
    }
  }

  Future<Map<String, Object?>> _readPointer() async {
    if (!await pointerFile.exists()) {
      throw const WorkspaceRelocationException(
        'pointer_missing',
        'the workspace pointer file does not exist',
      );
    }
    try {
      final decoded = jsonDecode(await pointerFile.readAsString());
      if (decoded is! Map) {
        throw const FormatException('pointer must be an object');
      }
      return Map<String, Object?>.from(decoded);
    } catch (_) {
      throw const WorkspaceRelocationException(
        'pointer_invalid',
        'the workspace pointer file is not valid',
      );
    }
  }
}

String _defaultMigrationId() =>
    'reloc-${DateTime.now().toUtc().microsecondsSinceEpoch}';

Future<void> _copyWorkspace(Directory source, Directory staging) async {
  await staging.create(recursive: true);
  await for (final entity in source.list(recursive: true, followLinks: false)) {
    final relative = _relativePath(source.path, entity.path);
    final destination =
        '${staging.path}${Platform.pathSeparator}'
        '${relative.replaceAll('/', Platform.pathSeparator)}';
    if (entity is Link) {
      throw const WorkspaceRelocationException(
        'symlink_not_supported',
        'workspace relocation does not copy symbolic links',
      );
    }
    if (entity is Directory) {
      await Directory(destination).create(recursive: true);
    } else if (entity is File) {
      final target = File(destination);
      await target.parent.create(recursive: true);
      await entity.copy(destination);
      await target.setLastModified(await entity.lastModified());
    }
  }
}

Future<Map<String, RelocationManifestEntry>> _manifest(
  Directory root, {
  bool omitDatabase = false,
}) async {
  final manifest = <String, RelocationManifestEntry>{};
  await for (final entity in root.list(recursive: true, followLinks: false)) {
    if (entity is Link) {
      throw const WorkspaceRelocationException(
        'symlink_not_supported',
        'workspace relocation does not read symbolic links',
      );
    }
    if (entity is! File) continue;
    final relative = _relativePath(root.absolute.path, entity.path);
    if (omitDatabase && relative == 'data/workspace.db') continue;
    final bytes = await entity.readAsBytes();
    manifest[relative] = RelocationManifestEntry(
      sha256: sha256Hex(bytes),
      byteLength: bytes.length,
    );
  }
  final keys = manifest.keys.toList()..sort();
  return <String, RelocationManifestEntry>{
    for (final key in keys) key: manifest[key]!,
  };
}

bool _sameManifest(
  Map<String, RelocationManifestEntry> left,
  Map<String, RelocationManifestEntry> right,
) {
  if (left.length != right.length) return false;
  for (final entry in left.entries) {
    if (right[entry.key]?.token != entry.value.token) return false;
  }
  return true;
}

String _manifestChecksum(Map<String, RelocationManifestEntry> manifest) {
  final keys = manifest.keys.toList()..sort();
  final buffer = StringBuffer();
  for (final key in keys) {
    buffer.writeln('$key=${manifest[key]!.token}');
  }
  return sha256Hex(utf8.encode(buffer.toString()));
}

String _relativePath(String root, String path) {
  final rootPath = _trimTrailingSlash(_normalize(root));
  final normalized = _normalize(path);
  if (!normalized.startsWith('$rootPath/')) {
    throw WorkspaceRelocationException(
      'path_outside_workspace',
      'file is outside the workspace: $path',
    );
  }
  return normalized.substring(rootPath.length + 1);
}

bool _isInside(String path, String parent) =>
    path.startsWith('$parent/');

String _normalize(String path) => path.replaceAll('\\', '/');

String _trimTrailingSlash(String path) =>
    path.endsWith('/') ? path.substring(0, path.length - 1) : path;

String _baseName(String path) {
  final index = path.lastIndexOf('/');
  return index < 0 ? path : path.substring(index + 1);
}
