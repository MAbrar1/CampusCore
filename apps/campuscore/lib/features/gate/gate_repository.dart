import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'gate_models.dart';

class GateRepositoryException implements Exception {
  const GateRepositoryException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Scans a credential, loads the collector list and records a pickup decision.
abstract interface class GateRepository {
  Future<GateScan> scan({
    required String token,
    required DateTime deviceTime,
    required Duration cacheAge,
    required String operationId,
    String gateDeviceId = '',
    List<String> revokedRefs = const <String>[],
  });

  Future<GatePickup> pickup({
    required String token,
    required String collectorId,
    required DateTime deviceTime,
    required Duration cacheAge,
    required String operationId,
    String gateDeviceId = '',
    List<String> revokedRefs = const <String>[],
  });

  Future<GateCollectorList> loadCollectors(String studentId);
}

/// Honest repository for a workspace that cannot reach the gate API.
class UnavailableGateRepository implements GateRepository {
  const UnavailableGateRepository();

  Never _unavailable() => throw const GateRepositoryException(
        'unavailable',
        'Gate is not connected. Check the session and server address.',
      );

  @override
  Future<GateScan> scan({
    required String token,
    required DateTime deviceTime,
    required Duration cacheAge,
    required String operationId,
    String gateDeviceId = '',
    List<String> revokedRefs = const <String>[],
  }) async =>
      _unavailable();

  @override
  Future<GatePickup> pickup({
    required String token,
    required String collectorId,
    required DateTime deviceTime,
    required Duration cacheAge,
    required String operationId,
    String gateDeviceId = '',
    List<String> revokedRefs = const <String>[],
  }) async =>
      _unavailable();

  @override
  Future<GateCollectorList> loadCollectors(String studentId) async => _unavailable();
}

/// The gate routes over HTTPS. The bearer token supplies tenant, branch and
/// gate permission; the server still verifies the credential and branch.
class HttpGateRepository implements GateRepository {
  HttpGateRepository({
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
  Future<GateScan> scan({
    required String token,
    required DateTime deviceTime,
    required Duration cacheAge,
    required String operationId,
    String gateDeviceId = '',
    List<String> revokedRefs = const <String>[],
  }) async {
    final body = await _send('POST', '/v1/gate/scan', <String, Object?>{
      'branchId': branchId,
      'token': token,
      'deviceTime': deviceTime.toUtc().toIso8601String(),
      'cacheAgeSeconds': cacheAge.inSeconds,
      'gateDeviceId': gateDeviceId,
      'operationId': operationId,
      'revokedRefs': revokedRefs,
    });
    return GateScan.fromJson(body);
  }

  @override
  Future<GatePickup> pickup({
    required String token,
    required String collectorId,
    required DateTime deviceTime,
    required Duration cacheAge,
    required String operationId,
    String gateDeviceId = '',
    List<String> revokedRefs = const <String>[],
  }) async {
    final body = await _send('POST', '/v1/gate/pickups', <String, Object?>{
      'branchId': branchId,
      'token': token,
      'collectorId': collectorId,
      'deviceTime': deviceTime.toUtc().toIso8601String(),
      'cacheAgeSeconds': cacheAge.inSeconds,
      'gateDeviceId': gateDeviceId,
      'operationId': operationId,
      'revokedRefs': revokedRefs,
    });
    return GatePickup.fromJson(body);
  }

  @override
  Future<GateCollectorList> loadCollectors(String studentId) async {
    final body = await _send(
      'GET',
      '/v1/gate/collectors?branchId=${Uri.encodeQueryComponent(branchId)}'
      '&studentId=${Uri.encodeQueryComponent(studentId)}',
    );
    return GateCollectorList.fromJson(body);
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
        final detail = '${map['detail'] ?? 'The server refused the gate request.'}';
        throw GateRepositoryException(
          code.isEmpty ? 'request_failed' : code,
          detail,
        );
      }
      if (decoded is! Map) {
        throw const GateRepositoryException('bad_response', 'The server sent no gate record.');
      }
      return Map<String, Object?>.from(decoded);
    } on GateRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const GateRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const GateRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const GateRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const GateRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

/// A random UUID v4 for one gate operation. A retry reuses it so the server
/// returns the stored scan or pickup decision once.
String newGateOperationId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}
