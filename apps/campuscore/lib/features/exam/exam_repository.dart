import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'exam_models.dart';

class ExamRepositoryException implements Exception {
  const ExamRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict => code == 'paper_locked' || code == 'session_locked' || code == 'session_not_ready' || code == 'seal_hold' || code == 'release_window' || code == 'operation_conflict' || code == 'case_resolved' || code == 'same_marker' || code == 'not_invigilator';

  @override
  String toString() => message;
}

/// Server side of FAM-05 exam operations.
abstract interface class ExamDataSource {
  Future<ExamOverview> loadOverview();
  Future<ExamPaper> savePaper(ExamPaperDraft draft);
  Future<ExamPaper> approvePaper(String paperId, {required String operationId, required String reason});
  Future<SeatingPlan> generateSeating(String paperId, ExamSeatingDraft draft);
  Future<List<ExamAttendanceRecord>> recordAttendance(String paperId, ExamAttendanceDraft draft);
  Future<VaultOpenResult> openPaper(String paperId, ExamVaultDraft draft);
  Future<List<ExamAccommodation>> loadAccommodations();
  Future<ExamAccommodation> saveAccommodation(ExamAccommodationDraft draft);
  Future<GracePolicy> savePolicy(GracePolicy policy, {required String operationId});
  Future<PolicyPreview> previewPolicy(List<MarkEntry> entries);
  Future<PolicyApplication> applyPolicy(List<MarkEntry> entries, {required String operationId, required String reason});
  Future<ModerationCase> saveModerationMark(ExamModerationDraft draft);
  Future<ModerationCase> resolveModerationCase(String caseId, {required String operationId, required int finalMarksX100, required String reason});
  Future<ExamRecheck> requestRecheck(ExamRecheckDraft draft);
  Future<ExamRecheck> decideRecheck(String recheckId, {required String operationId, required String decision, required int revisedMarksX100, required String reason});
  Future<ExamSession> saveSession(ExamSessionDraft draft);
  Future<ExamSession> releaseSession(String sessionId, {required String operationId, required String reason});
  Future<SessionOpenResult> openSession(String sessionId, {required String operationId});
  Future<CustodyBundle> createBundle(ExamBundleDraft draft);
  Future<CustodyBundle> transitionBundle(String bundleId, ExamTransitionDraft draft);
  Future<List<AccessLog>> loadAccessLogs();
  Future<EvidenceLog> loadEvidence();
}

class UnavailableExamDataSource implements ExamDataSource {
  const UnavailableExamDataSource();

  Never _unavailable() => throw const ExamRepositoryException(
        'unavailable',
        'Exam operations are not connected. Check the server address and try again.',
      );

  @override
  Future<ExamOverview> loadOverview() async => _unavailable();
  @override
  Future<ExamPaper> savePaper(ExamPaperDraft draft) async => _unavailable();
  @override
  Future<ExamPaper> approvePaper(String paperId, {required String operationId, required String reason}) async => _unavailable();
  @override
  Future<SeatingPlan> generateSeating(String paperId, ExamSeatingDraft draft) async => _unavailable();
  @override
  Future<List<ExamAttendanceRecord>> recordAttendance(String paperId, ExamAttendanceDraft draft) async => _unavailable();
  @override
  Future<VaultOpenResult> openPaper(String paperId, ExamVaultDraft draft) async => _unavailable();
  @override
  Future<List<ExamAccommodation>> loadAccommodations() async => _unavailable();
  @override
  Future<ExamAccommodation> saveAccommodation(ExamAccommodationDraft draft) async => _unavailable();
  @override
  Future<GracePolicy> savePolicy(GracePolicy policy, {required String operationId}) async => _unavailable();
  @override
  Future<PolicyPreview> previewPolicy(List<MarkEntry> entries) async => _unavailable();
  @override
  Future<PolicyApplication> applyPolicy(List<MarkEntry> entries, {required String operationId, required String reason}) async => _unavailable();
  @override
  Future<ModerationCase> saveModerationMark(ExamModerationDraft draft) async => _unavailable();
  @override
  Future<ModerationCase> resolveModerationCase(String caseId, {required String operationId, required int finalMarksX100, required String reason}) async => _unavailable();
  @override
  Future<ExamRecheck> requestRecheck(ExamRecheckDraft draft) async => _unavailable();
  @override
  Future<ExamRecheck> decideRecheck(String recheckId, {required String operationId, required String decision, required int revisedMarksX100, required String reason}) async => _unavailable();
  @override
  Future<ExamSession> saveSession(ExamSessionDraft draft) async => _unavailable();
  @override
  Future<ExamSession> releaseSession(String sessionId, {required String operationId, required String reason}) async => _unavailable();
  @override
  Future<SessionOpenResult> openSession(String sessionId, {required String operationId}) async => _unavailable();
  @override
  Future<CustodyBundle> createBundle(ExamBundleDraft draft) async => _unavailable();
  @override
  Future<CustodyBundle> transitionBundle(String bundleId, ExamTransitionDraft draft) async => _unavailable();
  @override
  Future<List<AccessLog>> loadAccessLogs() async => _unavailable();
  @override
  Future<EvidenceLog> loadEvidence() async => _unavailable();
}

