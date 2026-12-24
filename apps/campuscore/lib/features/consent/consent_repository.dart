import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'consent_models.dart';

class ConsentRepositoryException implements Exception {
  const ConsentRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isTransient =>
      isOffline || code == 'request_failed' || code == 'bad_response' || code == 'internal_error' || code == 'consent_not_configured';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'already_acknowledged', 'acknowledgement_not_required', 'required_export_missing',
  'request_closed', 'deletion_completed', 'operation_conflict', 'state_conflict',
  'invalid_request', 'not_found',
};

abstract interface class ConsentDataSource {
  Future<ConsentOverview> loadOverview();

  /// Runs one consent or governance command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload);
}

const Map<String, String> consentCommandPaths = <String, String>{
  'consent_record': '/v1/consent/records',
  'media_complete': '/v1/consent/media-deletions/{id}/complete',
  'dsr_create': '/v1/consent/dsr',
  'dsr_event': '/v1/consent/dsr/{id}/events',
  'policy_publish': '/v1/consent/policies',
  'policy_ack': '/v1/consent/policies/{id}/acknowledge',
  'legal_create': '/v1/consent/legal/templates',
  'legal_review': '/v1/consent/legal/templates/{id}/reviews',
};

class UnavailableConsentDataSource implements ConsentDataSource {
  const UnavailableConsentDataSource();

  Never _unavailable() => throw const ConsentRepositoryException(
        'unavailable',
        'Consent and governance records are not connected. Check the server address and try again.',
      );

  @override
  Future<ConsentOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => _unavailable();
}

class HttpConsentDataSource implements ConsentDataSource {
  HttpConsentDataSource({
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
  Future<ConsentOverview> loadOverview() async {
    final body = await _send('GET', '/v1/consent?branchId=${Uri.encodeQueryComponent(branchId)}');
    return ConsentOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) {
    var path = consentCommandPaths[kind];
    if (path == null) {
      throw ConsentRepositoryException('bad_outbox', 'The queued consent change type ($kind) is unknown.');
    }
    var body = <String, Object?>{'branchId': branchId, ...payload};
    switch (kind) {
      case 'consent_record':
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'subjectType': payload['subjectType'] ?? '',
          'subjectId': payload['subjectId'] ?? '',
          'purpose': payload['purpose'] ?? '',
          if ('${payload['scope'] ?? ''}'.trim().isNotEmpty) 'scope': '${payload['scope']}'.trim(),
          'policyVersion': payload['policyVersion'] ?? '',
          'decision': payload['decision'] ?? '',
          if ('${payload['proof'] ?? ''}'.trim().isNotEmpty) 'proof': '${payload['proof']}'.trim(),
          if ('${payload['expiresAt'] ?? ''}'.trim().isNotEmpty) 'expiresAt': '${payload['expiresAt']}'.trim(),
          'mediaIncluded': payload['mediaIncluded'] == true,
        };
      case 'media_complete':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['deletionId'] ?? ''}'.trim()));
        body = <String, Object?>{'branchId': branchId, 'operationId': payload['operationId'] ?? ''};
      case 'dsr_create':
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'requester': payload['requester'] ?? '',
          if ('${payload['requesterContact'] ?? ''}'.trim().isNotEmpty) 'requesterContact': '${payload['requesterContact']}'.trim(),
          'subjectType': payload['subjectType'] ?? '',
          'subjectId': payload['subjectId'] ?? '',
          'kind': payload['kind'] ?? '',
          'details': payload['details'] ?? '',
          if ('${payload['dueAt'] ?? ''}'.trim().isNotEmpty) 'dueAt': '${payload['dueAt']}'.trim(),
        };
      case 'dsr_event':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['requestId'] ?? ''}'.trim()));
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'action': payload['action'] ?? '',
          if ('${payload['note'] ?? ''}'.trim().isNotEmpty) 'note': '${payload['note']}'.trim(),
          if ('${payload['exportName'] ?? ''}'.trim().isNotEmpty) 'exportName': '${payload['exportName']}'.trim(),
        };
      case 'policy_publish':
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'policyKey': payload['policyKey'] ?? '',
          'title': payload['title'] ?? '',
          'body': payload['body'] ?? '',
          'requiresAck': payload['requiresAck'] == true,
        };
      case 'policy_ack':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['policyVersionId'] ?? ''}'.trim()));
        body = <String, Object?>{'branchId': branchId, 'operationId': payload['operationId'] ?? ''};
      case 'legal_create':
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'kind': payload['kind'] ?? '',
          'title': payload['title'] ?? '',
          'body': payload['body'] ?? '',
          if (payload['mergeFields'] is List) 'mergeFields': payload['mergeFields'],
        };
      case 'legal_review':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['templateId'] ?? ''}'.trim()));
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'decision': payload['decision'] ?? '',
          'note': payload['note'] ?? '',
        };
    }
    return _send('POST', path, body);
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
        throw ConsentRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the consent request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const ConsentRepositoryException('bad_response', 'The server sent no consent record.');
      }
      return Map<String, Object?>.from(decoded);
    } on ConsentRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const ConsentRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const ConsentRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const ConsentRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const ConsentRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

