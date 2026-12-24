import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'timetable_models.dart';

class TimetableRepositoryException implements Exception {
  const TimetableRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isConflict => code == 'timetable_conflict' || code == 'calendar_conflict' || code == 'assessment_conflict';

  @override
  String toString() => message;
}

/// Server side of the timetable family (FAM-04).
abstract interface class TimetableDataSource {
  Future<TimetableView> loadTimetable();
  Future<TimetableView> publishTimetable(TimetablePublishDraft draft);
  Future<CalendarView> loadCalendar();
  Future<CalendarView> saveCalendar(AcademicCalendar calendar, {required String operationId});
  Future<ClosureResult> addClosure({required String operationId, required String date, required String reason});
  Future<TeachingDays> teachingDays({required String from, required String to});
  Future<TimingWindow> effectiveTiming(String date);
  Future<AssessmentView> loadAssessments();
  Future<AssessmentView> saveAssessments(List<AssessmentCycle> cycles, {required String operationId});
}

class UnavailableTimetableDataSource implements TimetableDataSource {
  const UnavailableTimetableDataSource();

  Never _unavailable() => throw const TimetableRepositoryException(
        'unavailable',
        'Timetable and calendar are not connected. Check the server address and try again.',
      );

  @override
  Future<TimetableView> loadTimetable() async => _unavailable();
  @override
  Future<TimetableView> publishTimetable(TimetablePublishDraft draft) async => _unavailable();
  @override
  Future<CalendarView> loadCalendar() async => _unavailable();
  @override
  Future<CalendarView> saveCalendar(AcademicCalendar calendar, {required String operationId}) async => _unavailable();
  @override
  Future<ClosureResult> addClosure({required String operationId, required String date, required String reason}) async => _unavailable();
  @override
  Future<TeachingDays> teachingDays({required String from, required String to}) async => _unavailable();
  @override
  Future<TimingWindow> effectiveTiming(String date) async => _unavailable();
  @override
  Future<AssessmentView> loadAssessments() async => _unavailable();
  @override
  Future<AssessmentView> saveAssessments(List<AssessmentCycle> cycles, {required String operationId}) async => _unavailable();
}

/// Timetable, calendar and assessment routes over HTTPS. The bearer token
/// supplies tenant, branch, actor and marks permission; the server validates
/// every command and rejects clashes before publish.
class HttpTimetableDataSource implements TimetableDataSource {
  HttpTimetableDataSource({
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
  Future<TimetableView> loadTimetable() async {
    final body = await _send('GET', '/v1/timetable?$_branchQuery');
    return TimetableView.fromJson(body);
  }

  @override
  Future<TimetableView> publishTimetable(TimetablePublishDraft draft) async {
    final body = await _send('POST', '/v1/timetable/publish', <String, Object?>{
      'branchId': branchId,
      ...draft.toJson(),
    });
    return TimetableView.fromJson(body);
  }

  @override
  Future<CalendarView> loadCalendar() async {
    final body = await _send('GET', '/v1/timetable/calendar?$_branchQuery');
    return CalendarView.fromJson(body);
  }

  @override
  Future<CalendarView> saveCalendar(AcademicCalendar calendar, {required String operationId}) async {
    final body = await _send('PUT', '/v1/timetable/calendar', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      ...calendar.toJson(),
    });
    return CalendarView.fromJson(body);
  }

  @override
  Future<ClosureResult> addClosure({required String operationId, required String date, required String reason}) async {
    final body = await _send('POST', '/v1/timetable/calendar/closures', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'date': date,
      'reason': reason,
    });
    return ClosureResult.fromJson(body);
  }

  @override
  Future<TeachingDays> teachingDays({required String from, required String to}) async {
    final body = await _send(
      'GET',
      '/v1/timetable/calendar/teaching-days?$_branchQuery'
      '&from=${Uri.encodeQueryComponent(from)}&to=${Uri.encodeQueryComponent(to)}',
    );
    return TeachingDays.fromJson(body);
  }

  @override
  Future<TimingWindow> effectiveTiming(String date) async {
    final body = await _send(
      'GET',
      '/v1/timetable/calendar/timings?$_branchQuery&date=${Uri.encodeQueryComponent(date)}',
    );
    return TimingWindow.fromJson(body);
  }

  @override
  Future<AssessmentView> loadAssessments() async {
    final body = await _send('GET', '/v1/timetable/assessments?$_branchQuery');
    return AssessmentView.fromJson(body);
  }

  @override
  Future<AssessmentView> saveAssessments(List<AssessmentCycle> cycles, {required String operationId}) async {
    final body = await _send('PUT', '/v1/timetable/assessments', <String, Object?>{
      'branchId': branchId,
      'operationId': operationId,
      'cycles': [for (final cycle in cycles) cycle.toJson()],
    });
    return AssessmentView.fromJson(body);
  }

