import 'package:material_ui/material_ui.dart';

import '../branches/branch_repository.dart';
import '../branches/branches_screen.dart';
import '../devices/device_repository.dart';
import '../devices/devices_screen.dart';
import '../invites/invite_repository.dart';
import '../support/support_repository.dart';
import '../support/support_screen.dart';
import '../invites/invites_screen.dart';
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
    this.canManage = true,
  });

  final Tenant tenant;
  final InviteRepository invites;
  final BranchRepository branches;
  final TrialRepository trials;
  final DeviceRepository devices;
  final SupportRepository support;
  final bool canManage;

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tenant.code),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Tenant Admin'),
              Tab(text: 'Branches'),
              Tab(text: 'Trial'),
              Tab(text: 'Devices'),
              Tab(text: 'Support'),
            ],
          ),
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
          ],
        ),
      ),
    );
  }
}
