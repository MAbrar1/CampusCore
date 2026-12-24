import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'principal_models.dart';

class PrincipalRepositoryException implements Exception {
  const PrincipalRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isTransient =>
      isOffline || code == 'request_failed' || code == 'bad_response' || code == 'internal_error' || code == 'principal_not_configured';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'already_resolved', 'below_threshold', 'operation_conflict', 'state_conflict',
  'invalid_request', 'not_found',
};

abstract interface class PrincipalDataSource {
  Future<PrincipalOverview> loadOverview();

  /// Runs one dashboard command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload);
}

const Map<String, String> principalCommandPaths = <String, String>{
  'metric_record': '/v1/principal/metrics',
  'attention_add': '/v1/principal/attention',
  'risk_create': '/v1/principal/risks',
  'risk_resolve': '/v1/principal/risks/{id}/resolve',
  'anomaly_detect': '/v1/principal/anomalies',
  'anomaly_review': '/v1/principal/anomalies/{id}/review',
};

class UnavailablePrincipalDataSource implements PrincipalDataSource {
  const UnavailablePrincipalDataSource();

  Never _unavailable() => throw const PrincipalRepositoryException(
        'unavailable',
        'The dashboard is not connected. Check the server address and try again.',
      );

  @override
  Future<PrincipalOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => _unavailable();
}

class HttpPrincipalDataSource implements PrincipalDataSource {
  HttpPrincipalDataSource({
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
  Future<PrincipalOverview> loadOverview() async {
    final body = await _send('GET', '/v1/principal?branchId=${Uri.encodeQueryComponent(branchId)}');
    return PrincipalOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) {
    final body = switch (kind) {
      'metric_record' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'key': payload['key'] ?? '',
          'label': payload['label'] ?? '',
          'value': payload['value'] ?? 0,
          'unit': payload['unit'] ?? '',
          'periodDate': payload['periodDate'] ?? '',
          'definition': payload['definition'] ?? '',
          if (payload['sourceTables'] is List) 'sourceTables': payload['sourceTables'],
        },
      'attention_add' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'className': payload['className'] ?? '',
          'reason': payload['reason'] ?? '',
        },
      'risk_create' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'category': payload['category'] ?? '',
          'title': payload['title'] ?? '',
          'reason': payload['reason'] ?? '',
          'suggestedAction': payload['suggestedAction'] ?? '',
          if (payload['factors'] is List) 'factors': payload['factors'],
          'score': payload['score'] ?? 0,
          if ('${payload['subjectType'] ?? ''}'.trim().isNotEmpty) 'subjectType': '${payload['subjectType']}'.trim(),
          if ('${payload['subjectId'] ?? ''}'.trim().isNotEmpty) 'subjectId': '${payload['subjectId']}'.trim(),
          'ownerCall': payload['ownerCall'] == true,
        },
      'risk_resolve' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'note': payload['note'] ?? '',
        },
      'anomaly_detect' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'kind': payload['kind'] ?? '',
          'observed': payload['observed'] ?? 0,
          'baseline': payload['baseline'] ?? 0,
          'thresholdPercent': payload['thresholdPercent'] ?? 0,
          if ('${payload['subjectRef'] ?? ''}'.trim().isNotEmpty) 'subjectRef': '${payload['subjectRef']}'.trim(),
          if ('${payload['detail'] ?? ''}'.trim().isNotEmpty) 'detail': '${payload['detail']}'.trim(),
        },
      'anomaly_review' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'decision': payload['decision'] ?? '',
          'note': payload['note'] ?? '',
        },
      _ => throw PrincipalRepositoryException('bad_outbox', 'The queued dashboard change type ($kind) is unknown.'),
    };
    return _send('POST', _pathFor(kind, payload), body);
  }

  String _pathFor(String kind, Map<String, Object?> payload) {
    final path = principalCommandPaths[kind]!;
    if (kind == 'risk_resolve') {
      return path.replaceFirst('{id}', Uri.encodeComponent('${payload['riskId'] ?? ''}'.trim()));
    }
    if (kind == 'anomaly_review') {
      return path.replaceFirst('{id}', Uri.encodeComponent('${payload['anomalyId'] ?? ''}'.trim()));
    }
    return path;
  }

  Future<Map<String, Object?>> _send(String method, String path, [Map<String, Object?>? payload]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw PrincipalRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the dashboard request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const PrincipalRepositoryException('bad_response', 'The server sent no dashboard record.');
      }
      return Map<String, Object?>.from(decoded);
    } on PrincipalRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const PrincipalRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const PrincipalRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const PrincipalRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const PrincipalRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

abstract interface class PrincipalOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryPrincipalOutboxStore implements PrincipalOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class PrincipalQueuedOperation {
  const PrincipalQueuedOperation({required this.operationId, required this.kind, required this.payloadHash, required this.payload});

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{'operationId': operationId, 'kind': kind, 'payloadHash': payloadHash, 'payload': payload};