class HttpExamDataSource implements ExamDataSource {
  HttpExamDataSource({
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
  Future<ExamOverview> loadOverview() async {
    final body = await _sendMap('GET', '/v1/exam?$_branchQuery');
    return ExamOverview.fromJson(body);
  }

  @override
  Future<ExamPaper> savePaper(ExamPaperDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/papers', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return ExamPaper.fromJson(body);
  }

  @override
  Future<ExamPaper> approvePaper(String paperId, {required String operationId, required String reason}) async {
    final body = await _sendMap('POST', '/v1/exam/papers/${Uri.encodeComponent(paperId)}/approve', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'reason': reason,
    });
    return ExamPaper.fromJson(body);
  }

  @override
  Future<SeatingPlan> generateSeating(String paperId, ExamSeatingDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/papers/${Uri.encodeComponent(paperId)}/seating', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return SeatingPlan.fromJson(body);
  }

  @override
  Future<List<ExamAttendanceRecord>> recordAttendance(String paperId, ExamAttendanceDraft draft) async {
    final raw = await _send('POST', '/v1/exam/papers/${Uri.encodeComponent(paperId)}/attendance', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    if (raw is! List) {
      throw const ExamRepositoryException('bad_response', 'The server sent no attendance records.');
    }
    return [
      for (final item in raw)
        if (item is Map) ExamAttendanceRecord.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<VaultOpenResult> openPaper(String paperId, ExamVaultDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/papers/${Uri.encodeComponent(paperId)}/open', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return VaultOpenResult.fromJson(body);
  }

  @override
  Future<List<ExamAccommodation>> loadAccommodations() async {
    final raw = await _send('GET', '/v1/exam/accommodations?$_branchQuery');
    if (raw is! List) throw const ExamRepositoryException('bad_response', 'The server sent no accommodation records.');
    return [
      for (final item in raw)
        if (item is Map) ExamAccommodation.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<ExamAccommodation> saveAccommodation(ExamAccommodationDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/accommodations', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return ExamAccommodation.fromJson(body);
  }

  @override
  Future<GracePolicy> savePolicy(GracePolicy policy, {required String operationId}) async {
    final body = await _sendMap('PUT', '/v1/exam/policy', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'policy': policy.toJson(),
    });
    return GracePolicy.fromJson(body);
  }

  @override
  Future<PolicyPreview> previewPolicy(List<MarkEntry> entries) async {
    final body = await _sendMap('POST', '/v1/exam/policy/preview', <String, Object?>{
      'branchId': branchId,
      'entries': [for (final entry in entries) entry.toJson()],
    });
    return PolicyPreview.fromJson(body);
  }

  @override
  Future<PolicyApplication> applyPolicy(List<MarkEntry> entries, {required String operationId, required String reason}) async {
    final body = await _sendMap('POST', '/v1/exam/policy/apply', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'reason': reason,
      'entries': [for (final entry in entries) entry.toJson()],
    });
    return PolicyApplication.fromJson(body);
  }

  @override
  Future<ModerationCase> saveModerationMark(ExamModerationDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/moderation/marks', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return ModerationCase.fromJson(body);
  }

  @override
  Future<ModerationCase> resolveModerationCase(String caseId, {required String operationId, required int finalMarksX100, required String reason}) async {
    final body = await _sendMap('POST', '/v1/exam/moderation/${Uri.encodeComponent(caseId)}/resolve', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'finalMarksX100': finalMarksX100,
      'reason': reason,
    });
    return ModerationCase.fromJson(body);
  }

  @override
  Future<ExamRecheck> requestRecheck(ExamRecheckDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/rechecks', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return ExamRecheck.fromJson(body);
  }

  @override
  Future<ExamRecheck> decideRecheck(String recheckId, {required String operationId, required String decision, required int revisedMarksX100, required String reason}) async {
    final body = await _sendMap('POST', '/v1/exam/rechecks/${Uri.encodeComponent(recheckId)}/decide', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'decision': decision,
      'revisedMarksX100': revisedMarksX100,
      'reason': reason,
    });
    return ExamRecheck.fromJson(body);
  }

  @override
  Future<ExamSession> saveSession(ExamSessionDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/sessions', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return ExamSession.fromJson(body);
  }

  @override
  Future<ExamSession> releaseSession(String sessionId, {required String operationId, required String reason}) async {
    final body = await _sendMap('POST', '/v1/exam/sessions/${Uri.encodeComponent(sessionId)}/release', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'reason': reason,
    });
    return ExamSession.fromJson(body);
  }

  @override
  Future<SessionOpenResult> openSession(String sessionId, {required String operationId}) async {
    final body = await _sendMap('POST', '/v1/exam/sessions/${Uri.encodeComponent(sessionId)}/open', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
    });
    return SessionOpenResult.fromJson(body);
  }

