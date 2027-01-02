import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'workspace_models.dart';

class DesktopWorkspaceException implements Exception {
  const DesktopWorkspaceException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isDenied => code == 'permission_denied' || code == 'forbidden' || code == 'tenant_scope';
  bool get isConflict => code == 'conflict' || code == 'branch_scope';
  bool get isNotFound => code == 'not_found';

  @override
  String toString() => message;
}

/// Data source for the SLC-002 server routes. Branch scope comes from the
/// signed session, never from free text on the screen.
abstract interface class DesktopWorkspaceDataSource {
  Future<WorkspaceSignInResult> startSignIn(String deviceId);
  Future<WorkspaceSignInSession> getSignIn(String deviceId);
  Future<WorkspaceSignInResult> advanceSignIn({
    required String deviceId,
    required int stageIndex,
    required int bytesDone,
    required int cursor,
    required String status,
    required int revision,
  });
  Future<WorkspaceRelocationReportResult> recordRelocation({
    required String operationId,
    required String workspaceId,
    required String deviceId,
    required String manifestSha256,
    required String state,
    required String note,
  });
  Future<List<WorkspaceRelocationReport>> listRelocations();
}

class UnavailableDesktopWorkspaceDataSource
    implements DesktopWorkspaceDataSource {
  const UnavailableDesktopWorkspaceDataSource();

  Never _unavailable() => throw const DesktopWorkspaceException(
    'unavailable',
    'The desktop workspace service is not connected. Check the server address and try again.',
  );

  @override
  Future<WorkspaceSignInResult> startSignIn(String deviceId) async =>
      _unavailable();

  @override
  Future<WorkspaceSignInSession> getSignIn(String deviceId) async =>
      _unavailable();

  @override
  Future<WorkspaceSignInResult> advanceSignIn({
    required String deviceId,
    required int stageIndex,
    required int bytesDone,
    required int cursor,
    required String status,
    required int revision,
  }) async => _unavailable();

  @override
  Future<WorkspaceRelocationReportResult> recordRelocation({
    required String operationId,
    required String workspaceId,
    required String deviceId,
    required String manifestSha256,
    required String state,
    required String note,
  }) async => _unavailable();

  @override
  Future<List<WorkspaceRelocationReport>> listRelocations() async =>
      _unavailable();
}

class HttpDesktopWorkspaceDataSource implements DesktopWorkspaceDataSource {
  HttpDesktopWorkspaceDataSource({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  }) : _token = token,
       _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<WorkspaceSignInResult> startSignIn(String deviceId) async {
    final body = await _send('POST', '/v1/workspace/sign-in', <String, Object?>{
      'branchId': branchId,
      'deviceId': deviceId,
    });
    return _signInResult(body);
  }

  @override
  Future<WorkspaceSignInSession> getSignIn(String deviceId) async {
    final query = Uri(
      queryParameters: <String, String>{
        'branchId': branchId,
        'deviceId': deviceId,
      },
    ).query;
    final body = await _send('GET', '/v1/workspace/sign-in?$query');
    return _signInResult(body).session;
  }

  @override
  Future<WorkspaceSignInResult> advanceSignIn({
    required String deviceId,
    required int stageIndex,
    required int bytesDone,
    required int cursor,
    required String status,
    required int revision,
  }) async {
    final body = await _send(
      'POST',
      '/v1/workspace/sign-in/progress',
      <String, Object?>{
        'branchId': branchId,
        'deviceId': deviceId,
        'stageIndex': stageIndex,
        'bytesDone': bytesDone,
        'cursor': cursor,
        'status': status,
        'revision': revision,
      },
    );
    return _signInResult(body);
  }

