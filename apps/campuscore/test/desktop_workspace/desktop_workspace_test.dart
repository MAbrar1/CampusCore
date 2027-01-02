import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_app/features/desktop_workspace/prioritized_sync.dart';
import 'package:campuscore_app/features/desktop_workspace/storage_budget.dart';
import 'package:campuscore_app/features/desktop_workspace/workspace_relocation.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:flutter_test/flutter_test.dart';

final Uint8List _key = Uint8List.fromList(List<int>.filled(32, 7));

Future<WorkspaceDatabase> _openPlain(Directory root) async {
  final paths = WorkspacePaths(root);
  await paths.ensureLayout();
  return WorkspaceDatabase.open(
    file: paths.databaseFile,
    key: _key,
    requireEncryption: false,
  );
}

Future<void> _seedWorkspace(Directory root) async {
  final paths = WorkspacePaths(root);
  await paths.ensureLayout();
  final db = await _openPlain(root);
  try {
    db.execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?)',
      <Object?>['school.name', 'Demo School', '2027-01-01T00:00:00Z'],
    );
  } finally {
    await db.close();
  }
  await File(
    '${paths.mediaDir.path}${Platform.pathSeparator}photo.bin',
  ).writeAsBytes(List<int>.filled(64, 3));
  await File(
    '${paths.logsDir.path}${Platform.pathSeparator}app.log',
  ).writeAsString('log line\n');
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cc_desktop_workspace_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  group('DW-14 workspace relocation', () {
    test('copies, verifies, swaps pointer, keeps old copy until finalize', () async {
      final source = Directory('${temp.path}/source');
      final target = Directory('${temp.path}/other/target');
      final pointer = File('${temp.path}/config/workspace-pointer.json');
      await _seedWorkspace(source);
      var quiesceCalls = 0;
      var resumeCalls = 0;
      final service = WorkspaceRelocationService(
        key: _key,
        pointerFile: pointer,
        requireEncryption: false,
        clock: () => DateTime.utc(2027, 1, 2, 10),
        newMigrationId: () => 'migration-1',
      );

      final result = await service.relocate(
        sourceRoot: source,
        targetRoot: target,
        quiesce: () async => quiesceCalls++,
        resume: () async => resumeCalls++,
      );

      expect(result.migrationId, 'migration-1');
      expect(result.fileCount, greaterThanOrEqualTo(3));
      expect(result.manifest.keys, contains('data/workspace.db'));
      expect(result.manifest.keys, contains('media/photo.bin'));
      expect(result.manifestChecksum, hasLength(64));
      expect(quiesceCalls, 1);
      expect(resumeCalls, 1);
      expect(await source.exists(), isTrue);
      expect(await target.exists(), isTrue);
      final pointerJson = jsonDecode(await pointer.readAsString()) as Map;
      expect(pointerJson['workspaceRoot'], target.absolute.path.replaceAll('\\', '/'));
      expect(pointerJson['migrationId'], 'migration-1');

      final targetDb = await WorkspaceDatabase.open(
        file: WorkspacePaths(target).databaseFile,
        key: _key,
        requireEncryption: false,
      );
      try {
        expect(
          targetDb.select(
            'SELECT value FROM workspace_meta WHERE key = ?',
            <Object?>['school.name'],
          ).single['value'],
          'Demo School',
        );
        expect(
          targetDb.select(
            'SELECT state FROM workspace_migration WHERE migration_id = ?',
            <Object?>['migration-1'],
          ).single['state'],
          'switched',
        );
      } finally {
        await targetDb.close();
      }

      await service.finalize(
        migrationId: 'migration-1',
        sourceRoot: source,
        targetRoot: target,
      );
      expect(await source.exists(), isFalse);
      final afterFinalize = await WorkspaceDatabase.open(
        file: WorkspacePaths(target).databaseFile,
        key: _key,
        requireEncryption: false,
      );
      try {
        expect(
          afterFinalize.select(
            'SELECT state FROM workspace_migration WHERE migration_id = ?',
            <Object?>['migration-1'],
          ).single['state'],
          'cleaned',
        );
      } finally {
        await afterFinalize.close();
      }
    });

    test('refuses a nested target and leaves the source untouched', () async {
      final source = Directory('${temp.path}/source');
      await _seedWorkspace(source);
      final service = WorkspaceRelocationService(
        key: _key,
        pointerFile: File('${temp.path}/pointer.json'),
        requireEncryption: false,
      );
      await expectLater(
        service.relocate(
          sourceRoot: source,
          targetRoot: Directory('${source.path}/nested'),
          quiesce: () async {},
          resume: () async {},
        ),
        throwsA(
          isA<WorkspaceRelocationException>().having(
            (error) => error.code,
            'code',
            'nested_path',
          ),
        ),
      );
      expect(await source.exists(), isTrue);
      expect(
        await File('${temp.path}/pointer.json').exists(),
        isFalse,
      );
    });

    test('a failed copy removes staging and marks the migration rolled back', () async {
      final source = Directory('${temp.path}/source');
      final target = Directory('${temp.path}/target');
      final pointer = File('${temp.path}/pointer.json');
      await _seedWorkspace(source);
      await pointer.writeAsString('{"workspaceRoot":"old"}');
      var resumed = false;
      final service = WorkspaceRelocationService(
        key: _key,
        pointerFile: pointer,
        requireEncryption: false,
        newMigrationId: () => 'migration-fail',
        copier: (source, staging) async {
          await staging.create(recursive: true);
          await File('${staging.path}/partial.tmp').writeAsString('partial');
          throw StateError('disk full');
        },
      );

      await expectLater(
        service.relocate(
          sourceRoot: source,
          targetRoot: target,
          quiesce: () async {},
          resume: () async => resumed = true,
        ),
        throwsA(
          isA<WorkspaceRelocationException>().having(
            (error) => error.code,
            'code',
            'relocation_failed',
          ),
        ),
      );

      expect(resumed, isTrue);
      expect(await target.exists(), isFalse);
      expect(await pointer.readAsString(), '{"workspaceRoot":"old"}');
      expect(await source.exists(), isTrue);
      final sourceDb = await WorkspaceDatabase.open(
        file: WorkspacePaths(source).databaseFile,
        key: _key,
        requireEncryption: false,
      );
      try {
        expect(
          sourceDb.select(
            'SELECT value FROM workspace_meta WHERE key = ?',
            <Object?>['school.name'],
          ).single['value'],
          'Demo School',
        );
        expect(
          sourceDb.select(
            'SELECT state FROM workspace_migration WHERE migration_id = ?',
            <Object?>['migration-fail'],
          ).single['state'],
          'rolled_back',
        );
      } finally {
        await sourceDb.close();
      }
    });
  });

  group('DW-05 storage budget and prefetch', () {
    test('learns role usage, protects unsynced media and evicts cold media', () async {
      final root = Directory('${temp.path}/workspace');
      final paths = WorkspacePaths(root);
      await paths.ensureLayout();
      final db = await _openPlain(root);
      final now = DateTime.utc(2027, 1, 2, 10);
      try {
        db.execute(
          'INSERT INTO attachment_manifest '
          '(content_sha256, byte_length, media_type, object_key, local_path, upload_state) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          <Object?>[
            'hash-unsynced',
            100,
            'image/png',
            'obj-1',
            'media/unsynced.bin',
            'local_only',
          ],
        );
        final old = now.subtract(const Duration(days: 90));
        final oldFile = File('${paths.mediaDir.path}${Platform.pathSeparator}old.bin');
        final unsynced = File('${paths.mediaDir.path}${Platform.pathSeparator}unsynced.bin');
        final recent = File('${paths.mediaDir.path}${Platform.pathSeparator}recent.bin');
        final log = File('${paths.logsDir.path}${Platform.pathSeparator}old.log');
        await oldFile.writeAsBytes(List<int>.filled(100, 1));
        await unsynced.writeAsBytes(List<int>.filled(100, 2));
        await recent.writeAsBytes(List<int>.filled(100, 3));
        await log.writeAsBytes(List<int>.filled(100, 4));
        await oldFile.setLastModified(old);
        await unsynced.setLastModified(old);
        await recent.setLastModified(now);
        await log.setLastModified(old);

        final service = StorageBudgetService(
          paths: paths,
          execute: db.execute,
          select: db.select,
          clock: () => now,
        );
        expect(service.prefetchOrder('cashier'), <FirstSyncPriority>[
          FirstSyncPriority.today,
          FirstSyncPriority.fees,
          FirstSyncPriority.people,
          FirstSyncPriority.history,
        ]);
        service.learnUsage('cashier', 'fee_voucher', amount: 5);
        service.learnUsage('cashier', 'student', amount: 1);
        service.learnUsage('cashier', 'audit_log', amount: 3);
        final reloaded = StorageBudgetService(
          paths: paths,
          execute: db.execute,
          select: db.select,
          clock: () => now,
        );
        expect(reloaded.prefetchOrder('cashier'), <FirstSyncPriority>[
          FirstSyncPriority.fees,
          FirstSyncPriority.history,
          FirstSyncPriority.people,
          FirstSyncPriority.today,
        ]);

        final baseline = await reloaded.evaluate(
          role: 'cashier',
          budgetBytes: 1 << 30,
        );
        final total = baseline.totalBytes;
        final report = await reloaded.evaluate(
          role: 'cashier',
          budgetBytes: total - 100,
        );
        expect(report.plannedEvictions.map((c) => c.relativePath), <String>[
          'media/old.bin',
        ]);
        expect(report.withinBudget, isTrue);
        expect(report.protectedBytes, greaterThanOrEqualTo(100));
        expect(
          report.plannedEvictions.any((c) => c.relativePath == 'media/unsynced.bin'),
          isFalse,
        );

        final enforced = await reloaded.enforce(
          role: 'cashier',
          budgetBytes: total - 100,
        );
        expect(enforced.reclaimedBytes, 100);
        expect(await oldFile.exists(), isFalse);
        expect(await unsynced.exists(), isTrue);
        expect(await recent.exists(), isTrue);
        expect(await log.exists(), isTrue);
        expect(await paths.databaseFile.exists(), isTrue);
      } finally {
        await db.close();
      }
    });

    test('reports a shortfall instead of evicting protected or recent files', () async {
      final root = Directory('${temp.path}/workspace');
      final paths = WorkspacePaths(root);
      await paths.ensureLayout();
      final db = await _openPlain(root);
      final now = DateTime.utc(2027, 1, 2, 10);
      try {
        final unsynced = File('${paths.mediaDir.path}${Platform.pathSeparator}unsynced.bin');
        await unsynced.writeAsBytes(List<int>.filled(100, 1));
        await unsynced.setLastModified(now.subtract(const Duration(days: 90)));
        db.execute(
          'INSERT INTO attachment_manifest '
          '(content_sha256, byte_length, media_type, object_key, local_path, upload_state) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          <Object?>['h', 100, 'application/octet-stream', 'o', 'media/unsynced.bin', 'queued'],
        );
        final service = StorageBudgetService(
          paths: paths,
          execute: db.execute,
          select: db.select,
          clock: () => now,
        );
        final report = await service.evaluate(role: 'teacher', budgetBytes: 1);
        expect(report.plannedEvictions, isEmpty);
        expect(report.withinBudget, isFalse);
        expect(report.shortfallBytes, greaterThan(0));
        await service.enforce(role: 'teacher', budgetBytes: 1);
        expect(await unsynced.exists(), isTrue);
      } finally {
        await db.close();
      }
    });
  });

  group('DW-04 prioritized first sync', () {
    test('orders today, fees, people then history and estimates size', () {
      final planner = const FirstSyncPlanner();
      final plan = planner.plan(const <FirstSyncItem>[
        FirstSyncItem(
          entityType: 'audit_log',
          entityId: 'history-1',
          commitIndex: 1,
          payloadBytes: 10,
        ),
        FirstSyncItem(
          entityType: 'student',
          entityId: 'student-1',
          commitIndex: 2,
          payloadBytes: 20,
        ),
        FirstSyncItem(
          entityType: 'fee_voucher',
          entityId: 'voucher-1',
          commitIndex: 3,
          payloadBytes: 30,
        ),
        FirstSyncItem(
          entityType: 'timetable',
          entityId: 'class-1',
          commitIndex: 7,
          payloadBytes: 40,
        ),
        FirstSyncItem(
          entityType: 'timetable',
          entityId: 'class-0',
          commitIndex: 4,
          payloadBytes: 5,
        ),
      ]);
      expect(plan.items.map((item) => item.entityType), <String>[
        'timetable',
        'timetable',
        'fee_voucher',
        'student',
        'audit_log',
      ]);
      expect(plan.items.take(2).map((item) => item.entityId), <String>[
        'class-0',
        'class-1',
      ]);
      expect(plan.estimatedBytes, 105);
      expect(plan.counts[FirstSyncPriority.today], 2);
      expect(plan.counts[FirstSyncPriority.fees], 1);
      expect(plan.counts[FirstSyncPriority.people], 1);
      expect(plan.counts[FirstSyncPriority.history], 1);
      expect(plan.order, <FirstSyncPriority>[
        FirstSyncPriority.today,
        FirstSyncPriority.fees,
        FirstSyncPriority.people,
        FirstSyncPriority.history,
      ]);
    });

    test('persists progress across restart and resumes from cursor', () async {
      final root = Directory('${temp.path}/workspace');
      final paths = WorkspacePaths(root);
      await paths.ensureLayout();
      final db = await _openPlain(root);
      try {
        final first = PrioritizedFirstSync(
          execute: db.execute,
          select: db.select,
          streamKey: 'tenant-1:branch-1',
          clock: () => DateTime.utc(2027, 1, 2, 10),
        );
        final page1 = PullPage(
          changes: <PullChange>[
            PullChange(
              operationId: 'op-1',
              branchId: 'branch-1',
              entityType: 'fee_voucher',
              entityId: 'voucher-1',
              operationType: 'create',
              revision: 1,
              commitIndex: 1,
              payload: <String, Object?>{'amount': 1200},
            ),
            PullChange(
              operationId: 'op-2',
              branchId: 'branch-1',
              entityType: 'student',
              entityId: 'student-1',
              operationType: 'create',
              revision: 1,
              commitIndex: 2,
              payload: <String, Object?>{'name': 'Demo Student'},
            ),
          ],
          nextCursor: 2,
          hasMore: true,
        );
        final progress = first.recordPage(
          page: page1,
          result: const PullApplyResult(applied: 2, skipped: 0, cursor: 2),
          cursor: 2,
          hasMore: true,
        );
        expect(progress.cursor, 2);
        expect(progress.completed, isFalse);
        expect(progress.applied, 2);
        expect(progress.counts[FirstSyncPriority.fees], 1);
        expect(progress.counts[FirstSyncPriority.people], 1);
        expect(progress.estimatedBytes, greaterThan(0));

        final resumed = PrioritizedFirstSync(
          execute: db.execute,
          select: db.select,
          streamKey: 'tenant-1:branch-1',
          clock: () => DateTime.utc(2027, 1, 2, 11),
        );
        final restored = resumed.readProgress();
        expect(restored, isNotNull);
        expect(restored!.cursor, 2);
        expect(restored.applied, 2);

        final page2 = PullPage(
          changes: <PullChange>[
            PullChange(
              operationId: 'op-3',
              branchId: 'branch-1',
              entityType: 'timetable',
              entityId: 'class-1',
              operationType: 'create',
              revision: 1,
              commitIndex: 3,
              payload: <String, Object?>{'class': 'Grade 5 A'},
            ),
          ],
          nextCursor: 3,
          hasMore: false,
        );
        final done = resumed.recordPage(
          page: page2,
          result: const PullApplyResult(applied: 1, skipped: 0, cursor: 3),
          cursor: 3,
          hasMore: false,
        );
        expect(done.cursor, 3);
        expect(done.applied, 3);
        expect(done.completed, isTrue);
        expect(done.counts[FirstSyncPriority.today], 1);
        expect(done.counts[FirstSyncPriority.fees], 1);
        expect(done.counts[FirstSyncPriority.people], 1);
        resumed.reset();
        expect(resumed.readProgress(), isNull);
      } finally {
        await db.close();
      }
    });
  });

  group('desktop workspace review fixes', () {
    test('next relocation cleans an abandoned target left between rename and pointer swap', () async {
      final source = Directory('${temp.path}/source');
      final target = Directory('${temp.path}/target');
      final pointer = File('${temp.path}/config/pointer.json');
      await _seedWorkspace(source);
      String normalized(Directory dir) {
        final value = dir.absolute.path.replaceAll('\\', '/');
        return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
      }
      final sourcePath = normalized(source);
      final targetPath = normalized(target);

      final sourceDb = await _openPlain(source);
      try {
        sourceDb.execute(
          'INSERT INTO workspace_migration '
          '(migration_id, from_path, to_path, state, started_at) '
          'VALUES (?, ?, ?, ?, ?)',
          <Object?>[
            'migration-crashed',
            sourcePath,
            targetPath,
            'copying',
            '2027-01-02T10:00:00Z',
          ],
        );
      } finally {
        await sourceDb.close();
      }

      final targetDb = await _openPlain(target);
      try {
        targetDb.execute(
          'INSERT INTO workspace_migration '
          '(migration_id, from_path, to_path, state, started_at) '
          'VALUES (?, ?, ?, ?, ?)',
          <Object?>[
            'migration-crashed',
            sourcePath,
            targetPath,
            'verifying',
            '2027-01-02T10:00:00Z',
          ],
        );
      } finally {
        await targetDb.close();
      }
      final stale = File(
        '${target.path}${Platform.pathSeparator}media'
        '${Platform.pathSeparator}stale.bin',
      );
      await stale.writeAsString('from the abandoned copy');

      final service = WorkspaceRelocationService(
        key: _key,
        pointerFile: pointer,
        requireEncryption: false,
        clock: () => DateTime.utc(2027, 1, 2, 11),
        newMigrationId: () => 'migration-next',
      );
      final result = await service.relocate(
        sourceRoot: source,
        targetRoot: target,
        quiesce: () async {},
        resume: () async {},
      );

      expect(result.migrationId, 'migration-next');
      expect(await stale.exists(), isFalse);
      expect(await target.exists(), isTrue);
      final pointerJson = jsonDecode(await pointer.readAsString()) as Map;
      expect(pointerJson['migrationId'], 'migration-next');
      expect(pointerJson['workspaceRoot'], targetPath);

      final oldDb = await _openPlain(source);
      try {
        expect(
          oldDb.select(
            'SELECT state FROM workspace_migration WHERE migration_id = ?',
            <Object?>['migration-crashed'],
          ).single['state'],
          'rolled_back',
        );
      } finally {
        await oldDb.close();
      }
      final newDb = await _openPlain(target);
      try {
        expect(
          newDb.select(
            'SELECT state FROM workspace_migration WHERE migration_id = ?',
            <Object?>['migration-next'],
          ).single['state'],
          'switched',
        );
      } finally {
        await newDb.close();
      }
    });

    test('cleanup keeps a moved and used workspace when the pointer is missing or broken', () async {
      final source = Directory('${temp.path}/source');
      final target = Directory('${temp.path}/target');
      final pointer = File('${temp.path}/config/pointer.json');
      await _seedWorkspace(source);
      final first = WorkspaceRelocationService(
        key: _key,
        pointerFile: pointer,
        requireEncryption: false,
        clock: () => DateTime.utc(2027, 1, 2, 10),
        newMigrationId: () => 'migration-used',
      );
      await first.relocate(
        sourceRoot: source,
        targetRoot: target,
        quiesce: () async {},
        resume: () async {},
      );

      final usedFile = File(
        '${target.path}${Platform.pathSeparator}media'
        '${Platform.pathSeparator}used.bin',
      );
      await usedFile.writeAsString('new work written after the move');
      final usedDb = await WorkspaceDatabase.open(
        file: WorkspacePaths(target).databaseFile,
        key: _key,
        requireEncryption: false,
      );
      try {
        usedDb.execute(
          'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?)',
          <Object?>['used.after.move', 'true', '2027-01-02T11:00:00Z'],
        );
      } finally {
        await usedDb.close();
      }
      final oldDb = await _openPlain(source);
      try {
        expect(
          oldDb.select(
            'SELECT state FROM workspace_migration WHERE migration_id = ?',
            <Object?>['migration-used'],
          ).single['state'],
          'switched',
        );
      } finally {
        await oldDb.close();
      }

      await pointer.delete();
      final second = WorkspaceRelocationService(
        key: _key,
        pointerFile: pointer,
        requireEncryption: false,
        newMigrationId: () => 'migration-second',
      );
      for (final brokenPointer in <bool>[false, true]) {
        if (brokenPointer) {
          await pointer.parent.create(recursive: true);
          await pointer.writeAsString('not json');
        }
        await expectLater(
          second.relocate(
            sourceRoot: source,
            targetRoot: target,
            quiesce: () async {},
            resume: () async {},
          ),
          throwsA(
            isA<WorkspaceRelocationException>().having(
              (error) => error.code,
              'code',
              'target_not_empty',
            ),
          ),
        );
        expect(await usedFile.exists(), isTrue);
        expect(await target.exists(), isTrue);
      }
      final check = await WorkspaceDatabase.open(
        file: WorkspacePaths(target).databaseFile,
        key: _key,
        requireEncryption: false,
      );
      try {
        expect(
          check
              .select(
                'SELECT value FROM workspace_meta WHERE key = ?',
                <Object?>['used.after.move'],
              )
              .single['value'],
          'true',
        );
      } finally {
        await check.close();
      }
    });

    test('abandoned-target cleanup refuses to delete a target named by the pointer', () async {
      final source = Directory('${temp.path}/source');
      final target = Directory('${temp.path}/target');
      final pointer = File('${temp.path}/pointer.json');
      await _seedWorkspace(source);
      String normalized(Directory dir) {
        final value = dir.absolute.path.replaceAll('\\', '/');
        return value.endsWith('/') ? value.substring(0, value.length - 1) : value;
      }
      final sourcePath = normalized(source);
      final targetPath = normalized(target);
      final sourceDb = await _openPlain(source);
      try {
        sourceDb.execute(
          'INSERT INTO workspace_migration '
          '(migration_id, from_path, to_path, state, started_at) '
          'VALUES (?, ?, ?, ?, ?)',
          <Object?>[
            'migration-active',
            sourcePath,
            targetPath,
            'copying',
            '2027-01-02T10:00:00Z',
          ],
        );
      } finally {
        await sourceDb.close();
      }
      final targetDb = await _openPlain(target);
      try {
        targetDb.execute(
          'INSERT INTO workspace_migration '
          '(migration_id, from_path, to_path, state, started_at) '
          'VALUES (?, ?, ?, ?, ?)',
          <Object?>[
            'migration-active',
            sourcePath,
            targetPath,
            'switched',
            '2027-01-02T10:00:00Z',
          ],
        );
      } finally {
        await targetDb.close();
      }
      final liveFile = File(
        '${target.path}${Platform.pathSeparator}live.bin',
      );
      await liveFile.writeAsString('active workspace data');
      await pointer.writeAsString(jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'migrationId': 'migration-active',
        'workspaceRoot': targetPath,
        'updatedAt': '2027-01-02T10:00:00Z',
      }));

      final service = WorkspaceRelocationService(
        key: _key,
        pointerFile: pointer,
        requireEncryption: false,
      );
      await expectLater(
        service.relocate(
          sourceRoot: source,
          targetRoot: target,
          quiesce: () async {},
          resume: () async {},
        ),
        throwsA(
          isA<WorkspaceRelocationException>().having(
            (error) => error.code,
            'code',
            'target_not_empty',
          ),
        ),
      );
      expect(await liveFile.exists(), isTrue);
      expect(await target.exists(), isTrue);
    });

    test('startup pointer selects an existing target and falls back safely', () async {
      final configured = Directory('${temp.path}/configured');
      final target = Directory('${temp.path}/moved');
      await _seedWorkspace(configured);
      await _seedWorkspace(target);
      final pointer = File('${temp.path}/pointer.json');

      expect(
        await resolveWorkspaceRoot(configured.path, pointerFile: pointer),
        configured.path,
      );

      await pointer.writeAsString(jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'migrationId': 'migration-1',
        'workspaceRoot': target.path,
        'updatedAt': '2027-01-02T10:00:00Z',
      }));
      expect(
        await resolveWorkspaceRoot(configured.path, pointerFile: pointer),
        target.path,
      );

      // A pointer to a missing workspace never opens an empty folder.
      await pointer.writeAsString(jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'migrationId': 'migration-2',
        'workspaceRoot': '${temp.path}/missing',
        'updatedAt': '2027-01-02T10:00:00Z',
      }));
      expect(
        await resolveWorkspaceRoot(configured.path, pointerFile: pointer),
        configured.path,
      );

      await pointer.writeAsString('not json');
      expect(await WorkspacePointer.read(pointer), isNull);
    });

    test('finalize refuses a pointer that names another relocation', () async {
      final source = Directory('${temp.path}/source');
      final target = Directory('${temp.path}/target');
      final pointer = File('${temp.path}/pointer.json');
      await _seedWorkspace(source);
      await pointer.writeAsString(jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'migrationId': 'other-migration',
        'workspaceRoot': target.absolute.path.replaceAll('\\', '/'),
        'updatedAt': '2027-01-02T10:00:00Z',
      }));
      final service = WorkspaceRelocationService(
        key: _key,
        pointerFile: pointer,
        requireEncryption: false,
      );
      await expectLater(
        service.finalize(
          migrationId: 'migration-1',
          sourceRoot: source,
          targetRoot: target,
        ),
        throwsA(
          isA<WorkspaceRelocationException>().having(
            (error) => error.code,
            'code',
            'pointer_mismatch',
          ),
        ),
      );
      expect(await source.exists(), isTrue);
    });

    test('empty first sync is complete and a replayed page is idempotent', () async {
      final root = Directory('${temp.path}/workspace');
      final paths = WorkspacePaths(root);
      await paths.ensureLayout();
      final db = await _openPlain(root);
      try {
        final sync = PrioritizedFirstSync(
          execute: db.execute,
          select: db.select,
          streamKey: 'tenant-1:branch-1',
          clock: () => DateTime.utc(2027, 1, 2, 10),
        );
        final empty = PullPage(
          changes: const <PullChange>[],
          nextCursor: 0,
          hasMore: false,
        );
        final done = sync.recordPage(
          page: empty,
          result: const PullApplyResult(applied: 0, skipped: 0, cursor: 0),
          cursor: 0,
          hasMore: false,
        );
        expect(done.completed, isTrue);

        final page = PullPage(
          changes: <PullChange>[
            PullChange(
              operationId: 'op-1',
              branchId: 'branch-1',
              entityType: 'fee_voucher',
              entityId: 'voucher-1',
              operationType: 'create',
              revision: 1,
              commitIndex: 1,
              payload: <String, Object?>{'amount': 1200},
            ),
          ],
          nextCursor: 1,
          hasMore: true,
        );
        final first = sync.recordPage(
          page: page,
          result: const PullApplyResult(applied: 1, skipped: 0, cursor: 1),
          cursor: 1,
          hasMore: true,
        );
        final replay = sync.recordPage(
          page: page,
          result: const PullApplyResult(applied: 0, skipped: 1, cursor: 1),
          cursor: 1,
          hasMore: true,
        );
        expect(replay.cursor, first.cursor);
        expect(replay.applied, first.applied);
        expect(replay.skipped, first.skipped);
        expect(replay.estimatedBytes, first.estimatedBytes);
        expect(replay.counts[FirstSyncPriority.fees], 1);

        expect(
          () => sync.recordPage(
            page: page,
            result: const PullApplyResult(applied: 1, skipped: 0, cursor: 1),
            cursor: 0,
            hasMore: true,
          ),
          throwsArgumentError,
        );
      } finally {
        await db.close();
      }
    });
  });

}
