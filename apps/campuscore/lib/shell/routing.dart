import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../features/academics/academics_repository.dart';
import '../features/academics/academics_screen.dart';
import '../features/admissions/admissions_repository.dart';
import '../features/admissions/admissions_screen.dart';
import '../features/attendance/attendance_register_screen.dart';
import '../features/attendance/attendance_repository.dart';
import '../features/branding/branding_repository.dart';
import '../features/branding/branding_screen.dart';
import '../features/cash/cash_close_queue.dart';
import '../features/cash/cash_close_screen.dart';
import '../features/cash/cash_expense_queue.dart';
import '../features/cash/cash_permissions.dart';
import '../features/cash/cash_repository.dart';
import '../features/exam/exam_repository.dart';
import '../features/exam/exam_screen.dart';
import '../features/fees/fee_counter_screen.dart';
import '../features/fees/fees_repository.dart';
import '../features/fees/print/fee_counter_printing.dart';
import '../features/fees/quick/void_models.dart';
import '../features/fees/quick/void_repository.dart';
import '../features/fees/reversal/reversal_history.dart';
import '../features/fees_accounts_and_cash/defaulter_repository.dart';
import '../features/fees_accounts_and_cash/defaulter_screen.dart';
import '../features/gate/gate_repository.dart';
import '../features/gate/gate_scan_screen.dart';
import '../features/import/import_repository.dart';
import '../features/import/import_wizard_screen.dart';
import '../features/parent/parent_app_screen.dart';
import '../features/parent/parent_repository.dart';
import '../features/payroll/payroll_repository.dart';
import '../features/payroll/payroll_screen.dart';
import '../features/quran/quran_repository.dart';
import '../features/quran/quran_screen.dart';
import '../features/staff/staff_repository.dart';
import '../features/staff/staff_screen.dart';
import '../features/stores/stores_repository.dart';
import '../features/stores/stores_screen.dart';
import '../features/library/library_repository.dart';
import '../features/library/library_screen.dart';
import '../features/hostel/hostel_repository.dart';
import '../features/hostel/hostel_screen.dart';
import '../features/go-live/go_live_repository.dart';
import '../features/go-live/go_live_screen.dart';
import '../features/customisation_studio/setup_readiness_repository.dart';
import '../features/customisation_studio/setup_readiness_screen.dart';
import '../features/consent/consent_repository.dart';
import '../features/consent/consent_screen.dart';
import '../features/principal/principal_repository.dart';
import '../features/principal/principal_screen.dart';
import '../features/ai/ai_repository.dart';
import '../features/copilot/copilot_screen.dart';
import '../features/private_finance/private_finance_data_source.dart';
import '../features/private_finance/private_finance_local_store.dart';
import '../features/private_finance/private_finance_repository.dart';
import '../features/private_finance/private_finance_screen.dart';
import '../features/lifecycle/lifecycle_repository.dart';
import '../features/lifecycle/lifecycle_screen.dart';
import '../features/multi-branch/multi_branch_repository.dart';
import '../features/offline_platform_layer/offline_platform_repository.dart';
import '../features/offline_platform_layer/offline_platform_screen.dart';
import '../features/offline_platform_layer/offline_self_test.dart';
import '../features/multi-branch/multi_branch_screen.dart';
import '../features/ai/ai_screen.dart';
import '../features/public/public_repository.dart';
import '../features/public/public_screen.dart';
import '../features/safety/safety_repository.dart';
import '../features/safety/safety_screen.dart';
import '../features/workload/workload_repository.dart';
import '../features/workload/workload_screen.dart';
import '../features/desktop_workspace/desktop_workspace_repository.dart';
import '../features/desktop_workspace/desktop_workspace_screen.dart';
import '../features/sync/late_entries_screen.dart';
import '../features/students/student_360_screen.dart';
import '../features/students/student_directory_screen.dart';
import '../features/students/student_repository.dart';
import '../features/teacher/teacher_repository.dart';
import '../features/teacher/teacher_today_screen.dart';
import '../features/timetable/timetable_repository.dart';
import '../features/transport/transport_repository.dart';
import '../features/transport/transport_screen.dart';
import '../features/timetable/timetable_screen.dart';
import '../features/sync/sync_centre_models.dart';
import '../features/sync/sync_centre_screen.dart';
import '../setup/device_enrolment.dart';
import '../setup/tenant_identity_setup_screen.dart';
import '../setup/tenant_identity_store.dart';
import '../platform/about/about_repository.dart';
import '../platform/about_info.dart';
import '../platform/app_lock.dart';
import '../platform/notification_preferences.dart';
import '../platform/os_support.dart';
import '../platform/permission_rationale.dart';
import 'permissions.dart';
import 'shell_scaffold.dart';

