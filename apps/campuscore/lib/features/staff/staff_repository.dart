import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'staff_models.dart';

Map<String, Object?> _optional(String key, String value) =>
    value.trim().isEmpty ? const <String, Object?>{} : <String, Object?>{key: value.trim()};

class StaffRepositoryException implements Exception {
  const StaffRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict =>
      code == 'duplicate_employee' ||
      code == 'duplicate_attendance' ||
      code == 'leave_overlap' ||
      code == 'leave_decided' ||
      code == 'leave_balance' ||
      code == 'request_decided' ||
      code == 'operation_conflict';

  @override
  String toString() => message;
}

abstract interface class StaffDataSource {
  Future<StaffOverview> loadOverview();
  Future<StaffProfile> saveProfile(StaffProfileDraft draft);
  Future<StaffDocument> uploadDocument(String staffId, StaffDocumentDraft draft);
  Future<StaffAttendance> recordAttendance(StaffAttendanceDraft draft);
  Future<StaffLeave> createLeave(StaffLeaveDraft draft);
  Future<StaffLeave> decideLeave(String leaveId, StaffDecisionDraft draft);
  Future<StaffRequest> createRequest(StaffRequestDraft draft);
  Future<StaffRequest> decideRequest(String requestId, StaffDecisionDraft draft);
  Future<List<StaffContractAlert>> runContractAlerts(StaffAlertDraft draft);
}

class UnavailableStaffDataSource implements StaffDataSource {
  const UnavailableStaffDataSource();

  Never _unavailable() => throw const StaffRepositoryException(
        'unavailable',
        'Staff records are not connected. Check the server address and try again.',
      );

  @override
  Future<StaffOverview> loadOverview() async => _unavailable();
  @override
  Future<StaffProfile> saveProfile(StaffProfileDraft draft) async => _unavailable();
  @override
  Future<StaffDocument> uploadDocument(String staffId, StaffDocumentDraft draft) async => _unavailable();
  @override
  Future<StaffAttendance> recordAttendance(StaffAttendanceDraft draft) async => _unavailable();
  @override
  Future<StaffLeave> createLeave(StaffLeaveDraft draft) async => _unavailable();
  @override
  Future<StaffLeave> decideLeave(String leaveId, StaffDecisionDraft draft) async => _unavailable();
  @override
  Future<StaffRequest> createRequest(StaffRequestDraft draft) async => _unavailable();
  @override
  Future<StaffRequest> decideRequest(String requestId, StaffDecisionDraft draft) async => _unavailable();
  @override
  Future<List<StaffContractAlert>> runContractAlerts(StaffAlertDraft draft) async => _unavailable();
}

