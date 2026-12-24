import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'quran_models.dart';

class QuranRepositoryException implements Exception {
  const QuranRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict =>
      code == 'duplicate_log' ||
      code == 'assignment_missing' ||
      code == 'same_qari' ||
      code == 'revision_exists' ||
      code == 'revision_mastered' ||
      code == 'operation_conflict';

  @override
  String toString() => message;
}

/// Server side of FAM-06 Quran and Hifz progress.
abstract interface class QuranDataSource {
  Future<QuranOverview> loadOverview();
  Future<QuranLog> recordLog(QuranLogDraft draft);
  Future<QuranOverview> assignQari(QuranAssignDraft draft);
  Future<RevisionItem> saveRevision(QuranRevisionDraft draft);
  Future<RevisionItem> reviewRevision(String revisionId, QuranReviewDraft draft);
  Future<ParentPolicy> saveParentPolicy(ParentPolicy policy, {required String operationId});
  Future<StudentProgress> loadProgress(String studentId);
}

class UnavailableQuranDataSource implements QuranDataSource {
  const UnavailableQuranDataSource();

  Never _unavailable() => throw const QuranRepositoryException(
        'unavailable',
        'Quran and Hifz progress are not connected. Check the server address and try again.',
      );

  @override
  Future<QuranOverview> loadOverview() async => _unavailable();
  @override
  Future<QuranLog> recordLog(QuranLogDraft draft) async => _unavailable();
  @override
  Future<QuranOverview> assignQari(QuranAssignDraft draft) async => _unavailable();
  @override
  Future<RevisionItem> saveRevision(QuranRevisionDraft draft) async => _unavailable();
  @override
  Future<RevisionItem> reviewRevision(String revisionId, QuranReviewDraft draft) async => _unavailable();
  @override
  Future<ParentPolicy> saveParentPolicy(ParentPolicy policy, {required String operationId}) async => _unavailable();
  @override
  Future<StudentProgress> loadProgress(String studentId) async => _unavailable();
}

