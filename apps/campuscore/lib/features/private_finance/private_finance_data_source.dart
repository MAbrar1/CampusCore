import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'private_finance_models.dart';

class PrivateFinanceException implements Exception {
  const PrivateFinanceException(this.code, this.message);
  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';

  @override
  String toString() => message;
}

class OwnerDrawDecisionResult {
  const OwnerDrawDecisionResult({required this.request, this.draw});
  final OwnerDrawRequest request;
  final OwnerDraw? draw;
}

/// Transport for the owner's private vault ciphertext and the school-side
/// owner draw bridge. The vault routes only take the signed-in user id.
abstract interface class PrivateFinanceDataSource {
  void setDeviceId(String deviceId);
  Future<void> putRecoveryEnvelope({
    required List<int> ciphertext,
    required List<int> nonce,
    required int keyVersion,
  });
  Future<SealedBytes?> getRecoveryEnvelope();
  Future<VaultDevice> registerDevice({
    required String deviceId,
    required String deviceName,
  });
  Future<List<VaultDevice>> listDevices();
  Future<VaultDevice> wipeDevice(String deviceId);
  Future<void> upsertVaultHeader({
    required int keyVersion,
    required String wrappedKeyCheck,
  });
  Future<void> appendVaultRecord(SealedVaultRecord record);
  Future<List<SealedVaultRecord>> listVaultRecords();
  Future<OwnerDrawRequest> createDrawRequest({
    required String branchId,
    required String operationId,
    required String direction,
    required int amountMinor,
    required String currency,
    required String purpose,
    required String vaultRef,
    required List<int> ciphertext,
    required List<int> nonce,
    required int keyVersion,
  });
  Future<List<OwnerDrawRequest>> listDrawRequests(String branchId);
  Future<List<OwnerDraw>> listDraws(String branchId);
  Future<OwnerDrawDecisionResult> approveDraw(
    String requestId, {
    required String branchId,
    required String operationId,
  });
  Future<OwnerDrawDecisionResult> rejectDraw(
    String requestId, {
    required String branchId,
    required String operationId,
  });
}

class UnavailablePrivateFinanceDataSource implements PrivateFinanceDataSource {
  const UnavailablePrivateFinanceDataSource();

  Never _unavailable() => throw const PrivateFinanceException(
    'unavailable',
    'The private finance service is not connected. Your vault still opens on this device.',
  );

  @override
  void setDeviceId(String deviceId) {}
  @override
  Future<void> putRecoveryEnvelope({
    required List<int> ciphertext,
    required List<int> nonce,
    required int keyVersion,
  }) async => _unavailable();
  @override
  Future<SealedBytes?> getRecoveryEnvelope() async => _unavailable();
  @override
  Future<VaultDevice> registerDevice({
    required String deviceId,
    required String deviceName,
  }) async => _unavailable();
  @override
  Future<List<VaultDevice>> listDevices() async => _unavailable();
  @override
  Future<VaultDevice> wipeDevice(String deviceId) async => _unavailable();
  @override
  Future<void> upsertVaultHeader({
    required int keyVersion,
    required String wrappedKeyCheck,
  }) async => _unavailable();
  @override
  Future<void> appendVaultRecord(SealedVaultRecord record) async =>
      _unavailable();
  @override
  Future<List<SealedVaultRecord>> listVaultRecords() async => _unavailable();
  @override
  Future<OwnerDrawRequest> createDrawRequest({
    required String branchId,
    required String operationId,
    required String direction,
    required int amountMinor,
    required String currency,
    required String purpose,
    required String vaultRef,
    required List<int> ciphertext,
    required List<int> nonce,
    required int keyVersion,
  }) async => _unavailable();
  @override
  Future<List<OwnerDrawRequest>> listDrawRequests(String branchId) async =>
      _unavailable();
  @override
  Future<List<OwnerDraw>> listDraws(String branchId) async => _unavailable();
  @override
  Future<OwnerDrawDecisionResult> approveDraw(
    String requestId, {
    required String branchId,
    required String operationId,
  }) async => _unavailable();
  @override
  Future<OwnerDrawDecisionResult> rejectDraw(
    String requestId, {
    required String branchId,
    required String operationId,
  }) async => _unavailable();
}