  Future<Map<String, Object?>> _send(String method, String path, [Map<String, Object?>? body]) async {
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
        throw TimetableRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                  ? 'permission_denied'
                  : 'request_failed')
              : code,
          detail.isEmpty ? 'The server refused the timetable request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const TimetableRepositoryException('bad_response', 'The server sent no timetable record.');
      }
      return Map<String, Object?>.from(decoded);
    } on TimetableRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const TimetableRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const TimetableRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const TimetableRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const TimetableRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

class QueuedCalendarSave {
  const QueuedCalendarSave({required this.operationId, required this.calendar});

  final String operationId;
  final AcademicCalendar calendar;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'calendar': calendar.toJson(),
      };

  factory QueuedCalendarSave.fromJson(Map<String, Object?> json) => QueuedCalendarSave(
        operationId: _text(json['operationId']),
        calendar: AcademicCalendar.fromJson(_map(json['calendar'])),
      );
}

class QueuedAssessmentsSave {
  const QueuedAssessmentsSave({required this.operationId, required this.cycles});

  final String operationId;
  final List<AssessmentCycle> cycles;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'cycles': [for (final cycle in cycles) cycle.toJson()],
      };

  factory QueuedAssessmentsSave.fromJson(Map<String, Object?> json) => QueuedAssessmentsSave(
        operationId: _text(json['operationId']),
        cycles: [
          for (final item in _maps(json['cycles'])) AssessmentCycle.fromJson(item),
        ],
      );
}

class QueuedClosure {
  const QueuedClosure({required this.operationId, required this.date, required this.reason});

  final String operationId;
  final String date;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'date': date,
        'reason': reason,
      };

  factory QueuedClosure.fromJson(Map<String, Object?> json) => QueuedClosure(
        operationId: _text(json['operationId']),
        date: _text(json['date']),
        reason: _text(json['reason']),
      );
}

class TimetableOutbox {
  TimetableOutbox({
    List<TimetablePublishDraft>? publish,
    List<QueuedCalendarSave>? calendars,
    List<QueuedAssessmentsSave>? assessments,
    List<QueuedClosure>? closures,
  })  : publish = publish ?? <TimetablePublishDraft>[],
        calendars = calendars ?? <QueuedCalendarSave>[],
        assessments = assessments ?? <QueuedAssessmentsSave>[],
        closures = closures ?? <QueuedClosure>[];

  final List<TimetablePublishDraft> publish;
  final List<QueuedCalendarSave> calendars;
  final List<QueuedAssessmentsSave> assessments;
  final List<QueuedClosure> closures;

  int get pendingCount => publish.length + calendars.length + assessments.length + closures.length;

  Map<String, Object?> toJson() => <String, Object?>{
        'publish': [for (final item in publish) item.toJson()],
        'calendars': [for (final item in calendars) item.toJson()],
        'assessments': [for (final item in assessments) item.toJson()],
        'closures': [for (final item in closures) item.toJson()],
      };

  factory TimetableOutbox.fromJson(Map<String, Object?> json) => TimetableOutbox(
        publish: [
          for (final item in _maps(json['publish'])) TimetablePublishDraft.fromJson(item),
        ],
        calendars: [
          for (final item in _maps(json['calendars'])) QueuedCalendarSave.fromJson(item),
        ],
        assessments: [
          for (final item in _maps(json['assessments'])) QueuedAssessmentsSave.fromJson(item),
        ],
        closures: [
          for (final item in _maps(json['closures'])) QueuedClosure.fromJson(item),
        ],
      );
}

/// Local outbox used by the repository. The workspace store persists the same
/// JSON in `workspace_meta`.
abstract interface class TimetableOutboxStore {
  TimetableOutbox read();
  void write(TimetableOutbox outbox);
}

class MemoryTimetableOutboxStore implements TimetableOutboxStore {
  TimetableOutbox _outbox = TimetableOutbox();

  @override
  TimetableOutbox read() => TimetableOutbox.fromJson(_outbox.toJson());

  @override
  void write(TimetableOutbox outbox) {
    _outbox = TimetableOutbox.fromJson(outbox.toJson());
  }
}

class TimetableFlushResult {
  const TimetableFlushResult({
    required this.sent,
    required this.pending,
    this.lastError,
    this.lastErrorCode,
  });

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode?.contains('conflict') == true;
}

/// Applies T1 offline rules: writes queue with a stable operation id, a
/// repeated tap replaces the queued item instead of adding a duplicate, and a
/// failed queue keeps its remaining work without blocking other queues.
class TimetableRepository {
  TimetableRepository({required this.source, TimetableOutboxStore? outbox})
      : outbox = outbox ?? MemoryTimetableOutboxStore();

  final TimetableDataSource source;
  final TimetableOutboxStore outbox;

