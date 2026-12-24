import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'academics_models.dart';

class AcademicsRepositoryException implements Exception {
  const AcademicsRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline';

  @override
  String toString() => message;
}

/// Server side of the academics family (FAM-03).
abstract interface class AcademicsDataSource {
  Future<GradingView> loadGrading();
  Future<GradingView> saveGrading(GradingConfig config, {required String operationId});
  Future<GradePreview> previewGrade({required int percentageX100});
  Future<DiaryPage> loadDiary({String? classLabel});
  Future<DiaryEntry> postDiary(DiaryEntryDraft draft);
  Future<DiaryEntry> markDiaryRead(String entryId, {required String studentId, required String operationId});
  Future<List<DiaryReminder>> loadDiaryReminders({String? date});
  Future<List<ReportCard>> listReportCards({String? classLabel, String? term});
  Future<List<ReportCard>> generateReportCards(ReportCardBatchInput input);
  Future<List<ReportCard>> actOnReportCard(String cardId, String action, {required String operationId});
  Future<ReportCard> reviseReportCard(String cardId, {required String operationId, required String reason, required StudentReportInput student, String? template});
  Future<Verification> verifyReportCard(String token);
}

class UnavailableAcademicsDataSource implements AcademicsDataSource {
  const UnavailableAcademicsDataSource();

  Never _unavailable() => throw const AcademicsRepositoryException(
        'unavailable',
        'Academics are not connected. Check the server address and try again.',
      );

  @override
  Future<GradingView> loadGrading() async => _unavailable();
  @override
  Future<GradingView> saveGrading(GradingConfig config, {required String operationId}) async => _unavailable();
  @override
  Future<GradePreview> previewGrade({required int percentageX100}) async => _unavailable();
  @override
  Future<DiaryPage> loadDiary({String? classLabel}) async => _unavailable();
  @override
  Future<DiaryEntry> postDiary(DiaryEntryDraft draft) async => _unavailable();
  @override
  Future<DiaryEntry> markDiaryRead(String entryId, {required String studentId, required String operationId}) async =>
      _unavailable();
  @override
  Future<List<DiaryReminder>> loadDiaryReminders({String? date}) async => _unavailable();
  @override
  Future<List<ReportCard>> listReportCards({String? classLabel, String? term}) async => _unavailable();
  @override
  Future<List<ReportCard>> generateReportCards(ReportCardBatchInput input) async => _unavailable();
  @override
  Future<List<ReportCard>> actOnReportCard(String cardId, String action, {required String operationId}) async =>
      _unavailable();
  @override
  Future<ReportCard> reviseReportCard(String cardId, {required String operationId, required String reason, required StudentReportInput student, String? template}) async =>
      _unavailable();
  @override
  Future<Verification> verifyReportCard(String token) async => _unavailable();
}

