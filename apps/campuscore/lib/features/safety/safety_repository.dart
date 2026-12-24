import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'safety_models.dart';

class SafetyRepositoryException implements Exception {
  const SafetyRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isTransient =>
      isOffline || code == 'request_failed' || code == 'bad_response' || code == 'internal_error' || code == 'safety_not_configured';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'consent_required', 'mandatory_report_required', 'operation_conflict',
  'state_conflict', 'invalid_request', 'not_found',
};

abstract interface class SafetyDataSource {
  Future<SafetyOverview> loadOverview();

  /// Runs one safety command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload);
}

const Map<String, String> safetyCommandPaths = <String, String>{
  'incident_add': '/v1/safety/incidents',
  'incident_followup': '/v1/safety/incidents/{id}/followups',
  'protection_case': '/v1/safety/protection/cases',
  'protection_step': '/v1/safety/protection/cases/{id}/steps',
  'counselling_session': '/v1/safety/counselling/sessions',
  'health_consent': '/v1/safety/health/consent',
  'health_visit': '/v1/safety/health/visits',
  'health_medication': '/v1/safety/health/medications',
  'health_reminder': '/v1/safety/health/reminders',
  'health_card': '/v1/safety/health/cards',
  'health_outbreak': '/v1/safety/health/outbreaks',
};

class UnavailableSafetyDataSource implements SafetyDataSource {
  const UnavailableSafetyDataSource();

  Never _unavailable() => throw const SafetyRepositoryException(
        'unavailable',
        'Safety records are not connected. Check the server address and try again.',
      );

  @override
  Future<SafetyOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => _unavailable();
}

class HttpSafetyDataSource implements SafetyDataSource {
  HttpSafetyDataSource({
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
  Future<SafetyOverview> loadOverview() async {
    final body = await _send('GET', '/v1/safety?branchId=${Uri.encodeQueryComponent(branchId)}');
    return SafetyOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) {
    var path = safetyCommandPaths[kind];
    if (path == null) {
      throw SafetyRepositoryException('bad_outbox', 'The queued safety change type ($kind) is unknown.');
    }
    var body = <String, Object?>{'branchId': branchId, ...payload};
    switch (kind) {
      case 'incident_followup':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['incidentId'] ?? ''}'.trim()));
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'note': payload['note'] ?? '',
          if ('${payload['status'] ?? ''}'.trim().isNotEmpty) 'status': '${payload['status']}'.trim(),
          'parentNotice': payload['parentNotice'] == true,
        };
      case 'protection_step':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['caseId'] ?? ''}'.trim()));
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'kind': payload['kind'] ?? '',
          if ('${payload['note'] ?? ''}'.trim().isNotEmpty) 'note': '${payload['note']}'.trim(),
          if ('${payload['title'] ?? ''}'.trim().isNotEmpty) 'title': '${payload['title']}'.trim(),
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
        throw SafetyRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the safety request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const SafetyRepositoryException('bad_response', 'The server sent no safety record.');
      }
      return Map<String, Object?>.from(decoded);
    } on SafetyRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const SafetyRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const SafetyRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const SafetyRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const SafetyRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

abstract interface class SafetyOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemorySafetyOutboxStore implements SafetyOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class SafetyQueuedOperation {
  const SafetyQueuedOperation({required this.operationId, required this.kind, required this.payloadHash, required this.payload});

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{'operationId': operationId, 'kind': kind, 'payloadHash': payloadHash, 'payload': payload};

