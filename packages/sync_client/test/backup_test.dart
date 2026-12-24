import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  late Directory liveData;
  late Directory backups;
  late Uint8List key;
  late WorkspaceDatabase db;
  late int backupCounter;
  late LocalBackupService service;

  LocalBackupService buildService({
    required Directory dataDir,
    required Directory backupDir,
    required Uint8List serviceKey,
    required OutboxExecute execute,
    required OutboxSelect select,
    String tenant = 'tenant-1',
    String branch = 'branch-1',
  }) =>
      LocalBackupService(
        dataDir: dataDir,
        backupsDir: backupDir,
        key: serviceKey,
        execute: execute,
        select: select,
        tenantId: tenant,
        branchId: branch,
        deviceId: 'device-1',
        clock: () => DateTime.utc(2026, 12, 12, 1, backupCounter),
        newBackupId: () => 'bk_${++backupCounter}',
      );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('campuscore-backup-test-');
    liveData = Directory(p.join(root.path, 'live', 'data'));
    backups = Directory(p.join(root.path, 'live', 'backups'));
    await liveData.create(recursive: true);
    await backups.create(recursive: true);
    key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
    backupCounter = 0;
    db = await WorkspaceDatabase.open(
      file: File(p.join(liveData.path, 'workspace.db')),
      key: key,
      requireEncryption: false,
    );
    db.execute(
      "INSERT INTO workspace_meta (key, value, updated_at) VALUES ('schema', 'v1', '2026-12-12T00:00:00Z')",
    );
    db.execute(
      "INSERT INTO local_entities (tenant_id, branch_id, entity_type, entity_id, revision, "
      "payload_json, payload_sha256, updated_at) VALUES "
      "('tenant-1', 'branch-1', 'identity', 'student-1', 1, '{}', "
      "'44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a', "
      "'2026-12-12T00:00:00Z')",
    );
    service = buildService(
      dataDir: liveData,
      backupDir: backups,
      serviceKey: key,
      execute: db.execute,
      select: db.select,
    );
  });

  tearDown(() async {
    await db.close();
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('a restore point restores to identical row counts', () async {
    final record = await service.create();
    expect(await record.file.exists(), isTrue);
    expect(record.rowCounts['local_entities'], 1);
    expect(record.rowCounts['workspace_meta'], 1);

    final verification = await service.verify(record.file);
    expect(verification.integrityOk, isTrue);
    expect(verification.rowCounts, record.rowCounts);

    final targetData = Directory(p.join(root.path, 'restored', 'data'));
    final restored = await service.restore(
      archive: record.file,
      targetDataDir: targetData,
    );
    expect(restored.rowCounts, record.rowCounts);

    final restoredDb = await WorkspaceDatabase.open(
      file: File(p.join(targetData.path, 'workspace.db')),
      key: key,
      requireEncryption: false,
    );
    try {
      final rows = restoredDb.select('SELECT key, value FROM workspace_meta');
      expect(rows.single['value'], 'v1');
      final entity = restoredDb.select(
        'SELECT entity_id FROM local_entities',
      );
      expect(entity.single['entity_id'], 'student-1');
    } finally {
      await restoredDb.close();
    }

    final manifestRows = db.select(
      'SELECT restore_verified_at FROM local_backup_manifest WHERE backup_id = ?',
      <Object?>[record.backupId],
    );
    expect(manifestRows.single['restore_verified_at'], isNotNull);
  });

  test('a tampered ciphertext is refused', () async {
    final record = await service.create();
    final bytes = await record.file.readAsBytes();
    bytes[bytes.length - 1] ^= 0xff;
    final tampered = File(p.join(root.path, 'tampered.ccb'));
    await tampered.writeAsBytes(bytes, flush: true);

    await expectLater(
      service.verify(tampered),
      throwsA(isA<BackupIntegrityException>()),
    );
  });

  test('a tampered manifest is refused even when the ciphertext is intact', () async {
    final record = await service.create();
    final bytes = await record.file.readAsBytes();
    final archive = BackupArchive.decode(bytes);
    final changed = BackupManifest(
      backupId: archive.manifest.backupId,
      createdAt: archive.manifest.createdAt,
      schemaVersion: archive.manifest.schemaVersion,
      scope: archive.manifest.scope,
      cursor: archive.manifest.cursor,
      rowCounts: <String, int>{...archive.manifest.rowCounts, 'local_entities': 99},
      plaintextBytes: archive.manifest.plaintextBytes,
      plaintextSha256: archive.manifest.plaintextSha256,
      nonce: archive.manifest.nonce,
      ciphertextSha256: archive.manifest.ciphertextSha256,
    );
    final tampered = File(p.join(root.path, 'tampered-header.ccb'));
    await tampered.writeAsBytes(
      BackupArchive(manifest: changed, ciphertext: archive.ciphertext).encode(),
      flush: true,
    );

    await expectLater(
      service.verify(tampered),
      throwsA(isA<BackupIntegrityException>()),
    );
  });

  test('a restore drill proves the counts and logs one line', () async {
    final record = await service.create();
    final log = File(p.join(root.path, 'logs', 'drill.jsonl'));
    final drill = RestoreDrill(key: key);
    final report = await drill.run(record.file, logFile: log);

    expect(report.integrityOk, isTrue);
    expect(report.backupId, record.backupId);
    expect(report.rowCounts, record.rowCounts);
    final lines = await log.readAsLines();
    expect(lines, hasLength(1));
    final logged = jsonDecode(lines.single) as Map<String, Object?>;
    expect(logged['backupId'], record.backupId);

    final bytes = await record.file.readAsBytes();
    bytes[bytes.length - 2] ^= 0x01;
    final tampered = File(p.join(root.path, 'tampered-drill.ccb'));
    await tampered.writeAsBytes(bytes, flush: true);
    await expectLater(
      drill.run(tampered, logFile: log),
      throwsA(isA<BackupIntegrityException>()),
    );
    expect(await log.readAsLines(), hasLength(1), reason: 'a failed drill must not log');
  });

  test('a new device restores the snapshot then resumes the pull', () async {
    final record = await service.create();
    final targetData = Directory(p.join(root.path, 'new-device', 'data'));
    final bootstrap = NewDeviceBootstrap(
      backup: service,
      key: key,
      targetDataDir: targetData,
      requireEncryption: false,
    );
    final pull = _FakePullTransport();

    await expectLater(
      bootstrap.run(
        snapshot: record.file,
        tenantId: 'tenant-1',
        branchId: 'branch-1',
        streamKey: 'branch-1',
        pull: pull,
        deviceApproved: () async => false,
      ),
      throwsA(isA<BootstrapException>()),
    );
    expect(await targetData.exists(), isFalse, reason: 'no data before enrolment');

    final report = await bootstrap.run(
      snapshot: record.file,
      tenantId: 'tenant-1',
      branchId: 'branch-1',
      streamKey: 'branch-1',
      pull: pull,
      deviceApproved: () async => true,
    );
    expect(report.pages, 1);
    expect(report.applied, 1);
    expect(report.cursor, 1);

    final restoredDb = await WorkspaceDatabase.open(
      file: File(p.join(targetData.path, 'workspace.db')),
      key: key,
      requireEncryption: false,
    );
    try {
      final cursor = restoredDb.select(
        'SELECT applied_commit_index FROM sync_cursors WHERE stream_key = ?',
        <Object?>['branch-1'],
      );
      expect(cursor.single['applied_commit_index'], 1);
      final entity = restoredDb.select(
        'SELECT entity_id FROM local_entities WHERE entity_id = ?',
        <Object?>['student-2'],
      );
      expect(entity, hasLength(1));
    } finally {
      await restoredDb.close();
    }
  });

  test('the retention policy keeps the newest backups only', () async {
    final first = await service.create();
    final second = await service.create();
    final third = await service.create();
    expect(backupCounter, 3);

    final removed = await service.prune(keep: 2);
    expect(removed, 1);
    expect(await first.file.exists(), isFalse);
    expect(await second.file.exists(), isTrue);
    expect(await third.file.exists(), isTrue);
    expect(
      db.select('SELECT backup_id FROM local_backup_manifest'),
      hasLength(2),
    );
  });

  test('a restore point cannot overwrite a live workspace without a replace', () async {
    final record = await service.create();
    await expectLater(
      service.restore(archive: record.file, targetDataDir: liveData),
      throwsA(isA<BackupException>()),
    );
  });
}

class _FakePullTransport implements PullTransport {
  @override
  Future<PullPage> fetch({
    required int cursor,
    int limit = 100,
    List<String> branchIds = const <String>[],
  }) async {
    if (cursor >= 1) {
      return PullPage(changes: const <PullChange>[], nextCursor: cursor, hasMore: false);
    }
    return PullPage(
      changes: <PullChange>[
        PullChange(
          operationId: 'op-1',
          branchId: 'branch-1',
          entityType: 'identity',
          entityId: 'student-2',
          operationType: 'create',
          revision: 1,
          commitIndex: 1,
          payload: <String, Object?>{'name': 'Second student'},
        ),
      ],
      nextCursor: 1,
      hasMore: false,
    );
  }
}