  @override
  Future<CustodyBundle> createBundle(ExamBundleDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/custody/bundles', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return CustodyBundle.fromJson(body);
  }

  @override
  Future<CustodyBundle> transitionBundle(String bundleId, ExamTransitionDraft draft) async {
    final body = await _sendMap('POST', '/v1/exam/custody/bundles/${Uri.encodeComponent(bundleId)}/transition', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return CustodyBundle.fromJson(body);
  }

  @override
  Future<List<AccessLog>> loadAccessLogs() async {
    final body = await _sendMap('GET', '/v1/exam/access-logs?$_branchQuery');
    final items = body['items'];
    if (items is! List) return const <AccessLog>[];
    return [
      for (final item in items)
        if (item is Map) AccessLog.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<EvidenceLog> loadEvidence() async {
    final body = await _sendMap('GET', '/v1/exam/evidence?$_branchQuery');
    return EvidenceLog.fromJson(body);
  }

  Future<Object?> _send(String method, String path, [Map<String, Object?>? body]) async {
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
        throw ExamRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                  ? 'permission_denied'
                  : 'request_failed')
              : code,
          detail.isEmpty ? 'The server refused the exam request.' : detail,
        );
      }
      return decoded;
    } on ExamRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const ExamRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const ExamRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const ExamRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const ExamRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }

  Future<Map<String, Object?>> _sendMap(String method, String path, [Map<String, Object?>? body]) async {
    final raw = await _send(method, path, body);
    if (raw is! Map) {
      throw const ExamRepositoryException('bad_response', 'The server sent no exam record.');
    }
    return Map<String, Object?>.from(raw);
  }
}

class ExamPaperDraft {
  const ExamPaperDraft({
    required this.operationId,
    this.id = '',
    required this.title,
    required this.classLabel,
    required this.subject,
    required this.examDate,
    required this.startTime,
    required this.endTime,
    required this.maxMarks,
    this.content = '',
    this.unlockFrom = '',
    this.unlockUntil = '',
  });

  final String operationId;
  final String id;
  final String title;
  final String classLabel;
  final String subject;
  final String examDate;
  final String startTime;
  final String endTime;
  final int maxMarks;
  final String content;
  final String unlockFrom;
  final String unlockUntil;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        if (id.trim().isNotEmpty) 'id': id,
        'title': title,
        'classLabel': classLabel,
        'subject': subject,
        'examDate': examDate,
        'startTime': startTime,
        'endTime': endTime,
        'maxMarks': maxMarks,
        if (content.trim().isNotEmpty) 'content': content,
        if (unlockFrom.trim().isNotEmpty) 'unlockFrom': unlockFrom,
        if (unlockUntil.trim().isNotEmpty) 'unlockUntil': unlockUntil,
      };
}

