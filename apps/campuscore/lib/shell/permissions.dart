import 'package:campuscore_domain/campuscore_domain.dart';

/// Navigation-level permission codes for the desktop shell.
///
/// Codes follow the canonical dotted convention used by the documented cash
/// permissions (`cash.close`, `owner_draw.read`) in
/// `docs/architecture/ROLES_AND_PERMISSIONS.md`.
///
/// **Status: provisional.** DAT-05 ships the server-owned permission engine and signed
/// policy snapshot. Until then this map gives the shell a stable, testable guard so a
/// route can never be opened by a role that lacks the capability. It is a UI guard only:
/// every server command still checks permission, tenant and branch. Hiding a route is
/// never authorization.
enum ShellPermission {
  dashboardRead('dashboard.read'),
  studentsRead('students.read'),
  studentsWrite('students.write'),
  admissionsRead('admissions.read'),
  admissionsWrite('admissions.write'),
  gateScan('gate.scan'),
  feesRead('fees.read'),
  feesCollect('fees.collect'),
  attendanceRead('attendance.read'),
  attendanceWrite('attendance.write'),
  marksRead('marks.read'),
  marksWrite('marks.write'),
  staffRead('staff.read'),
  staffWrite('staff.write'),
  payrollRead('payroll.read'),
  payrollWrite('payroll.write'),
  payrollApprove('payroll.approve'),
  transportRead('transport.read'),
  transportWrite('transport.write'),
  transportTrack('transport.track'),
  transportScan('transport.scan'),
  storesRead('stores.read'),
  storesWrite('stores.write'),
  storesSell('stores.sell'),
  storesWallet('stores.wallet'),
  storesOverride('stores.override'),
  libraryRead('library.read'),
  libraryWrite('library.write'),
  visitorsRead('visitors.read'),
  visitorsWrite('visitors.write'),
  safetyIncidentsRead('safety.incidents.read'),
  safetyIncidentsWrite('safety.incidents.write'),
  safetyProtectionRead('safety.protection.read'),
  safetyProtectionWrite('safety.protection.write'),
  safetyCounsellingRead('safety.counselling.read'),
  safetyCounsellingWrite('safety.counselling.write'),
  safetyHealthRead('safety.health.read'),
  safetyHealthWrite('safety.health.write'),
  consentRead('consent.read'),
  consentWrite('consent.write'),
  dsrRead('dsr.read'),
  dsrWrite('dsr.write'),
  policyRead('policy.read'),
  policyWrite('policy.write'),
  legalRead('legal.read'),
  legalWrite('legal.write'),
  principalRead('principal.read'),
  principalWrite('principal.write'),
  publicRead('public.read'),
  publicWrite('public.write'),
  aiRead('ai.read'),
  aiUse('ai.use'),
  aiReview('ai.review'),
  aiManage('ai.manage'),
  lifecycleRead('lifecycle.read'),
  lifecycleWrite('lifecycle.write'),
  lifecyclePurgeApprove('lifecycle.purge.approve'),
  multibranchRead('multibranch.read'),
  multibranchWrite('multibranch.write'),
  multibranchApprove('multibranch.approve'),
  hostelRead('hostel.read'),
  hostelWrite('hostel.write'),
  hostelApprove('hostel.approve'),
  goliveRead('golive.read'),
  goliveWrite('golive.write'),
  goliveApprove('golive.approve'),
  parentRead('parent.read'),
  settingsRead('settings.read'),
  settingsWrite('settings.write'),
  syncRead('sync.read'),

  // Cash day controls. Each code matches the server route and the identity role
  // table, so the screen hides a control only when the server would refuse it.
  cashClose('cash.close'),
  cashReceive('cash.receive'),
  cashReopen('cash.reopen'),
  cashApproveExpense('cash.approve_expense'),
  cashHistory('cash.history'),

  // Owner private finance (FAM-24). The private vault itself has no permission
  // and is readable only by its owner; the route is shown to the tenant admin.
  ownerDrawRead('owner_draw.read'),
  ownerDrawPost('owner_draw.post'),

  // C-09 fee follow-up (defaulters). Read shows the ageing and history;
  // manage adds reminder ladder, call/meeting tasks and promises to pay.
  defaulterRead('fees.defaulter.read'),
  defaulterManage('fees.defaulter.manage'),

