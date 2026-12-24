import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/gate/gate_models.dart';
import 'package:campuscore_app/features/gate/gate_repository.dart';
import 'package:campuscore_app/features/gate/gate_scan_screen.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGateRepository implements GateRepository {
  _FakeGateRepository({
    this.freshness = GateFreshness.verifiedFresh,
    this.warning = '',
  });

  final GateFreshness freshness;
  final String warning;
  final List<GateCollector> collectors = const <GateCollector>[
    GateCollector(id: 'c-approved', displayName: 'Approved Collector', relationship: 'mother', approved: true),
    GateCollector(id: 'c-blocked', displayName: 'Other Person', relationship: 'other', approved: false),
  ];
  final List<Map<String, Object?>> scanCalls = <Map<String, Object?>>[];
  final List<Map<String, Object?>> pickupCalls = <Map<String, Object?>>[];
  int pickupFailuresBeforeSuccess = 0;

  @override
  Future<GateScan> scan({
    required String token,
    required DateTime deviceTime,
    required Duration cacheAge,
    required String operationId,
    String gateDeviceId = '',
    List<String> revokedRefs = const <String>[],
  }) async {
    scanCalls.add(<String, Object?>{
      'token': token,
      'deviceTime': deviceTime,
      'cacheAge': cacheAge,
      'operationId': operationId,
      'gateDeviceId': gateDeviceId,
    });
    return GateScan(
      id: 'scan-1',
      credentialRef: 'student-ref-1',
      studentId: 'student-ref-1',
      deviceTime: deviceTime,
      cacheAgeSeconds: cacheAge.inSeconds,
      verifiedFresh: freshness == GateFreshness.verifiedFresh,
      freshness: freshness,
      warning: warning,
      operationId: operationId,
    );
  }

  @override
  Future<GatePickup> pickup({
    required String token,
    required String collectorId,
    required DateTime deviceTime,
    required Duration cacheAge,
    required String operationId,
    String gateDeviceId = '',
    List<String> revokedRefs = const <String>[],
  }) async {
    pickupCalls.add(<String, Object?>{
      'token': token,
      'collectorId': collectorId,
      'deviceTime': deviceTime,
      'cacheAge': cacheAge,
      'operationId': operationId,
      'gateDeviceId': gateDeviceId,
    });
    if (pickupFailuresBeforeSuccess > 0) {
      pickupFailuresBeforeSuccess--;
      throw const GateRepositoryException('offline', 'The server did not answer in time.');
    }
    final approved = collectors
        .where((collector) => collector.id == collectorId && collector.approved)
        .toList();
    final matched = collectors.where((collector) => collector.id == collectorId).toList();
    final released = approved.isNotEmpty;
    return GatePickup(
      id: released ? 'pickup-released' : 'pickup-blocked',
      scanId: 'scan-1',
      studentId: 'student-ref-1',
      collectorId: collectorId,
      collectorName: matched.isEmpty ? '' : matched.first.displayName,
      status: released ? 'released' : 'blocked',
      reason: released ? '' : 'unapproved_collector',
      escalated: !released,
      freshness: freshness,
      warning: warning,
      deviceTime: deviceTime,
      cacheAgeSeconds: cacheAge.inSeconds,
    );
  }

  @override
  Future<GateCollectorList> loadCollectors(String studentId) async =>
      GateCollectorList(studentId: studentId, collectors: collectors);
}

