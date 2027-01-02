import 'dart:convert';

import 'package:campuscore_super_admin/core/console_api.dart';
import 'package:campuscore_super_admin/features/branches/branch_repository.dart';
import 'package:campuscore_super_admin/features/crash_policy/crash_policy_repository.dart';
import 'package:campuscore_super_admin/features/invites/invite_repository.dart';
import 'package:campuscore_super_admin/features/tenants/tenant_repository.dart';
import 'package:campuscore_super_admin/features/trial/trial_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const _tenant = '11111111-1111-1111-1111-111111111111';

class _Call {
  _Call(this.method, this.url, this.bearer, this.body);
  final String method;
  final Uri url;
  final String? bearer;
  final Object? body;
}

class _FakeTransport implements ConsoleTransport {
  _FakeTransport(this.responses);

  final List<ConsoleResponse> responses;
  final List<_Call> calls = [];

  @override
  Future<ConsoleResponse> send({
    required String method,
    required Uri url,
    String? bearerToken,
    Object? body,
  }) async {
    calls.add(_Call(method, url, bearerToken, body));
    return responses.removeAt(0);
  }
}

ConsoleResponse _json(
  Object body, {
  int status = 200,
  Map<String, String> headers = const {},
}) {
  return ConsoleResponse(
    status: status,
    body: jsonEncode(body),
    headers: headers,
  );
}

ConsoleApi _api(_FakeTransport transport) {
  return ConsoleApi(
    baseUrl: Uri.parse('https://console.example/api'),
    bearerToken: 'token-123',
    transport: transport,
  );
}