  // SLC-002 desktop workspace sign-in plan, local prefetch budget and
  // verified encrypted workspace relocation.
  desktopWorkspaceRead('desktop.workspace.read'),
  desktopWorkspaceManage('desktop.workspace.manage');

  const ShellPermission(this.code);

  /// Wire code used by the API, audit and future policy snapshot.
  final String code;

  static const Map<ShellPermission, Set<TenantRole>> _holders = {
    ShellPermission.dashboardRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.accountant, TenantRole.registrar,
      TenantRole.auditor, TenantRole.feeCashier,
    },
    ShellPermission.studentsRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.registrar, TenantRole.admissionsOfficer,
      TenantRole.teacher, TenantRole.accountant, TenantRole.feeCashier,
      TenantRole.frontDesk, TenantRole.gateOfficer, TenantRole.librarian,
      TenantRole.transportManager, TenantRole.wellbeingOfficer, TenantRole.storeKeeper,
      TenantRole.hrManager, TenantRole.auditor,
    },
    ShellPermission.studentsWrite: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.registrar,
      TenantRole.admissionsOfficer, TenantRole.principal,
    },
    ShellPermission.admissionsRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.registrar, TenantRole.admissionsOfficer,
      TenantRole.frontDesk, TenantRole.auditor,
    },
    ShellPermission.admissionsWrite: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.registrar, TenantRole.admissionsOfficer, TenantRole.frontDesk,
    },
    ShellPermission.gateScan: {TenantRole.tenantAdmin, TenantRole.gateOfficer},
    ShellPermission.feesRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.accountant, TenantRole.feeCashier,
      TenantRole.frontDesk, TenantRole.auditor,
    },
    ShellPermission.feesCollect: {TenantRole.tenantAdmin, TenantRole.feeCashier},
    ShellPermission.attendanceRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.teacher, TenantRole.registrar,
      TenantRole.gateOfficer, TenantRole.auditor,
    },
    ShellPermission.attendanceWrite: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.teacher,
    },
    ShellPermission.marksRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.teacher,
    },
    ShellPermission.marksWrite: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.teacher,
    },
    ShellPermission.staffRead: {
      TenantRole.tenantAdmin, TenantRole.hrManager, TenantRole.auditor,
    },
    ShellPermission.staffWrite: {TenantRole.tenantAdmin, TenantRole.hrManager},
    ShellPermission.payrollRead: {
      TenantRole.tenantAdmin, TenantRole.hrManager, TenantRole.accountant,
      TenantRole.principal, TenantRole.auditor,
    },
    ShellPermission.payrollWrite: {TenantRole.tenantAdmin, TenantRole.hrManager},
    ShellPermission.payrollApprove: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.accountant,
    },
    ShellPermission.transportRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.transportManager, TenantRole.auditor,
    },
    ShellPermission.transportWrite: {TenantRole.tenantAdmin, TenantRole.transportManager},
    ShellPermission.transportTrack: {TenantRole.tenantAdmin, TenantRole.transportManager},
    ShellPermission.transportScan: {
      TenantRole.tenantAdmin, TenantRole.transportManager, TenantRole.gateOfficer,
    },
    ShellPermission.storesRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.storeKeeper, TenantRole.feeCashier, TenantRole.auditor,
    },
    ShellPermission.storesWrite: {TenantRole.tenantAdmin, TenantRole.storeKeeper},
    ShellPermission.storesSell: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.storeKeeper, TenantRole.feeCashier,
    },
    ShellPermission.storesWallet: {
      TenantRole.tenantAdmin, TenantRole.storeKeeper, TenantRole.feeCashier,
    },
    ShellPermission.storesOverride: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
    },
    ShellPermission.libraryRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.librarian, TenantRole.gateOfficer, TenantRole.auditor,
    },
    ShellPermission.libraryWrite: {TenantRole.tenantAdmin, TenantRole.librarian},
    ShellPermission.visitorsRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.librarian, TenantRole.gateOfficer, TenantRole.auditor,
    },
    ShellPermission.visitorsWrite: {
      TenantRole.tenantAdmin, TenantRole.librarian, TenantRole.gateOfficer,
    },
    ShellPermission.safetyIncidentsRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.wellbeingOfficer, TenantRole.auditor,
    },
    ShellPermission.safetyIncidentsWrite: {TenantRole.tenantAdmin, TenantRole.wellbeingOfficer},
    ShellPermission.safetyProtectionRead: {TenantRole.tenantAdmin, TenantRole.wellbeingOfficer},
    ShellPermission.safetyProtectionWrite: {TenantRole.tenantAdmin, TenantRole.wellbeingOfficer},
    ShellPermission.safetyCounsellingRead: {TenantRole.tenantAdmin, TenantRole.wellbeingOfficer},
    ShellPermission.safetyCounsellingWrite: {TenantRole.tenantAdmin, TenantRole.wellbeingOfficer},
    ShellPermission.safetyHealthRead: {TenantRole.tenantAdmin, TenantRole.wellbeingOfficer},
    ShellPermission.safetyHealthWrite: {TenantRole.tenantAdmin, TenantRole.wellbeingOfficer},
    ShellPermission.consentRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.wellbeingOfficer, TenantRole.auditor,
    },
    ShellPermission.consentWrite: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
    },
    ShellPermission.dsrRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.auditor,
    },
    ShellPermission.dsrWrite: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
    },
    ShellPermission.policyRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.vicePrincipal,
      TenantRole.branchManager, TenantRole.hrManager, TenantRole.accountant,
      TenantRole.feeCashier, TenantRole.admissionsOfficer, TenantRole.registrar,
      TenantRole.teacher, TenantRole.librarian, TenantRole.transportManager,
      TenantRole.gateOfficer, TenantRole.wellbeingOfficer, TenantRole.storeKeeper,
      TenantRole.frontDesk, TenantRole.auditor,
    },
    ShellPermission.policyWrite: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.hrManager,
    },
    ShellPermission.legalRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.auditor,
    },
    ShellPermission.legalWrite: {
      TenantRole.tenantAdmin, TenantRole.principal,
    },
    ShellPermission.principalRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.auditor,
    },
    ShellPermission.principalWrite: {
      TenantRole.tenantAdmin, TenantRole.principal,
    },
    ShellPermission.publicRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.admissionsOfficer, TenantRole.frontDesk, TenantRole.auditor,
    },
    ShellPermission.publicWrite: {
      TenantRole.tenantAdmin, TenantRole.principal,
    },
    ShellPermission.aiRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.vicePrincipal, TenantRole.teacher, TenantRole.accountant,
      TenantRole.auditor,
    },
    ShellPermission.aiUse: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.vicePrincipal, TenantRole.teacher, TenantRole.accountant,
    },
    ShellPermission.aiReview: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.vicePrincipal,
    },
    ShellPermission.aiManage: {TenantRole.tenantAdmin, TenantRole.principal},
    ShellPermission.ownerDrawRead: {TenantRole.tenantAdmin},
    ShellPermission.ownerDrawPost: {TenantRole.tenantAdmin, TenantRole.accountant},
    ShellPermission.defaulterRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.accountant,
      TenantRole.feeCashier, TenantRole.auditor, TenantRole.branchManager,
    },
    ShellPermission.defaulterManage: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.accountant,
      TenantRole.feeCashier,
    },
    ShellPermission.desktopWorkspaceRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.accountant, TenantRole.feeCashier,
      TenantRole.admissionsOfficer, TenantRole.registrar, TenantRole.hrManager,
      TenantRole.teacher, TenantRole.librarian, TenantRole.transportManager,
      TenantRole.gateOfficer, TenantRole.wellbeingOfficer, TenantRole.storeKeeper,
      TenantRole.frontDesk, TenantRole.auditor,
    },
    ShellPermission.desktopWorkspaceManage: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.accountant, TenantRole.feeCashier,
      TenantRole.admissionsOfficer, TenantRole.registrar, TenantRole.hrManager,
      TenantRole.teacher, TenantRole.librarian, TenantRole.transportManager,
      TenantRole.gateOfficer, TenantRole.wellbeingOfficer, TenantRole.storeKeeper,
      TenantRole.frontDesk, TenantRole.auditor,
    },
    ShellPermission.lifecycleRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.vicePrincipal, TenantRole.registrar, TenantRole.accountant,
      TenantRole.auditor,
    },
    ShellPermission.lifecycleWrite: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.registrar,
    },
    ShellPermission.lifecyclePurgeApprove: {TenantRole.tenantAdmin, TenantRole.principal},
    ShellPermission.multibranchRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.accountant, TenantRole.auditor,
    },
    ShellPermission.multibranchWrite: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.accountant,
    },
    ShellPermission.multibranchApprove: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.accountant,
    },
    ShellPermission.hostelRead: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.vicePrincipal, TenantRole.gateOfficer, TenantRole.auditor,
      TenantRole.guardian,
    },
    ShellPermission.hostelWrite: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.vicePrincipal,
    },
    ShellPermission.hostelApprove: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.branchManager,
      TenantRole.guardian,
    },
    ShellPermission.goliveRead: {
      TenantRole.tenantAdmin,
      TenantRole.principal,
      TenantRole.branchManager,
      TenantRole.registrar,
      TenantRole.accountant,
      TenantRole.auditor,
    },
    ShellPermission.goliveWrite: {
      TenantRole.tenantAdmin,
      TenantRole.principal,
      TenantRole.branchManager,
      TenantRole.registrar,
    },
    ShellPermission.goliveApprove: {
      TenantRole.tenantAdmin,
      TenantRole.principal,
      TenantRole.branchManager,
    },
    ShellPermission.parentRead: {TenantRole.tenantAdmin, TenantRole.guardian},
    ShellPermission.settingsRead: {
      TenantRole.tenantAdmin,
      TenantRole.branchManager,
    },
    ShellPermission.settingsWrite: {TenantRole.tenantAdmin},
    ShellPermission.syncRead: {
      TenantRole.tenantAdmin, TenantRole.branchManager, TenantRole.principal,
      TenantRole.vicePrincipal, TenantRole.accountant, TenantRole.auditor,
      TenantRole.frontDesk,
    },
    ShellPermission.cashClose: {TenantRole.tenantAdmin, TenantRole.feeCashier},
    ShellPermission.cashReceive: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.accountant,
    },
    ShellPermission.cashReopen: {TenantRole.tenantAdmin, TenantRole.principal},
    ShellPermission.cashApproveExpense: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.accountant,
    },
    ShellPermission.cashHistory: {
      TenantRole.tenantAdmin, TenantRole.principal, TenantRole.accountant,
      TenantRole.auditor,
    },
  };

  /// Roles that hold this permission, in canonical wire names, for the denied state.
  Set<TenantRole> get holders => _holders[this] ?? const <TenantRole>{};
}

