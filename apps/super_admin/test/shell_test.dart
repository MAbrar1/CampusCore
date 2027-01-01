import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_super_admin/features/branches/branch_repository.dart';
import 'package:campuscore_super_admin/features/crash_policy/crash_policy_repository.dart';
import 'package:campuscore_super_admin/features/devices/device_repository.dart';
import 'package:campuscore_super_admin/features/support/support_repository.dart';
import 'package:campuscore_super_admin/features/invites/invite_repository.dart';
import 'package:campuscore_super_admin/features/tenants/tenant_detail_screen.dart';
import 'package:campuscore_super_admin/features/tenants/tenant_repository.dart';
import 'package:campuscore_super_admin/features/tenants/tenants_screen.dart';
import 'package:campuscore_super_admin/features/trial/trial_repository.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final _tenant = Tenant(
  id: '11111111-1111-1111-1111-111111111111',
  code: 'campus-01',
  status: TenantStatus.trial,
  createdAt: DateTime.utc(2026, 12, 10),
);

class _FakeTenants implements TenantRepository {
  _FakeTenants({this.rows = const [], this.denied = false});

  final List<Tenant> rows;
  final bool denied;
  String? created;

  @override
  Future<List<Tenant>> list() async {
    if (denied) throw const TenantAccessDeniedException();
    return rows;
  }

  @override
  Future<Tenant> create(String code) async {
    created = code;
    return Tenant(
      id: '22222222-2222-2222-2222-222222222222',
      code: code,
      status: TenantStatus.provisioning,
      createdAt: DateTime.utc(2026, 12, 11),
    );
  }
}

class _FakeInvites implements InviteRepository {
  @override
  Future<List<Invite>> list(String tenantId) async => const [];

  @override
  Future<Invite> create({
    required String tenantId,
    required String email,
  }) async => throw UnimplementedError();

  @override
  Future<Invite> resend({
    required String tenantId,
    required String inviteId,
  }) async => throw UnimplementedError();

  @override
  Future<Invite> revoke({
    required String tenantId,
    required String inviteId,
  }) async => throw UnimplementedError();
}

class _FakeBranches implements BranchRepository {
  @override
  Future<List<Branch>> listBranches(String tenantId) async => const [];

  @override
  Future<List<BranchRequest>> listRequests({
    String? tenantId,
    BranchRequestState? state,
  }) async => const [];

  @override
  Future<Branch> provision({
    required String tenantId,
    required String code,
    required String name,
    required String timezoneId,
  }) async => throw UnimplementedError();

  @override
  Future<Branch> retire({
    required String tenantId,
    required String branchId,
  }) async => throw UnimplementedError();

  @override
  Future<BranchDecision> decide({
    required String requestId,
    required bool approve,
    required String reason,
  }) async => throw UnimplementedError();
}

class _FakeCrashPolicies implements CrashPolicyRepository {
  @override
  Future<CrashPolicy> fetch(String tenantId) async =>
      CrashPolicy(tenantId: tenantId, allowed: true);

  @override
  Future<CrashPolicy> setAllowed(
    String tenantId, {
    required bool allowed,
  }) async => CrashPolicy(tenantId: tenantId, allowed: allowed);
}

class _FakeSupport implements SupportRepository {
  @override
  Future<List<SupportSession>> list(String tenantId) async => const [];

  @override
  Future<List<SupportTransparencyEvent>> transparency(String tenantId) async =>
      const [];
}

class _FakeDevices implements DeviceRepository {
  @override
  Future<List<Device>> list(String tenantId) async => const [];

  @override
  Future<Device> enrol({
    required String tenantId,
    required DeviceKind kind,
    required String branchId,
    required String publicKeyBase64,
  }) async => throw UnimplementedError();

  @override
  Future<Device> revoke({
    required String tenantId,
    required String deviceId,
  }) async => throw UnimplementedError();
}

class _FakeTrials implements TrialRepository {
  @override
  Future<TrialSummary> fetch(String tenantId) async => TrialSummary(
    trialId: 'dddddddd-dddd-4ddd-8ddd-dddddddddddd',
    tenantId: tenantId,
    state: TrialState.active,
    mode: TrialMode.readWrite,
    endsAt: DateTime.utc(2026, 12, 25),
    graceDays: 3,
    daysLeft: 14,
    version: 1,
    actions: const ['extend'],
    events: const [],
  );

  @override
  Future<TrialResult> change(String tenantId, TrialChange change) async =>
      throw UnimplementedError();
}

void main() {
  testWidgets('tenant list opens the tenant detail', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TenantsScreen(
          repository: _FakeTenants(rows: [_tenant]),
          detailBuilder: (tenant) => Text('detail: ${tenant.code}'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('campus-01'), findsOneWidget);
    await tester.tap(find.text('campus-01'));
    await tester.pumpAndSettle();

    expect(find.text('detail: campus-01'), findsOneWidget);
  });

  testWidgets('an empty directory teaches the next step', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TenantsScreen(
          repository: _FakeTenants(),
          detailBuilder: (tenant) => const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No tenants yet'), findsOneWidget);
    expect(find.textContaining('invite its Tenant Admin'), findsOneWidget);
  });

  testWidgets('a denied directory says why, not a blank list', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TenantsScreen(
          repository: _FakeTenants(denied: true),
          detailBuilder: (tenant) => const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Access denied'), findsOneWidget);
    expect(find.textContaining('tenant permission'), findsOneWidget);
  });

  testWidgets('tenant detail shows the three tabs and switches between them', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: TenantDetailScreen(
          tenant: _tenant,
          invites: _FakeInvites(),
          branches: _FakeBranches(),
          trials: _FakeTrials(),
          devices: _FakeDevices(),
          support: _FakeSupport(),
          crashPolicies: _FakeCrashPolicies(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('campus-01'), findsOneWidget);
    expect(find.text('Crash policy'), findsOneWidget);
    expect(find.text('Tenant Admin'), findsOneWidget);
    expect(find.text('Branches'), findsOneWidget);
    expect(find.text('Trial'), findsOneWidget);
    expect(find.text('Devices'), findsOneWidget);
    // Invitations tab is first: its own empty state is visible.
    expect(find.text('No Tenant Admins yet'), findsOneWidget);

    await tester.tap(find.text('Branches'));
    await tester.pumpAndSettle();
    expect(find.text('No branches yet'), findsOneWidget);

    await tester.tap(find.text('Trial'));
    await tester.pumpAndSettle();
    expect(find.text('14 days left'), findsOneWidget);
  });
}
