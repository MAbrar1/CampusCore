import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'import_models.dart';

class ImportRepositoryException implements Exception {
  const ImportRepositoryException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Previews and commits a mapped student CSV. Preview never writes; commit is
/// idempotent on the admission number inside the branch.
abstract interface class StudentImportRepository {
  Future<ImportReport> previewCsv({
    required String csv,
    required Map<String, String> mapping,
  });

  Future<ImportReport> commitCsv({
    required String csv,
    required Map<String, String> mapping,
  });

  /// Removes the students written by one commit bundle. A second undo reports
  /// [ImportUndoResult.alreadyUndone] and removes nothing.
  Future<ImportUndoResult> undoBundle({required String bundleId});
}

/// Honest repository for a workspace that cannot reach the import API.
class UnavailableStudentImportRepository implements StudentImportRepository {
  const UnavailableStudentImportRepository();

  Never _unavailable() => throw const ImportRepositoryException(
        'unavailable',
        'Student import is not connected. Check the session and server address.',
      );

  @override
  Future<ImportReport> previewCsv({
    required String csv,
    required Map<String, String> mapping,
  }) async =>
      _unavailable();

  @override
  Future<ImportReport> commitCsv({
    required String csv,
    required Map<String, String> mapping,
  }) async =>
      _unavailable();

  @override
  Future<ImportUndoResult> undoBundle({required String bundleId}) async =>
      _unavailable();
}

/// The import routes over HTTPS. The bearer token supplies tenant, branch and
/// permission; the server still validates every row.
class HttpStudentImportRepository implements StudentImportRepository {
  HttpStudentImportRepository({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 30),
  })  : _token = token,
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<ImportReport> previewCsv({
    required String csv,
    required Map<String, String> mapping,
  }) async =>
      ImportReport.fromJson(await _post('/v1/imports/students/preview', {
        'branchId': branchId,
        'csv': csv,
        'mapping': mapping,
      }));

  @override
  Future<ImportReport> commitCsv({
    required String csv,
    required Map<String, String> mapping,
  }) async =>
      ImportReport.fromJson(await _post('/v1/imports/students/commit', {
        'branchId': branchId,
        'csv': csv,
        'mapping': mapping,
      }));

  @override
  Future<ImportUndoResult> undoBundle({required String bundleId}) async =>
      ImportUndoResult.fromJson(await _post('/v1/imports/students/undo', {
        'branchId': branchId,
        'bundleId': bundleId,
      }));

  Future<Map<String, Object?>> _post(
    String path,
    Map<String, Object?> body,
  ) async {
    try {
      final request = await _client.openUrl('POST', baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? 'The server refused the import.'}';
        if (code.isEmpty) {
          throw ImportRepositoryException(
            response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed',
            detail,
          );
        }
        throw ImportRepositoryException(code, detail);
      }
      if (decoded is! Map) {
        throw const ImportRepositoryException('bad_response', 'The server sent no import report.');
      }
      return Map<String, Object?>.from(decoded);
    } on ImportRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const ImportRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const ImportRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const ImportRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const ImportRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}
