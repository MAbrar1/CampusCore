import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import '../branches/branch_repository.dart';
import '../branches/branches_screen.dart';
import '../cost/cost_repository.dart';
import '../cost/cost_screen.dart';
import '../crash_policy/crash_policy_repository.dart';
import '../crash_policy/crash_policy_screen.dart';
import '../devices/device_repository.dart';
import '../devices/devices_screen.dart';
import '../invites/invite_repository.dart';
import '../support/support_repository.dart';
import '../support/support_screen.dart';
import '../invites/invites_screen.dart';
import '../multi_branch_management/delegation_matrix_repository.dart';
import '../multi_branch_management/delegation_matrix_screen.dart';
import '../trial/trial_repository.dart';
import '../trial/trial_screen.dart';
import 'tenant_repository.dart';

/// One school: its Tenant Admin invitation, its branches and its trial. Each tab is the
/// feature screen, embedded so the tenant header and tabs stay visible.
class TenantDetailScreen extends StatelessWidget {
  const TenantDetailScreen({
    super.key,
    required this.tenant,
    required this.invites,
    required this.branches,
    required this.trials,
    required this.devices,
    required this.support,
    this.cost,
    this.crashPolicies,
    this.delegationMatrix,
    this.canManage = true,
  });

  final Tenant tenant;
  final InviteRepository invites;
  final BranchRepository branches;
  final TrialRepository trials;
  final DeviceRepository devices;
  final SupportRepository support;
  final CostRepository? cost;
  final CrashPolicyRepository? crashPolicies;
  final DelegationMatrixRepository? delegationMatrix;
  final bool canManage;

  @override
  Widget build(BuildContext context) {
    final tabs = <Tab>[
      const Tab(text: 'Tenant Admin'),
      const Tab(text: 'Branches'),
      const Tab(text: 'Trial'),
      const Tab(text: 'Devices'),
      const Tab(text: 'Support'),
      if (cost != null) Tab(text: AppLocalizations.of(context).costTitle),
      if (crashPolicies != null)
        Tab(text: AppLocalizations.of(context).crashPolicyTitle),
      if (delegationMatrix != null)
        Tab(text: AppLocalizations.of(context).multiBranchDelegationTitle),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tenant.code),
          bottom: TabBar(tabs: tabs),
        ),
        body: TabBarView(
          children: [
            InvitesScreen(
              repository: invites,
              tenantId: tenant.id,
              canInvite: canManage,
              embedded: true,
            ),
            BranchesScreen(
              repository: branches,
              tenantId: tenant.id,
              canProvision: canManage,
              embedded: true,
            ),
            TrialScreen(
              repository: trials,
              tenantId: tenant.id,
              canChange: canManage,
              embedded: true,
            ),
            DevicesScreen(
              repository: devices,
              tenantId: tenant.id,
              canManage: canManage,
              embedded: true,
            ),
            SupportAccessScreen(
              repository: support,
              tenantId: tenant.id,
              embedded: true,
            ),
            if (cost != null)
              CostScreen(
                repository: cost!,
                tenantId: tenant.id,
                embedded: true,
              ),
            if (crashPolicies != null)
              CrashPolicyScreen(
                repository: crashPolicies!,
                tenantId: tenant.id,
                canManage: canManage,
                embedded: true,
              ),
            if (delegationMatrix != null)
              DelegationMatrixScreen(
                repository: delegationMatrix!,
                tenantId: tenant.id,
                canManage: canManage,
                embedded: true,
              ),
          ],
        ),
      ),
    );
  }
}
