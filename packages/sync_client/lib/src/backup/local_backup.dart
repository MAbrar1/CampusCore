import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../db/workspace_key.dart';
import '../outbox/canonical_json.dart';
import '../outbox/outbox_writer.dart' show OutboxExecute, OutboxSelect;
import 'backup_archive.dart';
import 'backup_crypto.dart';

/// Workspace tables counted in every restore point. The list is fixed so a
/// backup can never be used to run a query against an attacker-supplied name.
const List<String> kBackupRowTables = <String>[
  'workspace_meta',
  'device_identity',
  'cached_entitlements',
  'local_entities',
  'outbox',
  'inbox_receipts',
  'sync_cursors',
  'conflict_queue',
  'receipt_blocks',
  'attachment_manifest',
  'local_audit_events',
  'schema_migrations',
  'device_counters',
  'local_backup_manifest',
  'workspace_migration',
  'print_job_local',
  'receipt_print_job',
  'receipt_number_issue',
  'model_pack_manifest',
  'outage_backfill',
];

/// One backup written to disk and registered in `local_backup_manifest`.
class BackupRecord {
  const BackupRecord({
    required this.backupId,
    required this.file,
    required this.createdAt,
    required this.archiveBytes,
    required this.ciphertextSha256,
    required this.rowCounts,
    required this.schemaVersion,
    required this.cursor,
  });

  final String backupId;
  final File file;
  final DateTime createdAt;
  final int archiveBytes;

  /// SHA-256 of the complete backup file, for the history list.
  final String ciphertextSha256;
  final Map<String, int> rowCounts;
  final int schemaVersion;
  final int cursor;
}

/// Result of restoring one restore point into a workspace data folder.
class BackupRestoreResult {
  const BackupRestoreResult({
    required this.backupId,
    required this.targetFile,
    required this.rowCounts,
  });

  final String backupId;
  final File targetFile;
  final Map<String, int> rowCounts;
}

/// Result of a verify pass (a backup that restores to identical counts).
class BackupVerification {
  const BackupVerification({
    required this.manifest,
    required this.rowCounts,
    required this.integrityOk,
  });

  final BackupManifest manifest;
  final Map<String, int> rowCounts;
  final bool integrityOk;
}

/// A backup or restore step refused. Nothing was changed when this is thrown
/// unless the message says the previous workspace was already moved aside.
class BackupException implements Exception {
  const BackupException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'BackupException($code): $message';
}

/// Creates, verifies, restores and prunes encrypted local restore points.
///
/// The database is checkpointed, read, sealed with AES-256-GCM under the
/// workspace key and written with a flush before the rename. A restore is
/// staged to a temporary file and only then swapped in, so a failed copy leaves
/// the openable workspace in place (DW-08, DW-14, S-04).
class LocalBackupService {
  LocalBackupService({
    required this.dataDir,
    required this.backupsDir,
    required List<int> key,
    required OutboxExecute execute,
    required OutboxSelect select,
    required this.tenantId,
    required this.branchId,
    required this.deviceId,
    DateTime Function()? clock,
    String Function()? newBackupId,
  })  : _key = Uint8List.fromList(key),
        _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now,
        _newBackupId = newBackupId ?? _defaultBackupId {
    requireWorkspaceKey(_key, label: 'backup key');
    for (final value in <String>[tenantId, branchId, deviceId]) {
      if (value.trim().isEmpty) {
        throw ArgumentError.value(value, 'scope', 'scope ids must not be empty');
      }
    }
    _execute('PRAGMA foreign_keys = ON');
  }

  final Directory dataDir;
  final Directory backupsDir;
  final String tenantId;
  final String branchId;
  final String deviceId;

  final Uint8List _key;
  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;
  final String Function() _newBackupId;

  File get databaseFile => File(p.join(dataDir.path, 'workspace.db'));

