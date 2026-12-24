import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'teacher_models.dart';

class TeacherRepositoryException implements Exception {
  const TeacherRepositoryException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Server side of the teacher app: today view, marks sheet and revision publish.
abstract interface class TeacherDataSource {
  Future<TeacherDay> loadToday();

  Future<MarksSheet> loadMarks({
    required String classGroupId,
    required String assessmentId,
  });

  Future<void> submitMarks(PendingMarkSync operation);
}

/// Honest source when no teacher server address is configured.
class UnavailableTeacherDataSource implements TeacherDataSource {
  const UnavailableTeacherDataSource();

  Never _unavailable() => throw const TeacherRepositoryException(
        'unavailable',
        'The teacher app is not connected. Check the server address and try again.',
      );

  @override
  Future<TeacherDay> loadToday() async => _unavailable();

  @override
  Future<MarksSheet> loadMarks({
    required String classGroupId,
    required String assessmentId,
  }) async =>
      _unavailable();

  @override
  Future<void> submitMarks(PendingMarkSync operation) async => _unavailable();
}

/// The teacher routes over HTTPS. The bearer token supplies tenant, branch,
/// actor and permission; the server still validates every revision.
class HttpTeacherDataSource implements TeacherDataSource {
  HttpTeacherDataSource({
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
  Future<TeacherDay> loadToday() async {
    final now = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${now.year}-${two(now.month)}-${two(now.day)}';
    final body = await _send(
      'GET',
      '/v1/teacher/today?branchId=${Uri.encodeQueryComponent(branchId)}&date=$date',
    );
    return _parseDay(body);
  }

  @override
  Future<MarksSheet> loadMarks({
    required String classGroupId,
    required String assessmentId,
  }) async {
    final body = await _send(
      'GET',
      '/v1/teacher/marks?branchId=${Uri.encodeQueryComponent(branchId)}'
      '&classGroupId=${Uri.encodeQueryComponent(classGroupId)}'
      '&assessmentId=${Uri.encodeQueryComponent(assessmentId)}',
    );
    return _parseSheet(body);
  }

  @override
  Future<void> submitMarks(PendingMarkSync operation) async {
    await _send('POST', '/v1/teacher/marks', <String, Object?>{
      'branchId': branchId,
      'classGroupId': operation.classGroupId,
      'assessmentId': operation.assessmentId,
      'revision': operation.revision,
      'marks': <String, Object?>{
        for (final entry in operation.marks.entries) entry.key: entry.value,
      },
      'reason': operation.reason,
      'operationId': operation.operationId,
    });
  }

  TeacherDay _parseDay(Map<String, Object?> raw) {
    final periods = <TeacherPeriod>[];
    final rawPeriods = raw['periods'];
    if (rawPeriods is List) {
      for (final item in rawPeriods) {
        if (item is! Map) continue;
        final period = Map<String, Object?>.from(item);
        periods.add(TeacherPeriod(
          id: _text(period['id']),
          classGroupId: _text(period['classGroupId']),
          classLabel: _text(period['classLabel']),
          subject: _text(period['subject']),
          startsAt: _text(period['startsAt']),
          assessmentId: _optionalText(period['assessmentId']),
          assessmentTitle: _optionalText(period['assessmentTitle']),
        ));
      }
    }
    final tasks = <TeacherTask>[];
    final rawTasks = raw['tasks'];
    if (rawTasks is List) {
      for (final item in rawTasks) {
        if (item is! Map) continue;
        final task = Map<String, Object?>.from(item);
        tasks.add(TeacherTask(
          id: _text(task['id']),
          title: _text(task['title']),
          detail: _text(task['detail']),
          done: task['done'] == true,
        ));
      }
    }
    return TeacherDay(
      teacherName: _text(raw['teacherName']),
      dateLabel: _text(raw['dateLabel']),
      periods: periods,
      tasks: tasks,
    );
  }

  MarksSheet _parseSheet(Map<String, Object?> raw) {
    final students = <TeacherStudent>[];
    final rawStudents = raw['students'];
    if (rawStudents is List) {
      for (final item in rawStudents) {
        if (item is! Map) continue;
        final student = Map<String, Object?>.from(item);
        students.add(TeacherStudent(
          id: _text(student['id']),
          name: _text(student['name']),
          rollNumber: _text(student['rollNumber']),
        ));
      }
    }
    final revisions = <MarkRevision>[];
    final rawRevisions = raw['revisions'];
    if (rawRevisions is List) {
      for (final item in rawRevisions) {
        if (item is! Map) continue;
        final revision = Map<String, Object?>.from(item);
        final marks = <String, int?>{};
        final rawMarks = revision['marks'];
        if (rawMarks is Map) {
          for (final entry in rawMarks.entries) {
            final value = entry.value;
            marks['${entry.key}'] = value is num ? value.toInt() : null;
          }
        }
        revisions.add(MarkRevision(
          revision: _int(revision['revision']),
          marks: marks,
          publishedAt: _date(revision['publishedAt']) ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          publishedBy: _text(revision['publishedBy']),
          reason: _text(revision['reason']),
        ));
      }
    }
    return MarksSheet(
      classGroupId: _text(raw['classGroupId']),
      assessmentId: _text(raw['assessmentId']),
      classLabel: _text(raw['classLabel']),
      subject: _text(raw['subject']),
      title: _text(raw['title']),
      maxMarks: _int(raw['maxMarks']),
      students: students,
      revisions: revisions,
    );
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
        throw TeacherRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the teacher request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const TeacherRepositoryException('bad_response', 'The server sent no teacher record.');
      }
      return Map<String, Object?>.from(decoded);
    } on TeacherRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const TeacherRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const TeacherRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const TeacherRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const TeacherRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

String _text(Object? value) => value == null ? '' : '$value';

String? _optionalText(Object? value) {
  final text = _text(value);
  return text.isEmpty ? null : text;
}

int _int(Object? value) => value is num ? value.toInt() : 0;

DateTime? _date(Object? value) {
  final text = _text(value).trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toUtc();
}

/// Local queue of marks revisions that still need to reach the server.
abstract interface class TeacherOutboxStore {
  Future<List<PendingMarkSync>> load();

  Future<void> save(List<PendingMarkSync> pending);
}

class MemoryTeacherOutboxStore implements TeacherOutboxStore {
  List<PendingMarkSync> _pending = <PendingMarkSync>[];

  @override
  Future<List<PendingMarkSync>> load() async => List<PendingMarkSync>.unmodifiable(_pending);

  @override
  Future<void> save(List<PendingMarkSync> pending) async {
    _pending = List<PendingMarkSync>.from(pending);
  }
}

/// Persists the pending marks queue in the local workspace database under one
/// `workspace_meta` key, so offline marks survive an app restart.
class WorkspaceTeacherOutboxStore implements TeacherOutboxStore {
  WorkspaceTeacherOutboxStore({
    required OutboxExecute execute,
    required OutboxSelect select,
  })  : _execute = execute,
        _select = select;

  static const key = 'teacher.marks_outbox';

  final OutboxExecute _execute;
  final OutboxSelect _select;

  @override
  Future<List<PendingMarkSync>> load() async {
    final rows = _select('SELECT value FROM workspace_meta WHERE key = ?', <Object?>[key]);
    if (rows.isEmpty) return <PendingMarkSync>[];
    try {
      final decoded = jsonDecode('${rows.first['value'] ?? ''}');
      if (decoded is! List) return <PendingMarkSync>[];
      return decoded
          .whereType<Map>()
          .map((item) => PendingMarkSync.fromJson(Map<String, Object?>.from(item)))
          .toList(growable: false);
    } catch (_) {
      return <PendingMarkSync>[];
    }
  }

  @override
  Future<void> save(List<PendingMarkSync> pending) async {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      <Object?>[
        key,
        jsonEncode([for (final item in pending) item.toJson()]),
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }
}

/// Applies revision rules and keeps every publish attempt in the local queue
/// until the server accepts it. A failed send never drops the entry.
class TeacherRepository {
  TeacherRepository({
    required this.source,
    TeacherOutboxStore? outbox,
    DateTime Function()? clock,
  })  : outbox = outbox ?? MemoryTeacherOutboxStore(),
        _clock = clock ?? DateTime.now;

  final TeacherDataSource source;
  final TeacherOutboxStore outbox;
  final DateTime Function() _clock;

  Future<TeacherDay> loadToday() async {
    try {
      return await source.loadToday();
    } on TeacherRepositoryException {
      rethrow;
    } catch (_) {
      throw const TeacherRepositoryException(
        'load_failed',
        'The today view did not load. Check the connection and try again.',
      );
    }
  }

  Future<MarksSheet> loadMarks({
    required String classGroupId,
    required String assessmentId,
  }) async {
    try {
      return await source.loadMarks(
        classGroupId: classGroupId,
        assessmentId: assessmentId,
      );
    } on TeacherRepositoryException {
      rethrow;
    } catch (_) {
      throw const TeacherRepositoryException(
        'load_failed',
        'The marks sheet did not load. Check the connection and try again.',
      );
    }
  }

  /// Publishes or saves a new revision, queues the sync entry first, then tries
  /// to send it. A failed send stays in the queue for a later retry.
  Future<MarkRevision> publishMarks({
    required MarksSheet sheet,
    required String actor,
    String? reason,
  }) async {
    final revision = sheet.publish(
      actor: actor,
      reason: reason,
      at: _clock(),
    );
    final pending = PendingMarkSync(
      operationId: newTeacherOperationId(),
      classGroupId: sheet.classGroupId,
      assessmentId: sheet.assessmentId,
      revision: revision.revision,
      marks: revision.marks,
      reason: revision.reason,
      publishedAt: revision.publishedAt,
      publishedBy: revision.publishedBy,
    );
    final queue = List<PendingMarkSync>.from(await outbox.load());
    queue.add(pending);
    await outbox.save(queue);
    await syncPending();
    return revision;
  }

  Future<List<PendingMarkSync>> pending() => outbox.load();

  /// Sends queued revisions in order. The first failure keeps that entry and
  /// every entry after it; accepted entries are removed exactly once.
  Future<int> syncPending() async {
    final queue = await outbox.load();
    if (queue.isEmpty) return 0;
    final remaining = <PendingMarkSync>[];
    var sent = 0;
    for (var i = 0; i < queue.length; i++) {
      final operation = queue[i];
      try {
        await source.submitMarks(operation);
        sent++;
      } catch (_) {
        remaining.addAll(queue.sublist(i));
        break;
      }
    }
    await outbox.save(remaining);
    return sent;
  }
}

String newTeacherOperationId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}
