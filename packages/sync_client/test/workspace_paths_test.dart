import 'dart:io';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:test/test.dart';

void main() {
  late Directory tempRoot;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('cc_workspace_');
  });

  tearDown(() async {
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('ensureLayout creates all seven canonical folders', () async {
    final paths = WorkspacePaths(tempRoot);
    final created = await paths.ensureLayout();
    expect(created, hasLength(7));
    for (final name in kWorkspaceFolders) {
      expect(await Directory('${tempRoot.path}/$name').exists(), isTrue,
          reason: 'missing folder $name');
    }
  });

  test('ensureLayout is idempotent', () async {
    final paths = WorkspacePaths(tempRoot);
    await paths.ensureLayout();
    await paths.ensureLayout();
    expect(await paths.isComplete(), isTrue);
  });

  test('isComplete is false before layout', () async {
    final paths = WorkspacePaths(tempRoot);
    expect(await paths.isComplete(), isFalse);
  });

  test('database file lives under data/', () {
    final paths = WorkspacePaths(tempRoot);
    expect(
      paths.databaseFile.path.replaceAll('\\', '/'),
      endsWith('data/workspace.db'),
    );
  });
}
