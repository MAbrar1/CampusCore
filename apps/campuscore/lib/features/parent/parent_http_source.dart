import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'parent_models.dart';
import 'parent_repository.dart';

/// Real server-backed parent source for activation and child home data.
///
/// Activation posts the school code, single-use activation code and PIN. The
/// returned session token goes in `X-Parent-Session` for home requests; the
/// server checks the guardian scope on every request.
class HttpParentDataSource implements ParentDataSource {
  HttpParentDataSource({
    required this.baseUrl,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? HttpClient();

  final Uri baseUrl;
  final Duration timeout;
  final HttpClient _client;

  @override
  Future<ParentSession> activate({
    required String schoolCode,
    required String activationCode,
    required String pin,
  }) async {
    final body = await _send('POST', '/v1/parent/activate', body: <String, Object?>{
      'schoolCode': schoolCode,
      'activationCode': activationCode,
      'pin': pin,
    });
    final session = ParentSession.fromJson(body);
    if (session.guardianId.isEmpty || session.sessionToken.isEmpty) {
      throw const ParentRepositoryException(
        'bad_response',
        'The server sent no parent session. Try again.',
      );
    }
    return session;
  }

  @override
  Future<ParentHome> loadHome({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async {
    final body = await _send(
      'GET',
      '/v1/parent/home?guardianId=${Uri.encodeQueryComponent(guardianId)}'
      '&childId=${Uri.encodeQueryComponent(childId)}',
      sessionToken: sessionToken,
    );
    final home = ParentHome.fromJson(body);
    if (home.guardianId.isEmpty || home.childId.isEmpty) {
      throw const ParentRepositoryException(
        'bad_response',
        'The server sent no child home. Try again.',
      );
    }
    return home;
  }

  @override
  Future<ParentQuranSummary> loadQuranSummary({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async {
    final body = await _send(
      'GET',
      '/v1/quran/parent/${Uri.encodeComponent(childId)}'
      '?guardianId=${Uri.encodeQueryComponent(guardianId)}',
      sessionToken: sessionToken,
    );
    return ParentQuranSummary.fromJson(body);
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    String? sessionToken,
  }) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (sessionToken != null && sessionToken.trim().isNotEmpty) {
        request.headers.set('X-Parent-Session', sessionToken.trim());
      }
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? 'The server refused the parent request.'}';
        throw ParentRepositoryException(
          code.isEmpty ? 'request_failed' : code,
          detail,
        );
      }
      if (decoded is! Map) {
        throw const ParentRepositoryException(
          'bad_response',
          'The server sent a reply this app cannot read.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on ParentRepositoryException {
      rethrow;
    } on FormatException {
      throw const ParentRepositoryException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    } catch (_) {
      // Transport failures use a generic exception so the repository falls back
      // to the cached child home when one exists.
      throw const _ParentTransportException();
    }
  }
}

class _ParentTransportException implements Exception {
  const _ParentTransportException();
}
