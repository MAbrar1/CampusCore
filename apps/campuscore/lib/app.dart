import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodCall;
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import 'features/attendance/attendance_repository.dart';
import 'features/branding/branding_repository.dart';
import 'features/cash/cash_close_queue.dart';
import 'features/cash/cash_expense_queue.dart';
import 'features/cash/cash_repository.dart';
import 'features/exam/exam_repository.dart';
import 'features/fees/fees_repository.dart';
import 'features/fees/print/fee_counter_printing.dart';
import 'features/fees/quick/void_repository.dart';
import 'features/fees/reversal/reversal_history.dart';
import 'features/gate/gate_repository.dart';
import 'features/academics/academics_repository.dart';
import 'features/ai/ai_repository.dart';
import 'features/private_finance/private_finance_repository.dart';
import 'features/lifecycle/lifecycle_repository.dart';
import 'features/multi-branch/multi_branch_repository.dart';
import 'features/offline_platform_layer/offline_platform_repository.dart';
import 'features/offline_platform_layer/offline_self_test.dart';
import 'features/hostel/hostel_repository.dart';
import 'features/fees_accounts_and_cash/defaulter_repository.dart';
import 'features/go-live/go_live_repository.dart';
import 'features/customisation_studio/setup_readiness_repository.dart';
import 'features/admissions/admissions_repository.dart';
import 'features/import/import_repository.dart';
import 'features/parent/parent_repository.dart';
import 'features/quran/quran_repository.dart';
import 'features/payroll/payroll_repository.dart';
import 'features/library/library_repository.dart';
import 'features/consent/consent_repository.dart';
import 'features/principal/principal_repository.dart';
import 'features/public/public_repository.dart';
import 'features/safety/safety_repository.dart';
import 'features/stores/stores_repository.dart';
import 'features/transport/transport_repository.dart';
import 'features/staff/staff_repository.dart';
import 'features/workload/workload_repository.dart';
import 'features/students/student_repository.dart';
import 'features/teacher/teacher_repository.dart';
import 'features/timetable/timetable_repository.dart';
import 'features/desktop_workspace/desktop_workspace_repository.dart';
import 'features/sync/late_entries_screen.dart';
import 'features/sync/sync_centre_models.dart';
import 'platform/about/about_repository.dart';
import 'platform/app_lock.dart';
import 'platform/app_lock_screen.dart';
import 'platform/crash_report_panel.dart';
import 'platform/deep_link_dispatch.dart';
import 'platform/notification_delivery.dart';
import 'platform/notification_preferences.dart';
import 'platform/os_support.dart';
import 'platform/permission_rationale.dart';
import 'platform/secure_token_storage.dart';
import 'platform/settings_profile_panel.dart';
import 'setup/device_enrolment.dart';
import 'setup/tenant_identity_store.dart';
import 'shell/routing.dart';
import 'shell/sync_status.dart';

/// The tenant-facing CampusCore application.
///
/// * Strings come from `campuscore_l10n`; colours, spacing and type from `campuscore_ui_kit`.
/// * Urdu switches to right-to-left with Noto Nastaliq typography (FND-03).
/// * Routes are guarded by role, and a denied route names the role required (FND-04).
class CampusCoreApp extends StatefulWidget {
  const CampusCoreApp({
    super.key,
    this.localeOverride,
    this.themeMode = ThemeMode.system,
    this.roles = const <TenantRole>{},
    this.initialLocation = CampusCorePaths.setup,
    this.syncStatus,
    this.syncCentreRepository,
    this.lateEntriesRepository,
    this.desktopWorkspaceRepository,
    this.feeCounterRepository,
    this.feeVoidRepository,
    this.actorId,
    this.cashRepository,
    this.cashCloseQueue,
    this.cashExpenseQueue,
    this.studentRepository,
    this.admissionsRepository,
    this.admissionsQueue,
    this.academicsRepository,
    this.timetableRepository,
    this.examRepository,
    this.quranRepository,
    this.staffRepository,
    this.workloadRepository,
    this.payrollRepository,
    this.transportRepository,
    this.storesRepository,
    this.libraryRepository,
    this.safetyRepository,
    this.consentRepository,
    this.principalRepository,
    this.publicRepository,
    this.aiRepository,
    this.privateFinanceRepository,
    this.branchId = '',
    this.lifecycleRepository,
    this.multiBranchRepository,
    this.offlinePlatformRepository,
    this.offlineSelfTest,
    this.hostelRepository,
    this.defaulterRepository,
    this.goLiveRepository,
    this.setupReadinessRepository,
    this.admissionsQuoteCache,
    this.importRepository,
    this.attendanceRepository,
    this.gateRepository,
    this.teacherRepository,
    this.parentRepository,
    this.brandingRepository,
    this.tenantBrand,
    this.reversalHistory,
    this.feeCounterPrinting,
    this.tenantIdentity,
    this.deviceEnrolment,
    this.initialBlockError,
    this.onIdentitySaved,
    this.onEnrolled,
    this.appLock,
    this.aboutInfoRepository,
    this.aboutLinkLauncher,
    this.notificationPreferences,
    this.notificationDelivery,
    this.permissionRationale,
    this.initialDeepLink,
    this.deviceOs,
  });

