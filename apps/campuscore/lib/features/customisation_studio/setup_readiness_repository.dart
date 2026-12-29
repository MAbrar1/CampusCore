import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'setup_readiness_models.dart';

class SetupReadinessRepositoryException implements Exception {
  const SetupReadinessRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'dependency_incomplete',
  'operation_conflict',
  'state_conflict',
};

abstract interface class SetupReadinessDataSource {
  Future<SetupMeter> loadMeter();

  Future<Map<String, Object?>> saveStep(Map<String, Object?> payload);

  Future<Map<String, Object?>> saveConfig(Map<String, Object?> payload);
}

class UnavailableSetupReadinessDataSource implements SetupReadinessDataSource {
  const UnavailableSetupReadinessDataSource();

  Never _unavailable() => throw const SetupReadinessRepositoryException(
    'unavailable',
    'The setup readiness service is not connected. Check the server address and try again.',
  );

  @override
  Future<SetupMeter> loadMeter() async => _unavailable();

  @override
  Future<Map<String, Object?>> saveStep(Map<String, Object?> payload) async =>
      _unavailable();

  @override
  Future<Map<String, Object?>> saveConfig(Map<String, Object?> payload) async =>
      _unavailable();
}

class HttpSetupReadinessDataSource implements SetupReadinessDataSource {
  HttpSetupReadinessDataSource({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  }) : _token = token,
       _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<SetupMeter> loadMeter() async {
    final query = Uri(queryParameters: <String, String>{'branchId': branchId})
        .query;
    return SetupMeter.fromJson(
      await _send('GET', '/v1/setup/readiness?$query'),
    );
  }

  @override
  Future<Map<String, Object?>> saveStep(Map<String, Object?> payload) {
    final body = Map<String, Object?>.from(payload)..['branchId'] = branchId;
    return _send('POST', '/v1/setup/readiness/steps', body);
  }

  @override
  Future<Map<String, Object?>> saveConfig(Map<String, Object?> payload) {
    final body = Map<String, Object?>.from(payload)..['branchId'] = branchId;
    return _send('POST', '/v1/setup/readiness/config', body);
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
        throw SetupReadinessRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                    ? 'permission_denied'
                    : 'request_failed')
              : code,
          detail.isEmpty
              ? 'The server refused the setup readiness request.'
              : detail,
        );
      }
      if (decoded is! Map) {
        throw const SetupReadinessRepositoryException(
          'bad_response',
          'The server sent no setup readiness record.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on SetupReadinessRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const SetupReadinessRepositoryException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const SetupReadinessRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const SetupReadinessRepositoryException(
        'offline',
        'The connection failed.',
      );
    } on FormatException {
      throw const SetupReadinessRepositoryException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}

/// Persists the setup readiness outbox so T1 changes queued offline survive a
/// restart and replay in order with the same operation id.
abstract interface class SetupReadinessOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemorySetupReadinessOutboxStore implements SetupReadinessOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() {
    final raw = jsonEncode(_value);
    return Map<String, Object?>.from(jsonDecode(raw) as Map);
  }

  @override
  void write(Map<String, Object?> value) {
    _value = Map<String, Object?>.from(jsonDecode(jsonEncode(value)) as Map);
  }
}

class SetupReadinessCommandResult {
  const SetupReadinessCommandResult({this.queued = false});

  final bool queued;
}

/// Setup readiness repository. T-19 is T1: writes commit on the server when
/// online; offline they queue with a stable operation id and replay in order.
/// The last good meter is shown offline, marked as not live.
class SetupReadinessRepository {
  SetupReadinessRepository({
    required this.source,
    SetupReadinessOutboxStore? outbox,
  }) : _outbox = outbox ?? MemorySetupReadinessOutboxStore();

  final SetupReadinessDataSource source;
  final SetupReadinessOutboxStore _outbox;

  SetupMeter? _cached;
  bool servedFromCache = false;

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