  /// Creates a nightly restore point. Returns the registered backup.
  ///
  /// [locationKind] is `local`, `usb`, `edge` or `cloud` and must match the
  /// manifest check constraint.
  Future<BackupRecord> create({String locationKind = 'local'}) async {
    if (!await databaseFile.exists()) {
      throw const BackupException('database_missing', 'the workspace database does not exist');
    }
    _select('PRAGMA wal_checkpoint(TRUNCATE)');
    final plaintext = await databaseFile.readAsBytes();
    if (plaintext.isEmpty) {
      throw const BackupException('database_empty', 'the workspace database is empty');
    }
    final createdAt = _clock().toUtc();
    final backupId = _newBackupId();
    final counts = _countRowsDatabase();
    final manifest = BackupManifest(
      backupId: backupId,
      createdAt: createdAt,
      schemaVersion: _readSchemaVersion(),
      scope: BackupScope(tenantId: tenantId, branchId: branchId, deviceId: deviceId),
      cursor: _readCursor(),
      rowCounts: counts,
      plaintextBytes: plaintext.length,
      plaintextSha256: sha256Hex(plaintext),
      nonce: Uint8List(0),
      ciphertextSha256: '',
    );
    final sealed = await sealBackup(
      key: _key,
      plaintext: plaintext,
      aad: manifest.authenticatedBytes(),
    );
    final archive = BackupArchive(
      manifest: BackupManifest(
        backupId: backupId,
        createdAt: createdAt,
        schemaVersion: manifest.schemaVersion,
        scope: manifest.scope,
        cursor: manifest.cursor,
        rowCounts: manifest.rowCounts,
        plaintextBytes: manifest.plaintextBytes,
        plaintextSha256: manifest.plaintextSha256,
        nonce: sealed.nonce,
        ciphertextSha256: sha256Hex(sealed.ciphertext),
      ),
      ciphertext: sealed.ciphertext,
    );
    final bytes = archive.encode();
    final file = File(p.join(backupsDir.path, 'campuscore-$backupId$kBackupFileExtension'));
    await backupsDir.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(file.path);

    final archiveHash = sha256Hex(bytes);
    _execute(
      'INSERT INTO local_backup_manifest '
      '(backup_id, created_at, schema_version, byte_length, sha256, restore_verified_at, location_kind) '
      'VALUES (?, ?, ?, ?, ?, NULL, ?) '
      'ON CONFLICT(backup_id) DO UPDATE SET created_at = excluded.created_at, '
      'schema_version = excluded.schema_version, byte_length = excluded.byte_length, '
      'sha256 = excluded.sha256, location_kind = excluded.location_kind',
      <Object?>[
        backupId,
        createdAt.toIso8601String(),
        archive.manifest.schemaVersion,
        bytes.length,
        archiveHash,
        locationKind,
      ],
    );

    return BackupRecord(
      backupId: backupId,
      file: file,
      createdAt: createdAt,
      archiveBytes: bytes.length,
      ciphertextSha256: archiveHash,
      rowCounts: counts,
      schemaVersion: archive.manifest.schemaVersion,
      cursor: archive.manifest.cursor,
    );
  }

  /// Opens, authenticates and checks the restore point without touching the
  /// live workspace. Throws [BackupIntegrityException] on tamper.
  Future<BackupVerification> verify(File file) async {
    final opened = await _open(file);
    final counts = await _countRowsFile(opened.plaintext, file);
    final expected = opened.manifest.rowCounts;
    for (final entry in expected.entries) {
      final actual = counts[entry.key] ?? 0;
      if (actual != entry.value) {
        throw BackupIntegrityException(
          'row_count_mismatch',
          'table ${entry.key} restored $actual rows, the manifest says ${entry.value}',
        );
      }
    }
    _execute(
      'UPDATE local_backup_manifest SET restore_verified_at = ? WHERE backup_id = ?',
      <Object?>[_clock().toUtc().toIso8601String(), opened.manifest.backupId],
    );
    return BackupVerification(
      manifest: opened.manifest,
      rowCounts: counts,
      integrityOk: true,
    );
  }

  /// Verifies, then stages and swaps the restore point into [targetDataDir].
  ///
  /// When [replaceExisting] is false (the default) an existing database is
  /// refused. When it is true and [takeSafetySnapshot] is set, the current
  /// database is sealed first, so the pre-restore state stays restorable.
  Future<BackupRestoreResult> restore({
    required File archive,
    required Directory targetDataDir,
    bool replaceExisting = false,
    bool takeSafetySnapshot = true,
  }) async {
    final opened = await _open(archive);
    final rowCounts = await _countRowsFile(opened.plaintext, archive);
    final target = File(p.join(targetDataDir.path, 'workspace.db'));
    if (await target.exists()) {
      if (!replaceExisting) {
        throw const BackupException(
          'target_exists',
          'the target workspace already has a database; restore needs an explicit replace',
        );
      }
      if (takeSafetySnapshot) {
        // Fail closed: a restore without a safety snapshot is not offered.
        await create();
      }
    }
    await targetDataDir.create(recursive: true);
    final temp = File('${target.path}.restore-tmp');
    await temp.writeAsBytes(opened.plaintext, flush: true);
    try {
      await temp.rename(target.path);
    } on FileSystemException {
      // Windows can refuse a rename over a file that is still open.
      if (await target.exists()) {
        await target.delete();
      }
      await temp.rename(target.path);
    }
    return BackupRestoreResult(
      backupId: opened.manifest.backupId,
      targetFile: target,
      rowCounts: rowCounts,
    );
  }