/// Canonical paths for the desktop shell.
abstract final class CampusCorePaths {
  static const setup = '/setup';
  static const home = '/home';
  static const students = '/students';
  static const admissions = '/admissions';
  static const academics = '/academics';
  static const timetable = '/timetable';
  static const exam = '/exam';
  static const quran = '/quran';
  static const staff = '/staff';
  static const workload = '/workload';
  static const payroll = '/payroll';
  static const transport = '/transport';
  static const stores = '/stores';
  static const library = '/library';
  static const safety = '/safety';
  static const consent = '/consent';
  static const principal = '/principal';
  static const public = '/public';
  static const ai = '/ai';
  static const copilot = '/copilot';
  static const privateFinance = '/private-finance';
  static const lifecycle = '/lifecycle';
  static const multiBranch = '/multi-branch';
  static const offlinePlatform = '/offline-platform';
  static const hostel = '/hostel';
  static const goLive = '/go-live';
  static const setupReadiness = '/setup-readiness';
  static const studentImport = '/students/import';
  static String student360(String studentId) => '$students/$studentId';
  static const fees = '/fees';
  static const cash = '/cash';
  static const defaulters = '/defaulters';
  static const attendance = '/attendance';
  static const gate = '/gate';
  static const teacher = '/teacher';
  static const parent = '/parent';
  static const sync = '/sync';
  static const lateEntries = '/late-entries';
  static const workspace = '/workspace';
  static const settings = '/settings';
}

/// The routes a role may open, and the permission each one demands.
const Map<String, ShellPermission> _routePermissions = {
  CampusCorePaths.home: ShellPermission.dashboardRead,
  CampusCorePaths.students: ShellPermission.studentsRead,
  CampusCorePaths.admissions: ShellPermission.admissionsRead,
  CampusCorePaths.academics: ShellPermission.marksRead,
  CampusCorePaths.timetable: ShellPermission.marksRead,
  CampusCorePaths.exam: ShellPermission.marksRead,
  CampusCorePaths.quran: ShellPermission.marksRead,
  CampusCorePaths.staff: ShellPermission.staffRead,
  CampusCorePaths.workload: ShellPermission.staffRead,
  CampusCorePaths.payroll: ShellPermission.payrollRead,
  CampusCorePaths.transport: ShellPermission.transportRead,
  CampusCorePaths.stores: ShellPermission.storesRead,
  CampusCorePaths.library: ShellPermission.libraryRead,
  CampusCorePaths.safety: ShellPermission.safetyIncidentsRead,
  CampusCorePaths.consent: ShellPermission.consentRead,
  CampusCorePaths.principal: ShellPermission.principalRead,
  CampusCorePaths.public: ShellPermission.publicRead,
  CampusCorePaths.ai: ShellPermission.aiRead,
  CampusCorePaths.copilot: ShellPermission.aiRead,
  CampusCorePaths.privateFinance: ShellPermission.ownerDrawRead,
  CampusCorePaths.lifecycle: ShellPermission.lifecycleRead,
  CampusCorePaths.multiBranch: ShellPermission.multibranchRead,
  CampusCorePaths.offlinePlatform: ShellPermission.offlineRead,
  CampusCorePaths.hostel: ShellPermission.hostelRead,
  CampusCorePaths.goLive: ShellPermission.goliveRead,
  CampusCorePaths.setupReadiness: ShellPermission.settingsRead,
  CampusCorePaths.studentImport: ShellPermission.studentsWrite,
  CampusCorePaths.fees: ShellPermission.feesRead,
  CampusCorePaths.cash: ShellPermission.feesRead,
  CampusCorePaths.defaulters: ShellPermission.defaulterRead,
  CampusCorePaths.attendance: ShellPermission.attendanceRead,
  CampusCorePaths.gate: ShellPermission.gateScan,
  CampusCorePaths.teacher: ShellPermission.marksRead,
  CampusCorePaths.parent: ShellPermission.parentRead,
  CampusCorePaths.sync: ShellPermission.syncRead,
  CampusCorePaths.lateEntries: ShellPermission.syncRead,
  CampusCorePaths.workspace: ShellPermission.syncRead,
  CampusCorePaths.settings: ShellPermission.settingsWrite,
};

/// Routes that open with any one of several read permissions. Safety is the
/// first: a custom role with only health or protection read still enters.
const Map<String, List<ShellPermission>> _routeAnyPermissions = {
  CampusCorePaths.safety: [
    ShellPermission.safetyIncidentsRead,
    ShellPermission.safetyProtectionRead,
    ShellPermission.safetyCounsellingRead,
    ShellPermission.safetyHealthRead,
  ],
  CampusCorePaths.consent: [
    ShellPermission.consentRead,
    ShellPermission.dsrRead,
    ShellPermission.policyRead,
    ShellPermission.legalRead,
  ],
};

bool _routeAllowed(String path, Set<ShellPermission> permissions) {
  final any = _routeAnyPermissions[path];
  if (any != null) return any.any(permissions.allows);
  final required = _routePermissions[path];
  return required != null && permissions.allows(required);
}

