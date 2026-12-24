import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'branding_models.dart';

class BrandingRepositoryException implements Exception {
  const BrandingRepositoryException(this.code, this.message, {this.contrast});

  final String code;
  final String message;
  final BrandContrastReport? contrast;

  @override
  String toString() => message;
}

/// Loads, publishes and rolls back tenant brand versions.
abstract interface class BrandingRepository {
  Future<BrandVersion?> activeBrand();

  Future<List<BrandVersion>> listVersions();

  Future<BrandVersion> publish(BrandDraft draft, {required String actor});

  Future<BrandVersion> rollback(int version);
}

/// Honest repository when branding is not connected.
class UnavailableBrandingRepository implements BrandingRepository {
  const UnavailableBrandingRepository();

  Never _unavailable() => throw const BrandingRepositoryException(
        'unavailable',
        'Branding is not connected. Check the session and server address.',
      );

  @override
  Future<BrandVersion?> activeBrand() async => _unavailable();

  @override
  Future<List<BrandVersion>> listVersions() async => _unavailable();

  @override
  Future<BrandVersion> publish(BrandDraft draft, {required String actor}) async =>
      _unavailable();

  @override
  Future<BrandVersion> rollback(int version) async => _unavailable();
}

/// Tenant brand routes over HTTPS. The bearer token supplies tenant and
/// permission; the server still runs the contrast gate before publishing.
class HttpBrandingRepository implements BrandingRepository {
  HttpBrandingRepository({
    required this.baseUrl,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  })  : _token = token,
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<BrandVersion?> activeBrand() async {
    try {
      final body = await _send('GET', '/v1/brand/active');
      return BrandVersion.fromJson(body);
    } on BrandingRepositoryException catch (error) {
      if (error.code == 'brand_not_found') return null;
      rethrow;
    }
  }

  @override
  Future<List<BrandVersion>> listVersions() async {
    final body = await _send('GET', '/v1/brand/versions');
    final raw = body['versions'];
    if (raw is! List) return const <BrandVersion>[];
    final versions = <BrandVersion>[];
    for (final item in raw) {
      if (item is Map) {
        versions.add(BrandVersion.fromJson(Map<String, Object?>.from(item)));
      }
    }
    return List<BrandVersion>.unmodifiable(versions);
  }

  @override
  Future<BrandVersion> publish(BrandDraft draft, {required String actor}) async {
    final body = await _send('POST', '/v1/brand/versions', draft.toJson());
    return BrandVersion.fromJson(body);
  }

  @override
  Future<BrandVersion> rollback(int version) async {
    final body = await _send('POST', '/v1/brand/rollback', <String, Object?>{
      'version': version,
    });
    return BrandVersion.fromJson(body);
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
        final map = decoded is Map
            ? Map<String, Object?>.from(decoded)
            : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? 'The server refused the branding request.'}';
        BrandContrastReport? contrast;
        final rawContrast = map['contrast'];
        if (rawContrast is Map) {
          contrast = BrandContrastReport.fromJson(
            Map<String, Object?>.from(rawContrast),
          );
        }
        throw BrandingRepositoryException(
          code.isEmpty ? 'request_failed' : code,
          detail,
          contrast: contrast,
        );
      }
      if (decoded is! Map) {
        throw const BrandingRepositoryException(
          'bad_response',
          'The server sent no branding record.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on BrandingRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const BrandingRepositoryException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const BrandingRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const BrandingRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const BrandingRepositoryException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}
