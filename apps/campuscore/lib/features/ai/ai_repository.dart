import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../copilot/copilot_models.dart';
import 'ai_models.dart';

class AiRepositoryException implements Exception {
  const AiRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'ai_disabled', 'skill_not_found', 'skill_disabled', 'role_not_allowed', 'provider_unavailable',
  'budget_exceeded', 'skill_budget_exceeded', 'user_budget_exceeded', 'already_reviewed',
  'operation_conflict', 'state_conflict', 'invalid_request', 'not_found',
};

abstract interface class AiDataSource {
  Future<AiOverview> loadOverview();

  /// Runs one AI command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload);

  Future<List<CopilotThread>> loadCopilotThreads();
  Future<CopilotThread> loadCopilotThread(String threadId);
  Future<CopilotAskResult> askCopilot({required String threadId, required String question});
}

const Map<String, String> _commandPaths = <String, String>{
  'settings_update': '/v1/ai/settings',
  'provider_upsert': '/v1/ai/providers',
  'skill_upsert': '/v1/ai/skills',
  'gateway_invoke': '/v1/ai/gateway/invoke',
  'draft_review': '/v1/ai/drafts/{id}/review',
};

class UnavailableAiDataSource implements AiDataSource {
  const UnavailableAiDataSource();

  Never _unavailable() => throw const AiRepositoryException(
        'unavailable',
        'The AI service is not connected. Check the server address and try again.',
      );

  @override
  Future<AiOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => _unavailable();

  @override
  Future<List<CopilotThread>> loadCopilotThreads() async => _unavailable();

  @override
  Future<CopilotThread> loadCopilotThread(String threadId) async => _unavailable();

  @override
  Future<CopilotAskResult> askCopilot({required String threadId, required String question}) async => _unavailable();
}

