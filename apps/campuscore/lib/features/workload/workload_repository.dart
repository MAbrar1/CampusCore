import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'workload_models.dart';

Map<String, Object?> _optional(String key, String value) =>
    value.trim().isEmpty ? const <String, Object?>{} : <String, Object?>{key: value.trim()};

class WorkloadRepositoryException implements Exception {
  const WorkloadRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict =>
      code == 'slot_conflict' ||
      code == 'substitution_exists' ||
      code == 'no_substitute' ||
      code == 'substitution_decided' ||
      code == 'duty_conflict' ||
      code == 'swap_same_staff' ||
      code == 'swap_exists' ||
      code == 'swap_decided' ||
      code == 'duty_changed' ||
      code == 'operation_conflict';

  @override
  String toString() => message;
}

abstract interface class WorkloadDataSource {
  Future<WorkloadOverview> loadOverview();
  Future<WorkloadSlot> addSlot(WorkloadSlotDraft draft);
  Future<WorkloadSubstitution> createSubstitution(WorkloadSubstitutionDraft draft);
  Future<WorkloadSubstitution> decideSubstitution(String id, WorkloadDecisionDraft draft);
  Future<WorkloadDuty> addDuty(WorkloadDutyDraft draft);
  Future<WorkloadSwap> requestSwap(WorkloadSwapDraft draft);
  Future<WorkloadSwap> decideSwap(String id, WorkloadDecisionDraft draft);
}

class UnavailableWorkloadDataSource implements WorkloadDataSource {
  const UnavailableWorkloadDataSource();

  Never _unavailable() => throw const WorkloadRepositoryException(
        'unavailable',
        'Workload records are not connected. Check the server address and try again.',
      );

  @override
  Future<WorkloadOverview> loadOverview() async => _unavailable();
  @override
  Future<WorkloadSlot> addSlot(WorkloadSlotDraft draft) async => _unavailable();
  @override
  Future<WorkloadSubstitution> createSubstitution(WorkloadSubstitutionDraft draft) async => _unavailable();
  @override
  Future<WorkloadSubstitution> decideSubstitution(String id, WorkloadDecisionDraft draft) async => _unavailable();
  @override
  Future<WorkloadDuty> addDuty(WorkloadDutyDraft draft) async => _unavailable();
  @override
  Future<WorkloadSwap> requestSwap(WorkloadSwapDraft draft) async => _unavailable();
  @override
  Future<WorkloadSwap> decideSwap(String id, WorkloadDecisionDraft draft) async => _unavailable();
}