class ExamSeatingDraft {
  const ExamSeatingDraft({
    required this.operationId,
    required this.rooms,
    required this.seatsPerRoom,
    required this.invigilators,
  });

  final String operationId;
  final List<String> rooms;
  final int seatsPerRoom;
  final List<String> invigilators;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'rooms': rooms,
        'seatsPerRoom': seatsPerRoom,
        'invigilators': invigilators,
      };
}

class ExamAttendanceRecord {
  const ExamAttendanceRecord({
    required this.id,
    required this.paperId,
    required this.studentId,
    required this.status,
    this.recordedBy = '',
    this.recordedAt,
  });

  final String id;
  final String paperId;
  final String studentId;
  final String status;
  final String recordedBy;
  final DateTime? recordedAt;

  factory ExamAttendanceRecord.fromJson(Map<String, Object?> json) {
    final raw = '${json['recordedAt'] ?? ''}'.trim();
    return ExamAttendanceRecord(
      id: '${json['id'] ?? ''}',
      paperId: '${json['paperId'] ?? ''}',
      studentId: '${json['studentId'] ?? ''}',
      status: '${json['status'] ?? ''}',
      recordedBy: '${json['recordedBy'] ?? ''}',
      recordedAt: raw.isEmpty ? null : DateTime.tryParse(raw)?.toUtc(),
    );
  }
}

class ExamAttendanceDraft {
  const ExamAttendanceDraft({required this.operationId, required this.records});

  final String operationId;
  final List<AttendanceMark> records;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'records': [for (final record in records) record.toJson()],
      };
}

class ExamVaultDraft {
  const ExamVaultDraft({required this.operationId, required this.sessionId, this.reason = ''});

  final String operationId;
  final String sessionId;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        if (sessionId.trim().isNotEmpty) 'sessionId': sessionId,
        if (reason.trim().isNotEmpty) 'reason': reason,
      };
}

class ExamAccommodationDraft {
  const ExamAccommodationDraft({
    required this.operationId,
    required this.studentId,
    required this.extraTimeMinutes,
    required this.scribe,
    required this.reader,
    this.roomNeeds = '',
    required this.reason,
  });

  final String operationId;
  final String studentId;
  final int extraTimeMinutes;
  final bool scribe;
  final bool reader;
  final String roomNeeds;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'studentId': studentId,
        'extraTimeMinutes': extraTimeMinutes,
        'scribe': scribe,
        'reader': reader,
        if (roomNeeds.trim().isNotEmpty) 'roomNeeds': roomNeeds,
        'reason': reason,
      };
}

class ExamModerationDraft {
  const ExamModerationDraft({
    required this.operationId,
    required this.paperId,
    required this.studentId,
    required this.markerId,
    required this.marksX100,
    required this.maxMarksX100,
    this.hideNames = true,
  });

  final String operationId;
  final String paperId;
  final String studentId;
  final String markerId;
  final int marksX100;
  final int maxMarksX100;
  final bool hideNames;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'paperId': paperId,
        'studentId': studentId,
        'markerId': markerId,
        'marksX100': marksX100,
        'maxMarksX100': maxMarksX100,
        'hideNames': hideNames,
      };
}

class ExamRecheckDraft {
  const ExamRecheckDraft({
    required this.operationId,
    required this.studentId,
    required this.paperId,
    required this.reason,
    required this.feeMinor,
  });

  final String operationId;
  final String studentId;
  final String paperId;
  final String reason;
  final int feeMinor;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'studentId': studentId,
        'paperId': paperId,
        'reason': reason,
        'feeMinor': feeMinor,
      };
}

class ExamSessionDraft {
  const ExamSessionDraft({
    required this.operationId,
    this.id = '',
    required this.title,
    required this.paperIds,
    required this.devicePolicy,
    required this.releaseFrom,
    required this.releaseUntil,
    this.invigilators = const <String>[],
  });