class HttpQuranDataSource implements QuranDataSource {
  HttpQuranDataSource({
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

  String get _branchQuery => 'branchId=${Uri.encodeQueryComponent(branchId)}';

  @override
  Future<QuranOverview> loadOverview() async {
    final body = await _sendMap('GET', '/v1/quran?$_branchQuery');
    return QuranOverview.fromJson(body);
  }

  @override
  Future<QuranLog> recordLog(QuranLogDraft draft) async {
    final body = await _sendMap('POST', '/v1/quran/logs', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return QuranLog.fromJson(body);
  }

  @override
  Future<QuranOverview> assignQari(QuranAssignDraft draft) async {
    final body = await _sendMap('POST', '/v1/quran/assignments', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    final workloads = <QariLoad>[
      for (final item in (body['workloads'] as List? ?? const <Object?>[]))
        if (item is Map) QariLoad.fromJson(Map<String, Object?>.from(item)),
    ];
    final overview = await loadOverview();
    return QuranOverview(
      logs: overview.logs,
      assignments: overview.assignments,
      workloads: workloads,
      revisions: overview.revisions,
      parentPolicy: overview.parentPolicy,
    );
  }

  @override
  Future<RevisionItem> saveRevision(QuranRevisionDraft draft) async {
    final body = await _sendMap('POST', '/v1/quran/revisions', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return RevisionItem.fromJson(body);
  }

  @override
  Future<RevisionItem> reviewRevision(String revisionId, QuranReviewDraft draft) async {
    final body = await _sendMap('POST', '/v1/quran/revisions/${Uri.encodeComponent(revisionId)}/review', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return RevisionItem.fromJson(body);
  }

  @override
  Future<ParentPolicy> saveParentPolicy(ParentPolicy policy, {required String operationId}) async {
    final body = await _sendMap('PUT', '/v1/quran/parent-policy', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      ...policy.toJson(),
    });
    return ParentPolicy.fromJson(body);
  }

  @override
  Future<StudentProgress> loadProgress(String studentId) async {
    final body = await _sendMap('GET', '/v1/quran/students/${Uri.encodeComponent(studentId)}/progress?$_branchQuery');
    return StudentProgress.fromJson(body);
  }

  Future<Map<String, Object?>> _sendMap(String method, String path, [Map<String, Object?>? body]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw QuranRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed')
              : code,
          detail.isEmpty ? 'The server refused the Quran request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const QuranRepositoryException('bad_response', 'The server sent no Quran record.');
      }
      return Map<String, Object?>.from(decoded);
    } on QuranRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const QuranRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const QuranRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const QuranRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const QuranRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

class QuranLogDraft {
  const QuranLogDraft({
    required this.operationId,
    required this.studentId,
    required this.track,
    required this.kind,
    required this.portion,
    this.para = 0,
    this.ruku = 0,
    this.arabicText = '',
    this.tajweedRemark = '',
    this.qariId = '',
    this.entryDate = '',
  });

  final String operationId;
  final String studentId;
  final String track;
  final String kind;
  final String portion;
  final int para;
  final int ruku;
  final String arabicText;
  final String tajweedRemark;
  final String qariId;
  final String entryDate;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'studentId': studentId,
        'track': track,
        'kind': kind,
        'portion': portion,
        'para': para,
        'ruku': ruku,
        'arabicText': arabicText,
        if (tajweedRemark.trim().isNotEmpty) 'tajweedRemark': tajweedRemark,
        if (qariId.trim().isNotEmpty) 'qariId': qariId,
        if (entryDate.trim().isNotEmpty) 'entryDate': entryDate,
      };

  factory QuranLogDraft.fromJson(Map<String, Object?> json) => QuranLogDraft(
        operationId: '${json['operationId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        track: '${json['track'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        portion: '${json['portion'] ?? ''}',
        para: json['para'] is num ? (json['para'] as num).toInt() : int.tryParse('${json['para']}') ?? 0,
        ruku: json['ruku'] is num ? (json['ruku'] as num).toInt() : int.tryParse('${json['ruku']}') ?? 0,
        arabicText: '${json['arabicText'] ?? ''}',
        tajweedRemark: '${json['tajweedRemark'] ?? ''}',
        qariId: '${json['qariId'] ?? ''}',
        entryDate: '${json['entryDate'] ?? ''}',
      );
}

class QuranAssignDraft {
  const QuranAssignDraft({
    required this.operationId,
    required this.studentId,
    this.qariId = '',
    this.track = 'hifz',
    this.reason = '',
  });

  final String operationId;
  final String studentId;
  final String qariId;
  final String track;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'studentId': studentId,
        if (qariId.trim().isNotEmpty) 'qariId': qariId,
        'track': track,
        if (reason.trim().isNotEmpty) 'reason': reason,
      };

  factory QuranAssignDraft.fromJson(Map<String, Object?> json) => QuranAssignDraft(
        operationId: '${json['operationId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        qariId: '${json['qariId'] ?? ''}',
        track: '${json['track'] ?? 'hifz'}',
        reason: '${json['reason'] ?? ''}',
      );
}

class QuranRevisionDraft {
  const QuranRevisionDraft({
    required this.operationId,
    required this.studentId,
    required this.portion,
    this.arabicText = '',
    this.startDate = '',
    this.cycleDays = 4,
  });

  final String operationId;
  final String studentId;
  final String portion;
  final String arabicText;
  final String startDate;
  final int cycleDays;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'studentId': studentId,
        'portion': portion,
        if (arabicText.trim().isNotEmpty) 'arabicText': arabicText,
        if (startDate.trim().isNotEmpty) 'startDate': startDate,
        'cycleDays': cycleDays,
      };

  factory QuranRevisionDraft.fromJson(Map<String, Object?> json) => QuranRevisionDraft(
        operationId: '${json['operationId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        portion: '${json['portion'] ?? ''}',
        arabicText: '${json['arabicText'] ?? ''}',
        startDate: '${json['startDate'] ?? ''}',
        cycleDays: json['cycleDays'] is num ? (json['cycleDays'] as num).toInt() : 4,
      );
}

class QuranReviewDraft {
  const QuranReviewDraft({required this.operationId, required this.result, this.reason = ''});

  final String operationId;
  final String result;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'result': result,
        if (reason.trim().isNotEmpty) 'reason': reason,
      };

  factory QuranReviewDraft.fromJson(Map<String, Object?> json) => QuranReviewDraft(
        operationId: '${json['operationId'] ?? ''}',
        result: '${json['result'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

abstract interface class QuranOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryQuranOutboxStore implements QuranOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class QuranQueuedOperation {
  const QuranQueuedOperation({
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

  factory QuranQueuedOperation.fromJson(Map<String, Object?> json) => QuranQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class QuranOperationQueue {
  QuranOperationQueue({List<QuranQueuedOperation>? items}) : items = items ?? <QuranQueuedOperation>[];

  final List<QuranQueuedOperation> items;

  int get pendingCount => items.length;

  void enqueue(QuranQueuedOperation item) {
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

  factory QuranOperationQueue.fromJson(Map<String, Object?> json) => QuranOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) QuranQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class QuranFlushResult {
  const QuranFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict =>
      lastErrorCode != null &&
      (lastErrorCode!.contains('conflict') ||
          lastErrorCode!.contains('duplicate') ||
          lastErrorCode!.contains('exists') ||
          lastErrorCode!.contains('mastered') ||
          lastErrorCode!.contains('assignment'));
}

/// T1 offline repository: every write carries a stable operation id from the
/// outbox. A retry replays the same id; a changed payload on the same id stops
/// for review instead of overwriting.
class QuranRepository {
  QuranRepository({required this.source, QuranOutboxStore? outbox})
      : outbox = outbox ?? MemoryQuranOutboxStore();

  final QuranDataSource source;
  final QuranOutboxStore outbox;

  Future<QuranOverview> loadOverview() => source.loadOverview();
  Future<StudentProgress> loadProgress(String studentId) => source.loadProgress(studentId);

  QuranOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) {
      return QuranOperationQueue.fromJson(Map<String, Object?>.from(queue));
    }
    return QuranOperationQueue();
  }

  void _save(QuranOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(String operationId, String kind, Map<String, Object?> payload, String payloadHash) {
    final queue = pending();
    queue.enqueue(QuranQueuedOperation(
      operationId: operationId,
      kind: kind,
      payloadHash: payloadHash,
      payload: payload,
    ));
    _save(queue);
  }

  Future<QuranFlushResult> _flush() async {
    final queue = pending();
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <QuranQueuedOperation>[];
    var stopped = false;
    for (final item in queue.items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await _sendQueued(item);
        sent++;
      } on QuranRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        remaining.add(item);
        stopped = true;
      } catch (_) {
        firstError ??= 'The Quran change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = QuranOperationQueue(items: remaining);
    _save(left);
    return QuranFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
  }

  Future<Object?> _sendQueued(QuranQueuedOperation item) async {
    final payload = item.payload;
    switch (item.kind) {
      case 'log_record':
        return source.recordLog(QuranLogDraft.fromJson(payload));
      case 'qari_assign':
        return source.assignQari(QuranAssignDraft.fromJson(payload));
      case 'revision_save':
        return source.saveRevision(QuranRevisionDraft.fromJson(payload));
      case 'revision_review':
        return source.reviewRevision('${payload['revisionId']}', QuranReviewDraft.fromJson(payload));
      case 'parent_policy':
        return source.saveParentPolicy(ParentPolicy.fromJson(payload), operationId: item.operationId);
      default:
        throw const QuranRepositoryException('bad_outbox', 'The queued Quran change type is unknown.');
    }
  }

  Future<QuranFlushResult> queueOperation({
    required String operationId,
    required String kind,
    required Map<String, Object?> payload,
  }) async {
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    final hash = _hash(payload);
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const QuranRepositoryException('operation_conflict', 'This operation id was used for a different change. Review it before retrying.');
    }
    _enqueue(operationId, kind, payload, hash);
    return _flush();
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

  Future<T> _run<T>(String operationId, String kind, Map<String, Object?> payload, Future<T> Function() send) async {
    final hash = _hash(payload);
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const QuranRepositoryException('operation_conflict', 'This operation id was used for a different change. Review it before retrying.');
    }
    try {
      final result = await send();
      if (existing.isNotEmpty) {
        _save(QuranOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on QuranRepositoryException catch (error) {
      if (error.isOffline) _enqueue(operationId, kind, payload, hash);
      rethrow;
    }
  }

  Future<QuranLog> recordLog(QuranLogDraft draft) => _run(
        draft.operationId,
        'log_record',
        draft.toJson(),
        () => source.recordLog(draft),
      );

  Future<QuranOverview> assignQari(QuranAssignDraft draft) => _run(
        draft.operationId,
        'qari_assign',
        draft.toJson(),
        () => source.assignQari(draft),
      );

  Future<RevisionItem> saveRevision(QuranRevisionDraft draft) => _run(
        draft.operationId,
        'revision_save',
        draft.toJson(),
        () => source.saveRevision(draft),
      );

  Future<RevisionItem> reviewRevision(String revisionId, QuranReviewDraft draft) => _run(
        draft.operationId,
        'revision_review',
        <String, Object?>{'revisionId': revisionId, ...draft.toJson()},
        () => source.reviewRevision(revisionId, draft),
      );

  Future<ParentPolicy> saveParentPolicy(ParentPolicy policy, {required String operationId}) => _run(
        operationId,
        'parent_policy',
        policy.toJson(),
        () => source.saveParentPolicy(policy, operationId: operationId),
      );
}
