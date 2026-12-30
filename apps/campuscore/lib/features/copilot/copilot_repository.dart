import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'copilot_models.dart';

class CopilotRepositoryException implements Exception {
  const CopilotRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);
  bool get isPermissionDenied => code == 'permission_denied' || code == 'permission_denied_action' || code == 'branch_scope' || code == 'tenant_scope';

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'invalid_request', 'operation_conflict', 'state_conflict', 'not_found',
  'plan_already_decided', 'plan_not_executed', 'forbidden_action',
  'not_asker', 'suspicious_value', 'injection_detected', 'conflict',
};

/// Online-only transport for the copilot routes. Nothing is queued or faked
/// offline; tests supply a fake source with the same shape.
abstract interface class CopilotDataSource {
  Future<Map<String, Object?>> loadOverview();
  Future<Map<String, Object?>> loadThread(String threadId);
  Future<Map<String, Object?>> ask(Map<String, Object?> body);
  Future<Map<String, Object?>> decide(String planId, Map<String, Object?> body);
  Future<Map<String, Object?>> undo(String planId, Map<String, Object?> body);
  Future<Map<String, Object?>> upsertSkill(Map<String, Object?> body);
}

class UnavailableCopilotDataSource implements CopilotDataSource {
  const UnavailableCopilotDataSource();

  Never _unavailable() => throw const CopilotRepositoryException(
        'unavailable',
        'The copilot service is not connected. Check the server address and try again.',
      );

  @override
  Future<Map<String, Object?>> loadOverview() async => _unavailable();
  @override
  Future<Map<String, Object?>> loadThread(String threadId) async => _unavailable();
  @override
  Future<Map<String, Object?>> ask(Map<String, Object?> body) async => _unavailable();
  @override
  Future<Map<String, Object?>> decide(String planId, Map<String, Object?> body) async => _unavailable();
  @override
  Future<Map<String, Object?>> undo(String planId, Map<String, Object?> body) async => _unavailable();
  @override
  Future<Map<String, Object?>> upsertSkill(Map<String, Object?> body) async => _unavailable();
}

class HttpCopilotDataSource implements CopilotDataSource {
  HttpCopilotDataSource({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 20),
  })  : _token = token,
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<Map<String, Object?>> loadOverview() =>
      _send('GET', '/v1/copilot?branchId=${Uri.encodeQueryComponent(branchId)}');

  @override
  Future<Map<String, Object?>> loadThread(String threadId) => _send(
        'GET',
        '/v1/copilot/threads/${Uri.encodeComponent(threadId)}?branchId=${Uri.encodeQueryComponent(branchId)}',
      );

  @override
  Future<Map<String, Object?>> ask(Map<String, Object?> body) => _send('POST', '/v1/copilot/ask', <String, Object?>{
        'branchId': branchId,
        ...body,
      });

  @override
  Future<Map<String, Object?>> decide(String planId, Map<String, Object?> body) => _send(
        'POST',
        '/v1/copilot/plans/${Uri.encodeComponent(planId)}/decision',
        <String, Object?>{'branchId': branchId, ...body},
      );

  @override
  Future<Map<String, Object?>> undo(String planId, Map<String, Object?> body) => _send(
        'POST',
        '/v1/copilot/plans/${Uri.encodeComponent(planId)}/undo',
        <String, Object?>{'branchId': branchId, ...body},
      );

  @override
  Future<Map<String, Object?>> upsertSkill(Map<String, Object?> body) => _send(
        'POST',
        '/v1/copilot/skills',
        <String, Object?>{'branchId': branchId, ...body},
      );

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
        throw CopilotRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the copilot request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const CopilotRepositoryException('bad_response', 'The server sent no copilot record.');
      }
      return Map<String, Object?>.from(decoded);
    } on CopilotRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const CopilotRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const CopilotRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const CopilotRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const CopilotRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