  Future<SetupMeter> loadMeter() async {
    try {
      final meter = await source.loadMeter();
      _cached = meter;
      servedFromCache = false;
      return meter;
    } on SetupReadinessRepositoryException catch (error) {
      final saved = _cached;
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        return saved;
      }
      rethrow;
    }
  }

  Map<String, Object?> _payloadOf(Map<String, Object?> entry) =>
      entry['payload'] is Map
      ? Map<String, Object?>.from(entry['payload'] as Map)
      : const <String, Object?>{};

  Future<SetupReadinessCommandResult> saveStep({
    required String operationId,
    required String step,
    required String status,
    String note = '',
  }) async {
    final opId = operationId.trim();
    if (opId.isEmpty) {
      throw const SetupReadinessRepositoryException(
        'invalid_request',
        'An operation id is required.',
      );
    }
    return _enqueue('step_save', opId, <String, Object?>{
      'operationId': opId,
      'step': step.trim(),
      'status': status.trim(),
      'note': note.trim(),
    });
  }

  Future<SetupReadinessCommandResult> saveConfig({
    required String operationId,
    required List<SetupNumberingFormat> numbering,
    required SetupLateFeeRule lateFee,
    required SetupReceiptHeader receiptHeader,
  }) async {
    final opId = operationId.trim();
    if (opId.isEmpty) {
      throw const SetupReadinessRepositoryException(
        'invalid_request',
        'An operation id is required.',
      );
    }
    return _enqueue('config_save', opId, <String, Object?>{
      'operationId': opId,
      'numbering': <Map<String, Object?>>[
        for (final format in numbering) format.toInputJson(),
      ],
      'lateFee': lateFee.toJson(),
      'receiptHeader': receiptHeader.toJson(),
    });
  }

  Future<SetupReadinessCommandResult> _enqueue(
    String kind,
    String opId,
    Map<String, Object?> payload,
  ) async {
    final entries = _entries();
    final existing = entries.indexWhere((entry) => '${entry['opId']}' == opId);
    if (existing >= 0) {
      final entry = entries[existing];
      if ('${entry['kind']}' != kind ||
          !_samePayload(_payloadOf(entry), payload)) {
        throw const SetupReadinessRepositoryException(
          'operation_conflict',
          'This operation id was already queued with different data.',
        );
      }
    } else {
      // Retrying the same change with a fresh operation id reuses the queued
      // entry instead of adding a duplicate command.
      final duplicate = entries.indexWhere(
        (entry) =>
            '${entry['kind']}' == kind &&
            _samePayload(_payloadOf(entry), payload),
      );
      if (duplicate < 0) {
        entries.add(<String, Object?>{
          'opId': opId,
          'kind': kind,
          'payload': payload,
        });
        _writeEntries(entries);
      }
    }
    return _drain();
  }

  bool _samePayload(Map<String, Object?> first, Map<String, Object?> second) {
    final keys = <String>{...first.keys, ...second.keys}..remove('operationId');
    for (final key in keys) {
      if (jsonEncode(first[key]) != jsonEncode(second[key])) return false;
    }
    return true;
  }

  /// Sends queued operations in order. A network failure stops the queue and
  /// keeps the remaining entries; a rule conflict drops that entry and throws.
  Future<SetupReadinessCommandResult> flushQueued() => _drain();

  Future<SetupReadinessCommandResult> _drain() async {
    final entries = _entries();
    var index = 0;
    while (index < entries.length) {
      final entry = entries[index];
      try {
        if ('${entry['kind']}' == 'config_save') {
          await source.saveConfig(_payloadOf(entry));
        } else {
          await source.saveStep(_payloadOf(entry));
        }
        entries.removeAt(index);
        _writeEntries(entries);
      } on SetupReadinessRepositoryException catch (error) {
        if (error.isOffline) {
          return const SetupReadinessCommandResult(queued: true);
        }
        entries.removeAt(index);
        _writeEntries(entries);
        rethrow;
      }
    }
    return const SetupReadinessCommandResult();
  }
}
