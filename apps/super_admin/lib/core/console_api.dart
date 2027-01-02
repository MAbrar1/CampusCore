import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../features/branches/branch_repository.dart';
import '../features/cost/cost_repository.dart';
import '../features/crash_policy/crash_policy_repository.dart';
import '../features/devices/device_repository.dart';
import '../features/releases/release_repository.dart';
import '../features/support/support_repository.dart';
import '../features/invites/invite_repository.dart';
import '../features/multi_branch_management/delegation_matrix_repository.dart';
import '../features/tenants/tenant_repository.dart';
import '../features/trial/trial_repository.dart';

/// A structured problem returned by the API (RFC 7807 shape with a stable `code`).
class ConsoleApiException implements Exception {
  const ConsoleApiException(this.status, this.code, this.detail);

  final int status;
  final String code;
  final String detail;

  String get message => detail.isEmpty ? 'Request failed ($status).' : detail;

  @override
  String toString() => 'ConsoleApiException($status $code): $message';
}

/// The network itself failed: no response, timeout or malformed body.
class ConsoleTransportException implements Exception {
  const ConsoleTransportException(this.message);

  final String message;

  @override
  String toString() => 'ConsoleTransportException: $message';
}

class ConsoleResponse {
  const ConsoleResponse({
    required this.status,
    required this.body,
    this.headers = const {},
  });

  final int status;
  final String body;
  final Map<String, String> headers;
}

abstract interface class ConsoleTransport {
  Future<ConsoleResponse> send({
    required String method,
    required Uri url,
    String? bearerToken,
    Object? body,
  });
}

