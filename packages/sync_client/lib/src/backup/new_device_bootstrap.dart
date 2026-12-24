import 'dart:io';
import 'dart:typed_data';

import '../db/workspace_database.dart';
import '../db/workspace_key.dart';
import '../pull/pull_client.dart';
import 'local_backup.dart';

/// The caller confirms that this PC is enrolled and its policy snapshot is
/// verified. A new device must never restore before that check passes (DW-15).
typedef DeviceApprovalCheck = Future<bool> Function();

class BootstrapException implements Exception {
  const BootstrapException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => 'BootstrapException($code): $message';
}

class BootstrapReport {
  const BootstrapReport({
    required this.backupId,
    required this.restoredRows,
    required this.pages,
    required this.applied,
    required this.skipped,
    required this.cursor,
  });

  final String backupId;
  final Map<String, int> restoredRows;
  final int pages;
  final int applied;
  final int skipped;
  final int cursor;
}

/// Restores a signed snapshot into an empty workspace, then pulls changes after
/// the snapshot cursor.
///
/// The order is fixed: enrolment check, tenant scope check, restore, pull.
/// If the process stops during the pull, the transactional cursor means the
/// next run resumes at the last applied page (DW-15, SYN-03).
class NewDeviceBootstrap {
  NewDeviceBootstrap({
    required this.backup,
    required List<int> key,
    required this.targetDataDir,
    this.requireEncryption = true,
  }) : _key = Uint8List.fromList(key) {
    requireWorkspaceKey(_key);
  }

  final LocalBackupService backup;
  final Directory targetDataDir;
  final Uint8List _key;

  /// True in production. A plain-SQLite test host passes false explicitly.
  final bool requireEncryption;

  Future<BootstrapReport> run({
    required File snapshot,
    required String tenantId,
    required String branchId,
    required String streamKey,
    required PullTransport pull,
    required DeviceApprovalCheck deviceApproved,
    int maxPages = 1000,
  }) async {
    if (tenantId.trim().isEmpty || branchId.trim().isEmpty || streamKey.trim().isEmpty) {
      throw ArgumentError('tenantId, branchId and streamKey must not be empty');
    }
    if (!await deviceApproved()) {
      throw const BootstrapException(
        'device_not_enrolled',
        'this device is not approved, so tenant data must not be restored',
      );
    }
    final manifest = readBackupManifest(await snapshot.readAsBytes());
    if (manifest.scope.tenantId != tenantId) {
      throw const BootstrapException(
        'tenant_scope',
        'the restore point belongs to another tenant',
      );
    }
    if (manifest.scope.branchId != branchId) {
      throw const BootstrapException(
        'branch_scope',
        'the restore point belongs to another branch',
      );
    }

    final restored = await backup.restore(
      archive: snapshot,
      targetDataDir: targetDataDir,
      replaceExisting: false,
    );
    final db = await WorkspaceDatabase.open(
      file: restored.targetFile,
      key: _key,
      requireEncryption: requireEncryption,
    );
    var pages = 0;
    var applied = 0;
    var skipped = 0;
    var cursor = 0;
    var hasMore = false;
    try {
      final applier = PullApplier(
        execute: db.execute,
        select: db.select,
        tenantId: tenantId,
        branchId: branchId,
        streamKey: streamKey,
      );
      cursor = applier.readCursor();
      while (pages < maxPages) {
        final page = await pull.fetch(cursor: cursor);
        final result = applier.apply(page, fromCursor: cursor);
        pages++;
        applied += result.applied;
        skipped += result.skipped;
        cursor = result.cursor;
        hasMore = page.hasMore;
        if (!hasMore) break;
      }
      if (hasMore) {
        throw BootstrapException(
          'pull_incomplete',
          'stopped after $maxPages pages with more changes waiting',
        );
      }
    } finally {
      await db.close();
    }

    return BootstrapReport(
      backupId: restored.backupId,
      restoredRows: restored.rowCounts,
      pages: pages,
      applied: applied,
      skipped: skipped,
      cursor: cursor,
    );
  }
}
