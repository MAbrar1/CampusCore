import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'attendance_models.dart';

class AttendanceRepositoryException implements Exception {
  const AttendanceRepositoryException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Reads the class roster and derived register and appends attendance events.
abstract interface class AttendanceRepository {
  Future<AttendanceRoster> loadRoster({
    required String classGroupId,
    required String sessionDate,
  });

  Future<AttendanceRegister> loadRegister(String sessionId);

  Future<AttendanceMark> mark({
    required String classGroupId,
    required String sessionDate,
    required String sessionCode,
    required String studentId,
    required AttendanceStatus status,
    required String operationId,
    DateTime? eventAt,
    String? reason,
    String source = 'manual',
  });
}

/// Honest repository for a workspace that cannot reach the attendance API.
class UnavailableAttendanceRepository implements AttendanceRepository {
  const UnavailableAttendanceRepository();

  Never _unavailable() => throw const AttendanceRepositoryException(
        'unavailable',
        'Attendance is not connected. Check the session and server address.',
      );

  @override
  Future<AttendanceRoster> loadRoster({
    required String classGroupId,
    required String sessionDate,
  }) async =>
      _unavailable();

  @override
  Future<AttendanceRegister> loadRegister(String sessionId) async => _unavailable();

  @override
  Future<AttendanceMark> mark({
    required String classGroupId,
    required String sessionDate,
    required String sessionCode,
    required String studentId,
    required AttendanceStatus status,
    required String operationId,
    DateTime? eventAt,
    String? reason,
    String source = 'manual',
  }) async =>
      _unavailable();
}

/// The attendance routes over HTTPS. The bearer token supplies tenant, branch,
/// actor and permission; the server still validates every mark.
class HttpAttendanceRepository implements AttendanceRepository {
  HttpAttendanceRepository({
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
  Future<AttendanceRoster> loadRoster({
    required String classGroupId,
    required String sessionDate,
  }) async {
    final body = await _send(
      'GET',
      '/v1/attendance/roster?branchId=${Uri.encodeQueryComponent(branchId)}'
      '&classGroupId=${Uri.encodeQueryComponent(classGroupId)}'
      '&date=${Uri.encodeQueryComponent(sessionDate)}',
    );
    return AttendanceRoster.fromJson(body);
  }

  @override
  Future<AttendanceRegister> loadRegister(String sessionId) async {
    final body = await _send(
      'GET',
      '/v1/attendance/register?branchId=${Uri.encodeQueryComponent(branchId)}'
      '&sessionId=${Uri.encodeQueryComponent(sessionId)}',
    );
    return AttendanceRegister.fromJson(body);
  }

  @override
  Future<AttendanceMark> mark({
    required String classGroupId,
    required String sessionDate,
    required String sessionCode,
    required String studentId,
    required AttendanceStatus status,
    required String operationId,
    DateTime? eventAt,
    String? reason,
    String source = 'manual',
  }) async {
    final body = await _send('POST', '/v1/attendance/events', {
      'branchId': branchId,
      'classGroupId': classGroupId,
      'sessionDate': sessionDate,
      'sessionCode': sessionCode,
      'studentId': studentId,
      'status': status.wire,
      'operationId': operationId,
      'source': source,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
      if (eventAt != null) 'eventAt': eventAt.toUtc().toIso8601String(),
    });
    return AttendanceMark.fromJson(body);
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
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? 'The server refused the attendance request.'}';
        throw AttendanceRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail,
        );
      }
      if (decoded is! Map) {
        throw const AttendanceRepositoryException('bad_response', 'The server sent no attendance record.');
      }
      return Map<String, Object?>.from(decoded);
    } on AttendanceRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const AttendanceRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const AttendanceRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const AttendanceRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const AttendanceRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

/// A random UUID v4 for one mark attempt. A retry of the same attempt reuses it,
/// so the server returns the stored event and sends no second alert.
String newAttendanceOperationId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}
