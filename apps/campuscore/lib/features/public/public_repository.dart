import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'public_models.dart';

class PublicRepositoryException implements Exception {
  const PublicRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'already_unpublished', 'already_published', 'not_published', 'approval_required',
  'already_revoked', 'operation_conflict', 'state_conflict', 'invalid_request',
  'not_found', 'rate_limited',
};

abstract interface class PublicDataSource {
  Future<PublicOverview> loadOverview();

  /// Runs one website command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload);

  /// Checks an opaque credential token on the anonymous public route. Returns
  /// only valid or invalid; no personal data is returned.
  Future<bool> verifyCredential(String tenantId, String branchId, String token);
}

const Map<String, String> _commandPaths = <String, String>{
  'site_publish': '/v1/public/site/publish',
  'site_unpublish': '/v1/public/site/unpublish',
  'page_create': '/v1/public/pages',
  'page_publish': '/v1/public/pages/{id}/publish',
  'page_unpublish': '/v1/public/pages/{id}/unpublish',
  'fee_create': '/v1/public/fee-disclosures',
  'fee_publish': '/v1/public/fee-disclosures/{id}/publish',
  'result_publish': '/v1/public/results',
  'credential_issue': '/v1/public/credentials',
  'credential_revoke': '/v1/public/credentials/{id}/revoke',
};

class UnavailablePublicDataSource implements PublicDataSource {
  const UnavailablePublicDataSource();

  Never _unavailable() => throw const PublicRepositoryException(
        'unavailable',
        'The public website is not connected. Check the server address and try again.',
      );

  @override
  Future<PublicOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => _unavailable();

  @override
  Future<bool> verifyCredential(String tenantId, String branchId, String token) async => _unavailable();
}

class HttpPublicDataSource implements PublicDataSource {
  HttpPublicDataSource({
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
  Future<PublicOverview> loadOverview() async {
    final body = await _send('GET', '/v1/public?branchId=${Uri.encodeQueryComponent(branchId)}');
    return PublicOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) {
    final body = switch (kind) {
      'site_publish' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'nameEn': payload['nameEn'] ?? '',
          'nameUr': payload['nameUr'] ?? '',
          'taglineEn': payload['taglineEn'] ?? '',
          'taglineUr': payload['taglineUr'] ?? '',
        },
      'site_unpublish' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'reason': payload['reason'] ?? '',
        },
      'page_create' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'slug': payload['slug'] ?? '',
          'titleEn': payload['titleEn'] ?? '',
          'titleUr': payload['titleUr'] ?? '',
          'bodyEn': payload['bodyEn'] ?? '',
          'bodyUr': payload['bodyUr'] ?? '',
        },
      'page_publish' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
        },
      'page_unpublish' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'reason': payload['reason'] ?? '',
        },
      'fee_create' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'effectiveFrom': payload['effectiveFrom'] ?? '',
          'currency': payload['currency'] ?? '',
          'approvalRef': payload['approvalRef'] ?? '',
          'rows': payload['rows'] is List ? payload['rows'] : const <Object?>[],
        },
      'fee_publish' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
        },
      'result_publish' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'rollNumber': payload['rollNumber'] ?? '',
          'dateOfBirth': payload['dateOfBirth'] ?? '',
          'studentName': payload['studentName'] ?? '',
          'term': payload['term'] ?? '',
          'classLabel': payload['classLabel'] ?? '',
          'subjects': payload['subjects'] is List ? payload['subjects'] : const <Object?>[],
        },
      'credential_issue' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'credRef': payload['credRef'] ?? '',
          'kind': payload['kind'] ?? '',
          'expiresInDays': payload['expiresInDays'] ?? 0,
        },
      'credential_revoke' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'reason': payload['reason'] ?? '',
        },
      _ => throw PublicRepositoryException('bad_command', 'The website change type ($kind) is unknown.'),
    };
    return _send('POST', _pathFor(kind, payload), payload: body);
  }

  @override
  Future<bool> verifyCredential(String tenantId, String branchId, String token) async {
    final path =
        '/v1/website/${Uri.encodeComponent(tenantId)}/'
        '${Uri.encodeComponent(branchId)}/verify/${Uri.encodeComponent(token)}';
    final body = await _send('GET', path, withAuth: false);
    return body['valid'] == true;
  }

  String _pathFor(String kind, Map<String, Object?> payload) {
    final path = _commandPaths[kind]!;
    if (kind == 'page_publish' || kind == 'page_unpublish') {
      return path.replaceFirst('{id}', Uri.encodeComponent('${payload['pageId'] ?? ''}'.trim()));
    }
    if (kind == 'fee_publish') {
      return path.replaceFirst('{id}', Uri.encodeComponent('${payload['disclosureId'] ?? ''}'.trim()));
    }
    if (kind == 'credential_revoke') {
      return path.replaceFirst('{id}', Uri.encodeComponent('${payload['credentialId'] ?? ''}'.trim()));
    }
    return path;
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    Map<String, Object?>? payload,
    bool withAuth = true,
  }) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      if (withAuth) {
        final token = _token().trim();
        if (token.isNotEmpty) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
      }
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw PublicRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the website request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const PublicRepositoryException('bad_response', 'The server sent no website record.');
      }
      return Map<String, Object?>.from(decoded);
    } on PublicRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const PublicRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const PublicRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const PublicRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const PublicRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