  final String operationId;
  final String id;
  final String title;
  final List<String> paperIds;
  final String devicePolicy;
  final String releaseFrom;
  final String releaseUntil;
  final List<String> invigilators;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        if (id.trim().isNotEmpty) 'id': id,
        'title': title,
        'paperIds': paperIds,
        'devicePolicy': devicePolicy,
        'releaseFrom': releaseFrom,
        'releaseUntil': releaseUntil,
        'invigilators': invigilators,
      };
}

class ExamBundleDraft {
  const ExamBundleDraft({
    required this.operationId,
    required this.paperIds,
    required this.sealIds,
    required this.custodian,
    this.reason = '',
  });

  final String operationId;
  final List<String> paperIds;
  final List<String> sealIds;
  final String custodian;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'paperIds': paperIds,
        'sealIds': sealIds,
        'custodian': custodian,
        if (reason.trim().isNotEmpty) 'reason': reason,
      };
}

class ExamTransitionDraft {
  const ExamTransitionDraft({
    required this.operationId,
    required this.transition,
    required this.sealIds,
    this.custodian = '',
    required this.reason,
  });

  final String operationId;
  final String transition;
  final List<String> sealIds;
  final String custodian;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'transition': transition,
        'sealIds': sealIds,
        if (custodian.trim().isNotEmpty) 'custodian': custodian,
        'reason': reason,
      };
}

abstract interface class ExamOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryExamOutboxStore implements ExamOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class ExamFlushResult {
  const ExamFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null &&
      (lastErrorCode!.contains('conflict') ||
          lastErrorCode!.contains('locked') ||
          lastErrorCode!.contains('hold') ||
          lastErrorCode!.contains('window'));
}

/// T1 offline repository: every sensitive exam command carries a stable
/// operation id from the outbox. A retry replays the same operation id; a
/// changed payload on the same id stops for review instead of overwriting.
class ExamRepository {
  ExamRepository({required this.source, ExamOutboxStore? outbox})
      : outbox = outbox ?? MemoryExamOutboxStore();

  final ExamDataSource source;
  final ExamOutboxStore outbox;

  Future<ExamOverview> loadOverview() => source.loadOverview();
  Future<List<ExamAccommodation>> loadAccommodations() => source.loadAccommodations();
  Future<List<AccessLog>> loadAccessLogs() => source.loadAccessLogs();
  Future<EvidenceLog> loadEvidence() => source.loadEvidence();
  Future<PolicyPreview> previewPolicy(List<MarkEntry> entries) => source.previewPolicy(entries);

  ExamOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) {
      return ExamOperationQueue.fromJson(Map<String, Object?>.from(queue));
    }
    return ExamOperationQueue();
  }

  void _save(ExamOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(String operationId, String kind, Map<String, Object?> payload, String payloadHash) {
    final queue = pending();
    queue.enqueue(ExamQueuedOperation(
      operationId: operationId,
      kind: kind,
      payloadHash: payloadHash,
      payload: payload,
    ));
    _save(queue);
  }

  Future<ExamFlushResult> _flush() async {
    final queue = pending();
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <ExamQueuedOperation>[];
    var stopped = false;
    for (final item in queue.items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await _sendQueued(item);
        sent++;
      } on ExamRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        remaining.add(item);
        stopped = true;
      } catch (_) {
        firstError ??= 'The exam change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = ExamOperationQueue(items: remaining);
    _save(left);
    return ExamFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
  }

  Future<Object?> _sendQueued(ExamQueuedOperation item) async {
    final p = item.payload;
    switch (item.kind) {
      case 'paper_save':
        return source.savePaper(ExamPaperDraftJson.fromJson(p));
      case 'paper_approve':
        return source.approvePaper('${p['paperId']}', operationId: item.operationId, reason: '${p['reason']}');
      case 'seating':
        return source.generateSeating('${p['paperId']}', ExamSeatingDraftJson.fromJson(p));
      case 'attendance':
        return source.recordAttendance('${p['paperId']}', ExamAttendanceDraftJson.fromJson(p));
      case 'accommodation':
        return source.saveAccommodation(ExamAccommodationDraftJson.fromJson(p));
      case 'policy_save':
        return source.savePolicy(GracePolicy.fromJson(Map<String, Object?>.from(p['policy'] as Map)), operationId: item.operationId);
      case 'policy_apply':
        return source.applyPolicy([
          for (final entry in (p['entries'] as List? ?? const <Object?>[]))
            if (entry is Map) MarkEntry.fromJson(Map<String, Object?>.from(entry)),
        ], operationId: item.operationId, reason: '${p['reason']}');
      case 'moderation_mark':
        return source.saveModerationMark(ExamModerationDraftJson.fromJson(p));
      case 'moderation_resolve':
        return source.resolveModerationCase('${p['caseId']}', operationId: item.operationId, finalMarksX100: p['finalMarksX100'] as int? ?? 0, reason: '${p['reason']}');
      case 'recheck_request':
        return source.requestRecheck(ExamRecheckDraftJson.fromJson(p));
      case 'recheck_decide':
        return source.decideRecheck('${p['recheckId']}', operationId: item.operationId, decision: '${p['decision']}', revisedMarksX100: p['revisedMarksX100'] as int? ?? 0, reason: '${p['reason']}');
      case 'session_save':
        return source.saveSession(ExamSessionDraftJson.fromJson(p));
      case 'session_release':
        return source.releaseSession('${p['sessionId']}', operationId: item.operationId, reason: '${p['reason']}');
      case 'session_open':
        return source.openSession('${p['sessionId']}', operationId: item.operationId);
      case 'bundle_create':
        return source.createBundle(ExamBundleDraftJson.fromJson(p));
      case 'bundle_transition':
        return source.transitionBundle('${p['bundleId']}', ExamTransitionDraftJson.fromJson(p));
      default:
        throw const ExamRepositoryException('bad_outbox', 'The queued exam change type is unknown.');
    }
  }

  Future<ExamFlushResult> queueOperation({
    required String operationId,
    required String kind,
    required Map<String, Object?> payload,
  }) async {
    final hash = _hash(payload);
    _enqueue(operationId, kind, payload, hash);
    return _flush();
  }

  String _hash(Object? value) {
    var text = jsonEncode(value);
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
      throw const ExamRepositoryException('operation_conflict', 'This operation id was used for a different change. Review it before retrying.');
    }
    try {
      final result = await send();
      if (existing.isNotEmpty) {
        final left = ExamOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList());
        _save(left);
      }
      return result;
    } on ExamRepositoryException catch (error) {
      if (error.isOffline || error.code == 'unavailable') {
        _enqueue(operationId, kind, payload, hash);
      }
      rethrow;
    }
  }

  Future<ExamPaper> savePaper(ExamPaperDraft draft) => _run(
        draft.operationId,
        'paper_save',
        <String, Object?>{'operationId': draft.operationId, 'id': draft.id, 'title': draft.title, 'classLabel': draft.classLabel, 'subject': draft.subject, 'examDate': draft.examDate, 'startTime': draft.startTime, 'endTime': draft.endTime, 'maxMarks': draft.maxMarks, 'content': draft.content, 'unlockFrom': draft.unlockFrom, 'unlockUntil': draft.unlockUntil},
        () => source.savePaper(draft),
      );

  Future<ExamPaper> approvePaper(String paperId, {required String operationId, required String reason}) => _run(
        operationId,
        'paper_approve',
        <String, Object?>{'paperId': paperId, 'reason': reason},
        () => source.approvePaper(paperId, operationId: operationId, reason: reason),
      );

  Future<SeatingPlan> generateSeating(String paperId, ExamSeatingDraft draft) => _run(
        draft.operationId,
        'seating',
        <String, Object?>{'paperId': paperId, 'operationId': draft.operationId, 'rooms': draft.rooms, 'seatsPerRoom': draft.seatsPerRoom, 'invigilators': draft.invigilators},
        () => source.generateSeating(paperId, draft),
      );

  Future<List<ExamAttendanceRecord>> recordAttendance(String paperId, ExamAttendanceDraft draft) => _run(
        draft.operationId,
        'attendance',
        <String, Object?>{'paperId': paperId, 'operationId': draft.operationId, 'records': [for (final r in draft.records) r.toJson()]},
        () => source.recordAttendance(paperId, draft),
      );

  Future<ExamAccommodation> saveAccommodation(ExamAccommodationDraft draft) => _run(
        draft.operationId,
        'accommodation',
        draft.toJson(),
        () => source.saveAccommodation(draft),
      );

  Future<GracePolicy> savePolicy(GracePolicy policy, {required String operationId}) => _run(
        operationId,
        'policy_save',
        <String, Object?>{'operationId': operationId, 'policy': policy.toJson()},
        () => source.savePolicy(policy, operationId: operationId),
      );

  Future<PolicyApplication> applyPolicy(List<MarkEntry> entries, {required String operationId, required String reason}) => _run(
        operationId,
        'policy_apply',
        <String, Object?>{'operationId': operationId, 'reason': reason, 'entries': [for (final e in entries) e.toJson()]},
        () => source.applyPolicy(entries, operationId: operationId, reason: reason),
      );

  Future<ModerationCase> saveModerationMark(ExamModerationDraft draft) => _run(
        draft.operationId,
        'moderation_mark',
        draft.toJson(),
        () => source.saveModerationMark(draft),
      );

  Future<ModerationCase> resolveModerationCase(String caseId, {required String operationId, required int finalMarksX100, required String reason}) => _run(
        operationId,
        'moderation_resolve',
        <String, Object?>{'caseId': caseId, 'operationId': operationId, 'finalMarksX100': finalMarksX100, 'reason': reason},
        () => source.resolveModerationCase(caseId, operationId: operationId, finalMarksX100: finalMarksX100, reason: reason),
      );

  Future<ExamRecheck> requestRecheck(ExamRecheckDraft draft) => _run(
        draft.operationId,
        'recheck_request',
        draft.toJson(),
        () => source.requestRecheck(draft),
      );

  Future<ExamRecheck> decideRecheck(String recheckId, {required String operationId, required String decision, required int revisedMarksX100, required String reason}) => _run(
        operationId,
        'recheck_decide',
        <String, Object?>{'recheckId': recheckId, 'operationId': operationId, 'decision': decision, 'revisedMarksX100': revisedMarksX100, 'reason': reason},
        () => source.decideRecheck(recheckId, operationId: operationId, decision: decision, revisedMarksX100: revisedMarksX100, reason: reason),
      );

  Future<ExamSession> saveSession(ExamSessionDraft draft) => _run(
        draft.operationId,
        'session_save',
        draft.toJson(),
        () => source.saveSession(draft),
      );

  Future<ExamSession> releaseSession(String sessionId, {required String operationId, required String reason}) => _run(
        operationId,
        'session_release',
        <String, Object?>{'sessionId': sessionId, 'operationId': operationId, 'reason': reason},
        () => source.releaseSession(sessionId, operationId: operationId, reason: reason),
      );

  Future<CustodyBundle> createBundle(ExamBundleDraft draft) => _run(
        draft.operationId,
        'bundle_create',
        draft.toJson(),
        () => source.createBundle(draft),
      );

  Future<CustodyBundle> transitionBundle(String bundleId, ExamTransitionDraft draft) => _run(
        draft.operationId,
        'bundle_transition',
        <String, Object?>{'bundleId': bundleId, ...draft.toJson()},
        () => source.transitionBundle(bundleId, draft),
      );

  /// Online-only sensitive actions: session open and paper vault open must not
  /// queue offline because they depend on the server's timed release window.
  Future<SessionOpenResult> openSession(String sessionId, {required String operationId}) =>
      source.openSession(sessionId, operationId: operationId);

  Future<VaultOpenResult> openPaper(String paperId, ExamVaultDraft draft) => source.openPaper(paperId, draft);
}