/// Copilot repository. Questions, plan decisions and skill changes are
/// online-only: nothing is queued or faked offline. The last saved overview
/// and thread views stay in memory so an offline open still shows the history
/// and the last fallback badge.
class CopilotRepository {
  CopilotRepository({required this.source});

  final CopilotDataSource source;

  CopilotOverview? _overview;
  final Map<String, CopilotThreadView> _threads = <String, CopilotThreadView>{};
  bool servedFromCache = false;
  String? cachedThreadId;

  Future<CopilotOverview> loadOverview() async {
    try {
      final overview = CopilotOverview.fromJson(await source.loadOverview());
      _overview = overview;
      servedFromCache = false;
      return overview;
    } on CopilotRepositoryException catch (error) {
      final saved = _overview;
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        return saved;
      }
      rethrow;
    }
  }

  Future<CopilotThreadView> loadThread(String threadId) async {
    try {
      final view = CopilotThreadView.fromJson(await source.loadThread(threadId));
      _threads[threadId] = view;
      servedFromCache = false;
      cachedThreadId = null;
      return view;
    } on CopilotRepositoryException catch (error) {
      final saved = _threads[threadId];
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        cachedThreadId = threadId;
        return saved;
      }
      rethrow;
    }
  }

  void rememberThread(CopilotThreadView view, {CopilotMessage? userMessage, CopilotAnswer? answer}) {
    final messages = <CopilotMessage>[...view.messages];
    if (userMessage != null) messages.add(userMessage);
    if (answer != null) {
      messages.add(CopilotMessage(
        id: answer.id,
        threadId: view.thread.id,
        role: 'assistant',
        language: answer.language,
        text: answer.text,
        answer: answer,
      ));
    }
    _threads[view.thread.id] = CopilotThreadView(thread: view.thread, messages: messages);
  }

  CopilotThreadView? thread(String threadId) => _threads[threadId];

  Future<CopilotAskResult> ask({
    required String operationId,
    String threadId = '',
    required String question,
    String language = 'en',
    String skill = '',
  }) async {
    final body = <String, Object?>{
      'operationId': operationId,
      'question': question.trim(),
      if (threadId.trim().isNotEmpty) 'threadId': threadId.trim(),
      if (language.trim().isNotEmpty) 'language': language.trim(),
      if (skill.trim().isNotEmpty) 'skill': skill.trim(),
    };
    final result = CopilotAskResult.fromJson(await source.ask(body));
    final existing = _threads[result.threadId] ?? CopilotThreadView(thread: CopilotThread(id: result.threadId, title: question.trim().length > 60 ? '${question.trim().substring(0, 60)}…' : question.trim(), language: language));
    rememberThread(existing, userMessage: result.userMessage, answer: result.answer);
    return result;
  }

  Future<CopilotActionPlan> decide({
    required String operationId,
    required String planId,
    required String decision,
  }) async {
    final body = await source.decide(planId, <String, Object?>{'operationId': operationId, 'decision': decision});
    return CopilotActionPlan.fromJson(body);
  }

  Future<CopilotActionPlan> undo({required String operationId, required String planId}) async {
    final body = await source.undo(planId, <String, Object?>{'operationId': operationId});
    return CopilotActionPlan.fromJson(body);
  }

  Future<CopilotSkill> upsertSkill({
    required String operationId,
    required String key,
    required String name,
    required String prompt,
    required List<String> roles,
    required List<String> metrics,
    List<String> actions = const <String>[],
    bool enabled = true,
    int confidenceThreshold = 0,
  }) async {
    final body = await source.upsertSkill(<String, Object?>{
      'operationId': operationId,
      'key': key.trim().toLowerCase(),
      'name': name.trim(),
      'prompt': prompt.trim(),
      'roles': roles,
      'metrics': metrics,
      if (actions.isNotEmpty) 'actions': actions,
      'enabled': enabled,
      if (confidenceThreshold > 0) 'confidenceThreshold': confidenceThreshold,
    });
    return CopilotSkill.fromJson(body);
  }
}