/// Minimal `dart:io` transport: no extra dependency, and a test swaps in a fake.
class IoConsoleTransport implements ConsoleTransport {
  IoConsoleTransport({
    HttpClient? client,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? HttpClient();

  final HttpClient _client;
  final Duration timeout;

  @override
  Future<ConsoleResponse> send({
    required String method,
    required Uri url,
    String? bearerToken,
    Object? body,
  }) async {
    try {
      final request = await _client.openUrl(method, url).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (bearerToken != null && bearerToken.isNotEmpty) {
        request.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer $bearerToken',
        );
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(timeout);
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      final headers = <String, String>{};
      response.headers.forEach((name, values) {
        headers[name.toLowerCase()] = values.join(',');
      });
      return ConsoleResponse(
        status: response.statusCode,
        body: text,
        headers: headers,
      );
    } on TimeoutException {
      throw const ConsoleTransportException(
        'The console API did not respond in time.',
      );
    } on SocketException {
      throw const ConsoleTransportException('The console API is unreachable.');
    } on HttpException {
      throw const ConsoleTransportException(
        'The console API connection failed.',
      );
    }
  }
}

/// Typed access to the Super Admin API. Each getter returns the repository interface the
/// screens already depend on, so UI code never sees HTTP.
class ConsoleApi {
  ConsoleApi({
    required this.baseUrl,
    this.bearerToken,
    ConsoleTransport? transport,
  }) : _transport = transport ?? IoConsoleTransport();

  final Uri baseUrl;
  final String? bearerToken;
  final ConsoleTransport _transport;

  TenantRepository get tenants => _TenantHttp(this);
  InviteRepository get invites => _InviteHttp(this);
  BranchRepository get branches => _BranchHttp(this);
  TrialRepository get trials => _TrialHttp(this);
  DeviceRepository get devices => _DeviceHttp(this);
  SupportRepository get support => _SupportHttp(this);
  ReleaseRepository get releases => _ReleaseHttp(this);
  CostRepository get cost => _CostHttp(this);
  CrashPolicyRepository get crashPolicies => _CrashPolicyHttp(this);
  DelegationMatrixRepository get delegationMatrix =>
      _DelegationMatrixHttp(this);

  Uri uri(String path, [Map<String, String>? query]) {
    final prefix = baseUrl.path.endsWith('/')
        ? baseUrl.path.substring(0, baseUrl.path.length - 1)
        : baseUrl.path;
    return baseUrl.replace(
      path: '$prefix$path',
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
  }

  Future<ConsoleResponse> send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
  }) {
    return _transport.send(
      method: method,
      url: uri(path, query),
      bearerToken: bearerToken,
      body: body,
    );
  }

  Map<String, dynamic> decodeObject(ConsoleResponse response) {
    if (response.body.isEmpty) return const {};
    final decoded = jsonDecode(response.body);
    if (decoded is Map<String, dynamic>) return decoded;
    throw const ConsoleTransportException(
      'The API returned an unexpected body.',
    );
  }

  List<Map<String, dynamic>> decodeList(ConsoleResponse response, String key) {
    final raw = decodeObject(response)[key];
    if (raw is! List) return const [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  String problemCode(ConsoleResponse response) {
    try {
      return decodeObject(response)['code'] as String? ?? '';
    } catch (_) {
      return '';
    }
  }

  String problemDetail(ConsoleResponse response) {
    try {
      final detail = decodeObject(response)['detail'];
      return detail is String ? detail : '';
    } catch (_) {
      return '';
    }
  }
}

DateTime _parseTime(Object? value) {
  if (value is String && value.isNotEmpty) {
    return DateTime.parse(value).toUtc();
  }
  return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

DateTime? _parseTimeOrNull(Object? value) {
  if (value is String && value.isNotEmpty) {
    return DateTime.tryParse(value)?.toUtc();
  }
  return null;
}

// ------------------------------- tenants -------------------------------

class _TenantHttp implements TenantRepository {
  _TenantHttp(this.api);

  final ConsoleApi api;

  Tenant _tenant(Map<String, dynamic> raw) {
    return Tenant(
      id: raw['id'] as String? ?? '',
      code: raw['code'] as String? ?? '',
      status: tenantStatusFromWire(raw['status'] as String? ?? ''),
      createdAt: _parseTime(raw['createdAt']),
    );
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw TenantAccessDeniedException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw ConsoleApiException(
        response.status,
        api.problemCode(response),
        api.problemDetail(response),
      );
    }
  }

  @override
  Future<List<Tenant>> list() async {
    final response = await api.send('GET', '/v1/platform/tenants');
    _guard(response);
    return api.decodeList(response, 'tenants').map(_tenant).toList();
  }

  @override
  Future<Tenant> create(String code) async {
    final response = await api.send(
      'POST',
      '/v1/platform/tenants',
      body: {'code': code},
    );
    _guard(response);
    return _tenant(api.decodeObject(response));
  }
}

// ------------------------------- invites -------------------------------

class _InviteHttp implements InviteRepository {
  _InviteHttp(this.api);

  final ConsoleApi api;

  Invite _invite(Map<String, dynamic> raw) {
    return Invite(
      id: raw['id'] as String? ?? '',
      tenantId: raw['tenantId'] as String? ?? '',
      email: raw['email'] as String? ?? '',
      roleCode: raw['roleCode'] as String? ?? '',
      status: inviteStatusFromWire(raw['status'] as String? ?? ''),
      createdAt: _parseTime(raw['createdAt']),
      expiresAt: _parseTime(raw['expiresAt']),
      acceptedAt: _parseTimeOrNull(raw['acceptedAt']),
    );
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw InviteAccessDeniedException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw ConsoleApiException(
        response.status,
        api.problemCode(response),
        api.problemDetail(response),
      );
    }
  }

  @override
  Future<List<Invite>> list(String tenantId) async {
    final response = await api.send(
      'GET',
      '/v1/platform/tenants/$tenantId/invites',
    );
    _guard(response);
    return api.decodeList(response, 'invites').map(_invite).toList();
  }

  @override
  Future<Invite> create({
    required String tenantId,
    required String email,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/tenants/$tenantId/invites',
      body: {'email': email},
    );
    _guard(response);
    return _invite(api.decodeObject(response));
  }

  @override
  Future<Invite> resend({
    required String tenantId,
    required String inviteId,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/tenants/$tenantId/invites/$inviteId/resend',
    );
    _guard(response);
    return _invite(api.decodeObject(response));
  }

  @override
  Future<Invite> revoke({
    required String tenantId,
    required String inviteId,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/tenants/$tenantId/invites/$inviteId/revoke',
    );
    _guard(response);
    return _invite(api.decodeObject(response));
  }
}

// ------------------------------- branches -------------------------------

class _BranchHttp implements BranchRepository {
  _BranchHttp(this.api);

  final ConsoleApi api;

  Branch _branch(Map<String, dynamic> raw) {
    return Branch(
      id: raw['id'] as String? ?? '',
      tenantId: raw['tenantId'] as String? ?? '',
      code: raw['code'] as String? ?? '',
      name: raw['name'] as String? ?? '',
      timezoneId: raw['timezoneId'] as String? ?? '',
      status: branchStatusFromWire(raw['status'] as String? ?? ''),
      createdAt: _parseTime(raw['createdAt']),
    );
  }

  BranchRequest _request(Map<String, dynamic> raw) {
    return BranchRequest(
      id: raw['id'] as String? ?? '',
      tenantId: raw['tenantId'] as String? ?? '',
      requestedBy: raw['requestedBy'] as String? ?? '',
      name: raw['name'] as String? ?? '',
      timezoneId: raw['timezoneId'] as String? ?? '',
      rationale: raw['rationale'] as String? ?? '',
      state: branchRequestStateFromWire(raw['state'] as String? ?? ''),
      requestedAt: _parseTime(raw['requestedAt']),
      decisionReason: raw['decisionReason'] as String?,
    );
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw BranchAccessDeniedException(api.problemDetail(response));
    }
    if (response.status == 409 && api.problemCode(response) == 'branch_limit') {
      throw BranchLimitException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw ConsoleApiException(
        response.status,
        api.problemCode(response),
        api.problemDetail(response),
      );
    }
  }

  @override
  Future<List<Branch>> listBranches(String tenantId) async {
    final response = await api.send(
      'GET',
      '/v1/platform/tenants/$tenantId/branches',
    );
    _guard(response);
    return api.decodeList(response, 'branches').map(_branch).toList();
  }

  @override
  Future<Branch> provision({
    required String tenantId,
    required String code,
    required String name,
    required String timezoneId,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/tenants/$tenantId/branches',
      body: {'code': code, 'name': name, 'timezoneId': timezoneId},
    );
    _guard(response);
    return _branch(api.decodeObject(response));
  }

  @override
  Future<Branch> retire({
    required String tenantId,
    required String branchId,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/tenants/$tenantId/branches/$branchId/retire',
    );
    _guard(response);
    return _branch(api.decodeObject(response));
  }

  @override
  Future<List<BranchRequest>> listRequests({
    String? tenantId,
    BranchRequestState? state,
  }) async {
    final query = <String, String>{};
    if (tenantId != null && tenantId.isNotEmpty) query['tenantId'] = tenantId;
    if (state != null) query['state'] = state.name;
    final response = await api.send(
      'GET',
      '/v1/platform/branch-requests',
      query: query,
    );
    _guard(response);
    return api.decodeList(response, 'requests').map(_request).toList();
  }

  @override
  Future<BranchDecision> decide({
    required String requestId,
    required bool approve,
    required String reason,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/branch-requests/$requestId/${approve ? 'approve' : 'reject'}',
      body: {'reason': reason},
    );
    _guard(response);
    final body = api.decodeObject(response);
    final request = _request(
      (body['request'] as Map<String, dynamic>?) ?? const {},
    );
    final branch = body['branch'];
    return BranchDecision(
      request: request,
      branch: branch is Map<String, dynamic> ? _branch(branch) : null,
    );
  }
}

// ------------------------------- trial -------------------------------

class _TrialHttp implements TrialRepository {
  _TrialHttp(this.api);