List<ShellDestination> _destinations() => [
  ShellDestination(
    path: CampusCorePaths.home,
    label: (l10n) => l10n.navHome,
    icon: Icons.space_dashboard_outlined,
    selectedIcon: Icons.space_dashboard,
  ),
  ShellDestination(
    path: CampusCorePaths.students,
    label: (l10n) => l10n.navStudents,
    icon: Icons.groups_outlined,
    selectedIcon: Icons.groups,
  ),
  ShellDestination(
    path: CampusCorePaths.admissions,
    label: (l10n) => l10n.navAdmissions,
    icon: Icons.person_search_outlined,
    selectedIcon: Icons.person_search,
  ),
  ShellDestination(
    path: CampusCorePaths.academics,
    label: (l10n) => l10n.navAcademics,
    icon: Icons.school_outlined,
    selectedIcon: Icons.school,
  ),
  ShellDestination(
    path: CampusCorePaths.timetable,
    label: (l10n) => l10n.navTimetable,
    icon: Icons.calendar_month_outlined,
    selectedIcon: Icons.calendar_month,
  ),
  ShellDestination(
    path: CampusCorePaths.exam,
    label: (l10n) => l10n.navExam,
    icon: Icons.fact_check_outlined,
    selectedIcon: Icons.fact_check,
  ),
  ShellDestination(
    path: CampusCorePaths.quran,
    label: (l10n) => l10n.navQuran,
    icon: Icons.menu_book_outlined,
    selectedIcon: Icons.menu_book,
  ),
  ShellDestination(
    path: CampusCorePaths.staff,
    label: (l10n) => l10n.navStaff,
    icon: Icons.badge_outlined,
    selectedIcon: Icons.badge,
  ),
  ShellDestination(
    path: CampusCorePaths.workload,
    label: (l10n) => l10n.navWorkload,
    icon: Icons.calendar_view_week_outlined,
    selectedIcon: Icons.calendar_view_week,
  ),
  ShellDestination(
    path: CampusCorePaths.payroll,
    label: (l10n) => l10n.navPayroll,
    icon: Icons.payments_outlined,
    selectedIcon: Icons.payments,
  ),
  ShellDestination(
    path: CampusCorePaths.transport,
    label: (l10n) => l10n.navTransport,
    icon: Icons.directions_bus_outlined,
    selectedIcon: Icons.directions_bus,
  ),
  ShellDestination(
    path: CampusCorePaths.stores,
    label: (l10n) => l10n.navStores,
    icon: Icons.storefront_outlined,
    selectedIcon: Icons.storefront,
  ),
  ShellDestination(
    path: CampusCorePaths.library,
    label: (l10n) => l10n.navLibrary,
    icon: Icons.local_library_outlined,
    selectedIcon: Icons.local_library,
  ),
  ShellDestination(
    path: CampusCorePaths.safety,
    label: (l10n) => l10n.navSafety,
    icon: Icons.health_and_safety_outlined,
    selectedIcon: Icons.health_and_safety,
  ),
  ShellDestination(
    path: CampusCorePaths.consent,
    label: (l10n) => l10n.navConsent,
    icon: Icons.privacy_tip_outlined,
    selectedIcon: Icons.privacy_tip,
  ),
  ShellDestination(
    path: CampusCorePaths.principal,
    label: (l10n) => l10n.navPrincipal,
    icon: Icons.insights_outlined,
    selectedIcon: Icons.insights,
  ),
  ShellDestination(
    path: CampusCorePaths.public,
    label: (l10n) => l10n.navPublic,
    icon: Icons.public_outlined,
    selectedIcon: Icons.public,
  ),
  ShellDestination(
    path: CampusCorePaths.ai,
    label: (l10n) => l10n.navAi,
    icon: Icons.auto_awesome_outlined,
    selectedIcon: Icons.auto_awesome,
  ),
  ShellDestination(
    path: CampusCorePaths.copilot,
    label: (l10n) => l10n.navCopilot,
    icon: Icons.chat_bubble_outline,
    selectedIcon: Icons.chat_bubble,
  ),
  ShellDestination(
    path: CampusCorePaths.privateFinance,
    label: (l10n) => l10n.navPrivateFinance,
    icon: Icons.account_balance_wallet_outlined,
    selectedIcon: Icons.account_balance_wallet,
  ),
  ShellDestination(
    path: CampusCorePaths.lifecycle,
    label: (l10n) => l10n.navLifecycle,
    icon: Icons.workspace_premium_outlined,
    selectedIcon: Icons.workspace_premium,
  ),
  ShellDestination(
    path: CampusCorePaths.multiBranch,
    label: (l10n) => l10n.navMultiBranch,
    icon: Icons.account_tree_outlined,
    selectedIcon: Icons.account_tree,
  ),
  ShellDestination(
    path: CampusCorePaths.offlinePlatform,
    label: (l10n) => l10n.navOfflinePlatform,
    icon: Icons.devices_other_outlined,
    selectedIcon: Icons.devices_other,
  ),
  ShellDestination(
    path: CampusCorePaths.hostel,
    label: (l10n) => l10n.navHostel,
    icon: Icons.hotel_outlined,
    selectedIcon: Icons.hotel,
  ),
  ShellDestination(
    path: CampusCorePaths.goLive,
    label: (l10n) => l10n.navGoLive,
    icon: Icons.rocket_launch_outlined,
    selectedIcon: Icons.rocket_launch,
  ),
  ShellDestination(
    path: CampusCorePaths.setupReadiness,
    label: (l10n) => l10n.navSetupReadiness,
    icon: Icons.checklist_outlined,
    selectedIcon: Icons.checklist,
  ),
  ShellDestination(
    path: CampusCorePaths.fees,
    label: (l10n) => l10n.navFees,
    icon: Icons.receipt_long_outlined,
    selectedIcon: Icons.receipt_long,
  ),
  ShellDestination(
    path: CampusCorePaths.cash,
    label: (l10n) => l10n.navCash,
    icon: Icons.account_balance_wallet_outlined,
    selectedIcon: Icons.account_balance_wallet,
  ),
  ShellDestination(
    path: CampusCorePaths.defaulters,
    label: (l10n) => l10n.navDefaulters,
    icon: Icons.campaign_outlined,
    selectedIcon: Icons.campaign,
  ),
  ShellDestination(
    path: CampusCorePaths.attendance,
    label: (l10n) => l10n.navAttendance,
    icon: Icons.fact_check_outlined,
    selectedIcon: Icons.fact_check,
  ),
  ShellDestination(
    path: CampusCorePaths.gate,
    label: (l10n) => l10n.navGate,
    icon: Icons.qr_code_scanner_outlined,
    selectedIcon: Icons.qr_code_scanner,
  ),
  ShellDestination(
    path: CampusCorePaths.teacher,
    label: (l10n) => l10n.navTeacher,
    icon: Icons.edit_note_outlined,
    selectedIcon: Icons.edit_note,
  ),
  ShellDestination(
    path: CampusCorePaths.parent,
    label: (l10n) => l10n.navParent,
    icon: Icons.family_restroom_outlined,
    selectedIcon: Icons.family_restroom,
  ),
  ShellDestination(
    path: CampusCorePaths.sync,
    label: (l10n) => l10n.navSync,
    icon: Icons.sync_outlined,
    selectedIcon: Icons.sync,
  ),
  ShellDestination(
    path: CampusCorePaths.lateEntries,
    label: (l10n) => l10n.navLateEntries,
    icon: Icons.history_outlined,
    selectedIcon: Icons.history,
  ),
  ShellDestination(
    path: CampusCorePaths.workspace,
    label: (l10n) => l10n.navWorkspace,
    icon: Icons.folder_outlined,
    selectedIcon: Icons.folder,
  ),
  ShellDestination(
    path: CampusCorePaths.settings,
    label: (l10n) => l10n.navSettings,
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings,
  ),
];

