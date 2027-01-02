import 'dart:convert';
import 'dart:io';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

class WorkspaceRelocationException implements Exception {
  const WorkspaceRelocationException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Device side effects that must happen around a workspace move. Production
/// wires these to the workspace database lock, SQLCipher checkpoint, open and
/// the local `workspace_migration` log; tests use fakes.
abstract interface class WorkspaceRelocationHooks {
  Future<void> quiesceWriters();
  Future<void> releaseWriters();
  Future<void> checkpoint();
  Future<void> closeWorkspace();

  /// Opens the encrypted workspace at [root] with the device-held key. Returns
  /// false when the database cannot be opened or fails its integrity check.
  Future<bool> verifyWorkspace(String root, String databaseFile);
  Future<void> recordMigration(
    String state, {
    String? fromPath,
    String? toPath,
    String? detail,
  });
}

class WorkspaceRelocationResult {
  const WorkspaceRelocationResult({
    required this.workspaceId,
    required this.previousRoot,
    required this.newRoot,
    required this.manifestSha256,
    required this.filesCopied,
    required this.bytesCopied,
    required this.keptOldCopy,
    required this.verified,
  });

  final String workspaceId;
  final String previousRoot;
  final String newRoot;
  final String manifestSha256;
  final int filesCopied;
  final int bytesCopied;
  final bool keptOldCopy;
  final bool verified;
}

/// Stores the active workspace root in one JSON pointer. The pointer is replaced
/// by writing a temporary file in the same directory and renaming it, so a
/// crash leaves either the old root or the new root, never a partial pointer.
class WorkspacePointerStore {
  WorkspacePointerStore(this.directory);

  final Directory directory;

  File get _file => File('${directory.path}${Platform.pathSeparator}workspace_pointer.json');

  Map<String, String> readAll() {
    try {
      final raw = _file.readAsStringSync();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, String>{};
      return <String, String>{
        for (final entry in decoded.entries) '${entry.key}': '${entry.value}',
      };
    } on FileSystemException {
      return <String, String>{};
    } on FormatException {
      return <String, String>{};
    }
  }

  String? rootFor(String workspaceId) => readAll()[workspaceId];

  void switchTo(String workspaceId, String root) {
    final next = readAll()..[workspaceId] = root;
    _writeAtomic(next);
  }

  void restore(String workspaceId, String? previousRoot) {
    final next = readAll();
    if (previousRoot == null) {
      next.remove(workspaceId);
    } else {
      next[workspaceId] = previousRoot;
    }
    _writeAtomic(next);
  }