  final ConsoleApi api;

  TrialSummary _summary(Map<String, dynamic> raw) {
    return TrialSummary(
      trialId: raw['trialId'] as String? ?? '',
      tenantId: raw['tenantId'] as String? ?? '',
      state: trialStateFromWire(raw['state'] as String? ?? ''),
      mode: trialModeFromWire(raw['mode'] as String? ?? ''),
      endsAt: _parseTime(raw['endsAt']),
      graceDays: (raw['graceDays'] as num?)?.toInt() ?? 0,
      daysLeft: (raw['daysLeft'] as num?)?.toInt() ?? 0,
      version: (raw['version'] as num?)?.toInt() ?? 0,
      actions:
          (raw['actions'] as List?)?.whereType<String>().toList() ?? const [],
      events: (raw['events'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(
            (e) => TrialEvent(
              at: _parseTime(e['at']),
              actor: e['actor'] as String? ?? '',
              action: e['action'] as String? ?? '',
              reason: e['reason'] as String? ?? '',
              from: trialStateFromWire(e['from'] as String? ?? ''),
              to: trialStateFromWire(e['to'] as String? ?? ''),
            ),
          )
          .toList(),
      startedAt: _parseTimeOrNull(raw['startsAt']),
      pausedAt: _parseTimeOrNull(raw['pausedAt']),
      graceEndsAt: _parseTimeOrNull(raw['graceEndsAt']),
      purgeScheduledAt: _parseTimeOrNull(raw['purgeScheduledAt']),
    );
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 404) throw const TrialNotFoundException();
    if (response.status == 401 || response.status == 403) {
      throw TrialAccessDeniedException(api.problemDetail(response));
    }
    if (response.status == 409) {
      throw TrialConflictException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw ConsoleApiException(
        response.status,
        api.problemCode(response),
        api.problemDetail(response),
      );
    }
  }

  @override
  Future<TrialSummary> fetch(String tenantId) async {
    final response = await api.send(
      'GET',
      '/v1/platform/tenants/$tenantId/trial',
    );
    _guard(response);
    return _summary(api.decodeObject(response));
  }

  @override
  Future<TrialResult> change(String tenantId, TrialChange change) async {
    final response = await api.send(
      'PATCH',
      '/v1/platform/tenants/$tenantId/trial',
      body: {
        'action': change.action,
        'reason': change.reason,
        'idempotencyKey': change.idempotencyKey,
        if (change.days != null) 'days': change.days,
        if (change.retentionHours != null)
          'retentionHours': change.retentionHours,
        if (change.exportOffered) 'exportOffered': true,
      },
    );
    _guard(response);
    return TrialResult(
      summary: _summary(api.decodeObject(response)),
      replayed: response.headers['idempotent-replayed'] == 'true',
    );
  }
}

// ------------------------------- devices -------------------------------

class _DeviceHttp implements DeviceRepository {
  _DeviceHttp(this.api);

