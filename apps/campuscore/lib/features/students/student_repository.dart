import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'student_models.dart';

/// Reads Student 360 and manages reviewed identity changes.
abstract interface class StudentRepository {
  Future<List<StudentRecord>> listStudents(String query);

  Future<StudentRecord> loadStudent(String studentId);

  Future<List<IdentityChangeRequest>> listIdentityChanges(String studentId);

  Future<IdentityChangeRequest> requestIdentityChange({
    required String studentId,
    required int baseRevision,
    required String reason,
    String? legalName,
    String? callName,
    String? urduName,
  });

  Future<IdentityChangeRequest> decideIdentityChange({
    required String studentId,
    required String requestId,
    required bool approve,
    required String reason,
  });
}

/// Honest repository for a workspace that cannot reach the student API.
class UnavailableStudentRepository implements StudentRepository {
  const UnavailableStudentRepository();

  Never _unavailable() => throw const StudentRepositoryException(
        'unavailable',
        'Student records are not connected. Check the session and server address.',
      );

  @override
  Future<List<StudentRecord>> listStudents(String query) async => _unavailable();

  @override
  Future<StudentRecord> loadStudent(String studentId) async => _unavailable();

  @override
  Future<List<IdentityChangeRequest>> listIdentityChanges(String studentId) async => _unavailable();

  @override
  Future<IdentityChangeRequest> requestIdentityChange({
    required String studentId,
    required int baseRevision,
    required String reason,
    String? legalName,
    String? callName,
    String? urduName,
  }) async =>
      _unavailable();

  @override
  Future<IdentityChangeRequest> decideIdentityChange({
    required String studentId,
    required String requestId,
    required bool approve,
    required String reason,
  }) async =>
      _unavailable();
}

