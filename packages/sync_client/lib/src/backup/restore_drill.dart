import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../db/workspace_key.dart';
import '../outbox/canonical_json.dart';
import 'backup_archive.dart';
import 'backup_crypto.dart';
import 'local_backup.dart';

/// Evidence that one restore point was really restored and matched its manifest.
///
/// The drill writes its own scratch database, checks SQLite integrity and every
/// table count, and removes the scratch copy before it returns. It never opens
/// or writes the live workspace.
class RestoreDrillReport {
  const RestoreDrillReport({
    required this.backupId,
    required this.verifiedAt,
    required this.backupCreatedAt,
    required this.rowCounts,
    required this.plaintextBytes,
    required this.duration,
    required this.backupAge,
    required this.integrityOk,
  });

  final String backupId;
  final DateTime verifiedAt;
  final DateTime backupCreatedAt;
  final Map<String, int> rowCounts;
  final int plaintextBytes;

  /// Time from first read to the last verified count (a local RTO sample).
  final Duration duration;

  /// Distance from the backup timestamp to the drill (an RPO sample).
  final Duration backupAge;
  final bool integrityOk;

  Map<String, Object?> toJson() => <String, Object?>{
        'backupId': backupId,
        'verifiedAt': verifiedAt.toUtc().toIso8601String(),
        'backupCreatedAt': backupCreatedAt.toUtc().toIso8601String(),
        'rowCounts': rowCounts,
        'plaintextBytes': plaintextBytes,
        'durationMs': duration.inMilliseconds,
        'backupAgeMs': backupAge.inMilliseconds,
        'integrityOk': integrityOk,
      };
}

/// Runs a restore drill and appends one JSON line to a drill log when asked.
///
/// A drill fails with [BackupIntegrityException] on tamper and with
/// [BackupException] when a count differs; no partial report is logged.
class RestoreDrill {
  RestoreDrill({
    required List<int> key,
    DateTime Function()? clock,
  })  : _key = Uint8List.fromList(key),
        _clock = clock ?? DateTime.now {
    requireWorkspaceKey(_key, label: 'backup key');
  }

  final Uint8List _key;
  final DateTime Function() _clock;

  /// Verifies [backup] into a temporary folder and logs the result.
  ///
  /// [logFile] is optional; when given, one JSON object line is appended per
  /// drill. The log holds scope-free counts only, never school data.
  Future<RestoreDrillReport> run(File backup, {File? logFile}) async {
    final started = _clock().toUtc();
    final watch = Stopwatch()..start();
    final bytes = await backup.readAsBytes();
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
        'the restore point does not match its manifest',
      );
    }

    final scratch = await Directory.systemTemp.createTemp('campuscore-drill-');
    try {
      final dbFile = File(p.join(scratch.path, 'restore.db'));
      await dbFile.writeAsBytes(plaintext, flush: true);
      final counts = readWorkspaceRowCounts(dbFile, key: _key);
      for (final entry in archive.manifest.rowCounts.entries) {
        final actual = counts[entry.key] ?? 0;
        if (actual != entry.value) {
          throw BackupException(
            'row_count_mismatch',
            'table ${entry.key} restored $actual rows, the manifest says ${entry.value}',
          );
        }
      }
      watch.stop();
      final report = RestoreDrillReport(
        backupId: archive.manifest.backupId,
        verifiedAt: started,
        backupCreatedAt: archive.manifest.createdAt,
        rowCounts: counts,
        plaintextBytes: plaintext.length,
        duration: watch.elapsed,
        backupAge: started.isAfter(archive.manifest.createdAt)
            ? started.difference(archive.manifest.createdAt)
            : Duration.zero,
        integrityOk: true,
      );
      if (logFile != null) {
        await logFile.parent.create(recursive: true);
        await logFile.writeAsString(
          '${jsonEncode(report.toJson())}\n',
          mode: FileMode.append,
          flush: true,
        );
      }
      return report;
    } finally {
      if (await scratch.exists()) {
        await scratch.delete(recursive: true);
      }
    }
  }
}