  final Locale? localeOverride;
  final ThemeMode themeMode;

  /// Roles resolved for the signed-in actor from the session token. Production
  /// always supplies them; an empty set denies tenant routes instead of assuming
  /// Tenant Admin. Tests set them directly.
  final Set<TenantRole> roles;
  final String initialLocation;

  /// Injectable sync state for tests. Production supplies the SYN-01 outbox notifier.
  final ValueNotifier<SyncSnapshot>? syncStatus;

  /// The real local outbox/conflict repository. When null (no workspace open) the
  /// Sync centre shows its error state instead of an invented queue.
  final SyncCentreRepository? syncCentreRepository;

  /// Late-entry evidence read from the local outbox. When null the route shows
  /// its error state rather than an empty list.
  final LateEntriesRepository? lateEntriesRepository;

  /// DW-04/DW-05/DW-14 desktop workspace repository. Null shows the honest
  /// not-open state on the workspace route.
  final DesktopWorkspaceRepository? desktopWorkspaceRepository;

  /// The offline fee counter over the local fee reads and outbox. When null the
  /// Fees route shows its error state, never an invented student list.
  final FeeCounterRepository? feeCounterRepository;

  /// The HTTP void routes. Null hides void actions instead of using a local trail.
  final FeeVoidRepository? feeVoidRepository;

  /// The signed-in user id from the workspace session, used for the void guard.
  final String? actorId;

  /// The cash-day routes. Null shows the close screen's not-configured state.
  final CashRepository? cashRepository;

  /// Closes made without a connection, kept across a restart.
  final CashCloseQueue? cashCloseQueue;

  /// Expenses made without a connection, with their photos, kept across a restart.
  final CashExpenseQueue? cashExpenseQueue;

  /// The student 360 and identity review routes. Null shows an honest not-connected state.
  final StudentRepository? studentRepository;

  /// The admissions pipeline routes over the server.
  final AdmissionsRepository? admissionsRepository;

  /// Enquiries captured offline, kept in `workspace_meta`.
  final AdmissionsQueue? admissionsQueue;

  /// Last successful quote per class for offline reading.
  final AdmissionsQuoteCache? admissionsQuoteCache;

  /// The academics family routes (FAM-03). Null shows an honest not-connected state.
  final AcademicsRepository? academicsRepository;

  /// The timetable, calendar and assessment routes (FAM-04).
  final TimetableRepository? timetableRepository;

  /// The exam operations and integrity routes (FAM-05).
  final ExamRepository? examRepository;

  /// The Quran and Hifz progress routes (FAM-06).
  final QuranRepository? quranRepository;

  /// The staff records and leave routes (FAM-07).
  final StaffRepository? staffRepository;

  /// The workload, substitution and duty roster routes (FAM-08).
  final WorkloadRepository? workloadRepository;

  /// The payroll core routes (FAM-09).
  final PayrollRepository? payrollRepository;

