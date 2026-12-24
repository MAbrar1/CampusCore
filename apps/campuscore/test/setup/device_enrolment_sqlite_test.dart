import 'package:campuscore_app/setup/device_enrolment.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import '../support/fake_device_workspace.dart';

/// Applies the shipped workspace schema to a real in-memory SQLite database.
/// The app runs SQLCipher; this test proves the enrolment and block SQL itself
/// is valid against the same schema without needing the encrypted driver.
void _applySchema(Database db) {
  // Strip the `--` notes first: a note may itself contain a semicolon.
  final code = kWorkspaceSchemaSql
      .split('\n')
      .where((line) => !line.trim().startsWith('--'))
      .join('\n');
  for (final chunk in code.split(';')) {
    final statement = chunk.trim();
    if (statement.isEmpty) continue;
    db.execute(statement);
  }
}

void main() {
  test('enrolment writes device_identity and a block in the real schema', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);

    final store = DeviceEnrolmentStore(execute: db.execute, select: db.select);
    final service = DeviceEnrolmentService(
      store: store,
      execute: db.execute,
      select: db.select,
      transport: FakeBlockTransport(),
    );

    final result = await service.enrol(enrolmentRecord());

    expect(result.hasBlock, isTrue);
    final identity = db.select('SELECT * FROM device_identity');
    expect(identity, hasLength(1));
    expect(identity.single['device_id'], enrolDeviceId);
    expect(identity.single['tenant_id'], enrolTenantId);
    expect(identity.single['public_key_fingerprint'], enrolFingerprint);
    expect(store.read()!.branchId, enrolBranchId);
    expect(store.read()!.apiBase, 'https://api.school.example');

    final block = db.select(
      'SELECT block_id, branch_id, first_number, last_number, next_number, '
      'length(signature) AS signature_length FROM receipt_blocks',
    );
    expect(block, hasLength(1));
    expect(block.single['branch_id'], enrolBranchId);
    expect(block.single['first_number'], 1);
    expect(block.single['last_number'], 1000);
    expect(block.single['next_number'], 1);
    expect(block.single['signature_length'], 64);
    expect(service.blockRange()!.label, '1–1000');
  });
}