  void _writeAtomic(Map<String, String> value) {
    directory.createSync(recursive: true);
    final temp = File('${_file.path}.tmp-${DateTime.now().microsecondsSinceEpoch}');
    temp.writeAsStringSync(jsonEncode(value), flush: true);
    temp.renameSync(_file.path);
  }
}

/// DW-14: moves an encrypted workspace directory with quiesced writers, a
/// checksummed copy on the target filesystem, an atomic pointer switch, open
/// verification before the switch is accepted, and rollback to the untouched
/// old copy when any step fails. The old copy is retained after success.
class WorkspaceRelocationService {
  WorkspaceRelocationService({
    required this.hooks,
    required this.pointerStore,
    required this.workspaceId,
    this.databaseFile = 'workspace.db',
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final WorkspaceRelocationHooks hooks;
  final WorkspacePointerStore pointerStore;
  final String workspaceId;
  final String databaseFile;
  final DateTime Function() _clock;

  Future<WorkspaceRelocationResult> relocate({
    required String sourceRoot,
    required String targetRoot,
  }) async {
    final source = Directory(sourceRoot);
    final target = Directory(targetRoot);
    if (!source.existsSync()) {
      throw const WorkspaceRelocationException(
        'source_missing',
        'The current workspace folder was not found.',
      );
    }
    if (target.existsSync() && target.listSync().isNotEmpty) {
      throw const WorkspaceRelocationException(
        'target_not_empty',
        'The new workspace folder must be empty or not exist yet.',
      );
    }
    if (source.absolute.path == target.absolute.path) {
      throw const WorkspaceRelocationException(
        'same_folder',
        'Choose a different folder for the moved workspace.',
      );
    }
    final database = File(
      '${source.path}${Platform.pathSeparator}$databaseFile',
    );
    if (!database.existsSync()) {
      throw WorkspaceRelocationException(
        'database_missing',
        'The workspace database ($databaseFile) was not found in the current folder.',
      );
    }
    final parent = Directory(target.parent.path);
    parent.createSync(recursive: true);
    final stamp = _clock().toUtc().microsecondsSinceEpoch;
    final staging = Directory(
      '${parent.path}${Platform.pathSeparator}.${target.uri.pathSegments.where((s) => s.isNotEmpty).last}.relocating-$stamp',
    );
    final previousPointer = pointerStore.rootFor(workspaceId);
    final previousRoot = previousPointer ?? source.absolute.path;
    var quiesced = false;
    try {
      await hooks.quiesceWriters();
      quiesced = true;
      try {
        await hooks.checkpoint();
        await hooks.closeWorkspace();
      } catch (error) {
        throw WorkspaceRelocationException(
          'quiesce_failed',
          'Writers could not be paused and checkpointed: $error',
        );
      }
      await hooks.recordMigration(
        'copying',
        fromPath: source.absolute.path,
        toPath: target.absolute.path,
      );
      final manifest = <String, _ManifestEntry>{};
      try {
        _copyTree(source, staging, source.absolute.path, manifest);
        _verifyCopy(staging, manifest);
      } on FileSystemException catch (error) {
        _deleteIfExists(staging);
        await hooks.recordMigration(
          'rolled_back',
          fromPath: source.absolute.path,
          toPath: target.absolute.path,
          detail: error.message,
        );
        await _reopenSource(previousRoot);
        throw WorkspaceRelocationException(
          'copy_failed',
          'The workspace copy failed (${error.message}). The original folder was kept.',
        );
      } catch (error) {
        _deleteIfExists(staging);
        await hooks.recordMigration(
          'rolled_back',
          fromPath: source.absolute.path,
          toPath: target.absolute.path,
          detail: '$error',
        );
        await _reopenSource(previousRoot);
        throw WorkspaceRelocationException(
          'copy_failed',
          'The workspace copy failed. The original folder was kept.',
        );
      }
      if (target.existsSync()) target.deleteSync(recursive: true);
      staging.renameSync(target.path);
      try {
        pointerStore.switchTo(workspaceId, target.absolute.path);
      } catch (error) {
        _deleteIfExists(target);
        await hooks.recordMigration(
          'rolled_back',
          fromPath: source.absolute.path,
          toPath: target.absolute.path,
          detail: 'pointer_switch_failed',
        );
        await _reopenSource(previousRoot);
        throw const WorkspaceRelocationException(
          'switch_failed',
          'The workspace pointer could not be switched. The original folder was kept.',
        );
      }
      final verified = await hooks.verifyWorkspace(
        target.absolute.path,
        databaseFile,
      );
      if (!verified) {
        pointerStore.restore(workspaceId, previousPointer);
        _deleteIfExists(target);
        await hooks.recordMigration(
          'rolled_back',
          fromPath: source.absolute.path,
          toPath: target.absolute.path,
          detail: 'verification_failed',
        );
        await _reopenSource(previousRoot);
        throw const WorkspaceRelocationException(
          'verification_failed',
          'The moved workspace did not open with its key. The original folder was restored.',
        );
      }
      await hooks.recordMigration(
        'switched',
        fromPath: source.absolute.path,
        toPath: target.absolute.path,
      );
      final bytes = manifest.values.fold<int>(0, (sum, e) => sum + e.bytes);
      final digest = _manifestDigest(manifest);
      return WorkspaceRelocationResult(
        workspaceId: workspaceId,
        previousRoot: previousRoot,
        newRoot: target.absolute.path,
        manifestSha256: digest,
        filesCopied: manifest.length,
        bytesCopied: bytes,
        keptOldCopy: source.existsSync(),
        verified: verified,
      );
    } finally {
      if (quiesced) {
        try {
          await hooks.releaseWriters();
        } catch (_) {
          // Releasing is best effort; the caller sees the primary outcome.
        }
      }
      _deleteIfExists(staging);
    }
  }

  Future<void> _reopenSource(String previousRoot) async {
    try {
      await hooks.verifyWorkspace(previousRoot, databaseFile);
    } catch (_) {
      // The old folder was never modified; a failed reopen is reported by the
      // caller's next screen load, not hidden here.
    }
  }

  void _copyTree(
    Directory source,
    Directory destination,
    String sourceBase,
    Map<String, _ManifestEntry> manifest,
  ) {
    destination.createSync(recursive: true);
    final baseUri = Uri.directory(sourceBase);
    for (final entity in source.listSync(recursive: false, followLinks: false)) {
      final name = entity.path.split(Platform.pathSeparator).last;
      if (entity is Link) {
        throw FileSystemException('Symbolic links are not copied', entity.path);
      }
      if (entity is Directory) {
        _copyTree(
          entity,
          Directory('${destination.path}${Platform.pathSeparator}$name'),
          sourceBase,
          manifest,
        );
        continue;
      }
      if (entity is File) {
        final bytes = entity.readAsBytesSync();
        final copy = File('${destination.path}${Platform.pathSeparator}$name');
        copy.writeAsBytesSync(bytes, flush: true);
        final relative = baseUri
            .resolve(entity.path)
            .pathSegments
            .skip(baseUri.pathSegments.where((s) => s.isNotEmpty).length)
            .join('/');
        manifest[relative] = _ManifestEntry(
          bytes: bytes.length,
          sha256: sha256Hex(bytes),
        );
      }
    }
  }

  void _verifyCopy(Directory staging, Map<String, _ManifestEntry> manifest) {
    for (final entry in manifest.entries) {
      final file = File(
        '${staging.path}${Platform.pathSeparator}${entry.key.split('/').join(Platform.pathSeparator)}',
      );
      if (!file.existsSync()) {
        throw FileSystemException('Copied file is missing', entry.key);
      }
      final bytes = file.readAsBytesSync();
      if (bytes.length != entry.value.bytes || sha256Hex(bytes) != entry.value.sha256) {
        throw FileSystemException('Copied file checksum mismatch', entry.key);
      }
    }
  }

  String _manifestDigest(Map<String, _ManifestEntry> manifest) {
    final keys = manifest.keys.toList()..sort();
    final buffer = StringBuffer();
    for (final key in keys) {
      final entry = manifest[key]!;
      buffer.writeln('$key\t${entry.bytes}\t${entry.sha256}');
    }
    return sha256Hex(utf8.encode(buffer.toString()));
  }

  void _deleteIfExists(Directory directory) {
    try {
      if (directory.existsSync()) directory.deleteSync(recursive: true);
    } catch (_) {
      // Cleanup of an incomplete copy must never hide the primary result.
    }
  }
}

class _ManifestEntry {
  const _ManifestEntry({required this.bytes, required this.sha256});

  final int bytes;
  final String sha256;
}
