import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'fees_models.dart';
import 'fees_repository.dart';

/// Reads the fee counter's students and open charges from the synced workspace.
///
/// This is a projection contract, not a server query. A synced row in
/// `local_entities` must carry one of these payloads:
///
/// * `entity_type = 'student'`
///   `{"name": String, "admissionNumber": String?, "className": String?}`
/// * `entity_type = 'fee_voucher'`
///   `{"id": String?, "studentId": String, "label": String,
///     "dueOn": ISO-8601 date, "outstandingMinor": int, "currency": String?}`
///
/// The row's `entity_id` is the student id and the voucher id. A voucher with no
/// outstanding amount is not a charge and is skipped; a voucher whose student is
/// not on this device is skipped too, so the counter never shows money it cannot
/// collect for a named student. Tombstones are ignored.
class WorkspaceFeeCounterLookup implements FeeCounterLookup {
  WorkspaceFeeCounterLookup({
    required OutboxSelect select,
    required String tenantId,
    String? branchId,
    this.limit = 25,
  })  : _select = select,
        _tenantId = tenantId,
        _branchId = branchId;

  final OutboxSelect _select;
  final String _tenantId;

  /// When set, only rows for this branch (or with no branch) are read.
  final String? _branchId;

  /// The most students one search returns.
  final int limit;

  @override
  Future<List<StudentFees>> search(String query) async {
    final students = _readStudents();
    final vouchers = _readVouchers();

    final needle = query.trim().toLowerCase();
    final matches = <StudentFees>[];
    for (final student in students.values) {
      if (needle.isNotEmpty && !student.matches(needle)) continue;
      matches.add(StudentFees(
        id: student.id,
        name: student.name,
        className: student.className,
        vouchers: vouchers[student.id] ?? const <DueVoucher>[],
      ));
    }
    matches.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return matches.length <= limit ? matches : matches.sublist(0, limit);
  }

  Map<String, _StudentRow> _readStudents() {
    final rows = _select(
      'SELECT entity_id, payload_json FROM local_entities '
      "WHERE tenant_id = ? AND entity_type = 'student' AND tombstone = 0"
      '${_branchFilter()} ',
      <Object?>[_tenantId, if (_branchId != null) _branchId],
    );
    final students = <String, _StudentRow>{};
    for (final row in rows) {
      final id = '${row['entity_id']}';
      final payload = _payload(row);
      if (payload == null) continue;
      final name = _text(payload['name']);
      if (name.isEmpty) continue;
      students[id] = _StudentRow(
        id: id,
        name: name,
        admissionNumber: _text(payload['admissionNumber']),
        className: _text(payload['className']),
      );
    }
    return students;
  }

  Map<String, List<DueVoucher>> _readVouchers() {
    final rows = _select(
      'SELECT entity_id, payload_json FROM local_entities '
      "WHERE tenant_id = ? AND entity_type = 'fee_voucher' AND tombstone = 0"
      '${_branchFilter()} ',
      <Object?>[_tenantId, if (_branchId != null) _branchId],
    );
    final byStudent = <String, List<DueVoucher>>{};
    for (final row in rows) {
      final payload = _payload(row);
      if (payload == null) continue;
      final studentId = _text(payload['studentId']);
      final outstanding = (payload['outstandingMinor'] as num?)?.toInt() ?? 0;
      if (studentId.isEmpty || outstanding <= 0) continue;
      final dueOn = DateTime.tryParse(_text(payload['dueOn']));
      if (dueOn == null) continue;
      final id = _text(payload['id']).isEmpty ? '${row['entity_id']}' : _text(payload['id']);
      final label = _text(payload['label']).isEmpty ? 'Voucher $id' : _text(payload['label']);
      (byStudent[studentId] ??= <DueVoucher>[]).add(DueVoucher(
        id: id,
        label: label,
        dueOn: dueOn,
        outstandingMinor: outstanding,
        currency: _text(payload['currency']).isEmpty ? 'PKR' : _text(payload['currency']),
      ));
    }
    return byStudent;
  }

  String _branchFilter() =>
      _branchId == null ? '' : 'AND (branch_id = ? OR branch_id IS NULL) ';

  static Map<String, Object?>? _payload(Map<String, Object?> row) {
    final raw = row['payload_json'];
    if (raw == null) return null;
    try {
      final decoded = jsonDecode('$raw');
      return decoded is Map ? Map<String, Object?>.from(decoded) : null;
    } on FormatException {
      return null;
    }
  }

  static String _text(Object? value) => value == null ? '' : '$value'.trim();
}

class _StudentRow {
  const _StudentRow({
    required this.id,
    required this.name,
    required this.admissionNumber,
    required this.className,
  });

  final String id;
  final String name;
  final String admissionNumber;
  final String className;

  bool matches(String needle) =>
      name.toLowerCase().contains(needle) ||
      (admissionNumber.isNotEmpty && admissionNumber.toLowerCase().contains(needle));
}