  final ConsoleApi api;

  Device _device(Map<String, dynamic> raw) {
    return Device(
      id: raw['id'] as String? ?? '',
      tenantId: raw['tenantId'] as String? ?? '',
      branchId: raw['branchId'] as String? ?? '',
      kind: deviceKindFromWire(raw['kind'] as String? ?? ''),
      fingerprint: raw['fingerprint'] as String? ?? '',
      status: deviceStatusFromWire(raw['status'] as String? ?? ''),
      registeredAt: _parseTime(raw['registeredAt']),
      lastSeenAt: _parseTimeOrNull(raw['lastSeenAt']),
    );
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw DeviceAccessDeniedException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw ConsoleApiException(
        response.status,
        api.problemCode(response),
        api.problemDetail(response),
      );
    }
  }

  @override
  Future<List<Device>> list(String tenantId) async {
    final response = await api.send(
      'GET',
      '/v1/platform/tenants/$tenantId/devices',
    );
    _guard(response);
    return api.decodeList(response, 'devices').map(_device).toList();
  }

  @override
  Future<Device> enrol({
    required String tenantId,
    required DeviceKind kind,
    required String branchId,
    required String publicKeyBase64,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/tenants/$tenantId/devices',
      body: {
        'tenantId': tenantId,
        'branchId': branchId,
        'kind': deviceKindToWire(kind),
        'publicKey': publicKeyBase64,
      },
    );
    _guard(response);
    return _device(api.decodeObject(response));
  }

  @override
  Future<Device> revoke({
    required String tenantId,
    required String deviceId,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/tenants/$tenantId/devices/$deviceId/revoke',
    );
    _guard(response);
    return _device(api.decodeObject(response));
  }
}

// ------------------------------- support -------------------------------

class _SupportHttp implements SupportRepository {
  _SupportHttp(this.api);

  final ConsoleApi api;

  SupportSession _session(Map<String, dynamic> raw) {
    return SupportSession(
      id: raw['id'] as String? ?? '',
      tenantId: raw['tenantId'] as String? ?? '',
      operatorSubject: raw['operatorSubject'] as String? ?? '',
      grantedBy: raw['grantedBy'] as String? ?? '',
      scope: (raw['scope'] as List?)?.whereType<String>().toList() ?? const [],
      reason: raw['reason'] as String? ?? '',
      grantedAt: _parseTime(raw['grantedAt']),
      expiresAt: _parseTime(raw['expiresAt']),
      revokedAt: _parseTimeOrNull(raw['revokedAt']),
    );
  }

  SupportTransparencyEvent _event(Map<String, dynamic> raw) {
    return SupportTransparencyEvent(
      seq: (raw['seq'] as num?)?.toInt() ?? 0,
      action: raw['action'] as String? ?? '',
      actor: raw['actor'] as String? ?? '',
      targetId: raw['targetId'] as String? ?? '',
      reason: raw['reason'] as String? ?? '',
      at: _parseTime(raw['at']),
    );
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw SupportAccessDeniedException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw ConsoleApiException(
        response.status,
        api.problemCode(response),
        api.problemDetail(response),
      );
    }
  }

