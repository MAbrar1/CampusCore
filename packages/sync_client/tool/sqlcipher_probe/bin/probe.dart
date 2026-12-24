/// Runs the real `WorkspaceDatabase` and `LocalBackupService` against a
/// SQLCipher build and proves, end to end:
/// 1. the native library reports a cipher version;
/// 2. a database created with one key cannot be opened with another;
/// 3. the file on disk does not contain a known plaintext marker;
/// 4. a raw SQLite open without the key cannot read the schema;
/// 5. a real encrypted backup is created, verified and restored;
/// 6. a wrong key and a tampered backup file are both refused.
///
/// Run it on Linux (no Windows Smart App Control) with:
///   docker run --rm -v "$PWD:/src" -w /src/packages/sync_client/tool/sqlcipher_probe \
///     dart:stable sh -c "dart pub get && dart run bin/probe.dart"
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../../lib/src/backup/backup_archive.dart';
import '../../../lib/src/backup/local_backup.dart';
import '../../../lib/src/db/workspace_database.dart';

const String _marker = 'plaintext-must-not-appear';

Future<void> main() async {
  final root = await Directory.systemTemp.createTemp('campuscore-sqlcipher-');
  final file = File('${root.path}/workspace.db');
  final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
  final wrongKey = Uint8List.fromList(List<int>.generate(32, (i) => 255 - i));

  try {
    if (!WorkspaceDatabase.isSqlCipherAvailable) {
      _fail('SQLCipher is not loaded');
      return;
    }
    final db = await WorkspaceDatabase.open(file: file, key: key);
    db.execute(
      "INSERT INTO workspace_meta (key, value, updated_at) VALUES "
      "('probe-marker', '$_marker', '2026-12-12T00:00:00Z')",
    );
    final cipherVersion = db.select('PRAGMA cipher_version');
    final backup = LocalBackupService(
      dataDir: root,
      backupsDir: Directory('${root.path}/backups'),
      key: key,
      execute: db.execute,
      select: db.select,
      tenantId: 'probe-tenant',
      branchId: 'probe-branch',
      deviceId: 'probe-device',
      newBackupId: () => 'bk_probe',
      clock: () => DateTime.utc(2026, 12, 12),
    );
    final record = await backup.create();
    if (!await record.file.exists()) {
      _fail('the backup file was not written');
      return;
    }
    final verification = await backup.verify(record.file);
    if (!verification.integrityOk) {
      _fail('backup verify did not report integrity');
      return;
    }
    if (verification.manifest.rowCounts['workspace_meta'] != 1) {
      _fail('backup verify counted the wrong number of workspace_meta rows');
      return;
    }
    await db.close();

    final bytes = await file.readAsBytes();
    if (String.fromCharCodes(bytes).contains(_marker)) {
      _fail('the database file contains plaintext');
      return;
    }
    if (await WorkspaceDatabase.canOpen(file: file, key: wrongKey)) {
      _fail('the wrong key opened the workspace');
      return;
    }
    try {
      final wrong = await WorkspaceDatabase.open(file: file, key: wrongKey);
      await wrong.close();
      _fail('open with the wrong key did not throw');
      return;
    } on WorkspaceCryptoUnavailableException {
      // Expected.
    }

    sqlite.Database? raw;
    try {
      raw = sqlite.sqlite3.open(file.path);
      raw.select('SELECT count(*) FROM sqlite_master');
      _fail('raw SQLite read the encrypted schema');
      return;
    } on sqlite.SqliteException {
      // Expected: the file is not a plain SQLite database.
    } finally {
      raw?.close();
    }

    // A backup sealed with the wrong key must not decrypt.
    final wrongBackup = LocalBackupService(
      dataDir: root,
      backupsDir: Directory('${root.path}/backups'),
      key: wrongKey,
      execute: (String sql, [List<Object?> params = const []]) {},
      select: (String sql, [List<Object?> params = const []]) =>
          const <Map<String, Object?>>[],
      tenantId: 'probe-tenant',
      branchId: 'probe-branch',
      deviceId: 'probe-device',
    );
    try {
      await wrongBackup.verify(record.file);
      _fail('the wrong key opened the backup');
      return;
    } on BackupIntegrityException {
      // Expected.
    }

    // A tampered backup must be refused before any restore.
    final tamperedBytes = Uint8List.fromList(await record.file.readAsBytes());
    tamperedBytes[tamperedBytes.length - 1] ^= 0xff;
    final tampered = File('${root.path}/tampered.ccb');
    await tampered.writeAsBytes(tamperedBytes, flush: true);
    try {
      await backup.verify(tampered);
      _fail('the tampered backup verified');
      return;
    } on BackupIntegrityException {
      // Expected.
    }

    final restoredDir = Directory('${root.path}/restored');
    final restored = await backup.restore(archive: record.file, targetDataDir: restoredDir);
    final restoredDb = await WorkspaceDatabase.open(file: restored.targetFile, key: key);
    final marker = restoredDb.select(
      "SELECT value FROM workspace_meta WHERE key = 'probe-marker'",
    );
    await restoredDb.close();
    if (marker.isEmpty || marker.first['value'] != _marker) {
      _fail('the restored workspace lost the marker row');
      return;
    }

    final version =
        cipherVersion.isEmpty ? 'unknown' : '${cipherVersion.first.values.first}';
    stdout.writeln(
      'PROBE OK: cipher_version=$version, wrong key refused, '
      'file contains no plaintext marker, raw SQLite refused, '
      'backup created+verified (${record.archiveBytes} bytes, '
      '${record.ciphertextSha256.substring(0, 12)}...), '
      'restored ${restored.rowCounts['workspace_meta']} workspace_meta row(s), '
      'wrong backup key refused, tampered backup refused',
    );
  } finally {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  }
}

void _fail(String message) {
  stderr.writeln('PROBE FAIL: $message');
  exitCode = 1;
}