void main() {
  test(
    'tenant list uses the base path, bearer token and parses the directory',
    () async {
      final transport = _FakeTransport([
        _json({
          'tenants': [
            {
              'id': _tenant,
              'code': 'campus-01',
              'status': 'trial',
              'createdAt': '2026-12-10T08:00:00Z',
            },
          ],
        }),
      ]);
      final tenants = await _api(transport).tenants.list();

      expect(transport.calls.single.method, 'GET');
      expect(
        transport.calls.single.url.toString(),
        'https://console.example/api/v1/platform/tenants',
      );
      expect(transport.calls.single.bearer, 'token-123');
      expect(tenants.single.code, 'campus-01');
      expect(tenants.single.status, TenantStatus.trial);
      expect(tenants.single.id, _tenant);
    },
  );

  test('a denied invite call becomes InviteAccessDeniedException', () async {
    final transport = _FakeTransport([
      _json({
        'code': 'platform_permission_denied',
        'detail': 'Permission required.',
      }, status: 403),
    ]);
    expect(
      () => _api(transport).invites.list(_tenant),
      throwsA(isA<InviteAccessDeniedException>()),
    );
  });

  test('branch_limit conflict becomes BranchLimitException with the cap named', () async {
    final transport = _FakeTransport([
      _json({
        'code': 'branch_limit',
        'detail':
            'branch: plan limit reached: this plan allows 1 active branch(es)',
      }, status: 409),
    ]);
    await expectLater(
      _api(transport).branches.provision(
        tenantId: _tenant,
        code: 'north',
        name: 'North Campus',
        timezoneId: 'Asia/Karachi',
      ),
      throwsA(
        isA<BranchLimitException>().having(
          (e) => e.message,
          'message',
          contains('1 active branch'),
        ),
      ),
    );
  });

  test(
    'trial fetch maps 404 to TrialNotFoundException and keeps dates UTC',
    () async {
      final notFound = _FakeTransport([
        _json({'code': 'not_found', 'detail': 'none'}, status: 404),
      ]);
      expect(
        () => _api(notFound).trials.fetch(_tenant),
        throwsA(isA<TrialNotFoundException>()),
      );

      final found = _FakeTransport([
        _json({
          'trialId': 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
          'tenantId': _tenant,
          'state': 'active',
          'mode': 'read_write',
          'endsAt': '2026-12-25T09:00:00Z',
          'graceDays': 3,
          'daysLeft': 14,
          'version': 1,
          'actions': ['extend', 'pause'],
          'events': [
            {
              'at': '2026-12-11T09:00:00Z',
              'actor': 'operator-1',
              'action': 'start',
              'reason': 'partner trial',
              'from': 'invited',
              'to': 'active',
            },
          ],
          'startsAt': '2026-12-11T09:00:00Z',
        }),
      ]);
      final trial = await _api(found).trials.fetch(_tenant);
      expect(trial.state, TrialState.active);
      expect(trial.mode, TrialMode.readWrite);
      expect(trial.endsAt.isUtc, isTrue);
      expect(trial.actions, ['extend', 'pause']);
      expect(trial.events.single.from, TrialState.invited);
    },
  );

  test('trial change sends only the fields the action needs and reads the replay header', () async {
    final transport = _FakeTransport([
      _json(
        {
          'tenantId': _tenant,
          'state': 'active',
          'mode': 'read_write',
          'endsAt': '2026-12-25T09:00:00Z',
          'graceDays': 3,
          'daysLeft': 14,
          'version': 1,
          'actions': const [],
          'events': const [],
        },
        headers: {'idempotent-replayed': 'true'},
      ),
    ]);

    final result = await _api(transport).trials.change(
      _tenant,
      const TrialChange(
        action: 'extend',
        reason: 'school asked',
        idempotencyKey: 'key-0000000000001',
        days: 5,
      ),
    );

    final call = transport.calls.single;
    expect(call.method, 'PATCH');
    expect(call.url.path, '/api/v1/platform/tenants/$_tenant/trial');
    final body = call.body as Map<String, dynamic>;
    expect(body['action'], 'extend');
    expect(body['days'], 5);
    expect(body.containsKey('retentionHours'), isFalse);
    expect(body.containsKey('exportOffered'), isFalse);
    expect(result.replayed, isTrue);
  });

  test(
    'trial conflict is a TrialConflictException carrying the server detail',
    () async {
      final transport = _FakeTransport([
        _json({
          'code': 'invalid_transition',
          'detail':
              'transition not allowed from current state: resume from active',
        }, status: 409),
      ]);
      await expectLater(
        _api(transport).trials.change(
          _tenant,
          const TrialChange(
            action: 'resume',
            reason: 'reopen',
            idempotencyKey: 'key-0000000000002',
          ),
        ),
        throwsA(
          isA<TrialConflictException>().having(
            (e) => e.message,
            'message',
            contains('resume from active'),
          ),
        ),
      );
    },
  );

  test(
    'crash policy fetches and updates a tenant with the bearer token',
    () async {
      final transport = _FakeTransport([
        _json({'tenantId': _tenant, 'allowed': true}),
        _json({'tenantId': _tenant, 'allowed': false}),
      ]);
      final api = _api(transport);
      final initial = await api.crashPolicies.fetch(_tenant);
      expect(initial.tenantId, _tenant);
      expect(initial.allowed, isTrue);

      final updated = await api.crashPolicies.setAllowed(
        _tenant,
        allowed: false,
      );
      expect(updated.allowed, isFalse);
      expect(transport.calls[0].method, 'GET');
      expect(
        transport.calls[0].url.path,
        '/api/v1/platform/tenants/$_tenant/crash-policy',
      );
      expect(transport.calls[1].method, 'PUT');
      expect(transport.calls[1].body, {'allowed': false});
      expect(transport.calls[1].bearer, 'token-123');
    },
  );

  test('crash policy maps denial, unavailable store and offline', () async {
    final deniedTransport = _FakeTransport([
      _json({
        'code': 'platform_permission_denied',
        'detail': 'Permission required.',
      }, status: 403),
    ]);
    await expectLater(
      _api(deniedTransport).crashPolicies.fetch(_tenant),
      throwsA(isA<CrashPolicyAccessDeniedException>()),
    );

    final unavailableTransport = _FakeTransport([
      _json({
        'code': 'policy_unavailable',
        'detail': 'Policy store unavailable.',
      }, status: 503),
    ]);
    await expectLater(
      _api(unavailableTransport).crashPolicies
          .setAllowed(_tenant, allowed: false),
      throwsA(
        isA<CrashPolicyRequestException>().having(
          (e) => e.code,
          'code',
          'policy_unavailable',
        ),
      ),
    );

    final offlineApi = ConsoleApi(
      baseUrl: Uri.parse('https://console.example'),
      transport: _ThrowingTransport(),
    );
    await expectLater(
      offlineApi.crashPolicies.fetch(_tenant),
      throwsA(isA<CrashPolicyOfflineException>()),
    );
  });

  test('an unreachable API is reported as a transport failure', () async {
    final api = ConsoleApi(
      baseUrl: Uri.parse('https://console.example'),
      transport: _ThrowingTransport(),
    );
    expect(() => api.tenants.list(), throwsA(isA<ConsoleTransportException>()));
  });

  test('delegation matrix lists rows and locks one with a reason', () async {
    final transport = _FakeTransport([
      _json({
        'rows': [
          {'area': 'fees', 'mode': 'delegable', 'locked': false},
        ],
      }),
      _json({
        'area': 'fees',
        'mode': 'delegable',
        'locked': true,
        'lockedBy': 'super-1',
      }),
    ]);
    final api = _api(transport);
    final rows = await api.delegationMatrix.list(_tenant);
    expect(rows.single.area, 'fees');
    expect(rows.single.isDelegable, isTrue);
    expect(rows.single.locked, isFalse);

    final locked = await api.delegationMatrix.setLock(
      tenantId: _tenant,
      area: 'fees',
      locked: true,
      reason: 'Group policy',
    );
    expect(locked.locked, isTrue);
    expect(transport.calls.last.method, 'PUT');
    expect(
      transport.calls.last.url.toString(),
      'https://console.example/api/v1/platform/tenants/$_tenant/delegation-matrix/fees/lock',
    );
    expect(transport.calls.last.body, {
      'locked': true,
      'reason': 'Group policy',
    });
  });
}

class _ThrowingTransport implements ConsoleTransport {
  @override
  Future<ConsoleResponse> send({
    required String method,
    required Uri url,
    String? bearerToken,
    Object? body,
  }) async {
    throw const ConsoleTransportException('The console API is unreachable.');
  }
}