  Future<TimetableView> loadTimetable() => source.loadTimetable();
  Future<TimetableView> publishTimetable(TimetablePublishDraft draft) => source.publishTimetable(draft);
  Future<CalendarView> loadCalendar() => source.loadCalendar();
  Future<CalendarView> saveCalendar(AcademicCalendar calendar, {required String operationId}) =>
      source.saveCalendar(calendar, operationId: operationId);
  Future<ClosureResult> addClosure({required String operationId, required String date, required String reason}) =>
      source.addClosure(operationId: operationId, date: date, reason: reason);
  Future<TeachingDays> teachingDays({required String from, required String to}) =>
      source.teachingDays(from: from, to: to);
  Future<TimingWindow> effectiveTiming(String date) => source.effectiveTiming(date);
  Future<AssessmentView> loadAssessments() => source.loadAssessments();
  Future<AssessmentView> saveAssessments(List<AssessmentCycle> cycles, {required String operationId}) =>
      source.saveAssessments(cycles, operationId: operationId);

  TimetableOutbox pending() => outbox.read();

  void _upsert<T>(List<T> items, String operationId, String Function(T) idOf, T value) {
    final index = items.indexWhere((item) => idOf(item) == operationId);
    if (index >= 0) {
      items[index] = value;
    } else {
      items.add(value);
    }
  }

  Future<TimetableFlushResult> queueTimetablePublish(TimetablePublishDraft draft) async {
    final pending = outbox.read();
    _upsert(pending.publish, draft.operationId, (item) => item.operationId, draft);
    outbox.write(pending);
    return syncPending();
  }

  Future<TimetableFlushResult> queueCalendarSave(AcademicCalendar calendar, {required String operationId}) async {
    final pending = outbox.read();
    _upsert(
      pending.calendars,
      operationId,
      (item) => item.operationId,
      QueuedCalendarSave(operationId: operationId, calendar: calendar),
    );
    outbox.write(pending);
    return syncPending();
  }

  Future<TimetableFlushResult> queueAssessments(List<AssessmentCycle> cycles, {required String operationId}) async {
    final pending = outbox.read();
    _upsert(
      pending.assessments,
      operationId,
      (item) => item.operationId,
      QueuedAssessmentsSave(operationId: operationId, cycles: cycles),
    );
    outbox.write(pending);
    return syncPending();
  }

  Future<TimetableFlushResult> queueClosure({
    required String operationId,
    required String date,
    required String reason,
  }) async {
    final pending = outbox.read();
    _upsert(
      pending.closures,
      operationId,
      (item) => item.operationId,
      QueuedClosure(operationId: operationId, date: date, reason: reason),
    );
    outbox.write(pending);
    return syncPending();
  }

  Future<TimetableFlushResult> syncPending() async {
    final pending = outbox.read();
    var sent = 0;
    String? firstError;
    String? firstErrorCode;

    final remainingPublish = <TimetablePublishDraft>[];
    var publishStopped = false;
    for (final item in pending.publish) {
      if (publishStopped) {
        remainingPublish.add(item);
        continue;
      }
      try {
        await source.publishTimetable(item);
        sent++;
      } on TimetableRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        remainingPublish.add(item);
        publishStopped = true;
      } catch (_) {
        firstError ??= 'The timetable did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remainingPublish.add(item);
        publishStopped = true;
      }
    }

    final remainingCalendars = <QueuedCalendarSave>[];
    var calendarStopped = false;
    for (final item in pending.calendars) {
      if (calendarStopped) {
        remainingCalendars.add(item);
        continue;
      }
      try {
        await source.saveCalendar(item.calendar, operationId: item.operationId);
        sent++;
      } on TimetableRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        remainingCalendars.add(item);
        calendarStopped = true;
      } catch (_) {
        firstError ??= 'The calendar did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remainingCalendars.add(item);
        calendarStopped = true;
      }
    }

    final remainingAssessments = <QueuedAssessmentsSave>[];
    var assessmentStopped = false;
    for (final item in pending.assessments) {
      if (assessmentStopped) {
        remainingAssessments.add(item);
        continue;
      }
      try {
        await source.saveAssessments(item.cycles, operationId: item.operationId);
        sent++;
      } on TimetableRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        remainingAssessments.add(item);
        assessmentStopped = true;
      } catch (_) {
        firstError ??= 'The assessment plan did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remainingAssessments.add(item);
        assessmentStopped = true;
      }
    }

    final remainingClosures = <QueuedClosure>[];
    var closureStopped = false;
    for (final item in pending.closures) {
      if (closureStopped) {
        remainingClosures.add(item);
        continue;
      }
      try {
        await source.addClosure(operationId: item.operationId, date: item.date, reason: item.reason);
        sent++;
      } on TimetableRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        remainingClosures.add(item);
        closureStopped = true;
      } catch (_) {
        firstError ??= 'The closure notice did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remainingClosures.add(item);
        closureStopped = true;
      }
    }

    final remaining = TimetableOutbox(
      publish: remainingPublish,
      calendars: remainingCalendars,
      assessments: remainingAssessments,
      closures: remainingClosures,
    );
    outbox.write(remaining);
    return TimetableFlushResult(
      sent: sent,
      pending: remaining.pendingCount,
      lastError: firstError,
      lastErrorCode: firstErrorCode,
    );
  }
}

String _text(Object? value) => value == null ? '' : '$value';

Map<String, Object?> _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : const <String, Object?>{};

List<Map<String, Object?>> _maps(Object? value) => [
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];
