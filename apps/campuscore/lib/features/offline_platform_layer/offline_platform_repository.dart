import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'offline_self_test.dart';
import 'urdu_ocr.dart';

class OfflinePlatformException implements Exception {
  const OfflinePlatformException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';

  @override
  String toString() => message;
}

/// Sends confirmed OCR evidence and self-test reports to the server. Both are
/// T1 features, so a queued write replays with its original operation id.
abstract interface class OfflinePlatformDataSource {
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  );

  Future<Map<String, Object?>?> latestSelfTest(String branchId);
}

const Map<String, String> _paths = <String, String>{
  'ocr_confirm': '/v1/offline/ocr-confirmations',
  'self_test': '/v1/offline/self-tests',
};

class UnavailableOfflinePlatformDataSource implements OfflinePlatformDataSource {
  const UnavailableOfflinePlatformDataSource();

  Never _unavailable() => throw const OfflinePlatformException(
        'unavailable',
        'The offline platform service is not connected. Check the server address and try again.',
      );

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async =>
      _unavailable();

  @override
  Future<Map<String, Object?>?> latestSelfTest(String branchId) async =>
      _unavailable();
}

class HttpOfflinePlatformDataSource implements OfflinePlatformDataSource {
  HttpOfflinePlatformDataSource({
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
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async {
    final path = _paths[kind];
    if (path == null) {
      throw OfflinePlatformException(
        'bad_command',
        'The offline platform change type ($kind) is unknown.',
      );
    }
    return _send('POST', path, payload);
  }

  @override
  Future<Map<String, Object?>?> latestSelfTest(String branchId) async {
    final body = await _send(
      'GET',
      '/v1/offline/self-tests/latest?branchId=${Uri.encodeQueryComponent(branchId)}',
    );
    final report = body['report'];
    return report is Map ? Map<String, Object?>.from(report) : null;
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? payload,
  ]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${_token()}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map
            ? Map<String, Object?>.from(decoded)
            : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw OfflinePlatformException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                    ? 'permission_denied'
                    : 'request_failed')
              : code,
          detail.isEmpty
              ? 'The server refused the offline platform request.'
              : detail,
        );
      }
      if (decoded is! Map) {
        throw const OfflinePlatformException(
          'bad_response',
          'The server sent no offline platform record.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on OfflinePlatformException {
      rethrow;
    } on TimeoutException {
      throw const OfflinePlatformException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const OfflinePlatformException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const OfflinePlatformException(
        'offline',
        'The connection failed.',
      );
    } on FormatException {
      throw const OfflinePlatformException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}

/// Persists the offline platform outbox so T1 confirmations and self-test
/// reports queued offline survive a restart and replay in order.
abstract interface class OfflinePlatformOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryOfflinePlatformOutboxStore implements OfflinePlatformOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() =>
      Map<String, Object?>.from(jsonDecode(jsonEncode(_value)) as Map);

  @override
  void write(Map<String, Object?> value) {
    _value = Map<String, Object?>.from(jsonDecode(jsonEncode(value)) as Map);
  }
}

class OfflinePlatformCommandResult {
  const OfflinePlatformCommandResult({
    this.queued = false,
    this.data = const <String, Object?>{},
  });

  final bool queued;
  final Map<String, Object?> data;
}

class OfflinePlatformRepository {
  OfflinePlatformRepository({
    required this.source,
    OfflinePlatformOutboxStore? outbox,
    DateTime Function()? clock,
  })  : _outbox = outbox ?? MemoryOfflinePlatformOutboxStore(),
        _clock = clock ?? DateTime.now;

  final OfflinePlatformDataSource source;
  final OfflinePlatformOutboxStore _outbox;
  final DateTime Function() _clock;

  List<Map<String, Object?>> _entries() {
    final raw = _outbox.read()['entries'];
    if (raw is! List) return <Map<String, Object?>>[];
    return <Map<String, Object?>>[
      for (final item in raw)
        if (item is Map) Map<String, Object?>.from(item),
    ];
  }

  void _writeEntries(List<Map<String, Object?>> entries) {
    _outbox.write(<String, Object?>{'entries': entries});
  }

  int get queuedCount => _entries().length;

  Future<OfflinePlatformCommandResult> _send(
    String kind,
    Map<String, Object?> payload,
  ) async {
    final opId = '${payload['operationId'] ?? ''}'.trim();
    if (opId.isEmpty) {
      throw const OfflinePlatformException(
        'invalid_request',
        'An operation id is required.',
      );
    }
    final entries = _entries();
    if (!entries.any((entry) => '${entry['opId']}' == opId)) {
      entries.add(<String, Object?>{
        'opId': opId,
        'kind': kind,
        'payload': payload,
        'queuedAt': _clock().toUtc().toIso8601String(),
      });
      _writeEntries(entries);
    }
    var index = 0;
    while (index < entries.length) {
      final entry = entries[index];
      final entryOp = '${entry['opId']}';
      final entryPayload = entry['payload'] is Map
          ? Map<String, Object?>.from(entry['payload'] as Map)
          : const <String, Object?>{};
      try {
        final result = await source.execute('${entry['kind']}', entryPayload);
        entries.removeAt(index);
        _writeEntries(entries);
        if (entryOp == opId) {
          return OfflinePlatformCommandResult(queued: false, data: result);
        }
      } on OfflinePlatformException catch (error) {
        if (error.isOffline) {
          return const OfflinePlatformCommandResult(queued: true);
        }
        entries.removeAt(index);
        _writeEntries(entries);
        if (entryOp == opId) rethrow;
      }
    }
    return const OfflinePlatformCommandResult();
  }

  /// Sends queued operations in order. A network failure keeps the queue; a
  /// rule conflict drops that entry and throws.
  Future<OfflinePlatformCommandResult> flushQueued() async {
    final entries = _entries();
    var index = 0;
    while (index < entries.length) {
      final entry = entries[index];
      final payload = entry['payload'] is Map
          ? Map<String, Object?>.from(entry['payload'] as Map)
          : const <String, Object?>{};
      try {
        await source.execute('${entry['kind']}', payload);
        entries.removeAt(index);
        _writeEntries(entries);
      } on OfflinePlatformException catch (error) {
        if (error.isOffline) {
          return OfflinePlatformCommandResult(
            queued: true,
            data: <String, Object?>{'remaining': entries.length},
          );
        }
        entries.removeAt(index);
        _writeEntries(entries);
        rethrow;
      }
    }
    return const OfflinePlatformCommandResult();
  }

  Future<OfflinePlatformCommandResult> confirmOcr({
    required String operationId,
    required String branchId,
    required OcrConfirmationDraft draft,
  }) =>
      _send('ocr_confirm', <String, Object?>{
        'operationId': operationId,
        'branchId': branchId.trim(),
        'documentKind': draft.kind.wire,
        'fields': draft.toFieldsJson(),
      });

  Future<OfflinePlatformCommandResult> submitSelfTest({
    required String operationId,
    required String branchId,
    required String deviceId,
    required OfflineSelfTestReport report,
  }) =>
      _send('self_test', <String, Object?>{
        'operationId': operationId,
        'branchId': branchId.trim(),
        'deviceId': deviceId.trim(),
        'checks': report.checksJson(),
      });

  Future<Map<String, Object?>?> latestSelfTest(String branchId) =>
      source.latestSelfTest(branchId.trim());
}