  factory SafetyQueuedOperation.fromJson(Map<String, Object?> json) => SafetyQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class SafetyOperationQueue {
  SafetyOperationQueue({List<SafetyQueuedOperation>? items}) : items = items ?? <SafetyQueuedOperation>[];

  final List<SafetyQueuedOperation> items;
  int get pendingCount => items.length;

  void enqueue(SafetyQueuedOperation item) {
    final index = items.indexWhere((existing) => existing.operationId == item.operationId);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{'items': [for (final item in items) item.toJson()]};

  factory SafetyOperationQueue.fromJson(Map<String, Object?> json) => SafetyOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) SafetyQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class SafetyFlushResult {
  const SafetyFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null && _ruleCodes.contains(lastErrorCode);
}

/// Safety repository: T1 restricted records queue offline under a stable
/// operation id and replay on retry. Records stay append-only on the server.
class SafetyRepository {
  SafetyRepository({required this.source, SafetyOutboxStore? outbox}) : outbox = outbox ?? MemorySafetyOutboxStore();

  final SafetyDataSource source;
  final SafetyOutboxStore outbox;

  Future<SafetyOverview> loadOverview() => source.loadOverview();

  SafetyOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return SafetyOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return SafetyOperationQueue();
  }

  void _save(SafetyOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(SafetyQueuedOperation item) {
    final queue = pending();
    queue.enqueue(item);
    _save(queue);
  }

  Future<SafetyFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <SafetyQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await source.execute(item.kind, item.payload);
        sent++;
      } on SafetyRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isTransient) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The safety change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = SafetyOperationQueue(items: remaining);
    _save(left);
    return SafetyFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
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
      throw const SafetyRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await source.execute(kind, payload);
      if (existing.isNotEmpty) {
        _save(SafetyOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on SafetyRepositoryException catch (error) {
      if (error.isOffline) {
        _enqueue(SafetyQueuedOperation(operationId: operationId, kind: kind, payloadHash: hash, payload: payload));
      } else if (existing.isNotEmpty) {
        // The server answered and refused this queued change; drop it so the
        // outbox does not retry a rule conflict forever.
        _save(SafetyOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      rethrow;
    }
  }

  Future<SafetyIncident> recordIncident({
    required String operationId,
    required String title,
    required String description,
    required String kind,
    required String severity,
    String studentId = '',
    String location = '',
  }) async {
    final body = await _run(operationId, 'incident_add', <String, Object?>{
      'operationId': operationId,
      'kind': kind.trim(),
      'severity': severity.trim(),
      'title': title.trim(),
      'description': description.trim(),
      if (studentId.trim().isNotEmpty) 'studentId': studentId.trim(),
      if (location.trim().isNotEmpty) 'location': location.trim(),
    });
    return SafetyIncident.fromJson(body);
  }

  Future<SafetyIncident> addIncidentFollowUp({
    required String incidentId,
    required String operationId,
    required String note,
    String status = '',
    bool parentNotice = false,
  }) async {
    final body = await _run(operationId, 'incident_followup', <String, Object?>{
      'operationId': operationId,
      'incidentId': incidentId.trim(),
      'note': note.trim(),
      if (status.trim().isNotEmpty) 'status': status.trim(),
      'parentNotice': parentNotice,
    });
    return SafetyIncident.fromJson(body);
  }

  Future<SafetyProtectionCase> openProtectionCase({
    required String operationId,
    required String studentId,
    required String concern,
    required String severity,
    required String safeguardingLead,
  }) async {
    final body = await _run(operationId, 'protection_case', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'concern': concern.trim(),
      'severity': severity.trim(),
      'safeguardingLead': safeguardingLead.trim(),
    });
    return SafetyProtectionCase.fromJson(body);
  }

  Future<SafetyProtectionCase> addProtectionStep({
    required String caseId,
    required String operationId,
    required String kind,
    String note = '',
    String title = '',
  }) async {
    final body = await _run(operationId, 'protection_step', <String, Object?>{
      'operationId': operationId,
      'caseId': caseId.trim(),
      'kind': kind.trim(),
      if (note.trim().isNotEmpty) 'note': note.trim(),
      if (title.trim().isNotEmpty) 'title': title.trim(),
    });
    return SafetyProtectionCase.fromJson(body);
  }

  Future<SafetyCounsellingSession> recordCounsellingSession({
    required String operationId,
    required String studentId,
    required String sessionAt,
    required String notes,
    required String riskLevel,
    String referral = '',
  }) async {
    final body = await _run(operationId, 'counselling_session', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'sessionAt': sessionAt.trim(),
      'notes': notes.trim(),
      'riskLevel': riskLevel.trim(),
      if (referral.trim().isNotEmpty) 'referral': referral.trim(),
    });
    return SafetyCounsellingSession.fromJson(body);
  }

  Future<SafetyConsentEvent> recordHealthConsent({
    required String operationId,
    required String studentId,
    required String guardianId,
    required bool granted,
    String note = '',
  }) async {
    final body = await _run(operationId, 'health_consent', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'guardianId': guardianId.trim(),
      'granted': granted,
      if (note.trim().isNotEmpty) 'note': note.trim(),
    });
    return SafetyConsentEvent.fromJson(body);
  }

  Future<SafetyHealthVisit> recordHealthVisit({
    required String operationId,
    required String studentId,
    required String complaint,
    required String care,
    bool guardianNotified = false,
  }) async {
    final body = await _run(operationId, 'health_visit', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'complaint': complaint.trim(),
      'care': care.trim(),
      'guardianNotified': guardianNotified,
    });
    return SafetyHealthVisit.fromJson(body);
  }

  Future<SafetyMedicationLog> recordMedication({
    required String operationId,
    required String studentId,
    required String medicine,
    required String dose,
    bool guardianNotified = false,
  }) async {
    final body = await _run(operationId, 'health_medication', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'medicine': medicine.trim(),
      'dose': dose.trim(),
      'guardianNotified': guardianNotified,
    });
    return SafetyMedicationLog.fromJson(body);
  }

  Future<SafetyHealthReminder> addHealthReminder({
    required String operationId,
    required String studentId,
    required String kind,
    required String label,
    required String dueAt,
  }) async {
    final body = await _run(operationId, 'health_reminder', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'kind': kind.trim(),
      'label': label.trim(),
      'dueAt': dueAt.trim(),
    });
    return SafetyHealthReminder.fromJson(body);
  }

  Future<SafetyEmergencyCard> recordEmergencyCard({
    required String operationId,
    required String studentId,
    required String bloodGroup,
    required String emergencyContact,
    String allergies = '',
  }) async {
    final body = await _run(operationId, 'health_card', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'bloodGroup': bloodGroup.trim(),
      if (allergies.trim().isNotEmpty) 'allergies': allergies.trim(),
      'emergencyContact': emergencyContact.trim(),
    });
    return SafetyEmergencyCard.fromJson(body);
  }

  Future<SafetyOutbreakFlag> flagOutbreak({
    required String operationId,
    required String condition,
    required int cases,
    String note = '',
  }) async {
    final body = await _run(operationId, 'health_outbreak', <String, Object?>{
      'operationId': operationId,
      'condition': condition.trim(),
      'cases': cases,
      if (note.trim().isNotEmpty) 'note': note.trim(),
    });
    return SafetyOutbreakFlag.fromJson(body);
  }
}