  @override
  Future<List<SupportSession>> list(String tenantId) async {
    final response = await api.send(
      'GET',
      '/v1/support/sessions',
      query: {'tenantId': tenantId},
    );
    _guard(response);
    return api.decodeList(response, 'sessions').map(_session).toList();
  }

  @override
  Future<List<SupportTransparencyEvent>> transparency(String tenantId) async {
    final response = await api.send(
      'GET',
      '/v1/support/transparency',
      query: {'tenantId': tenantId},
    );
    _guard(response);
    return api.decodeList(response, 'events').map(_event).toList();
  }
}

// ------------------------------- releases -------------------------------

class _ReleaseHttp implements ReleaseRepository {
  _ReleaseHttp(this.api);

  final ConsoleApi api;

  Release _release(Map<String, dynamic> raw) {
    return Release(
      id: raw['id'] as String? ?? '',
      component: releaseComponentFromWire(raw['component'] as String? ?? ''),
      version: raw['version'] as String? ?? '',
      channel: releaseChannelFromWire(raw['channel'] as String? ?? ''),
      artifactSha256: raw['artifactSha256'] as String? ?? '',
      signature: raw['signature'] as String? ?? '',
      killed: raw['killed'] as bool? ?? false,
      publishedAt: _parseTime(raw['publishedAt']),
    );
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw ReleaseAccessDeniedException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw ConsoleApiException(
        response.status,
        api.problemCode(response),
        api.problemDetail(response),
      );
    }
  }

  @override
  Future<List<Release>> list({
    required ReleaseComponent component,
    required ReleaseChannel channel,
  }) async {
    final response = await api.send(
      'GET',
      '/v1/platform/releases',
      query: {'component': component.name, 'channel': channel.name},
    );
    _guard(response);
    return api.decodeList(response, 'releases').map(_release).toList();
  }

  @override
  Future<Release> kill({required String releaseId}) async {
    final response = await api.send(
      'POST',
      '/v1/platform/releases/$releaseId/kill',
    );
    _guard(response);
    return _release(api.decodeObject(response));
  }

  @override
  Future<void> setRollout({
    required String releaseId,
    required String tenantId,
    required int percent,
  }) async {
    final response = await api.send(
      'POST',
      '/v1/platform/releases/$releaseId/rollout',
      body: {'tenantId': tenantId, 'percent': percent},
    );
    _guard(response);
  }
}

// ----------------------------- crash policy -----------------------------

class _CrashPolicyHttp implements CrashPolicyRepository {
  _CrashPolicyHttp(this.api);

  final ConsoleApi api;

  Future<ConsoleResponse> _send(
    String method,
    String path, {
    Object? body,
  }) async {
    try {
      return await api.send(method, path, body: body);
    } on ConsoleTransportException {
      throw const CrashPolicyOfflineException();
    }
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw CrashPolicyAccessDeniedException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw CrashPolicyRequestException(
        api.problemDetail(response).isEmpty
            ? 'The request failed (${response.status}).'
            : api.problemDetail(response),
        code: api.problemCode(response),
      );
    }
  }

  CrashPolicy _parse(Map<String, dynamic> raw) {
    return CrashPolicy(
      tenantId: raw['tenantId'] as String? ?? '',
      allowed: raw['allowed'] == true,
    );
  }

  @override
  Future<CrashPolicy> fetch(String tenantId) async {
    final response = await _send(
      'GET',
      '/v1/platform/tenants/$tenantId/crash-policy',
    );
    _guard(response);
    return _parse(api.decodeObject(response));
  }

  @override
  Future<CrashPolicy> setAllowed(
    String tenantId, {
    required bool allowed,
  }) async {
    final response = await _send(
      'PUT',
      '/v1/platform/tenants/$tenantId/crash-policy',
      body: {'allowed': allowed},
    );
    _guard(response);
    return _parse(api.decodeObject(response));
  }
}

// --------------------------- delegation matrix ---------------------------

class _DelegationMatrixHttp implements DelegationMatrixRepository {
  _DelegationMatrixHttp(this.api);

  final ConsoleApi api;