Future<void> _pumpScreen(WidgetTester tester, _FakeGateRepository repository) async {
  tester.view.physicalSize = const Size(1400, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: CampusCoreTheme.light(),
    home: Scaffold(
      body: GateScanScreen(
        repository: repository,
        gateDeviceId: 'device-1',
        now: () => DateTime.utc(2026, 12, 16, 8),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('fresh scan shows verified fresh and releases an approved collector', (tester) async {
    final repository = _FakeGateRepository();
    await _pumpScreen(tester, repository);

    await tester.enterText(find.byKey(const Key('gate-token-field')), 'CC8.token.sig');
    await tester.tap(find.byKey(const Key('gate-scan-button')));
    await tester.pumpAndSettle();

    expect(repository.scanCalls, hasLength(1));
    expect(repository.scanCalls.single['token'], 'CC8.token.sig');
    expect(repository.scanCalls.single['cacheAge'], const Duration(seconds: 60));
    expect(
      tester.widget<Text>(find.byKey(const Key('gate-freshness-banner'))).data,
      'Verified fresh',
    );
    expect(find.byKey(const Key('gate-warning')), findsNothing);
    expect(find.byKey(const Key('gate-collector-c-approved')), findsOneWidget);
    expect(find.byKey(const Key('gate-collector-c-blocked')), findsOneWidget);

    await tester.tap(find.byKey(const Key('gate-collector-c-approved')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const Key('gate-collector-field'))).controller?.text,
        'c-approved');

    await tester.tap(find.byKey(const Key('gate-release-button')));
    await tester.pumpAndSettle();

    expect(repository.pickupCalls, hasLength(1));
    expect(repository.pickupCalls.single['collectorId'], 'c-approved');
    expect(
      tester.widget<Text>(find.byKey(const Key('gate-pickup-status'))).data,
      'Released',
    );
    expect(find.byKey(const Key('gate-escalation')), findsNothing);
  });

  testWidgets('stale cache shows a warning on scan and release', (tester) async {
    const warning = 'Revocation cache is stale. Verify the collector manually before release.';
    final repository = _FakeGateRepository(
      freshness: GateFreshness.stale,
      warning: warning,
    );
    await _pumpScreen(tester, repository);

    await tester.enterText(find.byKey(const Key('gate-token-field')), 'CC8.token.sig');
    await tester.enterText(find.byKey(const Key('gate-cache-age-field')), '600');
    await tester.tap(find.byKey(const Key('gate-scan-button')));
    await tester.pumpAndSettle();

    expect(repository.scanCalls.single['cacheAge'], const Duration(seconds: 600));
    expect(
      tester.widget<Text>(find.byKey(const Key('gate-freshness-banner'))).data,
      'Stale cache',
    );
    expect(tester.widget<Text>(find.byKey(const Key('gate-warning'))).data, warning);
    expect(
      tester.widget<Text>(find.byKey(const Key('gate-scan-meta'))).data,
      'Cache age 600s · student-ref-1',
    );

    await tester.tap(find.byKey(const Key('gate-collector-c-approved')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gate-release-button')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('gate-pickup-warning'))).data, warning);
  });

  testWidgets('an unapproved collector is blocked and escalated', (tester) async {
    final repository = _FakeGateRepository();
    await _pumpScreen(tester, repository);

    await tester.enterText(find.byKey(const Key('gate-token-field')), 'CC8.token.sig');
    await tester.tap(find.byKey(const Key('gate-scan-button')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('gate-collector-c-blocked')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gate-release-button')));
    await tester.pumpAndSettle();

    expect(repository.pickupCalls.single['collectorId'], 'c-blocked');
    expect(
      tester.widget<Text>(find.byKey(const Key('gate-pickup-status'))).data,
      'Release blocked',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('gate-escalation'))).data,
      'Escalated to supervisor',
    );
  });

  testWidgets('a failed release keeps the operation id for the retry', (tester) async {
    final repository = _FakeGateRepository()..pickupFailuresBeforeSuccess = 1;
    await _pumpScreen(tester, repository);

    await tester.enterText(find.byKey(const Key('gate-token-field')), 'CC8.token.sig');
    await tester.tap(find.byKey(const Key('gate-scan-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gate-collector-c-approved')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('gate-release-button')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const Key('gate-error'))).data,
        'The server did not answer in time.');

    await tester.tap(find.byKey(const Key('gate-release-button')));
    await tester.pumpAndSettle();
    expect(repository.pickupCalls, hasLength(2));
    expect(
      repository.pickupCalls[0]['operationId'],
      repository.pickupCalls[1]['operationId'],
    );
    expect(tester.widget<Text>(find.byKey(const Key('gate-pickup-status'))).data, 'Released');
  });

  testWidgets('the gate route allows only gate.scan roles and lists the gate nav item', (tester) async {
    tester.view.physicalSize = const Size(1440, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repository = _FakeGateRepository();
    await tester.pumpWidget(CampusCoreApp(
      initialLocation: '/gate',
      roles: const <TenantRole>{TenantRole.gateOfficer},
      gateRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gate-scan-button')), findsOneWidget);
    expect(find.byKey(const Key('cc-nav-/gate')), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);

    await tester.pumpWidget(CampusCoreApp(
      key: UniqueKey(),
      initialLocation: '/gate',
      roles: const <TenantRole>{TenantRole.teacher},
      gateRepository: repository,
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byKey(const Key('gate-scan-button')), findsNothing);
    expect(find.byKey(const Key('cc-nav-/gate')), findsNothing);
  });

  test('HTTP repository scans, loads collectors and records pickup with branch and token', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final uris = <Uri>[];
    final bodies = <Map<String, Object?>>[];
    String? auth;
    var reply = <String, Object?>{};
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      uris.add(request.uri);
      auth = request.headers.value(HttpHeaders.authorizationHeader);
      final text = await utf8.decoder.bind(request).join();
      if (text.trim().isNotEmpty) {
        bodies.add(Map<String, Object?>.from(jsonDecode(text) as Map));
      }
      request.response.statusCode = 200;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(reply));
      await request.response.close();
    });

    final repository = HttpGateRepository(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
      branchId: 'branch-1',
      token: () => 'token-1',
    );
    final at = DateTime.utc(2026, 12, 16, 8);

    reply = <String, Object?>{
      'id': 'scan-1', 'credentialRef': 'student-ref-1', 'studentId': 'student-ref-1',
      'deviceTime': at.toIso8601String(), 'cacheAgeSeconds': 30,
      'verifiedFresh': true, 'freshness': 'verified_fresh', 'operationId': 'op-1',
    };
    final scan = await repository.scan(
      token: 'CC8.token.sig', deviceTime: at, cacheAge: const Duration(seconds: 30),
      operationId: 'op-1', gateDeviceId: 'device-1', revokedRefs: const <String>['r1'],
    );
    expect(auth, 'Bearer token-1');
    expect(uris.last.path, '/v1/gate/scan');
    expect(bodies.last['branchId'], 'branch-1');
    expect(bodies.last['cacheAgeSeconds'], 30);
    expect(bodies.last['revokedRefs'], ['r1']);
    expect(scan.freshness, GateFreshness.verifiedFresh);

    reply = <String, Object?>{
      'studentId': 'student-ref-1',
      'collectors': [
        {'id': 'c1', 'displayName': 'Collector One', 'relationship': 'mother', 'approved': true},
      ],
    };
    final collectors = await repository.loadCollectors('student-ref-1');
    expect(uris.last.path, '/v1/gate/collectors');
    expect(uris.last.queryParameters['branchId'], 'branch-1');
    expect(uris.last.queryParameters['studentId'], 'student-ref-1');
    expect(collectors.collectors.single.approved, isTrue);

    reply = <String, Object?>{
      'id': 'pickup-1', 'scanId': 'scan-1', 'studentId': 'student-ref-1',
      'collectorId': 'c1', 'collectorName': 'Collector One', 'status': 'blocked',
      'reason': 'unapproved_collector', 'escalated': true, 'freshness': 'stale',
      'warning': 'Revocation cache is stale.', 'deviceTime': at.toIso8601String(),
      'cacheAgeSeconds': 600,
    };
    final pickup = await repository.pickup(
      token: 'CC8.token.sig', collectorId: 'c1', deviceTime: at,
      cacheAge: const Duration(seconds: 600), operationId: 'op-2',
    );
    expect(uris.last.path, '/v1/gate/pickups');
    expect(bodies.last['collectorId'], 'c1');
    expect(bodyHasOperation(bodies.last), isTrue);
    expect(pickup.blocked, isTrue);
    expect(pickup.escalated, isTrue);
  });
}

bool bodyHasOperation(Map<String, Object?> body) =>
    (body['operationId'] as String?)?.isNotEmpty == true;
