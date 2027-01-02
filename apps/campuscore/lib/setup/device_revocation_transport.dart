import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../features/fees/print/receipt_block_client.dart';

/// Checks whether the enrolled device is still active on the server.
///
/// Injected so tests never open a socket. A revoked or unknown device throws
/// [ReceiptBlockException] with [ReceiptBlockException.deviceRevokedCode].
abstract interface class DeviceRevocationTransport {
  Future<void> checkActive({
    required Uri baseUri,
    required String tenantId,
    required String deviceId,
    String? bearerToken,
  });
}

/// HTTP check against `GET /v1/sync/device-status`.
class HttpDeviceRevocationTransport implements DeviceRevocationTransport {
  HttpDeviceRevocationTransport({
    HttpClient? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? HttpClient();

  static const String path = '/v1/sync/device-status';

  final HttpClient _client;
  final Duration timeout;

  @override
  Future<void> checkActive({
    required Uri baseUri,
    required String tenantId,
    required String deviceId,
    String? bearerToken,
  }) async {
    try {
      final url = baseUri
          .resolve(path)
          .replace(
            queryParameters: <String, String>{
              'tenantId': tenantId,
              'deviceId': deviceId,
            },
          );
      final request = await _client.getUrl(url).timeout(timeout);
      if (bearerToken != null && bearerToken.trim().isNotEmpty) {
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer ${bearerToken.trim()}',
        );
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      if (response.statusCode == 200) return;
      final code = receiptBlockProblemCode(text);
      final detail = receiptBlockErrorDetail(text);
      throw ReceiptBlockException(
        code.isEmpty ? 'http_${response.statusCode}' : code,
        detail.isEmpty ? 'the server refused the status check' : detail,
      );
    } on ReceiptBlockException {
      rethrow;
    } on TimeoutException {
      throw const ReceiptBlockException(
        'timeout',
        'the server did not answer in time',
      );
    } catch (error) {
      throw ReceiptBlockException('network', '$error');
    }
  }
}