  Future<ConsoleResponse> _send(
    String method,
    String path, {
    Object? body,
  }) async {
    try {
      return await api.send(method, path, body: body);
    } on ConsoleTransportException {
      throw const DelegationOfflineException();
    }
  }

  void _guard(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw DelegationAccessDeniedException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      throw DelegationRequestException(
        api.problemDetail(response).isEmpty
            ? 'The request failed (${response.status}).'
            : api.problemDetail(response),
        code: api.problemCode(response),
      );
    }
  }

  @override
  Future<List<DelegationArea>> list(String tenantId) async {
    final response = await _send(
      'GET',
      '/v1/platform/tenants/$tenantId/delegation-matrix',
    );
    _guard(response);
    return <DelegationArea>[
      for (final raw in api.decodeList(response, 'rows'))
        DelegationArea.fromJson(raw),
    ];
  }

  @override
  Future<DelegationArea> setLock({
    required String tenantId,
    required String area,
    required bool locked,
    required String reason,
  }) async {
    final response = await _send(
      'PUT',
      '/v1/platform/tenants/$tenantId/delegation-matrix/${Uri.encodeComponent(area)}/lock',
      body: <String, Object?>{'locked': locked, 'reason': reason},
    );
    _guard(response);
    return DelegationArea.fromJson(api.decodeObject(response));
  }
}

// -------------------------------- cost --------------------------------

class _CostHttp implements CostRepository {
  _CostHttp(this.api);

  final ConsoleApi api;

  Future<ConsoleResponse> _send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
  }) async {
    try {
      return await api.send(method, path, body: body, query: query);
    } on ConsoleTransportException {
      throw const CostOfflineException();
    }
  }

  void _guardCost(ConsoleResponse response) {
    if (response.status == 401 || response.status == 403) {
      throw CostAccessDeniedException(api.problemDetail(response));
    }
    if (response.status >= 400) {
      final code = api.problemCode(response);
      final detail = api.problemDetail(response);
      if (response.status == 409 || code == 'conflict') {
        throw CostConflictException(detail);
      }
      throw CostRequestException(
        detail.isEmpty ? 'The request failed (${response.status}).' : detail,
        code: code,
      );
    }
  }

  Map<String, String> _scopeQuery(
    String tenantId,
    String branchId,
    String month,
  ) {
    final query = <String, String>{'tenantId': tenantId, 'month': month};
    if (branchId.isNotEmpty) query['branchId'] = branchId;
    return query;
  }

  @override
  Future<List<CostTenantTarget>> fetchTargets() async {
    final response = await _send('GET', '/v1/platform/cost/targets');
    _guardCost(response);
    return api
        .decodeList(response, 'targets')
        .map(CostTenantTarget.fromJson)
        .toList();
  }

  @override
  Future<CostStatement> fetchStatement({
    required String tenantId,
    String branchId = '',
    required String month,
  }) async {
    final response = await _send(
      'GET',
      '/v1/platform/cost/statement',
      query: _scopeQuery(tenantId, branchId, month),
    );
    _guardCost(response);
    return CostStatement.fromJson(api.decodeObject(response));
  }

  @override
  Future<List<CostBudgetView>> fetchBudgets({
    required String tenantId,
    String branchId = '',
    required String month,
  }) async {
    final response = await _send(
      'GET',
      '/v1/platform/cost/budgets',
      query: _scopeQuery(tenantId, branchId, month),
    );
    _guardCost(response);
    return api
        .decodeList(response, 'budgets')
        .map(CostBudgetView.fromJson)
        .toList();
  }

  @override
  Future<void> recordMeter(CostMeterInput input) async {
    final response = await _send(
      'POST',
      '/v1/platform/cost/meter-events',
      body: input.toJson(),
    );
    _guardCost(response);
  }

  @override
  Future<void> createPool(CostPoolInput input) async {
    final response = await _send(
      'POST',
      '/v1/platform/cost/shared-pools',
      body: input.toJson(),
    );
    _guardCost(response);
  }

  @override
  Future<void> saveBudget(CostBudgetInput input) async {
    final response = await _send(
      'POST',
      '/v1/platform/cost/budgets',
      body: input.toJson(),
    );
    _guardCost(response);
  }

  @override
  Future<void> saveActiveStudents(CostActiveStudentsInput input) async {
    final response = await _send(
      'POST',
      '/v1/platform/cost/active-students',
      body: input.toJson(),
    );
    _guardCost(response);
  }
}
