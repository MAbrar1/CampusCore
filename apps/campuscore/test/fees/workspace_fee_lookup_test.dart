import 'dart:convert';

import 'package:campuscore_app/features/fees/fees_models.dart';
import 'package:campuscore_app/features/fees/workspace_fee_lookup.dart';
import 'package:flutter_test/flutter_test.dart';

const _tenant = 'tenant-fee-projection';
const _branch = 'branch-a';

class _Rows {
  _Rows(this.rows);

  final List<Map<String, Object?>> rows;
  final List<String> statements = <String>[];
  final List<List<Object?>> parameters = <List<Object?>>[];

  List<Map<String, Object?>> select(String sql, [List<Object?> params = const []]) {
    statements.add(sql);
    parameters.add(params);
    final vouchers = sql.contains("entity_type = 'fee_voucher'");
    final tenant = params.isEmpty ? null : params[0];
    final branch = params.length > 1 ? params[1] : null;
    final nullBranchAllowed = sql.contains('branch_id IS NULL');
    return rows.where((row) {
      if (row['tenant_id'] != tenant) return false;
      if (vouchers != (row['entity_type'] == 'fee_voucher')) return false;
      if (sql.contains('tombstone = 0') && row['tombstone'] != 0) return false;
      if (branch != null) {
        final rowBranch = row['branch_id'];
        if (rowBranch != branch && !(nullBranchAllowed && rowBranch == null)) return false;
      }
      return true;
    }).toList();
  }
}

Map<String, Object?> _row({
  required String type,
  required String id,
  required Map<String, Object?> payload,
  String tenant = _tenant,
  String? branch = _branch,
  int tombstone = 0,
}) =>
    <String, Object?>{
      'tenant_id': tenant,
      'branch_id': branch,
      'entity_type': type,
      'entity_id': id,
      'payload_json': jsonEncode(payload),
      'tombstone': tombstone,
    };

Map<String, Object?> _voucher({
  required String id,
  required String studentId,
  required int outstandingMinor,
  String dueOn = '2026-03-10',
  String label = 'March tuition',
  String? branch = _branch,
}) =>
    _row(
      type: 'fee_voucher',
      id: id,
      branch: branch,
      payload: <String, Object?>{
        'studentId': studentId,
        'label': label,
        'dueOn': dueOn,
        'outstandingMinor': outstandingMinor,
        'currency': 'PKR',
      },
    );

void main() {
  group('workspace fee lookup', () {
    test('reads students with their open charges only', () async {
      final rows = _Rows(<Map<String, Object?>>[
        _row(
          type: 'student',
          id: 'student-1',
          payload: <String, Object?>{
            'name': 'Ayesha Khan',
            'admissionNumber': 'ADM-11',
            'className': 'Grade 7-B',
          },
        ),
        _voucher(id: 'voucher-march', studentId: 'student-1', outstandingMinor: 100000),
        _voucher(id: 'voucher-april', studentId: 'student-1', outstandingMinor: 0),
        // A voucher for a student this device does not have is not a charge here.
        _voucher(id: 'voucher-other', studentId: 'student-9', outstandingMinor: 50000),
      ]);
      final lookup = WorkspaceFeeCounterLookup(
        select: rows.select,
        tenantId: _tenant,
        branchId: _branch,
      );

      final found = await lookup.search('');

      expect(found, hasLength(1));
      expect(found.single.id, 'student-1');
      expect(found.single.name, 'Ayesha Khan');
      expect(found.single.className, 'Grade 7-B');
      expect(found.single.vouchers.map((v) => v.id), ['voucher-march']);
      expect(found.single.outstandingMinor, 100000);
    });

    test('searches by name or admission number, ignoring case', () async {
      final rows = _Rows(<Map<String, Object?>>[
        _row(
          type: 'student',
          id: 'student-1',
          payload: <String, Object?>{'name': 'Ayesha Khan', 'admissionNumber': 'ADM-11'},
        ),
        _row(
          type: 'student',
          id: 'student-2',
          payload: <String, Object?>{'name': 'Bilal Ahmed', 'admissionNumber': 'ADM-22'},
        ),
      ]);
      final lookup = WorkspaceFeeCounterLookup(select: rows.select, tenantId: _tenant);

      expect((await lookup.search('bilal')).map((s) => s.id), ['student-2']);
      expect((await lookup.search('adm-11')).map((s) => s.id), ['student-1']);
      expect(await lookup.search('nobody'), isEmpty);
    });

    test('ignores other branches, tombstones and broken payloads', () async {
      final rows = _Rows(<Map<String, Object?>>[
        _row(
          type: 'student',
          id: 'student-1',
          payload: <String, Object?>{'name': 'Ayesha Khan'},
        ),
        _row(
          type: 'student',
          id: 'student-2',
          branch: 'branch-b',
          payload: <String, Object?>{'name': 'Other Branch'},
        ),
        _row(
          type: 'student',
          id: 'student-3',
          tombstone: 1,
          payload: <String, Object?>{'name': 'Gone'},
        ),
        <String, Object?>{
          'tenant_id': _tenant,
          'branch_id': _branch,
          'entity_type': 'student',
          'entity_id': 'student-4',
          'payload_json': '{not json',
          'tombstone': 0,
        },
      ]);
      final lookup = WorkspaceFeeCounterLookup(
        select: rows.select,
        tenantId: _tenant,
        branchId: _branch,
      );

      final found = await lookup.search('');

      expect(found.map((s) => s.id), ['student-1']);
      // The branch filter is part of the read, not only of the Dart filter.
      expect(rows.parameters.every((p) => p.contains(_branch)), isTrue);
    });

    test('stops at the search limit', () async {
      final rows = _Rows(<Map<String, Object?>>[
        for (var i = 0; i < 5; i++)
          _row(
            type: 'student',
            id: 'student-$i',
            payload: <String, Object?>{'name': 'Student ${5 - i}'},
          ),
      ]);
      final lookup = WorkspaceFeeCounterLookup(
        select: rows.select,
        tenantId: _tenant,
        limit: 3,
      );

      final found = await lookup.search('');

      expect(found, hasLength(3));
      expect(found.map((s) => s.name), ['Student 1', 'Student 2', 'Student 3']);
    });
  });

  group('allocation over projected charges', () {
    test('a projected student collects oldest first', () {
      final student = StudentFees(
        id: 'student-1',
        name: 'Ayesha Khan',
        className: 'Grade 7-B',
        vouchers: <DueVoucher>[
          DueVoucher(
            id: 'voucher-april',
            label: 'April tuition',
            dueOn: DateTime.utc(2026, 4, 10),
            outstandingMinor: 200000,
          ),
          DueVoucher(
            id: 'voucher-march',
            label: 'March tuition',
            dueOn: DateTime.utc(2026, 3, 10),
            outstandingMinor: 100000,
          ),
        ],
      );

      final allocation = allocateFees(vouchers: student.vouchers, amountMinor: 150000);

      expect(allocation.lines.map((l) => l.voucherId), ['voucher-march', 'voucher-april']);
      expect(allocation.lines.last.amountMinor, 50000);
    });
  });
}