class HttpWorkloadDataSource implements WorkloadDataSource {
  HttpWorkloadDataSource({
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
  Future<WorkloadOverview> loadOverview() async {
    final body = await _send('GET', '/v1/workload?branchId=${Uri.encodeQueryComponent(branchId)}');
    return WorkloadOverview.fromJson(body);
  }

  @override
  Future<WorkloadSlot> addSlot(WorkloadSlotDraft draft) async {
    final body = await _send('POST', '/v1/workload/slots', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return WorkloadSlot.fromJson(body);
  }

  @override
  Future<WorkloadSubstitution> createSubstitution(WorkloadSubstitutionDraft draft) async {
    final body = await _send('POST', '/v1/workload/substitutions', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return WorkloadSubstitution.fromJson(body);
  }

  @override
  Future<WorkloadSubstitution> decideSubstitution(String id, WorkloadDecisionDraft draft) async {
    final body = await _send('POST', '/v1/workload/substitutions/${Uri.encodeComponent(id)}/decide',
        <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return WorkloadSubstitution.fromJson(body);
  }

  @override
  Future<WorkloadDuty> addDuty(WorkloadDutyDraft draft) async {
    final body = await _send('POST', '/v1/workload/duties', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return WorkloadDuty.fromJson(body);
  }

  @override
  Future<WorkloadSwap> requestSwap(WorkloadSwapDraft draft) async {
    final body = await _send('POST', '/v1/workload/swaps', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return WorkloadSwap.fromJson(body);
  }

  @override
  Future<WorkloadSwap> decideSwap(String id, WorkloadDecisionDraft draft) async {
    final body = await _send('POST', '/v1/workload/swaps/${Uri.encodeComponent(id)}/decide',
        <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return WorkloadSwap.fromJson(body);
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
        throw WorkloadRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the workload request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const WorkloadRepositoryException('bad_response', 'The server sent no workload record.');
      }
      return Map<String, Object?>.from(decoded);
    } on WorkloadRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const WorkloadRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const WorkloadRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const WorkloadRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const WorkloadRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

class WorkloadSlotDraft {
  const WorkloadSlotDraft({
    required this.operationId,
    required this.staffId,
    required this.subject,
    required this.day,
    required this.period,
  });

  final String operationId;
  final String staffId;
  final String subject;
  final String day;
  final int period;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'staffId': staffId.trim(),
        'subject': subject.trim(),
        'day': day.trim(),
        'period': period,
      };

  factory WorkloadSlotDraft.fromJson(Map<String, Object?> json) => WorkloadSlotDraft(
        operationId: '${json['operationId'] ?? ''}',
        staffId: '${json['staffId'] ?? ''}',
        subject: '${json['subject'] ?? ''}',
        day: '${json['day'] ?? ''}',
        period: json['period'] is num ? (json['period'] as num).toInt() : int.tryParse('${json['period']}') ?? 0,
      );
}

class WorkloadSubstitutionDraft {
  const WorkloadSubstitutionDraft({
    required this.operationId,
    required this.absentStaffId,
    required this.date,
    required this.day,
    required this.period,
    required this.subject,
    this.reason = '',
  });

  final String operationId;
  final String absentStaffId;
  final String date;
  final String day;
  final int period;
  final String subject;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'absentStaffId': absentStaffId.trim(),
        'date': date.trim(),
        'day': day.trim(),
        'period': period,
        'subject': subject.trim(),
        ..._optional('reason', reason),
      };

  factory WorkloadSubstitutionDraft.fromJson(Map<String, Object?> json) => WorkloadSubstitutionDraft(
        operationId: '${json['operationId'] ?? ''}',
        absentStaffId: '${json['absentStaffId'] ?? ''}',
        date: '${json['date'] ?? ''}',
        day: '${json['day'] ?? ''}',
        period: json['period'] is num ? (json['period'] as num).toInt() : int.tryParse('${json['period']}') ?? 0,
        subject: '${json['subject'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

class WorkloadDecisionDraft {
  const WorkloadDecisionDraft({required this.operationId, required this.decision, this.reason = ''});

  final String operationId;
  final String decision;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'decision': decision.trim(),
        ..._optional('reason', reason),
      };

  factory WorkloadDecisionDraft.fromJson(Map<String, Object?> json) => WorkloadDecisionDraft(
        operationId: '${json['operationId'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

class WorkloadDutyDraft {
  const WorkloadDutyDraft({
    required this.operationId,
    required this.staffId,
    required this.kind,
    required this.date,
    this.note = '',
  });

  final String operationId;
  final String staffId;
  final String kind;
  final String date;
  final String note;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'staffId': staffId.trim(),
        'kind': kind.trim(),
        'date': date.trim(),
        ..._optional('note', note),
      };

  factory WorkloadDutyDraft.fromJson(Map<String, Object?> json) => WorkloadDutyDraft(
        operationId: '${json['operationId'] ?? ''}',
        staffId: '${json['staffId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        date: '${json['date'] ?? ''}',
        note: '${json['note'] ?? ''}',
      );
}

class WorkloadSwapDraft {
  const WorkloadSwapDraft({
    required this.operationId,
    required this.dutyId,
    required this.toStaffId,
    this.reason = '',
  });

  final String operationId;
  final String dutyId;
  final String toStaffId;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'dutyId': dutyId.trim(),
        'toStaffId': toStaffId.trim(),
        ..._optional('reason', reason),
      };

  factory WorkloadSwapDraft.fromJson(Map<String, Object?> json) => WorkloadSwapDraft(
        operationId: '${json['operationId'] ?? ''}',
        dutyId: '${json['dutyId'] ?? ''}',
        toStaffId: '${json['toStaffId'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

abstract interface class WorkloadOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryWorkloadOutboxStore implements WorkloadOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class WorkloadQueuedOperation {
  const WorkloadQueuedOperation({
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

  factory WorkloadQueuedOperation.fromJson(Map<String, Object?> json) => WorkloadQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class WorkloadOperationQueue {
  WorkloadOperationQueue({List<WorkloadQueuedOperation>? items}) : items = items ?? <WorkloadQueuedOperation>[];

  final List<WorkloadQueuedOperation> items;

  int get pendingCount => items.length;

  void enqueue(WorkloadQueuedOperation item) {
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

  factory WorkloadOperationQueue.fromJson(Map<String, Object?> json) => WorkloadOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) WorkloadQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class WorkloadFlushResult {
  const WorkloadFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null && lastErrorCode != 'offline' && (lastErrorCode!.contains('conflict') ||
      lastErrorCode!.contains('exists') ||
      lastErrorCode!.contains('substitute') ||
      lastErrorCode!.contains('decided') ||
      lastErrorCode!.contains('same_staff') ||
      lastErrorCode!.contains('changed'));
}

/// T1 offline repository: every write carries a stable operation id. A retry
/// replays the same id; a changed payload on the same id stops for review.
class WorkloadRepository {
  WorkloadRepository({required this.source, WorkloadOutboxStore? outbox})
      : outbox = outbox ?? MemoryWorkloadOutboxStore();

  final WorkloadDataSource source;
  final WorkloadOutboxStore outbox;

  Future<WorkloadOverview> loadOverview() => source.loadOverview();

  WorkloadOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return WorkloadOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return WorkloadOperationQueue();
  }

  void _save(WorkloadOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(String operationId, String kind, Map<String, Object?> payload, String payloadHash) {
    final queue = pending();
    queue.enqueue(WorkloadQueuedOperation(
      operationId: operationId,
      kind: kind,
      payloadHash: payloadHash,
      payload: payload,
    ));
    _save(queue);
  }

  Future<WorkloadFlushResult> queueOperation({
    required String operationId,
    required String kind,
    required Map<String, Object?> payload,
  }) async {
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    final hash = _hash(payload);
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const WorkloadRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    _enqueue(operationId, kind, payload, hash);
    return flush();
  }

  /// Sends queued changes in order. An offline failure keeps the item and the
  /// items after it for the next retry. A permanent refusal is removed and
  /// reported, so it cannot block later changes.
  Future<WorkloadFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <WorkloadQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await _sendQueued(item);
        sent++;
      } on WorkloadRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isOffline) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The workload change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = WorkloadOperationQueue(items: remaining);
    _save(left);
    return WorkloadFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
  }

  Future<Object?> _sendQueued(WorkloadQueuedOperation item) async {
    final payload = item.payload;
    switch (item.kind) {
      case 'slot_add':
        return source.addSlot(WorkloadSlotDraft.fromJson(payload));
      case 'substitution_request':
        return source.createSubstitution(WorkloadSubstitutionDraft.fromJson(payload));
      case 'substitution_decide':
        return source.decideSubstitution('${payload['id']}', WorkloadDecisionDraft.fromJson(payload));
      case 'duty_add':
        return source.addDuty(WorkloadDutyDraft.fromJson(payload));
      case 'swap_request':
        return source.requestSwap(WorkloadSwapDraft.fromJson(payload));
      case 'swap_decide':
        return source.decideSwap('${payload['id']}', WorkloadDecisionDraft.fromJson(payload));
      default:
        throw const WorkloadRepositoryException('bad_outbox', 'The queued workload change type is unknown.');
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
    Future<T> Function() send,
  ) async {
    final hash = _hash(payload);
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const WorkloadRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await send();
      if (existing.isNotEmpty) {
        _save(WorkloadOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on WorkloadRepositoryException catch (error) {
      if (error.isOffline) {
        _enqueue(operationId, kind, payload, hash);
      }
      rethrow;
    }
  }

  Future<WorkloadSlot> addSlot(WorkloadSlotDraft draft) =>
      _run(draft.operationId, 'slot_add', draft.toJson(), () => source.addSlot(draft));

  Future<WorkloadSubstitution> createSubstitution(WorkloadSubstitutionDraft draft) =>
      _run(draft.operationId, 'substitution_request', draft.toJson(), () => source.createSubstitution(draft));

  Future<WorkloadSubstitution> decideSubstitution(String id, WorkloadDecisionDraft draft) => _run(
        draft.operationId,
        'substitution_decide',
        <String, Object?>{'id': id, ...draft.toJson()},
        () => source.decideSubstitution(id, draft),
      );

  Future<WorkloadDuty> addDuty(WorkloadDutyDraft draft) =>
      _run(draft.operationId, 'duty_add', draft.toJson(), () => source.addDuty(draft));

  Future<WorkloadSwap> requestSwap(WorkloadSwapDraft draft) =>
      _run(draft.operationId, 'swap_request', draft.toJson(), () => source.requestSwap(draft));

  Future<WorkloadSwap> decideSwap(String id, WorkloadDecisionDraft draft) => _run(
        draft.operationId,
        'swap_decide',
        <String, Object?>{'id': id, ...draft.toJson()},
        () => source.decideSwap(id, draft),
      );
}
