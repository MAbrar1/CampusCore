import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'defaulter_models.dart';

class DefaulterRepositoryException implements Exception {
  const DefaulterRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'stage_skipped',
  'stage_already_recorded',
  'no_overdue_dues',
  'promise_already_decided',
  'promise_already_open',
  'invalid_amount',
  'operation_conflict',
  'state_conflict',
};

abstract interface class DefaulterDataSource {
  Future<DefaulterOverview> loadOverview({String? asOf});

  /// Runs one defaulter command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  );
}

const Map<String, String> _commandPaths = <String, String>{
  'stage_record': '/v1/fees/defaulters/stages',
  'promise_create': '/v1/fees/defaulters/promises',
  'promise_decide': '/v1/fees/defaulters/promises/{id}/decisions',
};

class UnavailableDefaulterDataSource implements DefaulterDataSource {
  const UnavailableDefaulterDataSource();

  Never _unavailable() => throw const DefaulterRepositoryException(
    'unavailable',
    'The fee follow-up service is not connected. Check the server address and try again.',
  );

  @override
  Future<DefaulterOverview> loadOverview({String? asOf}) async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => _unavailable();
}

class HttpDefaulterDataSource implements DefaulterDataSource {
  HttpDefaulterDataSource({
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
  Future<DefaulterOverview> loadOverview({String? asOf}) async {
    final query = Uri(
      queryParameters: <String, String>{
        'branchId': branchId,
        if ((asOf ?? '').trim().isNotEmpty) 'asOf': asOf!.trim(),
      },
    ).query;
    final body = await _send('GET', '/v1/fees/defaulters?$query');
    return DefaulterOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) {
    final path = _commandPaths[kind];
    if (path == null) {
      throw DefaulterRepositoryException(
        'bad_command',
        'The fee follow-up change type ($kind) is unknown.',
      );
    }
    final body = Map<String, Object?>.from(payload)
      ..remove('promiseId')
      ..['branchId'] = branchId;
    var resolved = path;
    if (path.contains('{id}')) {
      resolved = path.replaceFirst(
        '{id}',
        Uri.encodeComponent('${payload['promiseId'] ?? ''}'.trim()),
      );
    }
    return _send('POST', resolved, body);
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
        throw DefaulterRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                    ? 'permission_denied'
                    : 'request_failed')
              : code,
          detail.isEmpty
              ? 'The server refused the fee follow-up request.'
              : detail,
        );
      }
      if (decoded is! Map) {
        throw const DefaulterRepositoryException(
          'bad_response',
          'The server sent no fee follow-up record.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on DefaulterRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const DefaulterRepositoryException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const DefaulterRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const DefaulterRepositoryException(
        'offline',
        'The connection failed.',
      );
    } on FormatException {
      throw const DefaulterRepositoryException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}

/// Persists the defaulter outbox so T1 changes queued offline survive a restart
/// and replay in order with the same operation id.
abstract interface class DefaulterOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryDefaulterOutboxStore implements DefaulterOutboxStore {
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

class DefaulterCommandResult {
  const DefaulterCommandResult({
    this.queued = false,
    this.data = const <String, Object?>{},
  });

  final bool queued;
  final Map<String, Object?> data;
}

/// C-09 is T1: reminders and promise-to-pay actions work offline and replay
/// idempotently with the same operation id. The last good list is shown while
/// offline and is marked as not live.
class DefaulterRepository {
  DefaulterRepository({required this.source, DefaulterOutboxStore? outbox})
    : _outbox = outbox ?? MemoryDefaulterOutboxStore();

  final DefaulterDataSource source;
  final DefaulterOutboxStore _outbox;

  DefaulterOverview? _cached;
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

  Future<DefaulterOverview> loadOverview({String? asOf}) async {
    try {
      final overview = await source.loadOverview(asOf: asOf);
      _cached = overview;
      servedFromCache = false;
      return overview;
    } on DefaulterRepositoryException catch (error) {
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

  Future<DefaulterCommandResult> _send(
    String kind,
    Map<String, Object?> payload,
  ) async {
    final opId = '${payload['operationId'] ?? ''}'.trim();
    if (opId.isEmpty) {
      throw const DefaulterRepositoryException(
        'invalid_request',
        'An operation id is required.',
      );
    }
    final entries = _entries();
    final existing = entries.indexWhere((entry) => '${entry['opId']}' == opId);
    if (existing >= 0) {
      final entry = entries[existing];
      if ('${entry['kind']}' != kind ||
          jsonEncode(_payloadOf(entry)) != jsonEncode(payload)) {
        throw const DefaulterRepositoryException(
          'operation_conflict',
          'This operation id was already queued with different data.',
        );
      }
    } else {
      entries.add(<String, Object?>{
        'opId': opId,
        'kind': kind,
        'payload': payload,
      });
      _writeEntries(entries);
    }
    return _drain(stopOp: opId);
  }

  /// Sends queued operations in order. A network failure stops the queue and
  /// keeps the remaining entries; a rule conflict drops that entry and throws.
  Future<DefaulterCommandResult> flushQueued() => _drain();

  Future<DefaulterCommandResult> _drain({String? stopOp}) async {
    final entries = _entries();
    var index = 0;
    while (index < entries.length) {
      final entry = entries[index];
      final entryOp = '${entry['opId']}';
      try {
        final result = await source.execute(
          '${entry['kind']}',
          _payloadOf(entry),
        );
        entries.removeAt(index);
        _writeEntries(entries);
        if (entryOp == stopOp) {
          return DefaulterCommandResult(queued: false, data: result);
        }
      } on DefaulterRepositoryException catch (error) {
        if (error.isOffline) {
          return DefaulterCommandResult(
            queued: true,
            data: <String, Object?>{'remaining': entries.length},
          );
        }
        entries.removeAt(index);
        _writeEntries(entries);
        rethrow;
      }
    }
    return const DefaulterCommandResult();
  }

  Future<DefaulterCommandResult> recordStage({
    required String operationId,
    required String studentId,
    required String stage,
    String message = '',
  }) => _send('stage_record', <String, Object?>{
    'operationId': operationId,
    'studentId': studentId.trim(),
    'stage': stage.trim(),
    if (message.trim().isNotEmpty) 'message': message.trim(),
  });

  Future<DefaulterCommandResult> createPromise({
    required String operationId,
    required String studentId,
    required int amountMinor,
    required String currency,
    required String promisedOn,
    String note = '',
  }) => _send('promise_create', <String, Object?>{
    'operationId': operationId,
    'studentId': studentId.trim(),
    'amountMinor': amountMinor,
    'currency': currency.trim().toUpperCase(),
    'promisedOn': promisedOn.trim(),
    'note': note.trim(),
  });

  Future<DefaulterCommandResult> decidePromise({
    required String operationId,
    required String promiseId,
    required String decision,
    String note = '',
  }) => _send('promise_decide', <String, Object?>{
    'operationId': operationId,
    'promiseId': promiseId.trim(),
    'decision': decision.trim(),
    'note': note.trim(),
  });
}