/// The academics routes over HTTPS. The bearer token supplies tenant, branch,
/// actor and marks permission; the server still validates every command.
class HttpAcademicsDataSource implements AcademicsDataSource {
  HttpAcademicsDataSource({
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
  Future<GradingView> loadGrading() async {
    final body = await _send('GET', '/v1/academics/grading?$_branchQuery');
    return GradingView.fromJson(body);
  }

  @override
  Future<GradingView> saveGrading(GradingConfig config, {required String operationId}) async {
    final body = await _send('PUT', '/v1/academics/grading', <String, Object?>{
      'branchId': branchId,
      'preset': config.preset,
      'scale': config.scale,
      'bands': [for (final band in config.bands) band.toJson()],
      'operationId': operationId,
    });
    return GradingView.fromJson(body);
  }

  @override
  Future<GradePreview> previewGrade({required int percentageX100}) async {
    final body = await _send('POST', '/v1/academics/grading/preview', <String, Object?>{
      'branchId': branchId,
      'percentageX100': percentageX100,
    });
    return GradePreview.fromJson(body);
  }

  @override
  Future<DiaryPage> loadDiary({String? classLabel}) async {
    final filter = (classLabel ?? '').trim();
    final path = '/v1/academics/diary?$_branchQuery'
        '${filter.isEmpty ? '' : '&classLabel=${Uri.encodeQueryComponent(filter)}'}';
    final body = await _send('GET', path);
    return DiaryPage.fromJson(body);
  }

  @override
  Future<DiaryEntry> postDiary(DiaryEntryDraft draft) async {
    final body = await _send('POST', '/v1/academics/diary', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return DiaryEntry.fromJson(body);
  }

  @override
  Future<DiaryEntry> markDiaryRead(String entryId, {required String studentId, required String operationId}) async {
    final body = await _send(
      'POST',
      '/v1/academics/diary/${Uri.encodeComponent(entryId)}/read',
      <String, Object?>{
        'branchId': branchId,
        'studentId': studentId,
        'operationId': operationId,
      },
    );
    return DiaryEntry.fromJson(body);
  }

  @override
  Future<List<DiaryReminder>> loadDiaryReminders({String? date}) async {
    final day = (date ?? '').trim();
    final path = '/v1/academics/diary/reminders?$_branchQuery'
        '${day.isEmpty ? '' : '&date=${Uri.encodeQueryComponent(day)}'}';
    final body = await _send('GET', path);
    return _parseList(body, DiaryReminder.fromJson);
  }

  @override
  Future<List<ReportCard>> listReportCards({String? classLabel, String? term}) async {
    final filterClass = (classLabel ?? '').trim();
    final filterTerm = (term ?? '').trim();
    final path = '/v1/academics/report-cards?$_branchQuery'
        '${filterClass.isEmpty ? '' : '&classLabel=${Uri.encodeQueryComponent(filterClass)}'}'
        '${filterTerm.isEmpty ? '' : '&term=${Uri.encodeQueryComponent(filterTerm)}'}';
    final body = await _send('GET', path);
    return _parseList(body, ReportCard.fromJson);
  }

  @override
  Future<List<ReportCard>> generateReportCards(ReportCardBatchInput input) async {
    final body = await _send('POST', '/v1/academics/report-cards/generate', <String, Object?>{
      'branchId': branchId,
      ...input.toJson(),
    });
    return _parseList(body, ReportCard.fromJson);
  }

  @override
  Future<List<ReportCard>> actOnReportCard(String cardId, String action, {required String operationId}) async {
    final body = await _send('POST', '/v1/academics/report-cards/${Uri.encodeComponent(cardId)}/$action', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
    });
    return _parseList(body, ReportCard.fromJson);
  }

  @override
  Future<ReportCard> reviseReportCard(String cardId, {required String operationId, required String reason, required StudentReportInput student, String? template}) async {
    final templateValue = (template ?? '').trim();
    final body = await _send('POST', '/v1/academics/report-cards/${Uri.encodeComponent(cardId)}/revise', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'reason': reason,
      if (templateValue.isNotEmpty) 'template': templateValue,
      'attendancePresent': student.attendancePresent,
      'attendanceTotal': student.attendanceTotal,
      'remarks': student.remarks,
      'subjects': [for (final subject in student.subjects) subject.toJson()],
    });
    return ReportCard.fromJson(body);
  }

  @override
  Future<Verification> verifyReportCard(String token) async {
    final body = await _send(
      'GET',
      '/v1/academics/report-cards/verify/${Uri.encodeComponent(token)}?$_branchQuery',
    );
    return Verification.fromJson(body);
  }

  List<T> _parseList<T>(Map<String, Object?> body, T Function(Map<String, Object?>) parse) {
    final raw = body['items'];
    if (raw is! List) return <T>[];
    return [
      for (final item in raw)
        if (item is Map) parse(Map<String, Object?>.from(item)),
    ];
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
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
        final code = _text(map['code']).trim();
        final detail = _text(map['detail']).trim();
        throw AcademicsRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                  ? 'permission_denied'
                  : 'request_failed')
              : code,
          detail.isEmpty ? 'The server refused the academics request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const AcademicsRepositoryException('bad_response', 'The server sent no academics record.');
      }
      return Map<String, Object?>.from(decoded);
    } on AcademicsRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const AcademicsRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const AcademicsRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const AcademicsRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const AcademicsRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

class QueuedGradingSave {
  const QueuedGradingSave({required this.operationId, required this.config});

  final String operationId;
  final GradingConfig config;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'config': config.toJson(),
      };

  factory QueuedGradingSave.fromJson(Map<String, Object?> json) => QueuedGradingSave(
        operationId: _text(json['operationId']),
        config: GradingConfig.fromJson(
          json['config'] is Map ? Map<String, Object?>.from(json['config'] as Map) : const {},
        ),
      );
}

class AcademicsOutbox {
  AcademicsOutbox({
    List<DiaryEntryDraft>? diary,
    List<QueuedGradingSave>? grading,
    List<ReportCardBatchInput>? reportCards,
  })  : diary = diary ?? <DiaryEntryDraft>[],
        grading = grading ?? <QueuedGradingSave>[],
        reportCards = reportCards ?? <ReportCardBatchInput>[];

  final List<DiaryEntryDraft> diary;
  final List<QueuedGradingSave> grading;
  final List<ReportCardBatchInput> reportCards;

  int get pendingCount => diary.length + grading.length + reportCards.length;

  Map<String, Object?> toJson() => <String, Object?>{
        'diary': [for (final item in diary) item.toJson()],
        'grading': [for (final item in grading) item.toJson()],
        'reportCards': [for (final item in reportCards) item.toJson()],
      };