abstract interface class ConsentOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryConsentOutboxStore implements ConsentOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class ConsentQueuedOperation {
  const ConsentQueuedOperation({required this.operationId, required this.kind, required this.payloadHash, required this.payload});

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{'operationId': operationId, 'kind': kind, 'payloadHash': payloadHash, 'payload': payload};

  factory ConsentQueuedOperation.fromJson(Map<String, Object?> json) => ConsentQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class ConsentOperationQueue {
  ConsentOperationQueue({List<ConsentQueuedOperation>? items}) : items = items ?? <ConsentQueuedOperation>[];

  final List<ConsentQueuedOperation> items;
  int get pendingCount => items.length;

  void enqueue(ConsentQueuedOperation item) {
    final index = items.indexWhere((existing) => existing.operationId == item.operationId);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{'items': [for (final item in items) item.toJson()]};

  factory ConsentOperationQueue.fromJson(Map<String, Object?> json) => ConsentOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) ConsentQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class ConsentFlushResult {
  const ConsentFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null && _ruleCodes.contains(lastErrorCode);
}

/// Consent repository: T1 registry, request-desk, policy and legal commands
/// queue offline under a stable operation id and replay on retry. The server
/// keeps consent, acknowledgements and legal templates append-only.
class ConsentRepository {
  ConsentRepository({required this.source, ConsentOutboxStore? outbox}) : outbox = outbox ?? MemoryConsentOutboxStore();

  final ConsentDataSource source;
  final ConsentOutboxStore outbox;

  Future<ConsentOverview> loadOverview() => source.loadOverview();

  ConsentOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return ConsentOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return ConsentOperationQueue();
  }

  void _save(ConsentOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(ConsentQueuedOperation item) {
    final queue = pending();
    queue.enqueue(item);
    _save(queue);
  }

  Future<ConsentFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <ConsentQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await source.execute(item.kind, item.payload);
        sent++;
      } on ConsentRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isTransient) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The consent change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = ConsentOperationQueue(items: remaining);
    _save(left);
    return ConsentFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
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
      throw const ConsentRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await source.execute(kind, payload);
      if (existing.isNotEmpty) {
        _save(ConsentOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on ConsentRepositoryException catch (error) {
      if (error.isOffline) {
        _enqueue(ConsentQueuedOperation(operationId: operationId, kind: kind, payloadHash: hash, payload: payload));
      } else if (existing.isNotEmpty) {
        // The server answered and refused this queued change; drop it so the
        // outbox does not retry a rule conflict forever.
        _save(ConsentOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      rethrow;
    }
  }

  Future<ConsentRecord> recordConsent({
    required String operationId,
    required String subjectType,
    required String subjectId,
    required String purpose,
    required String policyVersion,
    required String decision,
    String scope = '',
    String proof = '',
    String expiresAt = '',
    bool mediaIncluded = false,
  }) async {
    final body = await _run(operationId, 'consent_record', <String, Object?>{
      'operationId': operationId,
      'subjectType': subjectType.trim(),
      'subjectId': subjectId.trim(),
      'purpose': purpose.trim(),
      if (scope.trim().isNotEmpty) 'scope': scope.trim(),
      'policyVersion': policyVersion.trim(),
      'decision': decision.trim(),
      if (proof.trim().isNotEmpty) 'proof': proof.trim(),
      if (expiresAt.trim().isNotEmpty) 'expiresAt': expiresAt.trim(),
      'mediaIncluded': mediaIncluded,
    });
    return ConsentRecord.fromJson(body);
  }

  Future<ConsentMediaDeletion> completeMediaDeletion({required String operationId, required String deletionId}) async {
    final body = await _run(operationId, 'media_complete', <String, Object?>{
      'operationId': operationId,
      'deletionId': deletionId.trim(),
    });
    return ConsentMediaDeletion.fromJson(body);
  }

  Future<ConsentDataRequest> createRequest({
    required String operationId,
    required String requester,
    required String subjectType,
    required String subjectId,
    required String kind,
    required String details,
    String requesterContact = '',
    String dueAt = '',
  }) async {
    final body = await _run(operationId, 'dsr_create', <String, Object?>{
      'operationId': operationId,
      'requester': requester.trim(),
      if (requesterContact.trim().isNotEmpty) 'requesterContact': requesterContact.trim(),
      'subjectType': subjectType.trim(),
      'subjectId': subjectId.trim(),
      'kind': kind.trim(),
      'details': details.trim(),
      if (dueAt.trim().isNotEmpty) 'dueAt': dueAt.trim(),
    });
    return ConsentDataRequest.fromJson(body);
  }

  Future<ConsentDataRequest> addRequestEvent({
    required String operationId,
    required String requestId,
    required String action,
    String note = '',
    String exportName = '',
  }) async {
    final body = await _run(operationId, 'dsr_event', <String, Object?>{
      'operationId': operationId,
      'requestId': requestId.trim(),
      'action': action.trim(),
      if (note.trim().isNotEmpty) 'note': note.trim(),
      if (exportName.trim().isNotEmpty) 'exportName': exportName.trim(),
    });
    return ConsentDataRequest.fromJson(body);
  }

  Future<ConsentPolicyVersion> publishPolicy({
    required String operationId,
    required String policyKey,
    required String title,
    required String body,
    required bool requiresAck,
  }) async {
    final result = await _run(operationId, 'policy_publish', <String, Object?>{
      'operationId': operationId,
      'policyKey': policyKey.trim(),
      'title': title.trim(),
      'body': body.trim(),
      'requiresAck': requiresAck,
    });
    return ConsentPolicyVersion.fromJson(result);
  }

  Future<ConsentAcknowledgement> acknowledgePolicy({required String operationId, required String policyVersionId}) async {
    final result = await _run(operationId, 'policy_ack', <String, Object?>{
      'operationId': operationId,
      'policyVersionId': policyVersionId.trim(),
    });
    return ConsentAcknowledgement.fromJson(result);
  }

  Future<ConsentLegalTemplate> createLegalTemplate({
    required String operationId,
    required String kind,
    required String title,
    required String body,
    List<String> mergeFields = const <String>[],
  }) async {
    final result = await _run(operationId, 'legal_create', <String, Object?>{
      'operationId': operationId,
      'kind': kind.trim(),
      'title': title.trim(),
      'body': body.trim(),
      'mergeFields': [for (final field in mergeFields) field.trim()],
    });
    return ConsentLegalTemplate.fromJson(result);
  }

  Future<ConsentLegalTemplate> reviewLegalTemplate({
    required String operationId,
    required String templateId,
    required String decision,
    required String note,
  }) async {
    final result = await _run(operationId, 'legal_review', <String, Object?>{
      'operationId': operationId,
      'templateId': templateId.trim(),
      'decision': decision.trim(),
      'note': note.trim(),
    });
    return ConsentLegalTemplate.fromJson(result);
  }
}