/// The first route the signed-in roles may open. Roles without dashboard access
/// land on their first permitted destination instead of the denied home page.
String defaultRouteForRoles(Set<TenantRole> roles) {
  final permissions = permissionsForRoles(roles);
  if (permissions.allows(ShellPermission.dashboardRead))
    return CampusCorePaths.home;
  for (final destination in _destinations()) {
    if (_routeAllowed(destination.path, permissions)) return destination.path;
  }
  return CampusCorePaths.home;
}

/// Builds the router for a role set.
///
/// Navigation only lists what the role may open, and the guard is applied again on
/// entry, so a deep link into a forbidden route shows a denied state that names the role
/// needed — never a blank screen. This is a UI guard: the server still authorises every
/// command (PRODUCT_SPEC §4.2 rule 5).
GoRouter campusCoreRouter({
  Set<TenantRole> roles = const <TenantRole>{},
  String initialLocation = CampusCorePaths.setup,
  SyncCentreRepository? syncRepository,
  LateEntriesRepository? lateEntriesRepository,
  DesktopWorkspaceRepository? desktopWorkspaceRepository,
  FeeCounterRepository? feeRepository,
  FeeVoidRepository? feeVoidRepository,
  String? actorId,
  String branchId = '',
  PrivateFinanceRepository? privateFinanceRepository,
  CashRepository? cashRepository,
  CashCloseQueue? cashCloseQueue,
  CashExpenseQueue? cashExpenseQueue,
  StudentRepository? studentRepository,
  AdmissionsRepository? admissionsRepository,
  AdmissionsQueue? admissionsQueue,
  AdmissionsQuoteCache? admissionsQuoteCache,
  AcademicsRepository? academicsRepository,
  TimetableRepository? timetableRepository,
  ExamRepository? examRepository,
  QuranRepository? quranRepository,
  StaffRepository? staffRepository,
  WorkloadRepository? workloadRepository,
  PayrollRepository? payrollRepository,
  TransportRepository? transportRepository,
  StoresRepository? storesRepository,
  LibraryRepository? libraryRepository,
  SafetyRepository? safetyRepository,
  ConsentRepository? consentRepository,
  PrincipalRepository? principalRepository,
  PublicRepository? publicRepository,
  AiRepository? aiRepository,
  LifecycleRepository? lifecycleRepository,
  MultiBranchRepository? multiBranchRepository,
  OfflinePlatformRepository? offlinePlatformRepository,
  OfflineSelfTest? offlineSelfTest,
  HostelRepository? hostelRepository,
  DefaulterRepository? defaulterRepository,
  GoLiveRepository? goLiveRepository,
  SetupReadinessRepository? setupReadinessRepository,
  StudentImportRepository? importRepository,
  AttendanceRepository? attendanceRepository,
  GateRepository? gateRepository,
  TeacherRepository? teacherRepository,
  ParentRepository? parentRepository,
  BrandingRepository? brandingRepository,
  ReversalHistory? reversalHistory,
  ValueListenable<FeeCounterPrinting?>? feePrinting,
  TenantIdentityStore? tenantIdentity,
  DeviceEnrolmentService? deviceEnrolment,
  String? initialBlockError,
  VoidCallback? onIdentitySaved,
  Future<void> Function()? onEnrolled,
  AboutInfoRepository? aboutRepository,
  ExternalLinkLauncher? aboutLinkLauncher,
  NotificationPreferenceController? notificationPreferences,
  PermissionRationaleController? permissionRationale,
  DeviceOs? deviceOs,
  AppLockController? appLock,
}) {
  final permissions = permissionsForRoles(roles);
  final visible = _destinations()
      .where((d) => _routeAllowed(d.path, permissions))
      .toList(growable: false);
  final voidApprover = VoidApproverIdentity(
    userId: (actorId ?? '').trim(),
    roles: [for (final role in roles) role.wire],
  );
  final cashRepo = cashRepository ?? const UnavailableCashRepository();
  final studentRepo = studentRepository ?? const UnavailableStudentRepository();
  final admissionsRepo =
      admissionsRepository ?? const UnavailableAdmissionsRepository();
  final admissionsWait =
      admissionsQueue ??
      AdmissionsQueue(
        repository: admissionsRepo,
        store: MemoryAdmissionsQueueStore(),
      );
  final academicsRepo =
      academicsRepository ??
      AcademicsRepository(source: const UnavailableAcademicsDataSource());
  final timetableRepo =
      timetableRepository ??
      TimetableRepository(source: const UnavailableTimetableDataSource());
  final examRepo =
      examRepository ??
      ExamRepository(source: const UnavailableExamDataSource());
  final quranRepo =
      quranRepository ??
      QuranRepository(source: const UnavailableQuranDataSource());
  final staffRepo =
      staffRepository ??
      StaffRepository(source: const UnavailableStaffDataSource());
  final workloadRepo =
      workloadRepository ??
      WorkloadRepository(source: const UnavailableWorkloadDataSource());
  final payrollRepo =
      payrollRepository ??
      PayrollRepository(source: const UnavailablePayrollDataSource());
  final transportRepo =
      transportRepository ??
      TransportRepository(source: const UnavailableTransportDataSource());
  final storesRepo =
      storesRepository ??
      StoresRepository(source: const UnavailableStoresDataSource());
  final libraryRepo =
      libraryRepository ??
      LibraryRepository(source: const UnavailableLibraryDataSource());
  final safetyRepo =
      safetyRepository ??
      SafetyRepository(source: const UnavailableSafetyDataSource());
  final consentRepo =
      consentRepository ??
      ConsentRepository(source: const UnavailableConsentDataSource());
  final principalRepo =
      principalRepository ??
      PrincipalRepository(source: const UnavailablePrincipalDataSource());
  final publicRepo =
      publicRepository ??
      PublicRepository(source: const UnavailablePublicDataSource());
  final aiRepo =
      aiRepository ?? AiRepository(source: const UnavailableAiDataSource());
  final privateFinanceRepo =
      privateFinanceRepository ??
      PrivateFinanceRepository(
        source: const UnavailablePrivateFinanceDataSource(),
        localStore: MemoryPrivateVaultLocalStore(),
      );
  final lifecycleRepo =
      lifecycleRepository ??
      LifecycleRepository(source: const UnavailableLifecycleDataSource());
  final multiBranchRepo =
      multiBranchRepository ??
      MultiBranchRepository(source: const UnavailableMultiBranchDataSource());
  final offlinePlatformRepo =
      offlinePlatformRepository ??
      OfflinePlatformRepository(
        source: const UnavailableOfflinePlatformDataSource(),
      );
  final hostelRepo =
      hostelRepository ??
      HostelRepository(source: const UnavailableHostelDataSource());
  final defaulterRepo =
      defaulterRepository ??
      DefaulterRepository(source: const UnavailableDefaulterDataSource());
  final goLiveRepo =
      goLiveRepository ??
      GoLiveRepository(source: const UnavailableGoLiveDataSource());
  final setupReadinessRepo =
      setupReadinessRepository ??
      SetupReadinessRepository(
        source: const UnavailableSetupReadinessDataSource(),
      );
  final importRepo =
      importRepository ?? const UnavailableStudentImportRepository();
  final attendanceRepo =
      attendanceRepository ?? const UnavailableAttendanceRepository();
  final gateRepo = gateRepository ?? const UnavailableGateRepository();
  final teacherRepo =
      teacherRepository ??
      TeacherRepository(source: const UnavailableTeacherDataSource());
  final parentRepo =
      parentRepository ??
      ParentRepository(source: const UnavailableParentDataSource());
  final brandingRepo =
      brandingRepository ?? const UnavailableBrandingRepository();
  final cashQueue =
      cashCloseQueue ??
      CashCloseQueue(repository: cashRepo, store: MemoryCashCloseQueueStore());
  final cashExpenses =
      cashExpenseQueue ??
      CashExpenseQueue(
        repository: cashRepo,
        store: MemoryCashExpenseQueueStore(),
      );

  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: CampusCorePaths.setup,
        builder: (context, state) => TenantIdentitySetupScreen(
          store: tenantIdentity,
          enrolment: deviceEnrolment,
          initialBlockError: initialBlockError,
          onSaved: onIdentitySaved,
          onEnrolled: onEnrolled,
          onContinue: () => context.go(defaultRouteForRoles(roles)),
        ),
      ),
      ShellRoute(
        builder: (context, state, child) => CampusCoreShell(
          destinations: visible,
          aboutRepository: aboutRepository,
          aboutLinkLauncher: aboutLinkLauncher,
          notificationPreferences: notificationPreferences,
          permissionRationale: permissionRationale,
          deviceOs: deviceOs,
          appLock: appLock,
          canManageIdleTimeout: permissions.allows(
            ShellPermission.settingsWrite,
          ),
          selectedPath:
              state.uri.path.startsWith('${CampusCorePaths.students}/')
              ? CampusCorePaths.students
              : state.uri.path.startsWith('${CampusCorePaths.admissions}/')
              ? CampusCorePaths.admissions
              : state.uri.path,
          onSelect: (path) => context.go(path),
          child: child,
        ),
        routes: [
          for (final path in _routePermissions.keys)
            GoRoute(
              path: path,
              builder: (context, state) => _guarded(
                permissions: permissions,
                required: _routePermissions[path]!,
                anyOf: _routeAnyPermissions[path],
                child: switch (path) {
                  CampusCorePaths.sync => SyncCentreScreen(
                    repository:
                        syncRepository ?? const WorkspaceNotOpenRepository(),
                  ),
                  CampusCorePaths.lateEntries => LateEntriesScreen(
                    repository:
                        lateEntriesRepository ??
                        const UnavailableLateEntriesRepository(),
                  ),
                  CampusCorePaths.workspace => DesktopWorkspaceScreen(
                    repository:
                        desktopWorkspaceRepository ??
                        const UnavailableDesktopWorkspaceRepository(),
                    canWrite: permissions.allows(
                      ShellPermission.settingsWrite,
                    ),
                  ),
                  CampusCorePaths.cash => CashCloseScreen(
                    repository: cashRepo,
                    queue: cashQueue,
                    expenseQueue: cashExpenses,
                    // One value object, built from the real wire codes: the
                    // screen never compares permission strings itself.
                    permissions: CashPermissions.fromCodes(
                      permissions.map((permission) => permission.code),
                    ),
                  ),
                  CampusCorePaths.defaulters => DefaulterScreen(
                    repository: defaulterRepo,
                    canManage: permissions.allows(
                      ShellPermission.defaulterManage,
                    ),
                  ),
                  CampusCorePaths.students => StudentDirectoryScreen(
                    repository: studentRepo,
                    onOpen: (studentId) =>
                        context.go(CampusCorePaths.student360(studentId)),
                    onImport: permissions.allows(ShellPermission.studentsWrite)
                        ? () => context.go(CampusCorePaths.studentImport)
                        : null,
                  ),
                  CampusCorePaths.admissions => AdmissionsScreen(
                    repository: admissionsRepo,
                    queue: admissionsWait,
                    canWrite: permissions.allows(
                      ShellPermission.admissionsWrite,
                    ),
                    deviceId: actorId ?? '',
                    quoteCache: admissionsQuoteCache,
                    printService: feePrinting?.value?.service,
                    tenant: tenantIdentity?.read(),
                  ),
                  CampusCorePaths.academics => AcademicsScreen(
                    repository: academicsRepo,
                    canWrite: permissions.allows(ShellPermission.marksWrite),
                    printService: feePrinting?.value?.service,
                    tenant: tenantIdentity?.read(),
                    initialVerificationToken:
                        state.uri.queryParameters['verify'] ?? '',
                  ),
                  CampusCorePaths.timetable => TimetableScreen(
                    repository: timetableRepo,
                    canWrite: permissions.allows(ShellPermission.marksWrite),
                  ),
                  CampusCorePaths.exam => ExamScreen(
                    repository: examRepo,
                    canWrite: permissions.allows(ShellPermission.marksWrite),
                  ),
                  CampusCorePaths.quran => QuranScreen(
                    repository: quranRepo,
                    canWrite: permissions.allows(ShellPermission.marksWrite),
                  ),
                  CampusCorePaths.staff => StaffScreen(
                    repository: staffRepo,
                    canWrite: permissions.allows(ShellPermission.staffWrite),
                  ),
                  CampusCorePaths.workload => WorkloadScreen(
                    repository: workloadRepo,
                    canWrite: permissions.allows(ShellPermission.staffWrite),
                  ),
                  CampusCorePaths.payroll => PayrollScreen(
                    repository: payrollRepo,
                    canWrite: permissions.allows(ShellPermission.payrollWrite),
                    canApprove: permissions.allows(
                      ShellPermission.payrollApprove,
                    ),
                  ),
                  CampusCorePaths.transport => TransportScreen(
                    repository: transportRepo,
                    canWrite: permissions.allows(
                      ShellPermission.transportWrite,
                    ),
                    canTrack: permissions.allows(
                      ShellPermission.transportTrack,
                    ),
                    canScan: permissions.allows(ShellPermission.transportScan),
                  ),
                  CampusCorePaths.stores => StoresScreen(
                    repository: storesRepo,
                    canWrite: permissions.allows(ShellPermission.storesWrite),
                    canSell: permissions.allows(ShellPermission.storesSell),
                    canWallet: permissions.allows(ShellPermission.storesWallet),
                    canOverride: permissions.allows(
                      ShellPermission.storesOverride,
                    ),
                  ),
                  CampusCorePaths.library => LibraryScreen(
                    repository: libraryRepo,
                    canWrite: permissions.allows(ShellPermission.libraryWrite),
                    canVisitors: permissions.allows(
                      ShellPermission.visitorsRead,
                    ),
                    canVisitorWrite: permissions.allows(
                      ShellPermission.visitorsWrite,
                    ),
                  ),
                  CampusCorePaths.safety => SafetyScreen(
                    repository: safetyRepo,
                    canIncidents: permissions.allows(
                      ShellPermission.safetyIncidentsRead,
                    ),
                    canIncidentsWrite: permissions.allows(
                      ShellPermission.safetyIncidentsWrite,
                    ),
                    canProtection: permissions.allows(
                      ShellPermission.safetyProtectionRead,
                    ),
                    canProtectionWrite: permissions.allows(
                      ShellPermission.safetyProtectionWrite,
                    ),
                    canCounselling: permissions.allows(
                      ShellPermission.safetyCounsellingRead,
                    ),
                    canCounsellingWrite: permissions.allows(
                      ShellPermission.safetyCounsellingWrite,
                    ),
                    canHealth: permissions.allows(
                      ShellPermission.safetyHealthRead,
                    ),
                    canHealthWrite: permissions.allows(
                      ShellPermission.safetyHealthWrite,
                    ),
                  ),
                  CampusCorePaths.consent => ConsentScreen(
                    repository: consentRepo,
                    canConsent: permissions.allows(ShellPermission.consentRead),
                    canConsentWrite: permissions.allows(
                      ShellPermission.consentWrite,
                    ),
                    canDSR: permissions.allows(ShellPermission.dsrRead),
                    canDSRWrite: permissions.allows(ShellPermission.dsrWrite),
                    canPolicy: permissions.allows(ShellPermission.policyRead),
                    canPolicyWrite: permissions.allows(
                      ShellPermission.policyWrite,
                    ),
                    canLegal: permissions.allows(ShellPermission.legalRead),
                    canLegalWrite: permissions.allows(
                      ShellPermission.legalWrite,
                    ),
                  ),
                  CampusCorePaths.principal => PrincipalScreen(
                    repository: principalRepo,
                    canWrite: permissions.allows(
                      ShellPermission.principalWrite,
                    ),
                  ),
                  CampusCorePaths.public => PublicScreen(
                    repository: publicRepo,
                    canWrite: permissions.allows(ShellPermission.publicWrite),
                    verifyTenant: state.uri.queryParameters['tenant'] ?? '',
                    verifyBranch: state.uri.queryParameters['branch'] ?? '',
                    verifySerial: state.uri.queryParameters['serial'] ?? '',
                    verifyToken: state.uri.queryParameters['token'] ?? '',
                  ),
                  CampusCorePaths.ai => AiScreen(
                    repository: aiRepo,
                    canUse: permissions.allows(ShellPermission.aiUse),
                    canReview: permissions.allows(ShellPermission.aiReview),
                    canManage: permissions.allows(ShellPermission.aiManage),
                  ),
                  CampusCorePaths.privateFinance => PrivateFinanceScreen(
                    repository: privateFinanceRepo,
                    branchId: branchId,
                    canApproveDraw: permissions.allows(
                      ShellPermission.ownerDrawPost,
                    ),
                  ),
                  CampusCorePaths.copilot => CopilotScreen(
                    repository: aiRepo,
                    canAsk: permissions.allows(ShellPermission.aiUse),
                    canManage: permissions.allows(ShellPermission.aiManage),
                  ),
                  CampusCorePaths.lifecycle => LifecycleScreen(
                    repository: lifecycleRepo,
                    canWrite: permissions.allows(
                      ShellPermission.lifecycleWrite,
                    ),
                    canApprove: permissions.allows(
                      ShellPermission.lifecyclePurgeApprove,
                    ),
                  ),
                  CampusCorePaths.multiBranch => MultiBranchScreen(
                    repository: multiBranchRepo,
                    canWrite: permissions.allows(
                      ShellPermission.multibranchWrite,
                    ),
                    canApprove: permissions.allows(
                      ShellPermission.multibranchApprove,
                    ),
                  ),
                  CampusCorePaths.offlinePlatform => OfflinePlatformScreen(
                    repository: offlinePlatformRepo,
                    selfTest: offlineSelfTest,
                    branchId: branchId,
                    canRead: permissions.allows(ShellPermission.offlineRead),
                    canWrite: permissions.allows(ShellPermission.offlineWrite),
                  ),
                  CampusCorePaths.hostel => HostelScreen(
                    repository: hostelRepo,
                    canWrite: permissions.allows(ShellPermission.hostelWrite),
                    canApprove: permissions.allows(
                      ShellPermission.hostelApprove,
                    ),
                  ),
                  CampusCorePaths.goLive => GoLiveScreen(
                    repository: goLiveRepo,
                    canWrite: permissions.allows(ShellPermission.goliveWrite),
                    canApprove: permissions.allows(
                      ShellPermission.goliveApprove,
                    ),
                  ),
                  CampusCorePaths.setupReadiness => SetupReadinessScreen(
                    repository: setupReadinessRepo,
                    canRead: permissions.allows(ShellPermission.settingsRead),
                    canWrite: permissions.allows(ShellPermission.settingsWrite),
                  ),
                  CampusCorePaths.studentImport => ImportWizardScreen(
                    repository: importRepo,
                  ),
                  CampusCorePaths.attendance => AttendanceRegisterScreen(
                    repository: attendanceRepo,
                    classGroupId:
                        state.uri.queryParameters['classGroupId'] ?? '',
                    sessionDate: _attendanceDate(
                      state.uri.queryParameters['sessionDate'],
                    ),
                    sessionCode:
                        state.uri.queryParameters['sessionCode'] ?? 'morning',
                    classLabel: state.uri.queryParameters['classLabel'] ?? '',
                    sessionId: state.uri.queryParameters['sessionId'] ?? '',
                    canMark: permissions.allows(
                      ShellPermission.attendanceWrite,
                    ),
                  ),
                  CampusCorePaths.gate => GateScanScreen(
                    repository: gateRepo,
                    gateDeviceId:
                        state.uri.queryParameters['gateDeviceId'] ?? '',
                  ),
                  CampusCorePaths.teacher => TeacherTodayScreen(
                    repository: teacherRepo,
                    actorId: (actorId ?? '').trim(),
                    canWrite: permissions.allows(ShellPermission.marksWrite),
                  ),
                  CampusCorePaths.parent => ParentAppScreen(
                    repository: parentRepo,
                  ),
                  CampusCorePaths.settings => BrandingScreen(
                    repository: brandingRepo,
                    actorId: (actorId ?? '').trim(),
                    deviceOs: deviceOs ?? detectDeviceOs(),
                  ),
                  CampusCorePaths.fees => _FeeCounterRoute(
                    repository:
                        feeRepository ??
                        const UnavailableFeeCounterRepository(),
                    history: reversalHistory,
                    printing: feePrinting,
                    voidRepository: feeVoidRepository,
                    voidApprover: voidApprover,
                    initialReceiptKey:
                        state.uri.queryParameters['receipt'] ?? '',
                  ),
                  _ => _ModulePlaceholder(path: path),
                },
              ),
            ),
          GoRoute(
            path: '${CampusCorePaths.students}/:studentId',
            builder: (context, state) => _guarded(
              permissions: permissions,
              required: ShellPermission.studentsRead,
              child: Student360Screen(
                repository: studentRepo,
                studentId: state.pathParameters['studentId'] ?? '',
                actorId: (actorId ?? '').trim(),
                canWrite: permissions.allows(ShellPermission.studentsWrite),
              ),
            ),
          ),
        ],
      ),
    ],
  );
}