/// Public website repository. Publishing and verification are online-only (T3):
/// a publish action is never queued or faked offline. The last good overview is
/// kept in memory so an offline open shows the saved snapshot clearly marked as
/// not live.
class PublicRepository {
  PublicRepository({required this.source});

  final PublicDataSource source;

  PublicOverview? _cached;
  bool servedFromCache = false;

  /// Checks one certificate token on the server. Returns false for a blank
  /// tenant, branch or token without making a request. Online-only.
  Future<bool> verifyCredential({
    required String tenantId,
    required String branchId,
    required String token,
  }) async {
    final tenant = tenantId.trim();
    final branch = branchId.trim();
    final value = token.trim();
    if (tenant.isEmpty || branch.isEmpty || value.isEmpty) return false;
    return source.verifyCredential(tenant, branch, value);
  }

  Future<PublicOverview> loadOverview() async {
    try {
      final overview = await source.loadOverview();
      _cached = overview;
      servedFromCache = false;
      return overview;
    } on PublicRepositoryException catch (error) {
      final saved = _cached;
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        return saved;
      }
      rethrow;
    }
  }

  Future<void> publishSite({
    required String operationId,
    required String nameEn,
    required String nameUr,
    required String taglineEn,
    required String taglineUr,
  }) async {
    await source.execute('site_publish', <String, Object?>{
      'operationId': operationId,
      'nameEn': nameEn.trim(),
      'nameUr': nameUr.trim(),
      'taglineEn': taglineEn.trim(),
      'taglineUr': taglineUr.trim(),
    });
  }

  Future<void> unpublishSite({required String operationId, required String reason}) async {
    await source.execute('site_unpublish', <String, Object?>{
      'operationId': operationId,
      'reason': reason.trim(),
    });
  }

  Future<PublicPageVersion> createPage({
    required String operationId,
    required String slug,
    required String titleEn,
    required String titleUr,
    required String bodyEn,
    required String bodyUr,
  }) async {
    final body = await source.execute('page_create', <String, Object?>{
      'operationId': operationId,
      'slug': slug.trim().toLowerCase(),
      'titleEn': titleEn.trim(),
      'titleUr': titleUr.trim(),
      'bodyEn': bodyEn.trim(),
      'bodyUr': bodyUr.trim(),
    });
    return PublicPageVersion.fromJson(body);
  }

  Future<void> publishPage({required String operationId, required String pageId}) async {
    await source.execute('page_publish', <String, Object?>{
      'operationId': operationId,
      'pageId': pageId.trim(),
    });
  }

  Future<void> unpublishPage({required String operationId, required String pageId, required String reason}) async {
    await source.execute('page_unpublish', <String, Object?>{
      'operationId': operationId,
      'pageId': pageId.trim(),
      'reason': reason.trim(),
    });
  }

  Future<PublicFeeDisclosure> createFeeDisclosure({
    required String operationId,
    required String effectiveFrom,
    required String currency,
    required String approvalRef,
    required List<Map<String, Object?>> rows,
  }) async {
    final body = await source.execute('fee_create', <String, Object?>{
      'operationId': operationId,
      'effectiveFrom': effectiveFrom.trim(),
      'currency': currency.trim().toUpperCase(),
      'approvalRef': approvalRef.trim(),
      'rows': rows,
    });
    return PublicFeeDisclosure.fromJson(body);
  }

  Future<void> publishFeeDisclosure({required String operationId, required String disclosureId}) async {
    await source.execute('fee_publish', <String, Object?>{
      'operationId': operationId,
      'disclosureId': disclosureId.trim(),
    });
  }

  Future<PublicResultView> publishResult({
    required String operationId,
    required String rollNumber,
    required String dateOfBirth,
    required String studentName,
    required String term,
    required String classLabel,
    required List<Map<String, Object?>> subjects,
  }) async {
    final body = await source.execute('result_publish', <String, Object?>{
      'operationId': operationId,
      'rollNumber': rollNumber.trim(),
      'dateOfBirth': dateOfBirth.trim(),
      'studentName': studentName.trim(),
      'term': term.trim(),
      'classLabel': classLabel.trim(),
      'subjects': subjects,
    });
    return PublicResultView.fromJson(body);
  }

  Future<PublicCredential> issueCredential({
    required String operationId,
    required String credRef,
    required String kind,
    required int expiresInDays,
  }) async {
    final body = await source.execute('credential_issue', <String, Object?>{
      'operationId': operationId,
      'credRef': credRef.trim(),
      'kind': kind.trim(),
      'expiresInDays': expiresInDays,
    });
    return PublicCredential.fromJson(body);
  }

  Future<void> revokeCredential({
    required String operationId,
    required String credentialId,
    required String reason,
  }) async {
    await source.execute('credential_revoke', <String, Object?>{
      'operationId': operationId,
      'credentialId': credentialId.trim(),
      'reason': reason.trim(),
    });
  }
}