  @override
  Future<WorkspaceRelocationReportResult> recordRelocation({
    required String operationId,
    required String workspaceId,
    required String deviceId,
    required String manifestSha256,
    required String state,
    required String note,
  }) async {
    final body = await _send(
      'POST',
      '/v1/workspace/relocations',
      <String, Object?>{
        'branchId': branchId,
        'operationId': operationId,
        'workspaceId': workspaceId,
        'deviceId': deviceId,
        'manifestSha256': manifestSha256,
        'state': state,
        'note': note,
      },
    );
    final report = body['relocation'];
    if (report is! Map) {
      throw const DesktopWorkspaceException(
        'bad_response',
        'The server sent no relocation record.',
      );
    }
    return WorkspaceRelocationReportResult(
      report: WorkspaceRelocationReport.fromJson(
        Map<String, Object?>.from(report),
      ),
      replayed: body['replayed'] == true,
    );
  }

  @override
  Future<List<WorkspaceRelocationReport>> listRelocations() async {
    final query = Uri(queryParameters: <String, String>{'branchId': branchId}).query;
    final body = await _send('GET', '/v1/workspace/relocations?$query');
    final list = body['relocations'];
    if (list is! List) return const <WorkspaceRelocationReport>[];
    return list
        .whereType<Map>()
        .map(
          (item) => WorkspaceRelocationReport.fromJson(
            Map<String, Object?>.from(item),
          ),
        )
        .toList(growable: false);
  }

  WorkspaceSignInResult _signInResult(Map<String, Object?> body) {
    final session = body['session'];
    if (session is! Map) {
      throw const DesktopWorkspaceException(
        'bad_response',
        'The server sent no workspace sign-in plan.',
      );
    }
    return WorkspaceSignInResult(
      session: WorkspaceSignInSession.fromJson(
        Map<String, Object?>.from(session),
      ),
      resumed: body['resumed'] == true,
    );
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? payload,
  ]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${_token()}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map
            ? Map<String, Object?>.from(decoded)
            : const <String, Object?>{};
        var code = '${map['code'] ?? ''}'.trim();
        if (code.isEmpty) {
          code = switch (response.statusCode) {
            HttpStatus.unauthorized => 'permission_denied',
            HttpStatus.forbidden => 'permission_denied',
            HttpStatus.notFound => 'not_found',
            HttpStatus.conflict => 'conflict',
            _ => 'request_failed',
          };
        }
        final detail = '${map['title'] ?? ''}'.trim();
        throw DesktopWorkspaceException(
          code,
          detail.isEmpty
              ? 'The server refused the workspace request.'
              : detail,
        );
      }
      if (decoded is! Map) {
        throw const DesktopWorkspaceException(
          'bad_response',
          'The server sent no workspace record.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on DesktopWorkspaceException {
      rethrow;
    } on TimeoutException {
      throw const DesktopWorkspaceException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const DesktopWorkspaceException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const DesktopWorkspaceException(
        'offline',
        'The connection failed.',
      );
    } on FormatException {
      throw const DesktopWorkspaceException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}

class DesktopWorkspaceRepository {
  const DesktopWorkspaceRepository({required this.source});

  final DesktopWorkspaceDataSource source;

  Future<WorkspaceSignInResult> startSignIn(String deviceId) =>
      source.startSignIn(deviceId);

  Future<WorkspaceSignInSession> getSignIn(String deviceId) =>
      source.getSignIn(deviceId);

  Future<WorkspaceSignInResult> advanceSignIn({
    required String deviceId,
    required int stageIndex,
    required int bytesDone,
    required int cursor,
    required String status,
    required int revision,
  }) => source.advanceSignIn(
    deviceId: deviceId,
    stageIndex: stageIndex,
    bytesDone: bytesDone,
    cursor: cursor,
    status: status,
    revision: revision,
  );

  Future<WorkspaceRelocationReportResult> recordRelocation({
    required String operationId,
    required String workspaceId,
    required String deviceId,
    required String manifestSha256,
    required String state,
    required String note,
  }) => source.recordRelocation(
    operationId: operationId,
    workspaceId: workspaceId,
    deviceId: deviceId,
    manifestSha256: manifestSha256,
    state: state,
    note: note,
  );

  Future<List<WorkspaceRelocationReport>> listRelocations() =>
      source.listRelocations();
}