/// The permissions a set of roles resolves to inside the shell.
Set<ShellPermission> permissionsForRoles(Set<TenantRole> roles) {
  final result = <ShellPermission>{};
  for (final entry in ShellPermission._holders.entries) {
    if (roles.any(entry.value.contains)) result.add(entry.key);
  }
  return result;
}

extension ShellPermissionCheck on Set<ShellPermission> {
  bool allows(ShellPermission permission) => contains(permission);
}

/// Human-readable role names for the denied screen. Canonical names only: the UI names
/// the role a user would need, never a made-up alias.
String describeRole(TenantRole role) => switch (role) {
      TenantRole.tenantAdmin => 'Tenant Admin',
      TenantRole.branchManager => 'Branch Manager',
      TenantRole.principal => 'Principal',
      TenantRole.vicePrincipal => 'Vice Principal',
      TenantRole.accountant => 'Accountant',
      TenantRole.feeCashier => 'Fee Cashier',
      TenantRole.admissionsOfficer => 'Admissions Officer',
      TenantRole.registrar => 'Registrar',
      TenantRole.hrManager => 'HR Manager',
      TenantRole.teacher => 'Teacher',
      TenantRole.librarian => 'Librarian',
      TenantRole.transportManager => 'Transport Manager',
      TenantRole.gateOfficer => 'Gate Officer',
      TenantRole.wellbeingOfficer => 'Wellbeing Officer',
      TenantRole.storeKeeper => 'Store Keeper',
      TenantRole.frontDesk => 'Front Desk',
      TenantRole.guardian => 'Guardian',
      TenantRole.student => 'Student',
      TenantRole.auditor => 'Auditor',
    };

/// Every role that holds this permission, in canonical role order, for the denied state.
List<TenantRole> rolesForPermission(ShellPermission permission) => [
      for (final role in TenantRole.values)
        if (permission.holders.contains(role)) role,
    ];

/// Canonical role names, in role order, for the denied message.
String describeRoles(Iterable<TenantRole> roles) {
  final set = roles.toSet();
  return [
    for (final role in TenantRole.values)
      if (set.contains(role)) describeRole(role),
  ].join(', ');
}