  factory AcademicsOutbox.fromJson(Map<String, Object?> json) => AcademicsOutbox(
        diary: [
          for (final item in _list(json['diary']))
            if (item is Map) DiaryEntryDraft.fromJson(Map<String, Object?>.from(item)),
        ],
        grading: [
          for (final item in _list(json['grading']))
            if (item is Map) QueuedGradingSave.fromJson(Map<String, Object?>.from(item)),
        ],
        reportCards: [
          for (final item in _list(json['reportCards']))
            if (item is Map) ReportCardBatchInput.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

/// Local outbox used by the academics repository. A workspace implementation
/// persists the same JSON in `workspace_meta`.
abstract interface class AcademicsOutboxStore {
  AcademicsOutbox read();
  void write(AcademicsOutbox outbox);
}

class MemoryAcademicsOutboxStore implements AcademicsOutboxStore {
  AcademicsOutbox _outbox = AcademicsOutbox();

  @override
  AcademicsOutbox read() => AcademicsOutbox.fromJson(_outbox.toJson());

  @override
  void write(AcademicsOutbox outbox) {
    _outbox = AcademicsOutbox.fromJson(outbox.toJson());
  }
}

class AcademicsFlushResult {
  const AcademicsFlushResult({required this.sent, required this.pending, this.lastError});

  final int sent;
  final int pending;
  final String? lastError;
}

/// Applies the academics offline rules: every authoring action is queued with a
/// stable operation id, repeated taps replace their queued entry instead of
/// adding another, and a flush continues to the next queue when one fails.
class AcademicsRepository {
  AcademicsRepository({required this.source, AcademicsOutboxStore? outbox})
      : outbox = outbox ?? MemoryAcademicsOutboxStore();

  final AcademicsDataSource source;
  final AcademicsOutboxStore outbox;

  Future<GradingView> loadGrading() => source.loadGrading();

  Future<DiaryPage> loadDiary({String? classLabel}) => source.loadDiary(classLabel: classLabel);

  Future<List<DiaryReminder>> loadDiaryReminders({String? date}) =>
      source.loadDiaryReminders(date: date);

  Future<DiaryEntry> markDiaryRead(
    String entryId, {
    required String studentId,
    required String operationId,
  }) =>
      source.markDiaryRead(entryId, studentId: studentId, operationId: operationId);

  Future<List<ReportCard>> listReportCards({String? classLabel, String? term}) =>
      source.listReportCards(classLabel: classLabel, term: term);

  Future<Verification> verifyReportCard(String token) => source.verifyReportCard(token);

  Future<List<ReportCard>> actOnReportCard(String cardId, String action, {required String operationId}) =>
      source.actOnReportCard(cardId, action, operationId: operationId);

  Future<ReportCard> reviseReportCard(String cardId, {required String operationId, required String reason, required StudentReportInput student, String? template}) =>
      source.reviseReportCard(cardId, operationId: operationId, reason: reason, student: student, template: template);

  Future<GradePreview> previewGrade({required int percentageX100}) =>
      source.previewGrade(percentageX100: percentageX100);

  AcademicsOutbox pending() => outbox.read();

  void _upsert<T>(List<T> items, String operationId, String Function(T) idOf, T value) {
    final index = items.indexWhere((item) => idOf(item) == operationId);
    if (index >= 0) {
      items[index] = value;
    } else {
      items.add(value);
    }
  }

  Future<AcademicsFlushResult> queueDiary(DiaryEntryDraft draft) async {
    final pending = outbox.read();
    _upsert(pending.diary, draft.operationId, (item) => item.operationId, draft);
    outbox.write(pending);
    return syncPending();
  }

  Future<AcademicsFlushResult> queueGrading(GradingConfig config, {required String operationId}) async {
    final pending = outbox.read();
    _upsert(
      pending.grading,
      operationId,
      (item) => item.operationId,
      QueuedGradingSave(operationId: operationId, config: config),
    );
    outbox.write(pending);
    return syncPending();
  }

  Future<AcademicsFlushResult> queueReportCards(ReportCardBatchInput input) async {
    final pending = outbox.read();
    _upsert(pending.reportCards, input.operationId, (item) => item.operationId, input);
    outbox.write(pending);
    return syncPending();
  }

  /// Sends queued work in order (grading, diary, report cards). A failure keeps
  /// that queue's remaining entries and the other queues still run, so one
  /// refused item never blocks unrelated authoring. The first error is kept.
  Future<AcademicsFlushResult> syncPending() async {
    final pending = outbox.read();
    var sent = 0;
    String? firstError;

    final remainingGrading = <QueuedGradingSave>[];
    var gradingStopped = false;
    for (final item in pending.grading) {
      if (gradingStopped) {
        remainingGrading.add(item);
        continue;
      }
      try {
        await source.saveGrading(item.config, operationId: item.operationId);
        sent++;
      } on AcademicsRepositoryException catch (error) {
        firstError ??= error.message;
        remainingGrading.add(item);
        gradingStopped = true;
      } catch (_) {
        firstError ??= 'The grading scheme did not sync. It will retry.';
        remainingGrading.add(item);
        gradingStopped = true;
      }
    }

    final remainingDiary = <DiaryEntryDraft>[];
    var diaryStopped = false;
    for (final item in pending.diary) {
      if (diaryStopped) {
        remainingDiary.add(item);
        continue;
      }
      try {
        await source.postDiary(item);
        sent++;
      } on AcademicsRepositoryException catch (error) {
        firstError ??= error.message;
        remainingDiary.add(item);
        diaryStopped = true;
      } catch (_) {
        firstError ??= 'The diary post did not sync. It will retry.';
        remainingDiary.add(item);
        diaryStopped = true;
      }
    }

    final remainingReports = <ReportCardBatchInput>[];
    var reportsStopped = false;
    for (final item in pending.reportCards) {
      if (reportsStopped) {
        remainingReports.add(item);
        continue;
      }
      try {
        await source.generateReportCards(item);
        sent++;
      } on AcademicsRepositoryException catch (error) {
        firstError ??= error.message;
        remainingReports.add(item);
        reportsStopped = true;
      } catch (_) {
        firstError ??= 'The report card batch did not sync. It will retry.';
        remainingReports.add(item);
        reportsStopped = true;
      }
    }

    final remaining = AcademicsOutbox(
      diary: remainingDiary,
      grading: remainingGrading,
      reportCards: remainingReports,
    );
    outbox.write(remaining);
    return AcademicsFlushResult(
      sent: sent,
      pending: remaining.pendingCount,
      lastError: firstError,
    );
  }

}

/// Parent-facing diary source. It never sends a staff bearer token; the opaque
/// parent session token goes in X-Parent-Session and the server checks the real
/// guardian-child link.
abstract interface class ParentDiaryDataSource {
  Future<ParentDiaryPage> loadDiary({required String guardianId, required String childId, required String sessionToken});
  Future<ParentDiaryEntry> markRead(String entryId, {required String guardianId, required String childId, required String sessionToken, required String operationId});
}

class UnavailableParentDiaryDataSource implements ParentDiaryDataSource {
  const UnavailableParentDiaryDataSource();

  Never _unavailable() => throw const AcademicsRepositoryException('unavailable', 'The parent diary is not connected to a server.');

  @override
  Future<ParentDiaryPage> loadDiary({required String guardianId, required String childId, required String sessionToken}) async => _unavailable();
  @override
  Future<ParentDiaryEntry> markRead(String entryId, {required String guardianId, required String childId, required String sessionToken, required String operationId}) async => _unavailable();
}

class HttpParentDiaryDataSource implements ParentDiaryDataSource {
  HttpParentDiaryDataSource({required this.baseUrl, HttpClient? client, this.timeout = const Duration(seconds: 15)})
      : _client = client ?? HttpClient();

  final Uri baseUrl;
  final Duration timeout;
  final HttpClient _client;

  Future<Map<String, Object?>> _send(String method, String path, {required String sessionToken, Map<String, Object?>? body}) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (sessionToken.trim().isNotEmpty) request.headers.set('X-Parent-Session', sessionToken.trim());
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        throw AcademicsRepositoryException(_text(map['code']).trim().isEmpty ? 'request_failed' : _text(map['code']).trim(), _text(map['detail']).trim().isEmpty ? 'The parent diary request was refused.' : _text(map['detail']).trim());
      }
      if (decoded is! Map) throw const AcademicsRepositoryException('bad_response', 'The server sent no parent diary record.');
      return Map<String, Object?>.from(decoded);
    } on AcademicsRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const AcademicsRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const AcademicsRepositoryException('offline', 'This device cannot reach the server.');
    } on FormatException {
      throw const AcademicsRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }

  @override
  Future<ParentDiaryPage> loadDiary({required String guardianId, required String childId, required String sessionToken}) async {
    final body = await _send('GET', '/v1/academics/parent/diary?guardianId=${Uri.encodeQueryComponent(guardianId)}&childId=${Uri.encodeQueryComponent(childId)}', sessionToken: sessionToken);
    return ParentDiaryPage.fromJson(body);
  }

  @override
  Future<ParentDiaryEntry> markRead(String entryId, {required String guardianId, required String childId, required String sessionToken, required String operationId}) async {
    final body = await _send('POST', '/v1/academics/parent/diary/${Uri.encodeComponent(entryId)}/read', sessionToken: sessionToken, body: <String, Object?>{'guardianId': guardianId, 'childId': childId, 'operationId': operationId});
    return ParentDiaryEntry.fromJson(body);
  }
}

String _text(Object? value) => value == null ? '' : '$value';

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];