/// The fee counter, rebuilt when the school identity is saved so the print
/// action appears without restarting the app.
class _FeeCounterRoute extends StatelessWidget {
  const _FeeCounterRoute({
    required this.repository,
    required this.voidApprover,
    this.history,
    this.printing,
    this.voidRepository,
    this.initialReceiptKey = '',
  });

  final FeeCounterRepository repository;
  final ReversalHistory? history;
  final ValueListenable<FeeCounterPrinting?>? printing;
  final FeeVoidRepository? voidRepository;
  final VoidApproverIdentity voidApprover;
  final String initialReceiptKey;

  @override
  Widget build(BuildContext context) {
    final listenable = printing;
    if (listenable == null) {
      return FeeCounterScreen(
        repository: repository,
        reversalHistory: history,
        voidRepository: voidRepository,
        voidApprover: voidApprover,
        initialReceiptKey: initialReceiptKey,
      );
    }
    return ValueListenableBuilder<FeeCounterPrinting?>(
      valueListenable: listenable,
      builder: (context, value, _) => FeeCounterScreen(
        repository: repository,
        printing: value,
        reversalHistory: history,
        voidRepository: voidRepository,
        voidApprover: voidApprover,
        initialReceiptKey: initialReceiptKey,
      ),
    );
  }
}