class HttpAiDataSource implements AiDataSource {
  HttpAiDataSource({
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
  Future<AiOverview> loadOverview() async {
    final body = await _send('GET', '/v1/ai?branchId=${Uri.encodeQueryComponent(branchId)}');
    return AiOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) {
    final body = switch (kind) {
      'settings_update' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'killSwitch': payload['killSwitch'] == true,
          'monthlyCapMinor': payload['monthlyCapMinor'] ?? 0,
          'userMonthlyCapMinor': payload['userMonthlyCapMinor'] ?? 0,
          'redactionRules': payload['redactionRules'] is List ? payload['redactionRules'] : const <Object?>[],
        },
      'provider_upsert' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          if ('${payload['id'] ?? ''}'.trim().isNotEmpty) 'id': '${payload['id']}'.trim(),
          'name': payload['name'] ?? '',
          'mode': payload['mode'] ?? 'local',
          'adapter': payload['adapter'] ?? 'local-rules',
          'model': payload['model'] ?? '',
          'inputMinorPer1k': payload['inputMinorPer1k'] ?? 0,
          'outputMinorPer1k': payload['outputMinorPer1k'] ?? 0,
          'enabled': payload['enabled'] != false,
        },
      'skill_upsert' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'key': payload['key'] ?? '',
          'name': payload['name'] ?? '',
          'roles': payload['roles'] is List ? payload['roles'] : const <Object?>[],
          'dataScopes': payload['dataScopes'] is List ? payload['dataScopes'] : const <Object?>[],
          'providerId': payload['providerId'] ?? '',
          'monthlyBudgetMinor': payload['monthlyBudgetMinor'] ?? 0,
          'enabled': payload['enabled'] != false,
        },
      'gateway_invoke' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'skill': payload['skill'] ?? '',
          'prompt': payload['prompt'] ?? '',
          'documents': payload['documents'] is List ? payload['documents'] : const <Object?>[],
        },
      'draft_review' => <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'decision': payload['decision'] ?? '',
          'note': payload['note'] ?? '',
          'editedOutput': payload['editedOutput'] ?? '',
        },
      _ => throw AiRepositoryException('bad_command', 'The AI command type ($kind) is unknown.'),
    };
    return _send('POST', _pathFor(kind, payload), body);
  }

  @override
  Future<List<CopilotThread>> loadCopilotThreads() async {
    final body = await _send('GET', '/v1/ai/threads?branchId=${Uri.encodeQueryComponent(branchId)}');
    final raw = body['threads'];
    return <CopilotThread>[
      if (raw is List)
        for (final item in raw)
          if (item is Map) CopilotThread.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<CopilotThread> loadCopilotThread(String threadId) async {
    final body = await _send(
      'GET',
      '/v1/ai/threads/${Uri.encodeComponent(threadId.trim())}?branchId=${Uri.encodeQueryComponent(branchId)}',
    );
    return CopilotThread.fromJson(body);
  }

  @override
  Future<CopilotAskResult> askCopilot({required String threadId, required String question}) async {
    final body = await _send('POST', '/v1/ai/copilot/ask', <String, Object?>{
      'branchId': branchId,
      if (threadId.trim().isNotEmpty) 'threadId': threadId.trim(),
      'question': question.trim(),
    });
    return CopilotAskResult.fromJson(body);
  }

  String _pathFor(String kind, Map<String, Object?> payload) {
    final path = _commandPaths[kind]!;
    if (kind == 'draft_review') {
      return path.replaceFirst('{id}', Uri.encodeComponent('${payload['draftId'] ?? ''}'.trim()));
    }
    return path;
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
        throw AiRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the AI request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const AiRepositoryException('bad_response', 'The server sent no AI record.');
      }
      return Map<String, Object?>.from(decoded);
    } on AiRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const AiRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const AiRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const AiRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const AiRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

/// AI governance repository. Gateway calls and reviews are online-only: nothing
/// is queued or faked offline. The last good overview is kept in memory so an
/// offline open shows the saved records and the offline fallback level.
class AiRepository {
  AiRepository({required this.source});

  final AiDataSource source;

  AiOverview? _cached;
  bool servedFromCache = false;

  Future<AiOverview> loadOverview() async {
    try {
      final overview = await source.loadOverview();
      _cached = overview;
      servedFromCache = false;
      return overview;
    } on AiRepositoryException catch (error) {
      final saved = _cached;
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        return saved;
      }
      rethrow;
    }
  }

  Future<void> saveSettings({
    required String operationId,
    required bool killSwitch,
    required int monthlyCapMinor,
    required int userMonthlyCapMinor,
    required List<String> redactionRules,
  }) async {
    await source.execute('settings_update', <String, Object?>{
      'operationId': operationId,
      'killSwitch': killSwitch,
      'monthlyCapMinor': monthlyCapMinor,
      'userMonthlyCapMinor': userMonthlyCapMinor,
      'redactionRules': redactionRules,
    });
  }

  Future<AiProvider> upsertProvider({
    required String operationId,
    String id = '',
    required String name,
    required String mode,
    required String model,
    required int inputMinorPer1k,
    required int outputMinorPer1k,
  }) async {
    final body = await source.execute('provider_upsert', <String, Object?>{
      'operationId': operationId,
      'id': id.trim(),
      'name': name.trim(),
      'mode': mode.trim().toLowerCase(),
      'adapter': 'local-rules',
      'model': model.trim(),
      'inputMinorPer1k': inputMinorPer1k,
      'outputMinorPer1k': outputMinorPer1k,
      'enabled': true,
    });
    return AiProvider.fromJson(body);
  }

  Future<AiSkill> upsertSkill({
    required String operationId,
    required String key,
    required String name,
    required List<String> roles,
    required List<String> dataScopes,
    required String providerId,
    required int monthlyBudgetMinor,
  }) async {
    final body = await source.execute('skill_upsert', <String, Object?>{
      'operationId': operationId,
      'key': key.trim().toLowerCase(),
      'name': name.trim(),
      'roles': roles,
      'dataScopes': dataScopes,
      'providerId': providerId.trim(),
      'monthlyBudgetMinor': monthlyBudgetMinor,
      'enabled': true,
    });
    return AiSkill.fromJson(body);
  }

  Future<AiDraft> invoke({
    required String operationId,
    required String skill,
    required String prompt,
    required List<Map<String, Object?>> documents,
  }) async {
    final body = await source.execute('gateway_invoke', <String, Object?>{
      'operationId': operationId,
      'skill': skill.trim(),
      'prompt': prompt.trim(),
      'documents': documents,
    });
    final draft = body['draft'];
    return AiDraft.fromJson(draft is Map ? Map<String, Object?>.from(draft) : body);
  }

  List<CopilotThread> _threadsCache = const <CopilotThread>[];
  bool copilotServedFromCache = false;

  Future<List<CopilotThread>> loadCopilotThreads() async {
    try {
      final threads = await source.loadCopilotThreads();
      _threadsCache = threads;
      copilotServedFromCache = false;
      return threads;
    } on AiRepositoryException catch (error) {
      if (error.isOffline && _threadsCache.isNotEmpty) {
        copilotServedFromCache = true;
        return _threadsCache;
      }
      rethrow;
    }
  }

  Future<CopilotThread> loadCopilotThread(String threadId) => source.loadCopilotThread(threadId);

  Future<CopilotAskResult> askCopilot({required String threadId, required String question}) =>
      source.askCopilot(threadId: threadId, question: question);

  Future<AiDraft> reviewDraft({
    required String operationId,
    required String draftId,
    required String decision,
    String note = '',
    String editedOutput = '',
  }) async {
    final body = await source.execute('draft_review', <String, Object?>{
      'operationId': operationId,
      'draftId': draftId.trim(),
      'decision': decision,
      'note': note.trim(),
      'editedOutput': editedOutput.trim(),
    });
    return AiDraft.fromJson(body);
  }
}