  /// The transport routes, tracking and boarding routes (FAM-10).
  final TransportRepository? transportRepository;

  /// The stores, uniform and canteen routes (FAM-11).
  final StoresRepository? storesRepository;

  /// The library circulation and visitor routes (FAM-12).
  final LibraryRepository? libraryRepository;

  /// The safety and wellbeing routes (FAM-13).
  final SafetyRepository? safetyRepository;

  /// The consent registry, request desk, policy and legal routes (FAM-14).
  final ConsentRepository? consentRepository;

  /// The principal and owner dashboard routes (FAM-15).
  final PrincipalRepository? principalRepository;

  /// The public website and result lookup routes (FAM-16).
  final PublicRepository? publicRepository;

  /// The AI gateway, review queue and usage routes (FAM-17).
  final AiRepository? aiRepository;

  /// Owner private vault and finance routes (FAM-24).
  final PrivateFinanceRepository? privateFinanceRepository;

  /// Branch used by owner draw requests from the private finance screen.
  final String branchId;

  /// The lifecycle, graduation, alumni donation and retention routes (FAM-18).
  final LifecycleRepository? lifecycleRepository;

  /// The multi-branch group routes (FAM-20).
  final MultiBranchRepository? multiBranchRepository;

  /// The offline platform tier registry, OCR and self-test routes (SLC-004).
  final OfflinePlatformRepository? offlinePlatformRepository;
  final OfflineSelfTest? offlineSelfTest;

  /// The hostel and boarding routes (FAM-21).
  final HostelRepository? hostelRepository;

  /// The C-09 fee follow-up (defaulter) routes with the pending outbox in
  /// `workspace_meta`.
  final DefaulterRepository? defaulterRepository;

  /// The go-live readiness and parallel-run routes (FAM-22).
  final GoLiveRepository? goLiveRepository;

  /// The T-19 guided setup readiness routes with the pending outbox in
  /// `workspace_meta`.
  final SetupReadinessRepository? setupReadinessRepository;

  /// The student bulk import routes. Null shows an honest not-connected state.
  final StudentImportRepository? importRepository;

  /// The attendance register routes. Null shows an honest not-connected state.
  final AttendanceRepository? attendanceRepository;

  /// The gate scan and release routes. Null shows an honest not-connected state.
  final GateRepository? gateRepository;

  /// The teacher today view and marks revisions. Null shows an honest not-connected state.
  final TeacherRepository? teacherRepository;

  /// The parent app source and workspace cache.
  final ParentRepository? parentRepository;

  /// The tenant brand studio routes. Null shows an honest not-connected state.
  final BrandingRepository? brandingRepository;

  /// The active cached brand, used by the theme loader and tenant screens.
  final ValueListenable<TenantBrandVersion?>? tenantBrand;

  /// Reversals saved on this device, opened from the fee counter.
  final ReversalHistory? reversalHistory;

  /// Print actions for the fee counter; null when the device cannot print.
  /// The value changes after the setup screen saves the school identity.
  final ValueListenable<FeeCounterPrinting?>? feeCounterPrinting;

  /// The school letterhead store the setup screen writes, when a workspace is open.
  final TenantIdentityStore? tenantIdentity;

  /// The device enrolment service, when a workspace is open. A new workspace
  /// uses it to import the console record that writes `device_identity`.
  final DeviceEnrolmentService? deviceEnrolment;

  /// Why the start-up receipt block request produced no block, when it did not.
  final String? initialBlockError;

  /// Called after the setup screen saves, so the print actions can be rebuilt.
  final VoidCallback? onIdentitySaved;

  /// Called after a successful enrolment, so the app can reopen the workspace
  /// with its tenant, branch and device repositories.
  final Future<void> Function()? onEnrolled;

  /// AP-07 biometric and PIN app lock. Null leaves the app open (tests).
  final AppLockController? appLock;

  /// AP-04 About dialog sources. Null uses the honest offline defaults.
  final AboutInfoRepository? aboutInfoRepository;

  /// Opens support and privacy links from the About dialog.
  final ExternalLinkLauncher? aboutLinkLauncher;