String _attendanceDate(String? raw) {
  final value = (raw ?? '').trim();
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return value;
  final now = DateTime.now().toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${now.year}-${two(now.month)}-${two(now.day)}';
}

Widget _guarded({
  required Set<ShellPermission> permissions,
  required ShellPermission required,
  List<ShellPermission>? anyOf,
  required Widget child,
}) {
  final allowed = anyOf == null
      ? permissions.allows(required)
      : anyOf.any(permissions.allows);
  if (allowed) return child;
  return CampusCoreDeniedScreen(permission: required);
}

/// Honest placeholder: each module is built by its own later prompt. Nothing on this
/// screen pretends to be real data.
class _ModulePlaceholder extends StatelessWidget {
  const _ModulePlaceholder({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final title = switch (path) {
      CampusCorePaths.home => l10n.navHome,
      CampusCorePaths.students => l10n.navStudents,
      CampusCorePaths.fees => l10n.navFees,
      CampusCorePaths.attendance => l10n.navAttendance,
      CampusCorePaths.gate => l10n.navGate,
      CampusCorePaths.teacher => l10n.navTeacher,
      _ => l10n.navSettings,
    };
    return Padding(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CampusCorePageHeader(title: title),
          Expanded(
            child: CampusCoreEmptyState(
              title: title,
              description: l10n.modulePending,
              icon: Icons.construction_outlined,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown when a role opens a route it does not hold. Names the role that would grant it.
class CampusCoreDeniedScreen extends StatelessWidget {
  const CampusCoreDeniedScreen({super.key, required this.permission});

  final ShellPermission permission;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final roles = rolesForPermission(permission);
    return Padding(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      child: CampusCoreEmptyState(
        title: l10n.deniedTitle,
        description: roles.isEmpty
            ? l10n.deniedTitle
            : l10n.deniedBody(describeRoles(roles)),
        icon: Icons.lock_outline,
      ),
    );
  }
}