class HttpStaffDataSource implements StaffDataSource {
  HttpStaffDataSource({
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
  Future<StaffOverview> loadOverview() async {
    final body = await _send('GET', '/v1/staff?branchId=${Uri.encodeQueryComponent(branchId)}');
    return StaffOverview.fromJson(body);
  }

  @override
  Future<StaffProfile> saveProfile(StaffProfileDraft draft) async {
    final body = await _send('POST', '/v1/staff/profiles', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return StaffProfile.fromJson(body);
  }

  @override
  Future<StaffDocument> uploadDocument(String staffId, StaffDocumentDraft draft) async {
    final body = await _send('POST', '/v1/staff/profiles/${Uri.encodeComponent(staffId)}/documents',
        <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return StaffDocument.fromJson(body);
  }

  @override
  Future<StaffAttendance> recordAttendance(StaffAttendanceDraft draft) async {
    final body = await _send('POST', '/v1/staff/attendance', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return StaffAttendance.fromJson(body);
  }

  @override
  Future<StaffLeave> createLeave(StaffLeaveDraft draft) async {
    final body = await _send('POST', '/v1/staff/leaves', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return StaffLeave.fromJson(body);
  }

  @override
  Future<StaffLeave> decideLeave(String leaveId, StaffDecisionDraft draft) async {
    final body = await _send('POST', '/v1/staff/leaves/${Uri.encodeComponent(leaveId)}/decide',
        <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return StaffLeave.fromJson(body);
  }

  @override
  Future<StaffRequest> createRequest(StaffRequestDraft draft) async {
    final body = await _send('POST', '/v1/staff/requests', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return StaffRequest.fromJson(body);
  }

  @override
  Future<StaffRequest> decideRequest(String requestId, StaffDecisionDraft draft) async {
    final body = await _send('POST', '/v1/staff/requests/${Uri.encodeComponent(requestId)}/decide',
        <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return StaffRequest.fromJson(body);
  }

  @override
  Future<List<StaffContractAlert>> runContractAlerts(StaffAlertDraft draft) async {
    final decoded = await _sendDecoded('POST', '/v1/staff/alerts/contracts', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    if (decoded is! List) {
      throw const StaffRepositoryException('bad_response', 'The server sent no staff alert list.');
    }
    return <StaffContractAlert>[
      for (final item in decoded)
        if (item is Map) StaffContractAlert.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  Future<Map<String, Object?>> _send(String method, String path, [Map<String, Object?>? payload]) async {
    final decoded = await _sendDecoded(method, path, payload);
    if (decoded is! Map) {
      throw const StaffRepositoryException('bad_response', 'The server sent no staff record.');
    }
    return Map<String, Object?>.from(decoded);
  }

  Future<Object?> _sendDecoded(String method, String path, [Map<String, Object?>? payload]) async {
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
        throw StaffRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the staff request.' : detail,
        );
      }
      return decoded;
    } on StaffRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const StaffRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const StaffRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const StaffRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const StaffRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

class StaffProfileDraft {
  const StaffProfileDraft({
    required this.operationId,
    required this.employeeNumber,
    required this.legalName,
    this.staffId = '',
    this.department = '',
    this.designation = '',
    this.employmentStatus = 'active',
    this.contractEndDate = '',
    this.phone = '',
  });

  final String operationId;
  final String staffId;
  final String employeeNumber;
  final String legalName;
  final String department;
  final String designation;
  final String employmentStatus;
  final String contractEndDate;
  final String phone;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        if (staffId.trim().isNotEmpty) 'staffId': staffId.trim(),
        'employeeNumber': employeeNumber.trim(),
        'legalName': legalName.trim(),
        'department': department.trim(),
        'designation': designation.trim(),
        'employmentStatus': employmentStatus.trim(),
        ..._optional('contractEndDate', contractEndDate),
        ..._optional('phone', phone),
      };

  factory StaffProfileDraft.fromJson(Map<String, Object?> json) => StaffProfileDraft(
        operationId: '${json['operationId'] ?? ''}',
        staffId: '${json['staffId'] ?? ''}',
        employeeNumber: '${json['employeeNumber'] ?? ''}',
        legalName: '${json['legalName'] ?? ''}',
        department: '${json['department'] ?? ''}',
        designation: '${json['designation'] ?? ''}',
        employmentStatus: '${json['employmentStatus'] ?? 'active'}',
        contractEndDate: '${json['contractEndDate'] ?? ''}',
        phone: '${json['phone'] ?? ''}',
      );
}

class StaffDocumentDraft {
  const StaffDocumentDraft({
    required this.operationId,
    required this.kind,
    required this.label,
    required this.plaintext,
  });

  final String operationId;
  final String kind;
  final String label;
  final String plaintext;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'kind': kind.trim(),
        'label': label.trim(),
        'plaintext': plaintext,
      };

  factory StaffDocumentDraft.fromJson(Map<String, Object?> json) => StaffDocumentDraft(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        label: '${json['label'] ?? ''}',
        plaintext: '${json['plaintext'] ?? ''}',
      );
}

class StaffAttendanceDraft {
  const StaffAttendanceDraft({
    required this.operationId,
    required this.staffId,
    required this.date,
    this.method = 'manual',
    this.status = 'present',
    this.latitude = 0,
    this.longitude = 0,
  });

  final String operationId;
  final String staffId;
  final String date;
  final String method;
  final String status;
  final double latitude;
  final double longitude;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'staffId': staffId.trim(),
        'date': date.trim(),
        'method': method.trim(),
        'status': status.trim(),
        if (latitude != 0) 'latitude': latitude,
        if (longitude != 0) 'longitude': longitude,
      };

  factory StaffAttendanceDraft.fromJson(Map<String, Object?> json) => StaffAttendanceDraft(
        operationId: '${json['operationId'] ?? ''}',
        staffId: '${json['staffId'] ?? ''}',
        date: '${json['date'] ?? ''}',
        method: '${json['method'] ?? 'manual'}',
        status: '${json['status'] ?? 'present'}',
        latitude: json['latitude'] is num ? (json['latitude'] as num).toDouble() : 0,
        longitude: json['longitude'] is num ? (json['longitude'] as num).toDouble() : 0,
      );
}

class StaffLeaveDraft {
  const StaffLeaveDraft({
    required this.operationId,
    required this.staffId,
    required this.leaveType,
    required this.fromDate,
    required this.toDate,
    this.reason = '',
  });

  final String operationId;
  final String staffId;
  final String leaveType;
  final String fromDate;
  final String toDate;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'staffId': staffId.trim(),
        'leaveType': leaveType.trim(),
        'fromDate': fromDate.trim(),
        'toDate': toDate.trim(),
        'reason': reason.trim(),
      };

  factory StaffLeaveDraft.fromJson(Map<String, Object?> json) => StaffLeaveDraft(
        operationId: '${json['operationId'] ?? ''}',
        staffId: '${json['staffId'] ?? ''}',
        leaveType: '${json['leaveType'] ?? ''}',
        fromDate: '${json['fromDate'] ?? ''}',
        toDate: '${json['toDate'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

class StaffDecisionDraft {
  const StaffDecisionDraft({required this.operationId, required this.decision, this.reason = ''});

  final String operationId;
  final String decision;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'decision': decision.trim(),
        ..._optional('reason', reason),
      };

  factory StaffDecisionDraft.fromJson(Map<String, Object?> json) => StaffDecisionDraft(
        operationId: '${json['operationId'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

class StaffRequestDraft {
  const StaffRequestDraft({
    required this.operationId,
    required this.staffId,
    required this.kind,
    this.note = '',
  });

  final String operationId;
  final String staffId;
  final String kind;
  final String note;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'staffId': staffId.trim(),
        'kind': kind.trim(),
        ..._optional('note', note),
      };

  factory StaffRequestDraft.fromJson(Map<String, Object?> json) => StaffRequestDraft(
        operationId: '${json['operationId'] ?? ''}',
        staffId: '${json['staffId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        note: '${json['note'] ?? ''}',
      );
}

class StaffAlertDraft {
  const StaffAlertDraft({required this.operationId, this.asOfDate = ''});

  final String operationId;
  final String asOfDate;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        ..._optional('asOfDate', asOfDate),
      };

  factory StaffAlertDraft.fromJson(Map<String, Object?> json) => StaffAlertDraft(
        operationId: '${json['operationId'] ?? ''}',
        asOfDate: '${json['asOfDate'] ?? ''}',
      );
}

abstract interface class StaffOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryStaffOutboxStore implements StaffOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class StaffQueuedOperation {
  const StaffQueuedOperation({
    required this.operationId,
    required this.kind,
    required this.payloadHash,
    required this.payload,
  });

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'kind': kind,
        'payloadHash': payloadHash,
        'payload': payload,
      };

  factory StaffQueuedOperation.fromJson(Map<String, Object?> json) => StaffQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class StaffOperationQueue {
  StaffOperationQueue({List<StaffQueuedOperation>? items}) : items = items ?? <StaffQueuedOperation>[];

  final List<StaffQueuedOperation> items;

  int get pendingCount => items.length;

  void enqueue(StaffQueuedOperation item) {
    final index = items.indexWhere((existing) => existing.operationId == item.operationId);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'items': [for (final item in items) item.toJson()],
      };

  factory StaffOperationQueue.fromJson(Map<String, Object?> json) => StaffOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) StaffQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class StaffFlushResult {
  const StaffFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict =>
      lastErrorCode != null &&
      (lastErrorCode!.contains('conflict') ||
          lastErrorCode!.contains('duplicate') ||
          lastErrorCode!.contains('decided') ||
          lastErrorCode!.contains('balance') ||
          lastErrorCode!.contains('overlap'));
}

/// T1 offline repository: every write carries a stable operation id. A retry
/// replays the same id; a changed payload on the same id stops for review.
class StaffRepository {
  StaffRepository({required this.source, StaffOutboxStore? outbox})
      : outbox = outbox ?? MemoryStaffOutboxStore();

  final StaffDataSource source;
  final StaffOutboxStore outbox;

  Future<StaffOverview> loadOverview() => source.loadOverview();

  StaffOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return StaffOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return StaffOperationQueue();
  }

  void _save(StaffOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(String operationId, String kind, Map<String, Object?> payload, String payloadHash) {
    final queue = pending();
    queue.enqueue(StaffQueuedOperation(
      operationId: operationId,
      kind: kind,
      payloadHash: payloadHash,
      payload: payload,
    ));
    _save(queue);
  }

  Future<StaffFlushResult> queueOperation({
    required String operationId,
    required String kind,
    required Map<String, Object?> payload,
  }) async {
    if (kind == 'document_upload') {
      throw const StaffRepositoryException(
        'invalid_request',
        'Document uploads need a connection and cannot be queued offline.',
      );
    }
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    final hash = _hash(payload);
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const StaffRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    _enqueue(operationId, kind, payload, hash);
    return flush();
  }

  /// Sends queued changes in order. An offline failure keeps the item and the
  /// items after it for the next retry. A permanent server refusal (conflict,
  /// rule refusal or permission denial) is removed and reported, so it cannot
  /// block later changes, and later items still sync in the same pass.
  Future<StaffFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <StaffQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await _sendQueued(item);
        sent++;
      } on StaffRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isOffline) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The staff change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = StaffOperationQueue(items: remaining);
    _save(left);
    return StaffFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
  }

  Future<Object?> _sendQueued(StaffQueuedOperation item) async {
    final payload = item.payload;
    switch (item.kind) {
      case 'profile_save':
        return source.saveProfile(StaffProfileDraft.fromJson(payload));
      case 'attendance_record':
        return source.recordAttendance(StaffAttendanceDraft.fromJson(payload));
      case 'leave_create':
        return source.createLeave(StaffLeaveDraft.fromJson(payload));
      case 'leave_decide':
        return source.decideLeave('${payload['leaveId']}', StaffDecisionDraft.fromJson(payload));
      case 'request_create':
        return source.createRequest(StaffRequestDraft.fromJson(payload));
      case 'request_decide':
        return source.decideRequest('${payload['requestId']}', StaffDecisionDraft.fromJson(payload));
      case 'alert_run':
        return source.runContractAlerts(StaffAlertDraft.fromJson(payload));
      default:
        throw const StaffRepositoryException('bad_outbox', 'The queued staff change type is unknown.');
    }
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

  Future<T> _run<T>(
    String operationId,
    String kind,
    Map<String, Object?> payload,
    Future<T> Function() send, {
    bool queueOffline = true,
    String offlineMessage = 'This device cannot reach the server.',
  }) async {
    final hash = _hash(payload);
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const StaffRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await send();
      if (existing.isNotEmpty) {
        _save(StaffOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on StaffRepositoryException catch (error) {
      if (error.isOffline) {
        if (queueOffline) {
          _enqueue(operationId, kind, payload, hash);
        } else {
          throw StaffRepositoryException(error.code, offlineMessage);
        }
      }
      rethrow;
    }
  }

  Future<StaffProfile> saveProfile(StaffProfileDraft draft) => _run(
        draft.operationId, 'profile_save', draft.toJson(), () => source.saveProfile(draft));

  // Staff documents hold sensitive identity data, so their plaintext is never
  // written to the offline outbox. Uploads require a connection.
  Future<StaffDocument> uploadDocument(String staffId, StaffDocumentDraft draft) => _run(
        draft.operationId,
        'document_upload',
        <String, Object?>{'staffId': staffId, ...draft.toJson()},
        () => source.uploadDocument(staffId, draft),
        queueOffline: false,
        offlineMessage: 'Document upload needs a connection. Try again when online.',
      );

  Future<StaffAttendance> recordAttendance(StaffAttendanceDraft draft) => _run(
        draft.operationId, 'attendance_record', draft.toJson(), () => source.recordAttendance(draft));

  Future<StaffLeave> createLeave(StaffLeaveDraft draft) =>
      _run(draft.operationId, 'leave_create', draft.toJson(), () => source.createLeave(draft));

  Future<StaffLeave> decideLeave(String leaveId, StaffDecisionDraft draft) => _run(
        draft.operationId,
        'leave_decide',
        <String, Object?>{'leaveId': leaveId, ...draft.toJson()},
        () => source.decideLeave(leaveId, draft),
      );

  Future<StaffRequest> createRequest(StaffRequestDraft draft) =>
      _run(draft.operationId, 'request_create', draft.toJson(), () => source.createRequest(draft));

  Future<StaffRequest> decideRequest(String requestId, StaffDecisionDraft draft) => _run(
        draft.operationId,
        'request_decide',
        <String, Object?>{'requestId': requestId, ...draft.toJson()},
        () => source.decideRequest(requestId, draft),
      );

  Future<List<StaffContractAlert>> runContractAlerts(StaffAlertDraft draft) =>
      _run(draft.operationId, 'alert_run', draft.toJson(), () => source.runContractAlerts(draft));
}