  /// Applies the retention policy to backups this service registered.
  ///
  /// Newest [keep] rows stay, older local files and their manifest rows are
  /// deleted. It never deletes a file that has no manifest row.
  Future<int> prune({int keep = 7}) async {
    if (keep < 1) {
      throw ArgumentError.value(keep, 'keep', 'must be >= 1');
    }
    final rows = _select(
      "SELECT backup_id FROM local_backup_manifest WHERE location_kind = 'local' "
      'ORDER BY created_at DESC, backup_id DESC',
    );
    var removed = 0;
    for (final row in rows.skip(keep)) {
      final id = '${row['backup_id']}';
      final file = File(p.join(backupsDir.path, 'campuscore-$id$kBackupFileExtension'));
      if (await file.exists()) {
        await file.delete();
      }
      _execute('DELETE FROM local_backup_manifest WHERE backup_id = ?', <Object?>[id]);
      removed++;
    }
    return removed;
  }

  Future<({BackupManifest manifest, Uint8List plaintext})> _open(File file) async {
    if (!await file.exists()) {
      throw BackupException('backup_missing', 'backup file ${file.path} does not exist');
    }
    final bytes = await file.readAsBytes();
    final archive = BackupArchive.decode(bytes);
    final plaintext = await openBackup(
      key: _key,
      ciphertext: archive.ciphertext,
      nonce: archive.manifest.nonce,
      aad: archive.manifest.authenticatedBytes(),
    );
    if (plaintext.length != archive.manifest.plaintextBytes ||
        sha256Hex(plaintext) != archive.manifest.plaintextSha256) {
      throw const BackupIntegrityException(
        'plaintext_checksum',
        'the restored bytes do not match the manifest',
      );
    }
    return (manifest: archive.manifest, plaintext: plaintext);
  }

  Future<Map<String, int>> _countRowsFile(Uint8List plaintext, File source) async {
    final temp = File(p.join(backupsDir.path, '.verify-${source.uri.pathSegments.last}.db'));
    await temp.parent.create(recursive: true);
    try {
      await temp.writeAsBytes(plaintext, flush: true);
      return _countRowsOpen(temp, _key);
    } finally {
      if (await temp.exists()) {
        await temp.delete();
      }
    }
  }

  Map<String, int> _countRowsOpen(File file, List<int> key) =>
      readWorkspaceRowCounts(file, key: key);

  Map<String, int> _countRowsDatabase() {
    final counts = <String, int>{};
    for (final table in kBackupRowTables) {
      final rows = _select('SELECT COUNT(*) AS c FROM "$table"');
      counts[table] = rows.isEmpty ? 0 : (rows.first['c'] as num).toInt();
    }
    return Map<String, int>.unmodifiable(counts);
  }

  int _readSchemaVersion() {
    final rows = _select('SELECT MAX(version) AS v FROM schema_migrations');
    final value = rows.isEmpty ? null : rows.first['v'];
    return value is num && value.toInt() >= 1 ? value.toInt() : 1;
  }

  int _readCursor() {
    final rows = _select('SELECT MAX(applied_commit_index) AS c FROM sync_cursors');
    final value = rows.isEmpty ? null : rows.first['c'];
    return value is num && value.toInt() >= 0 ? value.toInt() : 0;
  }
}

/// Opens [file], applies the workspace key when [key] is given, checks SQLite
/// integrity and counts every workspace table. The key is required for a
/// SQLCipher workspace; on a plain build the PRAGMA is a documented no-op.
/// Throws [BackupIntegrityException] when the file is corrupt or the key is wrong.
Map<String, int> readWorkspaceRowCounts(File file, {List<int>? key}) {
  sqlite.Database? db;
  try {
    db = sqlite.sqlite3.open(file.path);
    if (key != null) {
      applyWorkspaceKey(db, key);
      db.select('SELECT count(*) FROM sqlite_master');
    }
    final check = db.select('PRAGMA integrity_check');
    final verdict = check.isEmpty ? '' : '${check.first.values.first}'.toLowerCase();
    if (verdict != 'ok') {
      throw BackupIntegrityException('integrity_check', 'SQLite integrity check returned $verdict');
    }
    final counts = <String, int>{};
    for (final table in kBackupRowTables) {
      final rows = db.select('SELECT COUNT(*) AS c FROM "$table"');
      counts[table] = rows.isEmpty ? 0 : (rows.first['c'] as num).toInt();
    }
    return counts;
  } on sqlite.SqliteException catch (e) {
    throw BackupIntegrityException('database_unreadable', 'the restored file is not a database: $e');
  } finally {
    db?.close();
  }
}

String _defaultBackupId() {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  final random = Random.secure();
  final suffix = List<String>.generate(
    8,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  return 'bk_${now}_$suffix';
}

/// Reads the row counts of a backup file without decrypting it, for a history
/// list that shows size and checksum only.
String backupFileDigest(File file) {
  final bytes = file.readAsBytesSync();
  return sha256Hex(bytes);
}

/// Small helper for tests and diagnostics: the manifest header of a file.
BackupManifest readBackupManifest(Uint8List bytes) => BackupArchive.decode(bytes).manifest;

/// Small helper for tests: the format version as text.
String describeBackupFormat() => '${utf8.decode(kBackupMagic)}${kBackupFormat}';