  /// AP-10 notification preferences. Null uses an in-memory store.
  final NotificationPreferenceController? notificationPreferences;

  /// AP-10 preference-aware alert delivery. Null uses the app preferences.
  final NotificationDeliveryService? notificationDelivery;

  /// AP-10 permission rationale. Null uses a graceful in-memory gateway.
  final PermissionRationaleController? permissionRationale;

  /// A first CampusCore link from the OS command line or runner.
  final String? initialDeepLink;

  /// Device facts for the OS support gate in tests; production detects them.
  final DeviceOs? deviceOs;

  @override
  State<CampusCoreApp> createState() => _CampusCoreAppState();
}

class _CampusCoreAppState extends State<CampusCoreApp> {
  late final AboutInfoRepository _aboutRepository;
  late final NotificationPreferenceController _notificationPreferences;
  late final NotificationDeliveryService _notificationDelivery;
  late final PermissionRationaleController _permissionRationale;
  late final bool _ownsNotifications;
  late final bool _ownsDelivery;
  late final bool _ownsPermissions;

  @override
  void initState() {
    super.initState();
    _aboutRepository =
        widget.aboutInfoRepository ?? AboutInfoRepository.offline();
    _ownsNotifications = widget.notificationPreferences == null;
    _notificationPreferences =
        widget.notificationPreferences ??
        NotificationPreferenceController(store: MemorySecureKeyValueStore());
    _ownsDelivery = widget.notificationDelivery == null;
    _notificationDelivery =
        widget.notificationDelivery ??
        NotificationDeliveryService(preferences: _notificationPreferences);
    _ownsPermissions = widget.permissionRationale == null;
    _permissionRationale =
        widget.permissionRationale ??
        PermissionRationaleController(gateway: MemoryPermissionGateway());
    campusCoreDeepLinkChannel.setMethodCallHandler(_handleDeepLinkCall);
    final initialDeepLink = widget.initialDeepLink;
    if (initialDeepLink != null) _scheduleDeepLink(initialDeepLink);
  }

  Future<void> _handleDeepLinkCall(MethodCall call) async {
    if (call.method != 'open') return;
    final arguments = call.arguments;
    if (arguments is String) _scheduleDeepLink(arguments);
  }

