import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:test/test.dart';

Uint8List _key(int seed) => Uint8List.fromList(List<int>.generate(32, (i) => (seed + i) & 0xff));

/// The package tests run on the plain SQLite artifact. The production app selects
/// SQLCipher; `tool/sqlcipher_probe` proves the encrypted path.
Future<WorkspaceDatabase> _open(File file, Uint8List key) =>
    WorkspaceDatabase.open(file: file, key: key, requireEncryption: false);

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('cc_db_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('open without a key throws WorkspaceKeyMissingException', () async {
    final file = File('${tempDir.path}/workspace.db');
    expect(
      () => WorkspaceDatabase.open(file: file, key: null),
      throwsA(isA<WorkspaceKeyMissingException>()),
    );
  });

  test('open with a short key throws WorkspaceKeyMissingException', () async {
    final file = File('${tempDir.path}/workspace.db');
    expect(
      () => WorkspaceDatabase.open(file: file, key: Uint8List(16)),
      throwsA(isA<WorkspaceKeyMissingException>()),
    );
  });

  test('open with a valid key creates the file and runs the schema', () async {
    final file = File('${tempDir.path}/workspace.db');
    final db = await _open(file, _key(1));
    expect(await file.exists(), isTrue);
    final rows = db.select("SELECT name FROM sqlite_master WHERE type='table' AND name='outbox'");
    expect(rows, hasLength(1));
    await db.close();
  });

  test('canOpen returns true for the correct key', () async {
    final file = File('${tempDir.path}/workspace.db');
    final key = _key(2);
    final db = await _open(file, key);
    await db.close();
    expect(
      await WorkspaceDatabase.canOpen(file: file, key: key, requireEncryption: false),
      isTrue,
    );
  });

  test(
    'canOpen returns false for a wrong key',
    () async {
      final file = File('${tempDir.path}/workspace.db');
      final key = _key(3);
      final db = await _open(file, key);
      await db.close();
      expect(
        await WorkspaceDatabase.canOpen(
          file: file,
          key: _key(9),
          requireEncryption: false,
        ),
        isFalse,
      );
    },
    skip: WorkspaceDatabase.isSqlCipherAvailable
        ? null
        : 'plain SQLite build: PRAGMA key is not enforced',
  );

  test(
    'a plain SQLite build is refused instead of opening unencrypted',
    () async {
      final file = File('${tempDir.path}/plain-workspace.db');
      await expectLater(
        WorkspaceDatabase.open(file: file, key: _key(4)),
        throwsA(isA<WorkspaceEncryptionUnavailableException>()),
      );
    },
    skip: WorkspaceDatabase.isSqlCipherAvailable
        ? 'SQLCipher is loaded, so the fail-closed branch needs the plain artifact'
        : null,
  );
}