extension ExamPaperDraftJson on ExamPaperDraft {
  static ExamPaperDraft fromJson(Map<String, Object?> json) => ExamPaperDraft(
        operationId: '${json['operationId'] ?? ''}',
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        classLabel: '${json['classLabel'] ?? ''}',
        subject: '${json['subject'] ?? ''}',
        examDate: '${json['examDate'] ?? ''}',
        startTime: '${json['startTime'] ?? ''}',
        endTime: '${json['endTime'] ?? ''}',
        maxMarks: json['maxMarks'] is num ? (json['maxMarks'] as num).toInt() : int.tryParse('${json['maxMarks']}') ?? 0,
        content: '${json['content'] ?? ''}',
        unlockFrom: '${json['unlockFrom'] ?? ''}',
        unlockUntil: '${json['unlockUntil'] ?? ''}',
      );
}

extension ExamSeatingDraftJson on ExamSeatingDraft {
  static ExamSeatingDraft fromJson(Map<String, Object?> json) => ExamSeatingDraft(
        operationId: '${json['operationId'] ?? ''}',
        rooms: [for (final item in (json['rooms'] as List? ?? const <Object?>[])) '$item'],
        seatsPerRoom: json['seatsPerRoom'] is num ? (json['seatsPerRoom'] as num).toInt() : int.tryParse('${json['seatsPerRoom']}') ?? 0,
        invigilators: [for (final item in (json['invigilators'] as List? ?? const <Object?>[])) '$item'],
      );
}

