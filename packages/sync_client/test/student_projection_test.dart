import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void _applySchema(Database db) {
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

const _tenant = 'tenant-1';
const _branch = 'branch-1';

StudentProjectionPage _page({String name = 'Ayesha Khan', bool hasMore = false}) =>
    StudentProjectionPage(
      students: [
        ProjectedStudent(
          id: 'student-1',
          branchId: _branch,
          name: name,
          admissionNumber: 'ADM-1',
          updatedAt: DateTime.utc(2026, 8, 1, 9),
        ),
      ],
      nextSince: '2026-08-01T09:00:00Z',
      nextId: 'student-1',
      hasMore: hasMore,
    );

void main() {
  test('a page lands in local_entities as a student row and saves its cursor', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);
    final applier = StudentProjectionApplier(execute: db.execute, select: db.select);

    expect(applier.readCursor(), isNull);
    expect(await applier.applyPage(tenantId: _tenant, branchId: _branch, page: _page()), 1);

    final row = db.select('SELECT * FROM local_entities').single;
    expect(row['entity_type'], 'student');
    expect(row['entity_id'], 'student-1');
    expect(row['branch_id'], _branch);
    expect(row['revision'], 1);
    expect(row['tombstone'], 0);
    final payload = jsonDecode('${row['payload_json']}') as Map<String, Object?>;
    expect(payload['name'], 'Ayesha Khan');
    expect(payload['admissionNumber'], 'ADM-1');
    expect(payload['className'], isNull);

    final cursor = applier.readCursor();
    expect(cursor, isNotNull);
    expect(cursor!.since, '2026-08-01T09:00:00Z');
    expect(cursor.id, 'student-1');
  });

  test('the same page again does not churn the revision, a change does', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);
    final applier = StudentProjectionApplier(execute: db.execute, select: db.select);

    await applier.applyPage(tenantId: _tenant, branchId: _branch, page: _page());
    await applier.applyPage(tenantId: _tenant, branchId: _branch, page: _page());
    expect(db.select('SELECT revision FROM local_entities').single['revision'], 1);

    await applier.applyPage(
      tenantId: _tenant,
      branchId: _branch,
      page: _page(name: 'Ayesha K.'),
    );
    final row = db.select('SELECT revision, payload_json FROM local_entities').single;
    expect(row['revision'], 2);
    expect('${row['payload_json']}', contains('Ayesha K.'));
    expect(db.select('SELECT COUNT(*) AS total FROM local_entities').single['total'], 1);
  });

  test('a student from another branch is refused before any write', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);
    final applier = StudentProjectionApplier(execute: db.execute, select: db.select);
    final page = StudentProjectionPage(
      students: [
        ProjectedStudent(
          id: 'student-2',
          branchId: 'branch-9',
          name: 'Bilal Ahmed',
          admissionNumber: 'ADM-2',
        ),
      ],
    );

    await expectLater(
      applier.applyPage(tenantId: _tenant, branchId: _branch, page: page),
      throwsA(isA<StudentProjectionException>()
          .having((e) => e.code, 'code', 'wrong_branch')),
    );
    expect(db.select('SELECT COUNT(*) AS total FROM local_entities').single['total'], 0);
    expect(applier.readCursor(), isNull);
  });

  test('a response without a student list is refused', () {
    expect(
      () => StudentProjectionPage.fromJson(<String, Object?>{'students': 'none'}),
      throwsA(isA<StudentProjectionException>()
          .having((e) => e.code, 'code', 'bad_page')),
    );
    expect(
      () => StudentProjectionPage.fromJson(<String, Object?>{
        'students': [
          <String, Object?>{'id': 's-1', 'branchId': 'b-1'},
        ],
      }),
      throwsA(isA<StudentProjectionException>()),
    );
  });
}