class HttpPrivateFinanceDataSource implements PrivateFinanceDataSource {
  HttpPrivateFinanceDataSource({
    required this.baseUrl,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 20),
  }) : _token = token,
       _client = client ?? HttpClient();

  final Uri baseUrl;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;
  String _deviceId = '';

  @override
  void setDeviceId(String deviceId) {
    _deviceId = deviceId.trim();
  }

  @override
  Future<void> putRecoveryEnvelope({
    required List<int> ciphertext,
    required List<int> nonce,
    required int keyVersion,
  }) async {
    await _send('PUT', '/v1/private-vault/recovery', <String, Object?>{
      'ciphertext': base64Encode(ciphertext),
      'nonce': base64Encode(nonce),
      'keyVersion': keyVersion,
    });
  }

  @override
  Future<SealedBytes?> getRecoveryEnvelope() async {
    final map = await _send(
      'GET',
      '/v1/private-vault/recovery',
      null,
      true,
    );
    if (map.isEmpty || map['ciphertext'] == null) return null;
    return SealedBytes(
      ciphertext: base64Decode('${map['ciphertext']}'),
      nonce: base64Decode('${map['nonce'] ?? ''}'),
    );
  }

  @override
  Future<VaultDevice> registerDevice({
    required String deviceId,
    required String deviceName,
  }) async {
    setDeviceId(deviceId);
    final map = await _send('POST', '/v1/private-vault/devices', <String, Object?>{
      'deviceId': deviceId,
      'deviceName': deviceName,
    });
    return VaultDevice.fromJson(Map<String, Object?>.from(map['device'] as Map));
  }

  @override
  Future<List<VaultDevice>> listDevices() async {
    final map = await _send('GET', '/v1/private-vault/devices');
    final list = map['devices'];
    if (list is! List) return const <VaultDevice>[];
    return list
        .whereType<Map>()
        .map((e) => VaultDevice.fromJson(Map<String, Object?>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<VaultDevice> wipeDevice(String deviceId) async {
    final map = await _send(
      'POST',
      '/v1/private-vault/devices/${Uri.encodeComponent(deviceId)}/wipe',
    );
    return VaultDevice.fromJson(Map<String, Object?>.from(map['device'] as Map));
  }

  @override
  Future<void> upsertVaultHeader({
    required int keyVersion,
    required String wrappedKeyCheck,
  }) async {
    await _send('POST', '/v1/private-vault/header', <String, Object?>{
      'keyVersion': keyVersion,
      'wrappedKeyCheck': wrappedKeyCheck,
    });
  }

  @override
  Future<void> appendVaultRecord(SealedVaultRecord record) async {
    await _send('POST', '/v1/private-vault/records', <String, Object?>{
      'operationId': record.operationId,
      'recordType': record.recordType,
      'ciphertext': base64Encode(record.ciphertext),
      'nonce': base64Encode(record.nonce),
      'keyVersion': record.keyVersion,
    });
  }

  @override
  Future<List<SealedVaultRecord>> listVaultRecords() async {
    final map = await _send('GET', '/v1/private-vault/records');
    final list = map['records'];
    if (list is! List) return const <SealedVaultRecord>[];
    return list
        .whereType<Map>()
        .map((e) => SealedVaultRecord.fromJson(Map<String, Object?>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<OwnerDrawRequest> createDrawRequest({
    required String branchId,
    required String operationId,
    required String direction,
    required int amountMinor,
    required String currency,
    required String purpose,
    required String vaultRef,
    required List<int> ciphertext,
    required List<int> nonce,
    required int keyVersion,
  }) async {
    final map = await _send(
      'POST',
      '/v1/owner-draws/requests',
      <String, Object?>{
        'branchId': branchId,
        'operationId': operationId,
        'direction': direction,
        'amountMinor': amountMinor,
        'currency': currency,
        'purpose': purpose,
        'vaultRef': vaultRef,
        'ciphertext': base64Encode(ciphertext),
        'nonce': base64Encode(nonce),
        'keyVersion': keyVersion,
      },
    );
    return OwnerDrawRequest.fromJson(
      Map<String, Object?>.from(map['request'] as Map),
    );
  }

  @override
  Future<List<OwnerDrawRequest>> listDrawRequests(String branchId) async {
    final map = await _send(
      'GET',
      '/v1/owner-draws/requests?branchId=${Uri.encodeQueryComponent(branchId)}',
    );
    final list = map['requests'];
    if (list is! List) return const <OwnerDrawRequest>[];
    return list
        .whereType<Map>()
        .map((e) => OwnerDrawRequest.fromJson(Map<String, Object?>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<List<OwnerDraw>> listDraws(String branchId) async {
    final map = await _send(
      'GET',
      '/v1/owner-draws?branchId=${Uri.encodeQueryComponent(branchId)}',
    );
    final list = map['draws'];
    if (list is! List) return const <OwnerDraw>[];
    return list
        .whereType<Map>()
        .map((e) => OwnerDraw.fromJson(Map<String, Object?>.from(e)))
        .toList(growable: false);
  }

  @override
  Future<OwnerDrawDecisionResult> approveDraw(
    String requestId, {
    required String branchId,
    required String operationId,
  }) async {
    final map = await _send(
      'POST',
      '/v1/owner-draws/requests/${Uri.encodeComponent(requestId)}/approve',
      <String, Object?>{'branchId': branchId, 'operationId': operationId},
    );
    return _decision(map);
  }

  @override
  Future<OwnerDrawDecisionResult> rejectDraw(
    String requestId, {
    required String branchId,
    required String operationId,
  }) async {
    final map = await _send(
      'POST',
      '/v1/owner-draws/requests/${Uri.encodeComponent(requestId)}/reject',
      <String, Object?>{'branchId': branchId, 'operationId': operationId},
    );
    return _decision(map);
  }

  OwnerDrawDecisionResult _decision(Map<String, Object?> map) {
    final request = OwnerDrawRequest.fromJson(
      Map<String, Object?>.from(map['request'] as Map),
    );
    final drawMap = map['draw'];
    return OwnerDrawDecisionResult(
      request: request,
      draw: drawMap is Map
          ? OwnerDraw.fromJson(Map<String, Object?>.from(drawMap))
          : null,
    );
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? payload,
    bool allowNotFound = false,
  ]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${_token()}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (_deviceId.isNotEmpty) {
        request.headers.set('X-Vault-Device-Id', _deviceId);
      }
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode == HttpStatus.notFound && allowNotFound) {
        return const <String, Object?>{};
      }
      if (response.statusCode >= 400) {
        final map = decoded is Map
            ? Map<String, Object?>.from(decoded)
            : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw PrivateFinanceException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                    ? 'permission_denied'
                    : 'request_failed')
              : code,
          detail.isEmpty
              ? 'The server refused the private finance request.'
              : detail,
        );
      }
      if (decoded is Map) return Map<String, Object?>.from(decoded);
      return const <String, Object?>{};
    } on PrivateFinanceException {
      rethrow;
    } on TimeoutException {
      throw const PrivateFinanceException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const PrivateFinanceException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const PrivateFinanceException('offline', 'The connection failed.');
    } on FormatException {
      throw const PrivateFinanceException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}