extension ExamAttendanceDraftJson on ExamAttendanceDraft {
  static ExamAttendanceDraft fromJson(Map<String, Object?> json) => ExamAttendanceDraft(
        operationId: '${json['operationId'] ?? ''}',
        records: [
          for (final item in (json['records'] as List? ?? const <Object?>[]))
            if (item is Map)
              AttendanceMark(
                studentId: '${item['studentId'] ?? ''}',
                status: '${item['status'] ?? ''}',
              ),
        ],
      );
}

extension ExamAccommodationDraftJson on ExamAccommodationDraft {
  static ExamAccommodationDraft fromJson(Map<String, Object?> json) => ExamAccommodationDraft(
        operationId: '${json['operationId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        extraTimeMinutes: json['extraTimeMinutes'] is num ? (json['extraTimeMinutes'] as num).toInt() : 0,
        scribe: json['scribe'] == true,
        reader: json['reader'] == true,
        roomNeeds: '${json['roomNeeds'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

extension ExamModerationDraftJson on ExamModerationDraft {
  static ExamModerationDraft fromJson(Map<String, Object?> json) => ExamModerationDraft(
        operationId: '${json['operationId'] ?? ''}',
        paperId: '${json['paperId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        markerId: '${json['markerId'] ?? ''}',
        marksX100: json['marksX100'] is num ? (json['marksX100'] as num).toInt() : 0,
        maxMarksX100: json['maxMarksX100'] is num ? (json['maxMarksX100'] as num).toInt() : 10000,
        hideNames: json['hideNames'] != false,
      );
}

extension ExamRecheckDraftJson on ExamRecheckDraft {
  static ExamRecheckDraft fromJson(Map<String, Object?> json) => ExamRecheckDraft(
        operationId: '${json['operationId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        paperId: '${json['paperId'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        feeMinor: json['feeMinor'] is num ? (json['feeMinor'] as num).toInt() : 0,
      );
}

extension ExamSessionDraftJson on ExamSessionDraft {
  static ExamSessionDraft fromJson(Map<String, Object?> json) => ExamSessionDraft(
        operationId: '${json['operationId'] ?? ''}',
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        paperIds: [for (final item in (json['paperIds'] as List? ?? const <Object?>[])) '$item'],
        devicePolicy: '${json['devicePolicy'] ?? ''}',
        releaseFrom: '${json['releaseFrom'] ?? ''}',
        releaseUntil: '${json['releaseUntil'] ?? ''}',
        invigilators: [for (final item in (json['invigilators'] as List? ?? const <Object?>[])) '$item'],
      );
}

extension ExamBundleDraftJson on ExamBundleDraft {
  static ExamBundleDraft fromJson(Map<String, Object?> json) => ExamBundleDraft(
        operationId: '${json['operationId'] ?? ''}',
        paperIds: [for (final item in (json['paperIds'] as List? ?? const <Object?>[])) '$item'],
        sealIds: [for (final item in (json['sealIds'] as List? ?? const <Object?>[])) '$item'],
        custodian: '${json['custodian'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

extension ExamTransitionDraftJson on ExamTransitionDraft {
  static ExamTransitionDraft fromJson(Map<String, Object?> json) => ExamTransitionDraft(
        operationId: '${json['operationId'] ?? ''}',
        transition: '${json['transition'] ?? ''}',
        sealIds: [for (final item in (json['sealIds'] as List? ?? const <Object?>[])) '$item'],
        custodian: '${json['custodian'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}