/// The student routes over HTTPS. The bearer token supplies the tenant, branch
/// and actor; the server still checks every permission and rule.
class HttpStudentRepository implements StudentRepository {
  HttpStudentRepository({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  })  : _token = token,
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<List<StudentRecord>> listStudents(String query) async {
    final q = query.trim();
    final body = await _send(
      'GET',
      '/v1/students?branchId=${Uri.encodeQueryComponent(branchId)}'
      '${q.isEmpty ? '' : '&query=${Uri.encodeQueryComponent(q)}'}',
    );
    final raw = body['items'];
    if (raw is! List) return const <StudentRecord>[];
    return [
      for (final item in raw)
        if (item is Map) _parseStudent(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<StudentRecord> loadStudent(String studentId) async {
    final body = await _send(
      'GET',
      '/v1/students/${Uri.encodeComponent(studentId)}?branchId=${Uri.encodeQueryComponent(branchId)}',
    );
    return _parseStudent(body);
  }

  @override
  Future<List<IdentityChangeRequest>> listIdentityChanges(String studentId) async {
    final body = await _send(
      'GET',
      '/v1/students/${Uri.encodeComponent(studentId)}/identity-changes'
      '?branchId=${Uri.encodeQueryComponent(branchId)}',
    );
    final raw = body['items'];
    if (raw is! List) return const <IdentityChangeRequest>[];
    return [
      for (final item in raw)
        if (item is Map) _parseReview(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<IdentityChangeRequest> requestIdentityChange({
    required String studentId,
    required int baseRevision,
    required String reason,
    String? legalName,
    String? callName,
    String? urduName,
  }) async {
    final body = await _send(
      'POST',
      '/v1/students/${Uri.encodeComponent(studentId)}/identity-changes',
      {
        'branchId': branchId,
        'baseRevision': baseRevision,
        if (legalName != null) 'legalName': legalName,
        if (callName != null) 'callName': callName,
        if (urduName != null) 'urduName': urduName,
        'reason': reason.trim(),
      },
    );
    return _parseReview(body);
  }

  @override
  Future<IdentityChangeRequest> decideIdentityChange({
    required String studentId,
    required String requestId,
    required bool approve,
    required String reason,
  }) async {
    final body = await _send(
      'POST',
      '/v1/students/${Uri.encodeComponent(studentId)}/identity-changes/decision',
      {
        'branchId': branchId,
        'reviewId': requestId,
        'approve': approve,
        'reason': reason.trim(),
      },
    );
    return _parseReview(body);
  }

  StudentRecord _parseStudent(Map<String, Object?> raw) {
    final rawGuardians = raw['guardians'];
    final guardians = <Guardian>[
      if (rawGuardians is List)
        for (final item in rawGuardians)
          if (item is Map) _parseGuardian(Map<String, Object?>.from(item)),
    ];
    return StudentRecord(
      id: _text(raw['id']),
      admissionNumber: _text(raw['admissionNumber']),
      legalName: _text(raw['legalName']),
      callName: _text(raw['callName']),
      urduName: _text(raw['urduName']),
      academicYear: _text(raw['academicYear']),
      classLabel: _text(raw['classLabel']),
      sectionLabel: _text(raw['sectionLabel']),
      rollNumber: _text(raw['rollNumber']),
      status: _text(raw['status']).isEmpty ? 'active' : _text(raw['status']),
      profileRevision: _int(raw['profileRevision'], 1),
      guardians: guardians,
    );
  }

  Guardian _parseGuardian(Map<String, Object?> raw) {
    final rights = raw['rights'] is Map
        ? Map<String, Object?>.from(raw['rights'] as Map)
        : const <String, Object?>{};
    return Guardian(
      id: _text(raw['id']),
      displayName: _text(raw['displayName']),
      phoneE164: _text(raw['phoneE164']),
      relationship: _text(raw['relationship']),
      isPrimary: raw['isPrimary'] == true,
      rights: GuardianRights(
        fees: rights['fees'] == true,
        results: rights['results'] == true,
        pickup: rights['pickup'] == true,
        emergencyCall: rights['emergencyCall'] == true,
        custody: rights['custody'] == true,
        medical: rights['medical'] == true,
        consent: rights['consent'] == true,
        notes: _text(rights['notes']),
      ),
    );
  }

  IdentityChangeRequest _parseReview(Map<String, Object?> raw) {
    final state = _text(raw['state']);
    return IdentityChangeRequest(
      id: _text(raw['id']),
      studentId: _text(raw['studentId']),
      baseRevision: _int(raw['baseRevision'], 0),
      proposedLegalName: _optionalText(raw['legalName']),
      proposedCallName: _optionalText(raw['callName']),
      proposedUrduName: _optionalText(raw['urduName']),
      reason: _text(raw['reason']),
      requestedBy: _text(raw['requestedBy']),
      requestedAt: _date(raw['requestedAt']) ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      state: switch (state) {
        'approved' => IdentityChangeState.approved,
        'rejected' => IdentityChangeState.rejected,
        _ => IdentityChangeState.pending,
      },
      decidedBy: _text(raw['decidedBy']),
      decisionReason: _text(raw['decisionReason']),
      decidedAt: _date(raw['decidedAt']),
    );
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = _text(map['code']).isEmpty ? 'request_failed' : _text(map['code']);
        final detail = _text(map['detail']).isEmpty
            ? 'The server refused the student request.'
            : _text(map['detail']);
        if (response.statusCode == HttpStatus.conflict && code == 'identity_conflict') {
          throw StudentConflictException(
            detail,
            pendingRequestId: _text(map['pendingRequestId']),
          );
        }
        throw StudentRepositoryException(code, detail);
      }
      if (decoded is! Map) {
        throw const StudentRepositoryException('bad_response', 'The server sent no student record.');
      }
      return Map<String, Object?>.from(decoded);
    } on StudentRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const StudentRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const StudentRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const StudentRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const StudentRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

String _text(Object? value) => value == null ? '' : '$value';

String? _optionalText(Object? value) {
  final text = _text(value);
  return text.isEmpty ? null : text;
}

int _int(Object? value, int fallback) => value is num ? value.toInt() : fallback;

DateTime? _date(Object? value) {
  final text = _text(value).trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toUtc();
}
