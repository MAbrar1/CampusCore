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

/// Analyzes, previews, commits and undoes a student import from CSV or XLSX.
/// Analyze and preview never write; commit writes valid new rows and returns an
/// undo bundle; undo removes only the rows of that bundle.
abstract interface class StudentImportRepository {
  Future<ImportAnalysis> analyze(ImportPayload payload);

  Future<ImportReport> preview({
    required ImportPayload payload,
    required Map<String, String> mapping,
  });

  Future<ImportReport> commit({
    required ImportPayload payload,
    required Map<String, String> mapping,
  });

  Future<ImportUndoBundle> undo({required String bundleId});
}

/// Honest repository for a workspace that cannot reach the import API.
class UnavailableStudentImportRepository implements StudentImportRepository {
  const UnavailableStudentImportRepository();

  Never _unavailable() => throw const ImportRepositoryException(
    'unavailable',
    'Student import is not connected. Check the session and server address.',
  );

  @override
  Future<ImportAnalysis> analyze(ImportPayload payload) async => _unavailable();

  @override
  Future<ImportReport> preview({
    required ImportPayload payload,
    required Map<String, String> mapping,
  }) async => _unavailable();

  @override
  Future<ImportReport> commit({
    required ImportPayload payload,
    required Map<String, String> mapping,
  }) async => _unavailable();

  @override
  Future<ImportUndoBundle> undo({required String bundleId}) async =>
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
  }) : _token = token,
       _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<ImportAnalysis> analyze(ImportPayload payload) async {
    final body = await _post('/v1/imports/students/analyze', <String, Object?>{
      'branchId': branchId,
      ...payload.toJson(),
    });
    return ImportAnalysis.fromJson(body);
  }

  @override
  Future<ImportReport> preview({
    required ImportPayload payload,
    required Map<String, String> mapping,
  }) async {
    final body = await _post('/v1/imports/students/preview', <String, Object?>{
      'branchId': branchId,
      ...payload.toJson(),
      'mapping': mapping,
    });
    return ImportReport.fromJson(body);
  }

  @override
  Future<ImportReport> commit({
    required ImportPayload payload,
    required Map<String, String> mapping,
  }) async {
    final body = await _post('/v1/imports/students/commit', <String, Object?>{
      'branchId': branchId,
      ...payload.toJson(),
      'mapping': mapping,
    });
    return ImportReport.fromJson(body);
  }

  @override
  Future<ImportUndoBundle> undo({required String bundleId}) async {
    final body = await _post('/v1/imports/students/undo', <String, Object?>{
      'branchId': branchId,
      'bundleId': bundleId,
    });
    return ImportUndoBundle.fromJson(body);
  }

  Future<Map<String, Object?>> _post(
    String path,
    Map<String, Object?> body,
  ) async {
    try {
      final request = await _client.openUrl('POST', baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${_token()}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map
            ? Map<String, Object?>.from(decoded)
            : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? 'The server refused the import.'}';
        if (code.isEmpty) {
          throw ImportRepositoryException(
            response.statusCode == HttpStatus.forbidden
                ? 'permission_denied'
                : 'request_failed',
            detail,
          );
        }
        throw ImportRepositoryException(code, detail);
      }
      if (decoded is! Map) {
        throw const ImportRepositoryException(
          'bad_response',
          'The server sent no import report.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on ImportRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const ImportRepositoryException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const ImportRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const ImportRepositoryException(
        'offline',
        'The connection failed.',
      );
    } on FormatException {
      throw const ImportRepositoryException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}
