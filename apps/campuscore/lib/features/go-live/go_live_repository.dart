import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'go_live_models.dart';

class GoLiveRepositoryException implements Exception {
  const GoLiveRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

/// Real domain refusals and state conflicts. Permission, scope and validation
/// errors are not rule conflicts and are shown with their own message.
const Set<String> _ruleCodes = <String>{
  'gates_incomplete',
  'already_live',
  'duplicate_day',
  'variance_resolved',
  'operation_conflict',
  'state_conflict',
};

abstract interface class GoLiveDataSource {
  Future<GoLiveOverview> loadOverview();

  /// Runs one go-live command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  );
}

const Map<String, String> _commandPaths = <String, String>{
  'gate_update': '/v1/go-live/gates',
  'readiness_record': '/v1/go-live/readiness',
  'signoff_record': '/v1/go-live/signoff',
  'cutover': '/v1/go-live/cutover',
  'parallel_day_record': '/v1/go-live/parallel-days',
  'variance_resolve': '/v1/go-live/variances/{id}/resolve',
};

class UnavailableGoLiveDataSource implements GoLiveDataSource {
  const UnavailableGoLiveDataSource();

  Never _unavailable() => throw const GoLiveRepositoryException(
    'unavailable',
    'The go-live service is not connected. Check the server address and try again.',
  );

  @override
  Future<GoLiveOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => _unavailable();
}

class HttpGoLiveDataSource implements GoLiveDataSource {
  HttpGoLiveDataSource({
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
  Future<GoLiveOverview> loadOverview() async {
    final query = Uri(queryParameters: <String, String>{'branchId': branchId})
        .query;
    final body = await _send('GET', '/v1/go-live?$query');
    return GoLiveOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) {
    final path = _commandPaths[kind];
    if (path == null) {
      throw GoLiveRepositoryException(
        'bad_command',
        'The go-live change type ($kind) is unknown.',
      );
    }
    final body = Map<String, Object?>.from(payload)
      ..remove('varianceId')
      ..['branchId'] = branchId;
    var resolved = path;
    if (path.contains('{id}')) {
      resolved = path.replaceFirst(
        '{id}',
        Uri.encodeComponent('${payload['varianceId'] ?? ''}'.trim()),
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
        throw GoLiveRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                    ? 'permission_denied'
                    : 'request_failed')
              : code,
          detail.isEmpty ? 'The server refused the go-live request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const GoLiveRepositoryException(
          'bad_response',
          'The server sent no go-live record.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on GoLiveRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const GoLiveRepositoryException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const GoLiveRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const GoLiveRepositoryException(
        'offline',
        'The connection failed.',
      );
    } on FormatException {
      throw const GoLiveRepositoryException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}

/// Persists the go-live outbox so T1 changes queued offline survive a restart
/// and replay in order with the same operation id.
abstract interface class GoLiveOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryGoLiveOutboxStore implements GoLiveOutboxStore {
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

class GoLiveCommandResult {
  const GoLiveCommandResult({this.queued = false});

  final bool queued;
}

/// Go-live repository. Z-02 and Z-03 are T1: writes commit on the server when
/// online; offline they are queued with a stable operation id and replay in
/// order with the same id. The last good overview is shown offline, marked as
/// not live.
class GoLiveRepository {
  GoLiveRepository({required this.source, GoLiveOutboxStore? outbox})
    : _outbox = outbox ?? MemoryGoLiveOutboxStore();

  final GoLiveDataSource source;
  final GoLiveOutboxStore _outbox;

  GoLiveOverview? _cached;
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

  Future<GoLiveOverview> loadOverview() async {
    try {
      final overview = await source.loadOverview();
      _cached = overview;
      servedFromCache = false;
      return overview;
    } on GoLiveRepositoryException catch (error) {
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

  Future<GoLiveCommandResult> _send(
    String kind,
    Map<String, Object?> payload,
  ) async {
    final opId = '${payload['operationId'] ?? ''}'.trim();
    if (opId.isEmpty) {
      throw const GoLiveRepositoryException(
        'invalid_request',
        'An operation id is required.',
      );
    }
    final entries = _entries();
    final existing = entries.indexWhere((entry) => '${entry['opId']}' == opId);
    if (existing >= 0) {
      final entry = entries[existing];
      if ('${entry['kind']}' != kind ||
          !_samePayload(_payloadOf(entry), payload)) {
        throw const GoLiveRepositoryException(
          'operation_conflict',
          'This operation id was already queued with different data.',
        );
      }
    } else {
      // A retry of the same change with a fresh operation id reuses the queued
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
    final keys = <String>{...first.keys, ...second.keys}
      ..remove('operationId');
    for (final key in keys) {
      if (jsonEncode(first[key]) != jsonEncode(second[key])) return false;
    }
    return true;
  }

  /// Sends queued operations in order. A network failure stops the queue and
  /// keeps the remaining entries; a rule conflict drops that entry and throws.
  Future<GoLiveCommandResult> flushQueued() => _drain();

  Future<GoLiveCommandResult> _drain() async {
    final entries = _entries();
    var index = 0;
    while (index < entries.length) {
      final entry = entries[index];
      try {
        await source.execute('${entry['kind']}', _payloadOf(entry));
        entries.removeAt(index);
        _writeEntries(entries);
      } on GoLiveRepositoryException catch (error) {
        if (error.isOffline) {
          return const GoLiveCommandResult(queued: true);
        }
        entries.removeAt(index);
        _writeEntries(entries);
        rethrow;
      }
    }
    return const GoLiveCommandResult();
  }

  Future<GoLiveCommandResult> updateGate({
    required String operationId,
    required String gate,
    required String status,
    required String owner,
    String evidence = '',
    String waiverReason = '',
  }) => _send('gate_update', <String, Object?>{
    'operationId': operationId,
    'gate': gate.trim(),
    'status': status.trim(),
    'owner': owner.trim(),
    'evidence': evidence.trim(),
    'waiverReason': waiverReason.trim(),
  });

  Future<GoLiveCommandResult> signOff({
    required String operationId,
    required String ownerName,
    required String rollbackPlan,
    String note = '',
  }) => _send('signoff_record', <String, Object?>{
    'operationId': operationId,
    'ownerName': ownerName.trim(),
    'rollbackPlan': rollbackPlan.trim(),
    'note': note.trim(),
  });

  Future<GoLiveCommandResult> cutover({
    required String operationId,
    String note = '',
  }) => _send('cutover', <String, Object?>{
    'operationId': operationId,
    'note': note.trim(),
  });

  Future<GoLiveCommandResult> recordParallelDay({
    required String operationId,
    required String date,
    required String sourceLabel,
    String note = '',
    required List<GoLiveMetricInput> metrics,
  }) => _send('parallel_day_record', <String, Object?>{
    'operationId': operationId,
    'date': date.trim(),
    'sourceLabel': sourceLabel.trim(),
    'note': note.trim(),
    'metrics': <Map<String, Object?>>[
      for (final metric in metrics) metric.toJson(),
    ],
  });

  Future<GoLiveCommandResult> resolveVariance({
    required String operationId,
    required String varianceId,
    required String explanation,
  }) => _send('variance_resolve', <String, Object?>{
    'operationId': operationId,
    'varianceId': varianceId.trim(),
    'explanation': explanation.trim(),
  });
}
