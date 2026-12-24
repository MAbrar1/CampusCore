/// The student part of the fee-counter projection (SYN-08).
///
/// A device pulls student identity rows so the counter can name the student it
/// takes money for. Money is never projected by this feed: a voucher's
/// outstanding amount is written by the synced ledger, not calculated here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../outbox/canonical_json.dart';
import '../outbox/outbox_writer.dart';

/// One student row the fee counter can name while offline.
class ProjectedStudent {
  const ProjectedStudent({
    required this.id,
    required this.branchId,
    required this.name,
    required this.admissionNumber,
    this.className = '',
    this.updatedAt,
  });

  final String id;
  final String branchId;
  final String name;
  final String admissionNumber;

  /// Empty until the server projects class membership.
  final String className;
  final DateTime? updatedAt;

  factory ProjectedStudent.fromJson(Map<String, Object?> json) {
    String text(String key) => '${json[key] ?? ''}'.trim();
    final id = text('id');
    final branchId = text('branchId');
    final name = text('name');
    if (id.isEmpty || branchId.isEmpty || name.isEmpty) {
      throw const StudentProjectionException(
        'bad_page',
        'a student row needs an id, a branch and a name',
      );
    }
    return ProjectedStudent(
      id: id,
      branchId: branchId,
      name: name,
      admissionNumber: text('admissionNumber'),
      className: text('className'),
      updatedAt: DateTime.tryParse(text('updatedAt')),
    );
  }

  /// The payload `WorkspaceFeeCounterLookup` reads from `local_entities`.
  Map<String, Object?> toLookupPayload() => <String, Object?>{
        'name': name,
        'admissionNumber': admissionNumber,
        if (className.isNotEmpty) 'className': className,
      };
}

/// One bounded page and the cursor for the next one.
class StudentProjectionPage {
  const StudentProjectionPage({
    required this.students,
    this.nextSince = '',
    this.nextId = '',
    this.hasMore = false,
  });

  final List<ProjectedStudent> students;
  final String nextSince;
  final String nextId;
  final bool hasMore;

  factory StudentProjectionPage.fromJson(Map<String, Object?> json) {
    final raw = json['students'];
    if (raw is! List) {
      throw const StudentProjectionException('bad_page', 'the page has no student list');
    }
    final students = <ProjectedStudent>[];
    for (final entry in raw) {
      if (entry is! Map) {
        throw const StudentProjectionException('bad_page', 'a student row is not an object');
      }
      students.add(ProjectedStudent.fromJson(Map<String, Object?>.from(entry)));
    }
    return StudentProjectionPage(
      students: students,
      nextSince: '${json['nextSince'] ?? ''}'.trim(),
      nextId: '${json['nextId'] ?? ''}'.trim(),
      hasMore: json['hasMore'] == true,
    );
  }
}

class StudentProjectionException implements Exception {
  const StudentProjectionException(this.code, this.message);

  /// A stable code: `bad_page`, `wrong_branch`, `timeout`, `http_500`, ...
  final String code;
  final String message;

  @override
  String toString() => 'StudentProjectionException($code): $message';
}

abstract interface class StudentProjectionTransport {
  Future<Map<String, Object?>> fetchStudents({
    required Uri url,
    required Map<String, String> query,
    String? bearerToken,
  });
}

/// GET /v1/sync/projection/students over plain HTTP on the device's own network.
class HttpStudentProjectionTransport implements StudentProjectionTransport {
  HttpStudentProjectionTransport({HttpClient? client, this.timeout = const Duration(seconds: 10)})
      : _client = client ?? HttpClient();

  final HttpClient _client;
  final Duration timeout;

  @override
  Future<Map<String, Object?>> fetchStudents({
    required Uri url,
    required Map<String, String> query,
    String? bearerToken,
  }) async {
    try {
      final request = await _client
          .getUrl(url.replace(queryParameters: query))
          .timeout(timeout);
      if (bearerToken != null && bearerToken.trim().isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${bearerToken.trim()}');
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode != 200) {
        throw StudentProjectionException(
          'http_${response.statusCode}',
          text.trim().isEmpty ? 'the server refused the request' : text.trim(),
        );
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const StudentProjectionException('bad_page', 'the server did not return a page');
      }
      return Map<String, Object?>.from(decoded);
    } on StudentProjectionException {
      rethrow;
    } on TimeoutException {
      throw const StudentProjectionException('timeout', 'the server did not answer in time');
    } catch (error) {
      throw StudentProjectionException('network', '$error');
    }
  }
}

/// Writes a student page into `local_entities` and saves the cursor.
///
/// A row is updated only when its lookup payload changed, so a repeated page
/// does not churn revisions. The cursor is written after the rows: a crash in
/// between repeats a page instead of skipping one, which is the safe direction.
class StudentProjectionApplier {
  StudentProjectionApplier({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  static const String cursorKey = 'projection.students.cursor';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  /// Applies one page and returns the number of rows the page carried.
  Future<int> applyPage({
    required String tenantId,
    required String branchId,
    required StudentProjectionPage page,
  }) async {
    for (final student in page.students) {
      if (student.branchId != branchId) {
        throw StudentProjectionException(
          'wrong_branch',
          'student ${student.id} belongs to another branch',
        );
      }
      // Canonical JSON, so the same row always has the same hash and a repeated
      // page does not churn the revision.
      final payload = canonicalJson(student.toLookupPayload());
      final hash = sha256Hex(utf8.encode(payload));
      final updatedAt =
          (student.updatedAt ?? _clock()).toUtc().toIso8601String();
      _execute(
        'INSERT INTO local_entities (tenant_id, branch_id, entity_type, entity_id, '
        'revision, payload_json, payload_sha256, updated_at, tombstone) '
        "VALUES (?, ?, 'student', ?, 1, ?, ?, ?, 0) "
        'ON CONFLICT(tenant_id, entity_type, entity_id) DO UPDATE SET '
        'branch_id = excluded.branch_id, '
        'revision = local_entities.revision + 1, '
        'payload_json = excluded.payload_json, '
        'payload_sha256 = excluded.payload_sha256, '
        'updated_at = excluded.updated_at, '
        'tombstone = 0 '
        'WHERE local_entities.payload_sha256 <> excluded.payload_sha256',
        <Object?>[tenantId, branchId, student.id, payload, hash, updatedAt],
      );
    }
    if (page.nextSince.isNotEmpty && page.nextId.isNotEmpty) {
      _saveCursor(page.nextSince, page.nextId);
    }
    return page.students.length;
  }

  /// The saved cursor, or null when this device never completed a page.
  ({String since, String id})? readCursor() {
    final rows = _select(
      'SELECT value FROM workspace_meta WHERE key = ?',
      <Object?>[cursorKey],
    );
    if (rows.isEmpty) return null;
    try {
      final decoded = jsonDecode('${rows.first['value']}');
      if (decoded is! Map) return null;
      final since = '${decoded['since'] ?? ''}'.trim();
      final id = '${decoded['id'] ?? ''}'.trim();
      if (since.isEmpty || id.isEmpty) return null;
      return (since: since, id: id);
    } on FormatException {
      return null;
    }
  }

  void _saveCursor(String since, String id) {
    final value = jsonEncode(<String, String>{'since': since, 'id': id});
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      <Object?>[cursorKey, value, _clock().toUtc().toIso8601String()],
    );
  }
}