  factory PrincipalQueuedOperation.fromJson(Map<String, Object?> json) => PrincipalQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class PrincipalOperationQueue {
  PrincipalOperationQueue({List<PrincipalQueuedOperation>? items}) : items = items ?? <PrincipalQueuedOperation>[];

  final List<PrincipalQueuedOperation> items;
  int get pendingCount => items.length;

  void enqueue(PrincipalQueuedOperation item) {
    final index = items.indexWhere((existing) => existing.operationId == item.operationId);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{'items': [for (final item in items) item.toJson()]};

  factory PrincipalOperationQueue.fromJson(Map<String, Object?> json) => PrincipalOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) PrincipalQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class PrincipalFlushResult {
  const PrincipalFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null && _ruleCodes.contains(lastErrorCode);
}

/// Principal dashboard repository: dashboard figures, console items, risks and
/// anomalies queue offline under a stable operation id and replay on retry.
/// The last good overview is kept in memory so an offline open shows the saved
/// snapshot clearly marked as not live.
class PrincipalRepository {
  PrincipalRepository({required this.source, PrincipalOutboxStore? outbox}) : outbox = outbox ?? MemoryPrincipalOutboxStore();

  final PrincipalDataSource source;
  final PrincipalOutboxStore outbox;

  PrincipalOverview? _cached;
  bool servedFromCache = false;

  Future<PrincipalOverview> loadOverview() async {
    try {
      final overview = await source.loadOverview();
      _cached = overview;
      servedFromCache = false;
      return overview;
    } on PrincipalRepositoryException catch (error) {
      final saved = _cached;
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        return saved;
      }
      rethrow;
    }
  }

  PrincipalOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return PrincipalOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return PrincipalOperationQueue();
  }

  void _save(PrincipalOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(PrincipalQueuedOperation item) {
    final queue = pending();
    queue.enqueue(item);
    _save(queue);
  }

  Future<PrincipalFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <PrincipalQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await source.execute(item.kind, item.payload);
        sent++;
      } on PrincipalRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isTransient) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The dashboard change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = PrincipalOperationQueue(items: remaining);
    _save(left);
    return PrincipalFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
  }

  String _hash(Object? value) {
    final text = jsonEncode(value);
    var hash = 2166136261;
    for (final code in text.codeUnits) {
      hash ^= code;
      hash = (hash * 16777619) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  Future<Map<String, Object?>> _run(String operationId, String kind, Map<String, Object?> payload) async {
    final hash = _hash(payload);
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const PrincipalRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await source.execute(kind, payload);
      if (existing.isNotEmpty) {
        _save(PrincipalOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on PrincipalRepositoryException catch (error) {
      if (error.isOffline) {
        _enqueue(PrincipalQueuedOperation(operationId: operationId, kind: kind, payloadHash: hash, payload: payload));
      } else if (existing.isNotEmpty) {
        // The server answered and refused this queued change; drop it so the
        // outbox does not retry a rule conflict forever.
        _save(PrincipalOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      rethrow;
    }
  }

  Future<PrincipalMetric> recordMetric({
    required String operationId,
    required String key,
    required String label,
    required int value,
    required String unit,
    required String periodDate,
    required String definition,
    required List<String> sourceTables,
  }) async {
    final body = await _run(operationId, 'metric_record', <String, Object?>{
      'operationId': operationId,
      'key': key.trim(),
      'label': label.trim(),
      'value': value,
      'unit': unit.trim(),
      'periodDate': periodDate.trim(),
      'definition': definition.trim(),
      'sourceTables': [for (final table in sourceTables) table.trim()],
    });
    return PrincipalMetric.fromJson(body);
  }

  Future<PrincipalAttentionClass> addAttention({
    required String operationId,
    required String className,
    required String reason,
  }) async {
    final body = await _run(operationId, 'attention_add', <String, Object?>{
      'operationId': operationId,
      'className': className.trim(),
      'reason': reason.trim(),
    });
    return PrincipalAttentionClass.fromJson(body);
  }

  Future<PrincipalRisk> createRisk({
    required String operationId,
    required String category,
    required String title,
    required String reason,
    required String suggestedAction,
    required int score,
    List<String> factors = const <String>[],
    String subjectType = '',
    String subjectId = '',
    bool ownerCall = false,
  }) async {
    final body = await _run(operationId, 'risk_create', <String, Object?>{
      'operationId': operationId,
      'category': category.trim(),
      'title': title.trim(),
      'reason': reason.trim(),
      'suggestedAction': suggestedAction.trim(),
      'factors': [for (final factor in factors) factor.trim()],
      'score': score,
      if (subjectType.trim().isNotEmpty) 'subjectType': subjectType.trim(),
      if (subjectId.trim().isNotEmpty) 'subjectId': subjectId.trim(),
      'ownerCall': ownerCall,
    });
    return PrincipalRisk.fromJson(body);
  }

  Future<PrincipalRisk> resolveRisk({required String operationId, required String riskId, required String note}) async {
    final body = await _run(operationId, 'risk_resolve', <String, Object?>{
      'operationId': operationId,
      'riskId': riskId.trim(),
      'note': note.trim(),
    });
    return PrincipalRisk.fromJson(body);
  }

  Future<PrincipalAnomaly> detectAnomaly({
    required String operationId,
    required String kind,
    required int observed,
    required int baseline,
    required int thresholdPercent,
    String subjectRef = '',
    String detail = '',
  }) async {
    final body = await _run(operationId, 'anomaly_detect', <String, Object?>{
      'operationId': operationId,
      'kind': kind.trim(),
      'observed': observed,
      'baseline': baseline,
      'thresholdPercent': thresholdPercent,
      if (subjectRef.trim().isNotEmpty) 'subjectRef': subjectRef.trim(),
      if (detail.trim().isNotEmpty) 'detail': detail.trim(),
    });
    return PrincipalAnomaly.fromJson(body);
  }

  Future<PrincipalAnomaly> reviewAnomaly({
    required String operationId,
    required String anomalyId,
    required String decision,
    required String note,
  }) async {
    final body = await _run(operationId, 'anomaly_review', <String, Object?>{
      'operationId': operationId,
      'anomalyId': anomalyId.trim(),
      'decision': decision.trim(),
      'note': note.trim(),
    });
    return PrincipalAnomaly.fromJson(body);
  }
}