  void _scheduleDeepLink(String raw) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final context = _router.routerDelegate.navigatorKey.currentContext;
      if (context == null) return;
      await openCampusCoreDeepLink(
        context,
        raw,
        deviceOs: widget.deviceOs,
        router: _router,
      );
    });
    // A native link can arrive while the app is idle. Ask for one frame so
    // the post-frame callback runs even when nothing else changed.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  late final GoRouter _router = campusCoreRouter(
    roles: widget.roles,
    initialLocation: widget.initialLocation,
    syncRepository: widget.syncCentreRepository,
    lateEntriesRepository: widget.lateEntriesRepository,
    desktopWorkspaceRepository: widget.desktopWorkspaceRepository,
    feeRepository: widget.feeCounterRepository,
    feeVoidRepository: widget.feeVoidRepository,
    actorId: widget.actorId,
    cashRepository: widget.cashRepository,
    cashCloseQueue: widget.cashCloseQueue,
    cashExpenseQueue: widget.cashExpenseQueue,
    studentRepository: widget.studentRepository,
    admissionsRepository: widget.admissionsRepository,
    admissionsQueue: widget.admissionsQueue,
    admissionsQuoteCache: widget.admissionsQuoteCache,
    academicsRepository: widget.academicsRepository,
    timetableRepository: widget.timetableRepository,
    examRepository: widget.examRepository,
    quranRepository: widget.quranRepository,
    staffRepository: widget.staffRepository,
    workloadRepository: widget.workloadRepository,
    payrollRepository: widget.payrollRepository,
    transportRepository: widget.transportRepository,
    storesRepository: widget.storesRepository,
    libraryRepository: widget.libraryRepository,
    safetyRepository: widget.safetyRepository,
    consentRepository: widget.consentRepository,
    principalRepository: widget.principalRepository,
    publicRepository: widget.publicRepository,
    aiRepository: widget.aiRepository,
    privateFinanceRepository: widget.privateFinanceRepository,
    branchId: widget.branchId,
    lifecycleRepository: widget.lifecycleRepository,
    multiBranchRepository: widget.multiBranchRepository,
    offlinePlatformRepository: widget.offlinePlatformRepository,
    offlineSelfTest: widget.offlineSelfTest,
    hostelRepository: widget.hostelRepository,
    defaulterRepository: widget.defaulterRepository,
    goLiveRepository: widget.goLiveRepository,
    setupReadinessRepository: widget.setupReadinessRepository,
    importRepository: widget.importRepository,
    attendanceRepository: widget.attendanceRepository,
    gateRepository: widget.gateRepository,
    teacherRepository: widget.teacherRepository,
    parentRepository: widget.parentRepository,
    brandingRepository: widget.brandingRepository,
    reversalHistory: widget.reversalHistory,
    feePrinting: widget.feeCounterPrinting,
    tenantIdentity: widget.tenantIdentity,
    deviceEnrolment: widget.deviceEnrolment,
    initialBlockError: widget.initialBlockError,
    onIdentitySaved: widget.onIdentitySaved,
    onEnrolled: widget.onEnrolled,
    aboutRepository: _aboutRepository,
    aboutLinkLauncher: widget.aboutLinkLauncher,
    notificationPreferences: _notificationPreferences,
    permissionRationale: _permissionRationale,
    appLock: widget.appLock,
    deviceOs: widget.deviceOs,
  );
  late final ValueNotifier<SyncSnapshot> _sync =
      widget.syncStatus ?? ValueNotifier<SyncSnapshot>(const SyncSnapshot());
  late final ValueNotifier<TenantBrandVersion?> _localBrand =
      ValueNotifier<TenantBrandVersion?>(null);

  @override
  void dispose() {
    campusCoreDeepLinkChannel.setMethodCallHandler(null);
    _router.dispose();
    if (widget.syncStatus == null) _sync.dispose();
    if (widget.tenantBrand == null) _localBrand.dispose();
    if (_ownsNotifications) _notificationPreferences.dispose();
    if (_ownsDelivery) _notificationDelivery.dispose();
    if (_ownsPermissions) _permissionRationale.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brandListenable = widget.tenantBrand ?? _localBrand;
    return SyncStatusScope(
      notifier: _sync,
      child: ValueListenableBuilder<TenantBrandVersion?>(
        valueListenable: brandListenable,
        builder: (context, brand, _) {
          final lightBase = CampusCoreTheme.light();
          final darkBase = CampusCoreTheme.dark();
          final preferences = SettingsProfileStoreScope.controllerOf(context);
          final themeMode = preferences?.themeMode ?? widget.themeMode;
          final locale = preferences?.locale ?? widget.localeOverride;
          return TenantBrandScope(
            brand: brand,
            child: NotificationDeliveryScope(
              service: _notificationDelivery,
              child: MaterialApp.router(
                onGenerateTitle: (context) =>
                    AppLocalizations.of(context).appTitle,
                debugShowCheckedModeBanner: false,
                theme: CampusCoreTheme.light(
                  tenantScheme: tenantBrandColorScheme(
                    lightBase.colorScheme,
                    brand,
                  ),
                ),
                darkTheme: CampusCoreTheme.dark(
                  tenantScheme: tenantBrandColorScheme(
                    darkBase.colorScheme,
                    brand,
                  ),
                ),
                themeMode: themeMode,
                locale: locale,
                localizationsDelegates: appLocalizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                routerConfig: _router,
                builder: (context, child) {
                  final content = CrashConsentStartupPrompt(
                    navigatorKey: _router.routerDelegate.navigatorKey,
                    deviceOs: widget.deviceOs,
                    child: child ?? const SizedBox.shrink(),
                  );
                  final lock = widget.appLock;
                  final locked = lock == null
                      ? content
                      : AppLockGate(controller: lock, child: content);
                  return Theme(
                    data: CampusCoreTheme.forLocale(
                      Theme.of(context),
                      Localizations.localeOf(context),
                    ),
                    child: locked,
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}
