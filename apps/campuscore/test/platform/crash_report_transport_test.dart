import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/platform/crash_report_consent.dart';
import 'package:campuscore_app/platform/crash_report_log.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeMeta {
  final Map<String, String> rows = <String, String>{};

  void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
    final key = parameters[0] as String;
    rows[key] = parameters[1] as String;
  }

  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> parameters = const <Object?>[],
  ]) {
    final key = parameters.first as String;
    final value = rows[key];
    if (value == null) return const <Map<String, Object?>>[];
    return <Map<String, Object?>>[
      <String, Object?>{'key': key, 'value': value},
    ];
  }
}

class _ReceivedRequest {
  const _ReceivedRequest({
    required this.method,
    required this.path,
    required this.authorization,
    required this.contentType,
    required this.body,
  });

  final String method;
  final String path;
  final String? authorization;
  final String? contentType;
  final String body;
}

Future<(HttpServer, Future<_ReceivedRequest>)> _serve(
  int statusCode, {
  String responseBody = '',
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final received = Completer<_ReceivedRequest>();
  server.listen((request) async {
    final bytes = await request.fold<List<int>>(
      <int>[],
      (buffer, chunk) => buffer..addAll(chunk),
    );
    received.complete(
      _ReceivedRequest(
        method: request.method,
        path: request.uri.path,
        authorization: request.headers.value(HttpHeaders.authorizationHeader),
        contentType: request.headers.value(HttpHeaders.contentTypeHeader),
        body: utf8.decode(bytes),
      ),
    );
    request.response.statusCode = statusCode;
    request.response.write(responseBody);
    await request.response.close();
  });
  return (server, received.future);
}

CrashReportConsentStore _store(_FakeMeta meta) => CrashReportConsentStore(
  execute: meta.execute,
  select: meta.select,
  actorScope: 'actor-1',
  deviceScope: 'device-1',
  clock: () => DateTime.utc(2026, 12, 31, 10),
);

Future<List<CrashLogEntry>> _waitForLog(CrashLog log, int count) async {
  for (var i = 0; i < 100; i++) {
    final entries = await log.read();
    if (entries.length >= count) return entries;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  return log.read();
}

void main() {
  test('transport posts only the redacted report and bearer header', () async {
    final (server, requestFuture) = await _serve(204);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final transport = HttpCrashReportTransport(
      endpoint: Uri.parse(
        'http://${server.address.address}:${server.port}/v1/crash-reports',
      ),
      token: () => 'device-token-value',
      client: client,
    );
    const report = RedactedCrashReport(
      buildId: '9.0.0+1',
      errorType: 'StateError',
      stackTrace: 'at login ([redacted-home]/login.dart:1:2)',
    );

    await transport.send(report);

    final request = await requestFuture;
    expect(request.method, 'POST');
    expect(request.path, '/v1/crash-reports');
    expect(request.authorization, 'Bearer device-token-value');
    expect(request.contentType, contains('application/json'));
    final decoded = jsonDecode(request.body) as Map<String, dynamic>;
    expect(decoded, <String, Object?>{
      'format': 'campuscore.crash-report',
      'version': 1,
      'buildId': '9.0.0+1',
      'errorType': 'StateError',
      'stackTrace': 'at login ([redacted-home]/login.dart:1:2)',
    });
    expect(request.body, isNot(contains('device-token-value')));
    expect(decoded.keys, isNot(contains('actor')));
    expect(decoded.keys, isNot(contains('tenant')));
    expect(decoded.keys, isNot(contains('device')));
  });

  test('blank or invalid endpoints do not build a transport', () {
    expect(buildCrashReportTransport(endpoint: '  '), isNull);
    expect(buildCrashReportTransport(endpoint: 'not a url'), isNull);
    expect(buildCrashReportTransport(endpoint: 'ftp://example.test/x'), isNull);
    expect(
      buildCrashReportTransport(endpoint: 'https://example.test/v1/crash'),
      isNotNull,
    );
  });

  test('missing token sends no Authorization header', () async {
    final (server, requestFuture) = await _serve(202);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final send = buildCrashReportTransport(
      endpoint: 'http://${server.address.address}:${server.port}/crash',
      client: client,
    );

    await send!(
      const RedactedCrashReport(
        buildId: '9.0.0+1',
        errorType: 'OtherError',
        stackTrace: 'frame:1:2',
      ),
    );

    final request = await requestFuture;
    expect(request.authorization, isNull);
  });

  test('server error is logged as sendFailed without response text', () async {
    final dir = await Directory.systemTemp.createTemp('cc-transport-');
    addTearDown(() => dir.delete(recursive: true));
    final log = CrashLog(
      File('${dir.path}${Platform.pathSeparator}crash.jsonl'),
    );
    final (server, requestFuture) = await _serve(
      500,
      responseBody: 'internal error for alice@example.com',
    );
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final meta = _FakeMeta();
    final store = _store(meta)..record(CrashConsentState.granted);
    final service = CrashReportService(
      consentStore: store,
      log: log,
      buildId: '9.0.0+1',
      schoolPolicyAllows: true,
      transport: buildCrashReportTransport(
        endpoint: 'http://${server.address.address}:${server.port}/crash',
        client: client,
      ),
    );

    await service.recordCrash(
      const CrashEvent(
        errorType: 'StateError',
        stackTrace: 'at pay (C:\\Users\\Ali\\fees.dart:7:1)',
      ),
    );

    await requestFuture;
    final entries = await log.read();
    expect(entries.map((e) => e.kind), <CrashLogKind>[
      CrashLogKind.crash,
      CrashLogKind.sendFailed,
    ]);
    expect(entries.last.reason, 'transport_failed');
    final raw = await log.file.readAsString();
    expect(raw, isNot(contains('alice@example.com')));
    expect(raw, isNot(contains('Ali')));
  });

  test('a slow server times out and logs sendFailed without hanging', () async {
    final dir = await Directory.systemTemp.createTemp('cc-transport-');
    addTearDown(() => dir.delete(recursive: true));
    final log = CrashLog(
      File('${dir.path}${Platform.pathSeparator}crash.jsonl'),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final release = Completer<void>();
    server.listen((request) async {
      await request.drain<void>();
      await release.future;
      try {
        request.response.statusCode = 204;
        await request.response.close();
      } catch (_) {}
    });
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final meta = _FakeMeta();
    final service = CrashReportService(
      consentStore: _store(meta)..record(CrashConsentState.granted),
      log: log,
      buildId: '9.0.0+1',
      schoolPolicyAllows: true,
      transport: HttpCrashReportTransport(
        endpoint: Uri.parse(
          'http://${server.address.address}:${server.port}/crash',
        ),
        client: client,
        timeout: const Duration(milliseconds: 150),
      ).send,
    );

    final started = DateTime.now();
    await service.recordCrash(
      const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
    );
    expect(
      DateTime.now().difference(started),
      lessThan(const Duration(seconds: 1)),
    );
    final entries = await log.read();
    expect(entries.map((e) => e.kind), <CrashLogKind>[
      CrashLogKind.crash,
      CrashLogKind.sendFailed,
    ]);
    expect(entries.last.reason, 'transport_failed');
    expect(entries.last.durationMs, isNotNull);
    final raw = await log.file.readAsString();
    expect(raw, isNot(contains('SocketException')));
    release.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test('policy fetch reads the school answer and sends bearer header', () async {
    final (server, requestFuture) = await _serve(
      200,
      responseBody: '{"allowed":false}',
    );
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));

    final allowed = await fetchCrashReportPolicy(
      endpoint: Uri.parse(
        'http://${server.address.address}:${server.port}/v1/crash-reports/policy',
      ),
      token: () => 'device-token-value',
      client: client,
    );

    expect(allowed, isFalse);
    final request = await requestFuture;
    expect(request.method, 'GET');
    expect(request.path, '/v1/crash-reports/policy');
    expect(request.authorization, 'Bearer device-token-value');
  });

  test('policy fetch fails closed to null on bad answers', () async {
    for (final (status, body) in <(int, String)>[
      (500, '{"allowed":true}'),
      (200, '{"allowed":"yes"}'),
      (200, 'not json'),
      (200, '{"allowed":true,"extra":"${'x' * 5000}"}'),
    ]) {
      final (server, requestFuture) = await _serve(status, responseBody: body);
      final client = HttpClient();
      final result = await fetchCrashReportPolicy(
        endpoint: Uri.parse(
          'http://${server.address.address}:${server.port}/v1/crash-reports/policy',
        ),
        client: client,
      );
      await requestFuture;
      expect(result, isNull, reason: 'status=$status body=$body');
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('school policy set false stops later sends without restart', () async {
    final (server, requestFuture) = await _serve(204);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final dir = await Directory.systemTemp.createTemp('cc-transport-');
    addTearDown(() => dir.delete(recursive: true));
    final log = CrashLog(
      File('${dir.path}${Platform.pathSeparator}crash.jsonl'),
    );
    final meta = _FakeMeta();
    final service = CrashReportService(
      consentStore: _store(meta)..record(CrashConsentState.granted),
      log: log,
      buildId: '9.0.0+1',
      schoolPolicyAllows: true,
      transport: buildCrashReportTransport(
        endpoint: 'http://${server.address.address}:${server.port}/crash',
        client: client,
      ),
    );
    expect(service.schoolPolicyAllows, isTrue);
    service.schoolPolicyAllows = false;
    expect(service.schoolPolicyAllows, isFalse);

    await service.recordCrash(
      const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
    );

    expect((await log.read()).map((e) => e.kind), <CrashLogKind>[
      CrashLogKind.crash,
    ]);
    final gotRequest = await Future.any<bool>(<Future<bool>>[
      requestFuture.then((_) => true),
      Future<bool>.delayed(const Duration(milliseconds: 200), () => false),
    ]);
    expect(gotRequest, isFalse);
  });

  test('startup crash logs at once and waits for a policy opt-out', () async {
    final (server, requestFuture) = await _serve(204);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final dir = await Directory.systemTemp.createTemp('cc-transport-');
    addTearDown(() => dir.delete(recursive: true));
    final log = CrashLog(
      File('${dir.path}${Platform.pathSeparator}crash.jsonl'),
    );
    final gate = Completer<void>();
    final meta = _FakeMeta();
    final service = CrashReportService(
      consentStore: _store(meta)..record(CrashConsentState.granted),
      log: log,
      buildId: '9.0.0+1',
      schoolPolicyAllows: true,
      schoolPolicyReady: gate.future,
      transport: buildCrashReportTransport(
        endpoint: 'http://${server.address.address}:${server.port}/crash',
        client: client,
      ),
    );

    final crash = service.recordCrash(
      const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
    );
    final before = await _waitForLog(log, 1);
    expect(before.map((e) => e.kind), <CrashLogKind>[CrashLogKind.crash]);

    var uploaded = false;
    requestFuture.then((_) => uploaded = true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(uploaded, isFalse);

    service.schoolPolicyAllows = false;
    gate.complete();
    await crash;
    expect((await log.read()).map((e) => e.kind), <CrashLogKind>[
      CrashLogKind.crash,
    ]);
    final gotRequest = await Future.any<bool>(<Future<bool>>[
      requestFuture.then((_) => true),
      Future<bool>.delayed(const Duration(milliseconds: 150), () => false),
    ]);
    expect(gotRequest, isFalse);
  });

  test('startup crash uploads after an allowing policy result', () async {
    final (server, requestFuture) = await _serve(204);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final dir = await Directory.systemTemp.createTemp('cc-transport-');
    addTearDown(() => dir.delete(recursive: true));
    final log = CrashLog(
      File('${dir.path}${Platform.pathSeparator}crash.jsonl'),
    );
    final gate = Completer<void>();
    final meta = _FakeMeta();
    final service = CrashReportService(
      consentStore: _store(meta)..record(CrashConsentState.granted),
      log: log,
      buildId: '9.0.0+1',
      schoolPolicyAllows: true,
      schoolPolicyReady: gate.future,
      transport: buildCrashReportTransport(
        endpoint: 'http://${server.address.address}:${server.port}/crash',
        client: client,
      ),
    );

    final crash = service.recordCrash(
      const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
    );
    expect((await _waitForLog(log, 1)).map((e) => e.kind), <CrashLogKind>[
      CrashLogKind.crash,
    ]);
    var uploaded = false;
    requestFuture.then((_) => uploaded = true);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(uploaded, isFalse);

    gate.complete();
    await crash;
    final request = await requestFuture;
    expect(request.path, '/crash');
    expect((await log.read()).map((e) => e.kind), <CrashLogKind>[
      CrashLogKind.crash,
      CrashLogKind.sent,
    ]);
  });

  test('consent and policy still gate HTTP sending', () async {
    final (server, requestFuture) = await _serve(204);
    addTearDown(() => server.close(force: true));
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final dir = await Directory.systemTemp.createTemp('cc-transport-');
    addTearDown(() => dir.delete(recursive: true));
    final log = CrashLog(
      File('${dir.path}${Platform.pathSeparator}crash.jsonl'),
    );
    final meta = _FakeMeta();
    final send = buildCrashReportTransport(
      endpoint: 'http://${server.address.address}:${server.port}/crash',
      client: client,
    );
    final denied = CrashReportService(
      consentStore: _store(meta),
      log: log,
      buildId: '9.0.0+1',
      schoolPolicyAllows: true,
      transport: send,
    );

    await denied.recordCrash(
      const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
    );
    expect((await log.read()).map((e) => e.kind), <CrashLogKind>[
      CrashLogKind.crash,
    ]);

    final gated = CrashReportService(
      consentStore: _store(meta)..record(CrashConsentState.granted),
      log: log,
      buildId: '9.0.0+1',
      schoolPolicyAllows: false,
      transport: send,
    );
    await gated.recordCrash(
      const CrashEvent(errorType: 'StateError', stackTrace: 'frame:1:2'),
    );
    expect((await log.read()).map((e) => e.kind), <CrashLogKind>[
      CrashLogKind.crash,
      CrashLogKind.crash,
    ]);
    final gotRequest = await Future.any<bool>(<Future<bool>>[
      requestFuture.then((_) => true),
      Future<bool>.delayed(const Duration(milliseconds: 200), () => false),
    ]);
    expect(gotRequest, isFalse);
  });
}
