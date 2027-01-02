import 'dart:async';
import 'dart:io';

import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:campuscore_sync_client/campuscore_sync_store.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/foundation.dart';

import '../academics/academics_repository.dart';
import '../ai/ai_repository.dart';
import '../private_finance/private_finance_data_source.dart';
import '../private_finance/private_finance_local_store.dart';
import '../private_finance/private_finance_repository.dart';
import '../private_finance/private_finance_security.dart';
import '../lifecycle/lifecycle_repository.dart';
import '../lifecycle/workspace_lifecycle_outbox_store.dart';
import '../multi-branch/multi_branch_repository.dart';
import '../multi-branch/workspace_multi_branch_outbox_store.dart';
import '../offline_platform_layer/offline_platform_repository.dart';
import '../offline_platform_layer/offline_self_test.dart';
import '../offline_platform_layer/workspace_offline_platform_outbox_store.dart';
import '../hostel/hostel_repository.dart';
import '../hostel/workspace_hostel_outbox_store.dart';
import '../fees_accounts_and_cash/defaulter_repository.dart';
import '../fees_accounts_and_cash/workspace_defaulter_outbox_store.dart';
import '../go-live/go_live_repository.dart';
import '../go-live/workspace_go_live_outbox_store.dart';
import '../customisation_studio/setup_readiness_repository.dart';
import '../customisation_studio/workspace_setup_readiness_outbox_store.dart';
import '../desktop_workspace/desktop_workspace_repository.dart';
import '../desktop_workspace/prioritized_pull.dart';
import '../desktop_workspace/prioritized_sync.dart';
import '../desktop_workspace/storage_budget.dart';
import '../desktop_workspace/workspace_relocation.dart';
import '../academics/workspace_academics_outbox_store.dart';
import '../admissions/admissions_repository.dart';
import '../admissions/workspace_admissions_queue_store.dart';
import '../../platform/about/about_repository.dart';
import '../../platform/about_info.dart';
import '../../platform/os_support.dart';
import '../../platform/crash_report_consent.dart';
import '../../platform/crash_report_log.dart';
import '../../platform/secure_token_storage.dart';
import '../../platform/settings_profile.dart';
import '../../platform/settings_profile_store.dart';
import '../../setup/device_enrolment.dart';
import '../../shell/session_identity.dart';
import '../../setup/tenant_identity_store.dart';
import '../attendance/attendance_repository.dart';
import '../branding/branding_repository.dart';
import '../branding/tenant_brand_adapter.dart';
import '../branding/workspace_brand_cache.dart';
import '../cash/cash_close_queue.dart';
import '../cash/cash_expense_queue.dart';
import '../cash/cash_repository.dart';
import '../cash/workspace_cash_close_queue.dart';
import '../cash/workspace_cash_expense_queue.dart';
import '../exam/exam_repository.dart';
import '../exam/workspace_exam_outbox_store.dart';
import '../fees/fees_repository.dart';
import '../fees/print/fee_counter_printing.dart';
import '../fees/print/print_audit.dart';
import '../fees/print/receipt_printer.dart';
import '../fees/print/workspace_receipt_number.dart';
import '../fees/print/workspace_receipt_print_queue.dart';
import '../fees/quick/void_repository.dart';
import '../fees/reversal/reversal_history.dart';
import '../fees/workspace_fee_lookup.dart';
import '../gate/gate_repository.dart';
import '../import/import_repository.dart';
import '../parent/parent_http_source.dart';
import '../payroll/payroll_repository.dart';
import '../payroll/workspace_payroll_outbox_store.dart';
import '../library/library_repository.dart';
import '../library/workspace_library_outbox_store.dart';
import '../consent/consent_repository.dart';
import '../consent/workspace_consent_outbox_store.dart';
import '../principal/principal_repository.dart';
import '../principal/workspace_principal_outbox_store.dart';
import '../public/public_repository.dart';
import '../safety/safety_repository.dart';
import '../safety/workspace_safety_outbox_store.dart';
import '../stores/stores_repository.dart';
import '../stores/workspace_stores_outbox_store.dart';
import '../transport/transport_repository.dart';
import '../transport/workspace_transport_outbox_store.dart';
import '../parent/parent_repository.dart';
import '../quran/quran_repository.dart';
import '../quran/workspace_quran_outbox_store.dart';
import '../staff/staff_repository.dart';
import '../staff/workspace_staff_outbox_store.dart';
import '../workload/workload_repository.dart';
import '../workload/workspace_workload_outbox_store.dart';
import '../parent/workspace_parent_cache_store.dart';
import '../students/student_repository.dart';
import '../teacher/teacher_repository.dart';
import '../timetable/timetable_repository.dart';
import '../timetable/workspace_timetable_outbox_store.dart';
import 'late_entries_screen.dart';
import 'local_sync_centre_repository.dart';
import 'sync_centre_models.dart';

/// The workspace-backed services the desktop app opens once at start-up.
///
/// A new workspace has no `device_identity` row, so it has no tenant, branch or
/// device to work with: the sync centre and the fee counter stay null until the
/// device is enrolled. Enrolment is the one write that makes the rest possible.
class WorkspaceServices {
  WorkspaceServices({
    required this.session,
    required this.enrolment,
    required this.identity,
    required this.settingsProfileStore,
    required this.crashReportConsentStore,
    required this.crashLog,
    required this.crashReportService,
    this.actorId,
    this.roles = const <TenantRole>{},
    this.branchId = '',
    this.syncCentre,
    this.lateEntries,
    this.reversalHistory,
    this.feeCounter,
    this.feeVoidRepository,
    this.cashRepository,
    this.cashCloseQueue,
    this.cashExpenseQueue,
    this.studentRepository,
    this.admissionsRepository,
    this.admissionsQueue,
    this.admissionsQuoteCache,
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
    this.lifecycleRepository,
    this.multiBranchRepository,
    this.offlinePlatformRepository,
    this.offlineSelfTest,
    this.hostelRepository,
    this.defaulterRepository,
    this.goLiveRepository,
    this.setupReadinessRepository,
    this.importRepository,
    this.attendanceRepository,
    this.gateRepository,
    this.teacherRepository,
    this.parentRepository,
    this.brandingRepository,
    this.tenantBrand,
    this.blockError,
    this.aboutRepository,
    this.desktopWorkspace,
    required FeeCounterPrinting? Function() buildPrinting,
  }) : _buildPrinting = buildPrinting,
       _printing = buildPrinting();

  /// Live token and identity for this workspace. Cleared on a remote revoke.
  final WorkspaceSession session;

  /// Enrols this workspace and asks the server for signed receipt numbers.
  final DeviceEnrolmentService enrolment;

  /// The school letterhead in `workspace_meta`, which the setup screen writes.
  final TenantIdentityStore identity;

  /// The local settings profile in `workspace_meta`.
  final SettingsProfileStore settingsProfileStore;

  /// Opt-in crash-report consent in `workspace_meta`, scoped to actor and device.
  final CrashReportConsentStore crashReportConsentStore;

  /// Local diagnostic crash log in the workspace logs folder.
  final CrashLog crashLog;

  /// Consent-gated crash service. Its transport is null unless
  /// `CAMPUSCORE_CRASH_ENDPOINT` is set to an absolute http(s) URL.
  final CrashReportService crashReportService;

  /// The signed-in user id this workspace opened for.
  final String? actorId;

  /// The signed-in user's tenant roles from the session token. Empty when the
  /// token has no known role, so the shell never assumes Tenant Admin.
  final Set<TenantRole> roles;

  /// Branch used by owner draw requests from the private finance screen.
  final String branchId;

  /// The local outbox and conflict queue. Null until the device is enrolled.
  final SyncCentreRepository? syncCentre;

  /// Late-entry evidence read from the same outbox. Null until enrolled.
  final LateEntriesRepository? lateEntries;

  /// Reversals saved on this device, with their original receipts. Null until
  /// enrolled, because a reversal row names a tenant.
  final ReversalHistory? reversalHistory;

  /// The offline fee counter over the synced student and voucher projections.
  final FeeCounterRepository? feeCounter;

  /// The HTTP void routes. Null without a device token and a server address.
  final FeeVoidRepository? feeVoidRepository;

  /// The cash-day routes over the server. Null without a device token and a
  /// server address, so the close screen stays honest instead of guessing.
  final CashRepository? cashRepository;

  /// Closes made without a connection, kept in `workspace_meta`.
  final CashCloseQueue? cashCloseQueue;

  /// Expenses made without a connection, with their photos, kept in
  /// `workspace_meta`.
  final CashExpenseQueue? cashExpenseQueue;

  /// The student 360 routes over the server. Null without a device token and a
  /// server address.
  final StudentRepository? studentRepository;

  /// The admissions pipeline routes over the server.
  final AdmissionsRepository? admissionsRepository;

  /// Enquiries captured offline, kept in `workspace_meta`.
  final AdmissionsQueue? admissionsQueue;

  /// Last successful quote per class for offline reading.
  final AdmissionsQuoteCache? admissionsQuoteCache;

  /// The academics family routes with the pending outbox in `workspace_meta`.
  final AcademicsRepository? academicsRepository;

  /// The timetable, calendar and assessment routes with the pending outbox in
  /// `workspace_meta`.
  final TimetableRepository? timetableRepository;

  /// The exam operations and integrity routes with the pending outbox in
  /// `workspace_meta`.
  final ExamRepository? examRepository;

  /// The Quran and Hifz progress routes with the pending outbox in
  /// `workspace_meta`.
  final QuranRepository? quranRepository;

  /// The staff records and leave routes with the pending outbox in
  /// `workspace_meta`.
  final StaffRepository? staffRepository;

  /// The workload, substitution and duty roster routes with the pending outbox in
  /// `workspace_meta`.
  final WorkloadRepository? workloadRepository;

  /// The payroll core routes with the pending outbox in `workspace_meta`.
  final PayrollRepository? payrollRepository;

  /// The transport routes and boarding scans with the pending outbox in
  /// `workspace_meta`.
  final TransportRepository? transportRepository;

  /// The stores, uniform and canteen routes with the pending outbox in
  /// `workspace_meta`.
  final StoresRepository? storesRepository;

  /// The library circulation and visitor routes with the pending outbox in
  /// `workspace_meta`.
  final LibraryRepository? libraryRepository;

  /// The safety and wellbeing routes with the pending outbox in `workspace_meta`.
  final SafetyRepository? safetyRepository;

  /// The consent and governance routes with the pending outbox in `workspace_meta`.
  final ConsentRepository? consentRepository;

  /// The principal and owner dashboard routes with the pending outbox in
  /// `workspace_meta`.
  final PrincipalRepository? principalRepository;

  /// The public website and result lookup routes over the server.
  final PublicRepository? publicRepository;

  /// The AI gateway, review queue and usage routes over the server.
  final AiRepository? aiRepository;

  /// Owner private vault and finance repository (FAM-24).
  final PrivateFinanceRepository? privateFinanceRepository;

  /// The lifecycle, graduation, alumni donation and retention routes with the
  /// pending outbox in `workspace_meta` (FAM-18).
  final LifecycleRepository? lifecycleRepository;

  /// The multi-branch group routes with the pending outbox in `workspace_meta`
  /// (FAM-20).
  final MultiBranchRepository? multiBranchRepository;

  /// The offline platform tier registry, OCR and self-test routes (SLC-004).
  final OfflinePlatformRepository? offlinePlatformRepository;
  final OfflineSelfTest? offlineSelfTest;

  /// The hostel and boarding routes with the pending outbox in `workspace_meta`
  /// (FAM-21).
  final HostelRepository? hostelRepository;

  /// The C-09 fee follow-up (defaulter) routes with the pending outbox in
  /// `workspace_meta`.
  final DefaulterRepository? defaulterRepository;

  /// The go-live readiness and parallel-run routes with the pending outbox in
  /// `workspace_meta` (FAM-22).
  final GoLiveRepository? goLiveRepository;

  /// The T-19 guided setup readiness routes with the pending outbox in
  /// `workspace_meta`.
  final SetupReadinessRepository? setupReadinessRepository;

  /// The student bulk import routes over the server. Null without a device
  /// token and a server address.
  final StudentImportRepository? importRepository;

  /// The attendance register routes over the server. Null without a device
  /// token and a server address.
  final AttendanceRepository? attendanceRepository;

  /// The gate scan, collector list and pickup routes over the server. Null
  /// without a device token and a server address.
  final GateRepository? gateRepository;

  /// The teacher today view and marks revisions over the server, with the
  /// pending marks queue in `workspace_meta`.
  final TeacherRepository? teacherRepository;

  /// The parent app over the server with cached child homes in the workspace
  /// database. It does not need a staff device token.
  final ParentRepository? parentRepository;

  /// Tenant brand studio routes, backed by the cached active brand.
  final BrandingRepository? brandingRepository;

  /// Active brand for the theme loader, shell, receipts and ID templates. It is
  /// seeded from the workspace cache before the first frame, so an offline start
  /// shows the last saved brand.
  final ValueListenable<TenantBrandVersion?>? tenantBrand;

  /// Why the start-up block request produced no block, or null. Shown by setup.
  final String? blockError;

  /// AP-04 real trial state, update status and workspace health.
  final AboutInfoRepository? aboutRepository;

  /// DW-04/DW-05/DW-14 desktop workspace settings over the open database.
  final DesktopWorkspaceRepository? desktopWorkspace;

  final FeeCounterPrinting? Function() _buildPrinting;
  FeeCounterPrinting? _printing;

  /// True when this workspace can name a tenant, branch and device.
  bool get isEnrolled => syncCentre != null;

  /// Print actions for the fee counter. Null when this workspace has no tenant
  /// identity in `workspace_meta`, because a receipt cannot print a school name
  /// it does not have.
  FeeCounterPrinting? get printing => _printing;

  /// Re-reads the identity after a save. Cheap: one indexed read of six keys.
  FeeCounterPrinting? refreshPrinting() => _printing = _buildPrinting();
}

CrashReportService _buildCrashReportService({
  required CrashReportConsentStore consentStore,
  required CrashLog log,
  required String endpoint,
  required bool schoolPolicyAllows,
  String Function()? token,
  Future<void>? schoolPolicyReady,
}) => CrashReportService(
  consentStore: consentStore,
  log: log,
  buildId: '$campusCoreVersion+$campusCoreBuild',
  schoolPolicyAllows: schoolPolicyAllows,
  schoolPolicyReady: schoolPolicyReady,
  transport: buildCrashReportTransport(endpoint: endpoint, token: token),
);

/// Fetches the school crash-report policy in the background and always calls
/// [onDone] when the decision is final, so the service can wait before upload.
/// A false policy turns sending off without a restart. A network or format
/// failure keeps the local build flag, and a build flag already false is never
/// turned on.
void _applyCrashPolicy(
  CrashReportService service, {
  required String endpoint,
  required String Function() token,
  required bool localAllows,
  required void Function() onDone,
}) {
  final uri = parseCrashEndpoint(endpoint);
  if (!localAllows || uri == null || token().trim().isEmpty) {
    onDone();
    return;
  }
  unawaited(() async {
    try {
      final allowed = await fetchCrashReportPolicy(endpoint: uri, token: token);
      if (allowed != null) {
        service.schoolPolicyAllows = localAllows && allowed;
      }
    } finally {
      onDone();
    }
  }());
}

Future<void> _refreshWorkspaceBrand(
  TenantBrandLoader loader,
  ValueNotifier<TenantBrandVersion?> notifier,
) async {
  try {
    final remote = await loader.refresh();
    if (remote != null) notifier.value = remote;
  } catch (_) {
    // Offline: keep the cached brand already in the notifier.
  }
}

AboutInfoRepository _buildAboutRepository({
  required String baseUrl,
  required String Function() token,
  required String tenantId,
  required List<Map<String, Object?>> Function(
    String sql, [
    List<Object?> parameters,
  ]) select,
}) {
  final health = DatabaseWorkspaceHealthSource(select: select);
  final base = Uri.tryParse(baseUrl.trim());
  if (base == null ||
      base.scheme.isEmpty ||
      base.host.isEmpty ||
      token().trim().isEmpty) {
    return AboutInfoRepository.offline(healthSource: health);
  }
  return AboutInfoRepository(
    trialSource: HttpTrialStatusSource(baseUrl: base, token: token),
    updateSource: HttpUpdateStatusSource(
      baseUrl: base,
      tenantId: tenantId,
    ),
    healthSource: health,
    cache: KeyValueAboutCache(FlutterSecureKeyValueStore()),
  );
}

SettingsProfile _readSettingsProfile(SettingsProfileStore store) {
  try {
    return store.readOr(const SettingsProfile());
  } catch (_) {
    // A corrupted or unreadable store falls back to defaults at startup.
    return const SettingsProfile();
  }
}

ParentRepository _buildParentRepository(
  WorkspaceDatabase database,
  String apiBase,
) {
  final base = apiBase.trim();
  final cache = WorkspaceParentCacheStore(
    execute: database.execute,
    select: database.select,
  );
  if (base.isEmpty) {
    return ParentRepository(
      source: const UnavailableParentDataSource(),
      cache: cache,
    );
  }
  return ParentRepository(
    source: HttpParentDataSource(baseUrl: Uri.parse(base)),
    diarySource: HttpParentDiaryDataSource(baseUrl: Uri.parse(base)),
    cache: cache,
  );
}

/// Pulls prioritized first-sync pages from `GET /v1/desktop-workspace/first-sync`.
///
/// Best effort by design: a network or server failure leaves saved progress and
/// the cursor in place, so the next start resumes instead of skipping records.
Future<void> _pullFirstSync({
  required FirstSyncPullTransport transport,
  required WorkspaceDatabase database,
  required String tenantId,
  required String branchId,
  required String streamKey,
}) async {
  try {
    await PrioritizedFirstSyncPull(
      execute: database.execute,
      select: database.select,
      tenantId: tenantId,
      branchId: branchId,
      streamKey: streamKey,
      transport: transport,
    ).run();
  } catch (_) {
    // Offline or denied: keep the saved progress and retry on the next start.
  }
}

/// Pulls up to five student pages into the local projection.
///
/// Best effort by design: a failure leaves the last projection in place and the
/// cursor unadvanced, so the next start repeats the same page instead of
/// skipping students.
Future<void> _pullStudents({
  required WorkspaceDatabase database,
  required Uri apiBase,
  required String Function() token,
  required String tenantId,
  required String branchId,
  required String deviceId,
}) async {
  try {
    final applier = StudentProjectionApplier(
      execute: database.execute,
      select: database.select,
    );
    final transport = HttpStudentProjectionTransport();
    var cursor = applier.readCursor();
    for (var page = 0; page < 5; page++) {
      final json = await transport.fetchStudents(
        url: apiBase.resolve('/v1/sync/projection/students'),
        query: <String, String>{
          'deviceId': deviceId,
          'branchId': branchId,
          'limit': '200',
          if (cursor != null) 'since': cursor.since,
          if (cursor != null) 'afterId': cursor.id,
        },
        bearerToken: token(),
      );
      final parsed = StudentProjectionPage.fromJson(json);
      await applier.applyPage(
        tenantId: tenantId,
        branchId: branchId,
        page: parsed,
      );
      if (!parsed.hasMore) break;
      cursor = applier.readCursor();
    }
  } catch (_) {
    // The window is already open. A quiet failure is the honest offline state:
    // the counter names the students this device already holds.
  }
}

/// Opens the real workspace database and builds the Sync centre, the fee counter
/// and the school identity over it.
///
/// This is the desktop entry point, kept out of `app.dart` so widget tests never load
/// the native SQLite and secure-storage plugins. Configuration is explicit:
/// `CAMPUSCORE_WORKSPACE_ROOT` is the workspace folder and `CAMPUSCORE_ACTOR_ID` is the
/// signed-in user for resolution operations. `CAMPUSCORE_BRANCH_ID` and
/// `CAMPUSCORE_API_BASE` override the branch and server address in the device's own
/// enrolment record; `CAMPUSCORE_DEVICE_TOKEN` is an optional bearer token.
///
/// A new workspace opens with an enrolment service and no repositories. The setup
/// screen writes `device_identity` from the console record, and the next start asks
/// the server for a signed receipt block. An enrolled workspace asks for a block at
/// start-up when its branch has none, so printing works after one restart.
///
/// Throws [WorkspaceNotOpenException] when the workspace root or actor is missing.
/// The caller shows the honest error state; it never opens without a key.
OfflineSelfTest _buildOfflineSelfTest(
  WorkspaceDatabase database,
  String accessToken,
) {
  OfflineProbeResult result(
    String name,
    OfflineProbeStatus status,
    String detail, [
    String remediation = '',
  ]) =>
      OfflineProbeResult(
        name: name,
        status: status,
        detail: detail,
        remediation: remediation,
        checkedAt: DateTime.now().toUtc(),
      );

  return OfflineSelfTest(
    probes: <OfflineProbe>[
      CallbackOfflineProbe(
        name: 'local_database',
        check: () async {
          try {
            final rows = database.select('SELECT 1 AS ok');
            final ok = rows.isNotEmpty && '${rows.first['ok']}' == '1';
            return result(
              'local_database',
              ok ? OfflineProbeStatus.pass : OfflineProbeStatus.block,
              ok ? 'Local workspace database answered.' : 'Local workspace database returned no answer.',
              ok ? '' : 'Repair or restore the workspace database.',
            );
          } catch (_) {
            return result(
              'local_database',
              OfflineProbeStatus.block,
              'Local workspace database query failed.',
              'Repair or restore the workspace database.',
            );
          }
        },
      ),
      CallbackOfflineProbe(
        name: 'keys',
        check: () async {
          var hasDeviceIdentity = false;
          try {
            final rows = database.select('SELECT COUNT(*) AS n FROM device_identity');
            hasDeviceIdentity = rows.isNotEmpty && int.tryParse('${rows.first['n']}') != null && int.parse('${rows.first['n']}') > 0;
          } catch (_) {
            hasDeviceIdentity = false;
          }
          final hasToken = accessToken.trim().isNotEmpty;
          final ok = hasDeviceIdentity && hasToken;
          return result(
            'keys',
            ok ? OfflineProbeStatus.pass : OfflineProbeStatus.block,
            ok ? 'Device identity and session token are loaded.' : 'Device identity or session token is missing.',
            ok ? '' : 'Enrol this device and sign in again.',
          );
        },
      ),
      CallbackOfflineProbe(
        name: 'cache_age',
        check: () async {
          try {
            final rows = database.select('SELECT MAX(updated_at) AS updated_at FROM workspace_meta');
            final raw = rows.isEmpty ? null : rows.first['updated_at'];
            final updated = raw == null ? null : DateTime.tryParse('$raw');
            if (updated == null) {
              return result(
                'cache_age',
                OfflineProbeStatus.warn,
                'No cached workspace metadata timestamp was found.',
                'Open a workspace page online to cache data for offline use.',
              );
            }
            final age = DateTime.now().toUtc().difference(updated.toUtc());
            if (age.inDays >= 7) {
              return result(
                'cache_age',
                OfflineProbeStatus.warn,
                'Cached workspace metadata is ${age.inDays} days old.',
                'Connect and sync this workspace before working offline.',
              );
            }
            return result(
              'cache_age',
              OfflineProbeStatus.pass,
              'Cached workspace metadata is ${age.inHours} hours old.',
            );
          } catch (_) {
            return result(
              'cache_age',
              OfflineProbeStatus.warn,
              'The cache age query did not answer.',
              'Connect and sync this workspace before working offline.',
            );
          }
        },
      ),
      CallbackOfflineProbe(
        name: 'printer_bridge',
        check: () async {
          var queued = 0;
          try {
            final rows = database.select("SELECT COUNT(*) AS n FROM receipt_print_job WHERE state = 'queued'");
            queued = rows.isEmpty ? 0 : int.tryParse('${rows.first['n']}') ?? 0;
          } catch (_) {
            queued = 0;
          }
          return result(
            'printer_bridge',
            OfflineProbeStatus.warn,
            queued > 0
                ? '$queued receipt print jobs are queued; confirm the printer bridge on this device.'
                : 'No printer bridge is connected on this device.',
            'Connect a receipt printer, print a test receipt and run the self-test again.',
          );
        },
      ),
      CallbackOfflineProbe(
        name: 'queue_capacity',
        check: () async {
          const capacity = 5000;
          try {
            final rows = database.select(
              "SELECT COUNT(*) AS n FROM outbox WHERE state IN ('pending','in_flight')",
            );
            final used = rows.isEmpty ? 0 : int.tryParse('${rows.first['n']}') ?? 0;
            if (used >= capacity) {
              return result(
                'queue_capacity',
                OfflineProbeStatus.block,
                'Outbox is full at $used of $capacity slots.',
                'Connect and sync this device before queueing more changes.',
              );
            }
            if (used >= capacity * 4 ~/ 5) {
              return result(
                'queue_capacity',
                OfflineProbeStatus.warn,
                'Outbox is nearly full at $used of $capacity slots.',
                'Connect and sync this device to free queue space.',
              );
            }
            return result(
              'queue_capacity',
              OfflineProbeStatus.pass,
              'Outbox has $used of $capacity slots in use.',
            );
          } catch (_) {
            return result(
              'queue_capacity',
              OfflineProbeStatus.warn,
              'The outbox count query did not answer.',
              'Check the workspace database and run the self-test again.',
            );
          }
        },
      ),
      CallbackOfflineProbe(
        name: 'model_pack_signature',
        check: () async {
          try {
            final rows = database.select(
              'SELECT COUNT(*) AS n FROM model_pack_manifest WHERE length(signature) > 0',
            );
            final installed = rows.isEmpty ? 0 : int.tryParse('${rows.first['n']}') ?? 0;
            if (installed == 0) {
              return result(
                'model_pack_signature',
                OfflineProbeStatus.warn,
                'No signed model pack is installed.',
                'Install a signed model pack before offline OCR or AI use.',
              );
            }
            return result(
              'model_pack_signature',
              OfflineProbeStatus.pass,
              '$installed signed model pack entries were found.',
            );
          } catch (_) {
            return result(
              'model_pack_signature',
              OfflineProbeStatus.warn,
              'The model pack signature query did not answer.',
              'Check the workspace database and install a signed model pack.',
            );
          }
        },
      ),
      CallbackOfflineProbe(
        name: 'edge_node',
        check: () async {
          const endpoint = String.fromEnvironment('CAMPUSCORE_EDGE_ENDPOINT');
          return result(
            'edge_node',
            OfflineProbeStatus.warn,
            endpoint.trim().isEmpty
                ? 'No Edge Node endpoint is configured.'
                : 'Edge Node endpoint is configured; reachability is not checked by this probe.',
            'Configure and check the Edge Node from sync settings, then run the self-test again.',
          );
        },
      ),
      CallbackOfflineProbe(
        name: 'lease_freshness',
        check: () async => result(
          'lease_freshness',
          OfflineProbeStatus.warn,
          'No signed workspace lease is available to check.',
          'Sync to fetch a fresh signed lease, then run the self-test again.',
        ),
      ),
    ],
  );
}

Future<WorkspaceServices> openWorkspaceServices({
  String? accessToken,
  WorkspaceSession? session,
  Future<void> Function()? onRemoteRevoke,
  Future<void> Function()? onWorkspaceRelocated,
}) async {
  const configuredRoot = String.fromEnvironment('CAMPUSCORE_WORKSPACE_ROOT');
  const actorSetting = String.fromEnvironment('CAMPUSCORE_ACTOR_ID');
  const branchSetting = String.fromEnvironment('CAMPUSCORE_BRANCH_ID');
  const apiBaseSetting = String.fromEnvironment('CAMPUSCORE_API_BASE');
  const configuredToken = String.fromEnvironment('CAMPUSCORE_DEVICE_TOKEN');
  final liveSession = session ??
      WorkspaceSession(
        accessToken: (accessToken ?? '').trim().isEmpty
            ? configuredToken
            : accessToken!.trim(),
      );
  final identity = liveSession.identity;
  final actorId = actorSetting.trim().isEmpty
      ? identity.subject
      : actorSetting.trim();
  final pointerFile = defaultWorkspacePointerFile();
  final root = await resolveWorkspaceRoot(
    configuredRoot,
    pointerFile: pointerFile,
  );
  if (root.trim().isEmpty || actorId.isEmpty) {
    throw const WorkspaceNotOpenException();
  }
  final roles = identity.tenantRoles;

  final paths = WorkspacePaths(Directory(root));
  await paths.ensureLayout();
  final key = await OsSecureKeyStore().readOrCreateKey();
  final database = await WorkspaceDatabase.open(
    file: paths.databaseFile,
    key: key,
  );
  final offlineSelfTest = _buildOfflineSelfTest(database, liveSession.accessToken);

  final tenantIdentity = TenantIdentityStore(
    execute: database.execute,
    select: database.select,
  );
  final settingsProfileStore = SettingsProfileStore(
    execute: database.execute,
    select: database.select,
  );
  // Low-data mode skips startup background pulls. A later import applies to
  // the sidebar and shortcuts at once, and to these pulls after the next start.
  final lowDataMode =
      _readSettingsProfile(settingsProfileStore).preferences['lowDataMode'] ==
      'true';
  final crashLog = CrashLog(
    File('${paths.logsDir.path}${Platform.pathSeparator}crash_log.jsonl'),
  );
  const crashEndpoint = String.fromEnvironment('CAMPUSCORE_CRASH_ENDPOINT');
  const crashPolicyEndpoint = String.fromEnvironment(
    'CAMPUSCORE_CRASH_POLICY_ENDPOINT',
  );
  const crashPolicyAllows = bool.fromEnvironment(
    'CAMPUSCORE_CRASH_REPORTS_ALLOWED',
    defaultValue: true,
  );
  // AP-11: an unsupported or too-old OS keeps the local diagnostic log only.
  // No crash report and no policy fetch is sent from such a device.
  final crashReportsAllowed =
      platformFeatureLimit(
        detectDeviceOs(),
        PlatformFeature.crashReporting,
      ) ==
      null;
  final enrolmentStore = DeviceEnrolmentStore(
    execute: database.execute,
    select: database.select,
  );
  final enrolment = DeviceEnrolmentService(
    store: enrolmentStore,
    execute: database.execute,
    select: database.select,
    tokenProvider: () => liveSession.accessToken,
    apiBase: apiBaseSetting,
    onRemoteRevoke: onRemoteRevoke,
  );

  final device = enrolmentStore.read();
  if (device == null) {
    // Nothing is invented for an unenrolled workspace: the setup screen imports
    // the console record, and that row is the only way to reach a tenant.
    final unenrolledConsentStore = CrashReportConsentStore(
      execute: database.execute,
      select: database.select,
      actorScope: actorId,
      deviceScope: 'unenrolled',
    );
    return WorkspaceServices(
      session: liveSession,
      enrolment: enrolment,
      identity: tenantIdentity,
      settingsProfileStore: settingsProfileStore,
      crashReportConsentStore: unenrolledConsentStore,
      crashLog: crashLog,
      crashReportService: _buildCrashReportService(
        consentStore: unenrolledConsentStore,
        log: crashLog,
        endpoint: crashReportsAllowed ? crashEndpoint : '',
        schoolPolicyAllows: crashPolicyAllows,
      ),
      actorId: actorId,
      roles: roles,
      parentRepository: _buildParentRepository(database, apiBaseSetting),
      aboutRepository: AboutInfoRepository.offline(),
      buildPrinting: () => null,
    );
  }

  final branchId = branchSetting.trim().isEmpty
      ? device.branchId
      : branchSetting.trim();
  final crashReportConsentStore = CrashReportConsentStore(
    execute: database.execute,
    select: database.select,
    actorScope: actorId,
    deviceScope: device.deviceId,
  );
  final policyGate = Completer<void>();
  final crashReportService = _buildCrashReportService(
    consentStore: crashReportConsentStore,
    log: crashLog,
    endpoint: crashReportsAllowed ? crashEndpoint : '',
    schoolPolicyAllows: crashPolicyAllows,
    schoolPolicyReady: policyGate.future,
    token: liveSession.hasAccessToken ? () => liveSession.accessToken : null,
  );
  _applyCrashPolicy(
    crashReportService,
    endpoint: crashReportsAllowed ? crashPolicyEndpoint : '',
    token: () => liveSession.accessToken,
    localAllows: crashPolicyAllows && crashReportsAllowed,
    onDone: () {
      if (!policyGate.isCompleted) policyGate.complete();
    },
  );
  final context = OutboxWriteContext(
    tenantId: device.tenantId,
    branchId: branchId.isEmpty ? device.tenantId : branchId,
    actorId: actorId,
    deviceId: device.deviceId,
    schemaVersion: 1,
  );

  final store = LocalSyncStore(
    execute: database.execute,
    select: database.select,
    context: context,
  );
  final firstSyncStreamKey = '${device.tenantId}:$branchId';
  final firstSyncProgress = PrioritizedFirstSync(
    execute: database.execute,
    select: database.select,
    streamKey: firstSyncStreamKey,
  );

  // Ask the server for a signed block when this branch has none. This is best
  // effort: a workspace that is offline keeps printing off with its honest
  // "no receipt number block" message until a block arrives on a later start.
  String? blockError;
  try {
    blockError = (await enrolment.issueBlock()).blockError;
  } catch (error) {
    blockError = '$error';
  }

  final feeCounter = OutboxFeeCounterRepository(
    execute: database.execute,
    select: database.select,
    context: context,
    lookup: WorkspaceFeeCounterLookup(
      select: database.select,
      tenantId: device.tenantId,
      branchId: context.branchId,
    ),
  );

  final printQueue = WorkspaceReceiptPrintQueue(
    execute: database.execute,
    select: database.select,
  );
  final printService = ReceiptPrintService(spooler: SystemReceiptSpooler());
  final numberIssuer = WorkspaceReceiptNumberIssuer(
    execute: database.execute,
    select: database.select,
    branchId: context.branchId,
  );

  // Pull student identity rows for the fee counter. This runs after the window
  // is open, so an offline start never waits on the network; the counter keeps
  // the rows it already has, and a later search sees newly pulled names.
  if (!lowDataMode && liveSession.hasAccessToken) {
    final apiBase = Uri.parse(
      apiBaseSetting.trim().isEmpty ? device.apiBase : apiBaseSetting.trim(),
    );
    unawaited(
      _pullStudents(
        database: database,
        apiBase: apiBase,
        token: () => liveSession.accessToken,
        tenantId: device.tenantId,
        branchId: context.branchId,
        deviceId: device.deviceId,
      ),
    );
    // First sync runs after the window opens. A completed first sync stays
    // complete; an incomplete one resumes from its saved priority and cursor.
    if (branchId.trim().isNotEmpty &&
        firstSyncProgress.readProgress()?.completed != true) {
      unawaited(
        _pullFirstSync(
          transport: HttpFirstSyncPullTransport(
            baseUrl: apiBase,
            token: () => liveSession.accessToken,
          ),
          database: database,
          tenantId: device.tenantId,
          branchId: branchId,
          streamKey: firstSyncStreamKey,
        ),
      );
    }
  }

  // The cash and void routes need a bearer token and a server address. Without
  // them the screens show their not-configured state and invent nothing.
  final cashBase = apiBaseSetting.trim().isEmpty
      ? device.apiBase
      : apiBaseSetting.trim();
  final brandCache = WorkspaceTenantBrandCache(
    execute: database.execute,
    select: database.select,
  );
  final brandNotifier = ValueNotifier<TenantBrandVersion?>(brandCache.read());
  BrandingRepository? brandingRepository;
  CashRepository? cashRepository;
  CashCloseQueue? cashCloseQueue;
  CashExpenseQueue? cashExpenseQueue;
  StudentRepository? studentRepository;
  AdmissionsRepository? admissionsRepository;
  AdmissionsQueue? admissionsQueue;
  AdmissionsQuoteCache? admissionsQuoteCache;
  AcademicsRepository? academicsRepository;
  TimetableRepository? timetableRepository;
  ExamRepository? examRepository;
  QuranRepository? quranRepository;
  StaffRepository? staffRepository;
  WorkloadRepository? workloadRepository;
  PayrollRepository? payrollRepository;
  TransportRepository? transportRepository;
  StoresRepository? storesRepository;
  LibraryRepository? libraryRepository;
  SafetyRepository? safetyRepository;
  ConsentRepository? consentRepository;
  PrincipalRepository? principalRepository;
  PublicRepository? publicRepository;
  AiRepository? aiRepository;
  PrivateFinanceRepository? privateFinanceRepository;
  LifecycleRepository? lifecycleRepository;
  MultiBranchRepository? multiBranchRepository;
  OfflinePlatformRepository? offlinePlatformRepository;
  HostelRepository? hostelRepository;
  DefaulterRepository? defaulterRepository;
  GoLiveRepository? goLiveRepository;
  SetupReadinessRepository? setupReadinessRepository;
  StudentImportRepository? importRepository;
  AttendanceRepository? attendanceRepository;
  GateRepository? gateRepository;
  TeacherRepository? teacherRepository;
  FeeVoidRepository? feeVoidRepository;
  if (liveSession.hasAccessToken && cashBase.trim().isNotEmpty) {
    feeVoidRepository = HttpFeeVoidRepository(
      baseUrl: Uri.parse(cashBase),
      branchId: context.branchId,
      token: () => liveSession.accessToken,
    );
    final repository = HttpCashRepository(
      baseUrl: Uri.parse(cashBase),
      branchId: context.branchId,
      token: () => liveSession.accessToken,
    );
    cashRepository = repository;
    cashCloseQueue = CashCloseQueue(
      repository: repository,
      store: WorkspaceCashCloseQueueStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    cashExpenseQueue = CashExpenseQueue(
      repository: repository,
      store: WorkspaceCashExpenseQueueStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    studentRepository = HttpStudentRepository(
      baseUrl: Uri.parse(cashBase),
      branchId: context.branchId,
      token: () => liveSession.accessToken,
    );
    final admissionsRepo = HttpAdmissionsRepository(
      baseUrl: Uri.parse(cashBase),
      branchId: context.branchId,
      token: () => liveSession.accessToken,
    );
    admissionsRepository = admissionsRepo;
    admissionsQueue = AdmissionsQueue(
      repository: admissionsRepo,
      store: WorkspaceAdmissionsQueueStore(
        execute: database.execute,
        select: database.select,
      ),
      rulesStore: WorkspaceAdmissionsRuleOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    admissionsQuoteCache = AdmissionsQuoteCache();
    academicsRepository = AcademicsRepository(
      source: HttpAcademicsDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceAcademicsOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    timetableRepository = TimetableRepository(
      source: HttpTimetableDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceTimetableOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    examRepository = ExamRepository(
      source: HttpExamDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceExamOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    quranRepository = QuranRepository(
      source: HttpQuranDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceQuranOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    staffRepository = StaffRepository(
      source: HttpStaffDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceStaffOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    workloadRepository = WorkloadRepository(
      source: HttpWorkloadDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceWorkloadOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    payrollRepository = PayrollRepository(
      source: HttpPayrollDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspacePayrollOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    transportRepository = TransportRepository(
      source: HttpTransportDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceTransportOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    storesRepository = StoresRepository(
      source: HttpStoresDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceStoresOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    libraryRepository = LibraryRepository(
      source: HttpLibraryDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceLibraryOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    safetyRepository = SafetyRepository(
      source: HttpSafetyDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceSafetyOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    consentRepository = ConsentRepository(
      source: HttpConsentDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceConsentOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    principalRepository = PrincipalRepository(
      source: HttpPrincipalDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspacePrincipalOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    publicRepository = PublicRepository(
      source: HttpPublicDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
    );
    aiRepository = AiRepository(
      source: HttpAiDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
    );
    privateFinanceRepository = PrivateFinanceRepository(
      source: HttpPrivateFinanceDataSource(
        baseUrl: Uri.parse(cashBase),
        token: () => liveSession.accessToken,
      ),
      localStore: FilePrivateVaultLocalStore(defaultPrivateVaultFile()),
      secureStorage: OsPrivateVaultSecureStorage(),
      exportStore: FilePrivateExportStore(defaultPrivateExportDirectory()),
    );
    lifecycleRepository = LifecycleRepository(
      source: HttpLifecycleDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceLifecycleOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    multiBranchRepository = MultiBranchRepository(
      source: HttpMultiBranchDataSource(
        baseUrl: Uri.parse(cashBase),
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceMultiBranchOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    offlinePlatformRepository = OfflinePlatformRepository(
      source: HttpOfflinePlatformDataSource(
        baseUrl: Uri.parse(cashBase),
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceOfflinePlatformOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    hostelRepository = HostelRepository(
      source: HttpHostelDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceHostelOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    defaulterRepository = DefaulterRepository(
      source: HttpDefaulterDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceDefaulterOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    goLiveRepository = GoLiveRepository(
      source: HttpGoLiveDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceGoLiveOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    setupReadinessRepository = SetupReadinessRepository(
      source: HttpSetupReadinessDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceSetupReadinessOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    importRepository = HttpStudentImportRepository(
      baseUrl: Uri.parse(cashBase),
      branchId: context.branchId,
      token: () => liveSession.accessToken,
    );
    attendanceRepository = HttpAttendanceRepository(
      baseUrl: Uri.parse(cashBase),
      branchId: context.branchId,
      token: () => liveSession.accessToken,
    );
    gateRepository = HttpGateRepository(
      baseUrl: Uri.parse(cashBase),
      branchId: context.branchId,
      token: () => liveSession.accessToken,
    );
    teacherRepository = TeacherRepository(
      source: HttpTeacherDataSource(
        baseUrl: Uri.parse(cashBase),
        branchId: context.branchId,
        token: () => liveSession.accessToken,
      ),
      outbox: WorkspaceTeacherOutboxStore(
        execute: database.execute,
        select: database.select,
      ),
    );
    final remoteBrand = HttpBrandingRepository(
      baseUrl: Uri.parse(cashBase),
      token: () => liveSession.accessToken,
    );
    brandingRepository = WorkspaceBrandingRepository(
      inner: remoteBrand,
      cache: brandCache,
      notifier: brandNotifier,
    );
    final brandLoader = TenantBrandLoader(
      source: BrandingTenantBrandSource(remoteBrand),
      cache: brandCache,
    );
    if (!lowDataMode) {
      unawaited(_refreshWorkspaceBrand(brandLoader, brandNotifier));
    }
  }

  final desktopWorkspace = WorkspaceDesktopWorkspaceRepository(
    database: database,
    paths: paths,
    relocation: WorkspaceRelocationService(key: key, pointerFile: pointerFile),
    storageBudget: StorageBudgetService(
      paths: paths,
      execute: database.execute,
      select: database.select,
    ),
    firstSync: firstSyncProgress,
    roles: roles,
    onRestart: onWorkspaceRelocated,
  );

  return WorkspaceServices(
    session: liveSession,
    enrolment: enrolment,
    identity: tenantIdentity,
    settingsProfileStore: settingsProfileStore,
    crashReportConsentStore: crashReportConsentStore,
    crashLog: crashLog,
    crashReportService: crashReportService,
    actorId: actorId,
    roles: roles,
    branchId: context.branchId,
    desktopWorkspace: desktopWorkspace,
    syncCentre: LocalSyncCentreRepository(store: store),
    lateEntries: WorkspaceLateEntriesRepository(select: database.select),
    reversalHistory: WorkspaceReversalHistory(
      select: database.select,
      tenantId: device.tenantId,
    ),
    feeCounter: feeCounter,
    feeVoidRepository: feeVoidRepository,
    cashRepository: cashRepository,
    cashCloseQueue: cashCloseQueue,
    cashExpenseQueue: cashExpenseQueue,
    studentRepository: studentRepository,
    admissionsRepository: admissionsRepository,
    admissionsQueue: admissionsQueue,
    admissionsQuoteCache: admissionsQuoteCache,
    academicsRepository: academicsRepository,
    timetableRepository: timetableRepository,
    examRepository: examRepository,
    quranRepository: quranRepository,
    staffRepository: staffRepository,
    workloadRepository: workloadRepository,
    payrollRepository: payrollRepository,
    transportRepository: transportRepository,
    storesRepository: storesRepository,
    libraryRepository: libraryRepository,
    safetyRepository: safetyRepository,
    consentRepository: consentRepository,
    principalRepository: principalRepository,
    publicRepository: publicRepository,
    aiRepository: aiRepository,
    privateFinanceRepository: privateFinanceRepository,
    lifecycleRepository: lifecycleRepository,
    multiBranchRepository: multiBranchRepository,
    offlinePlatformRepository: offlinePlatformRepository,
    offlineSelfTest: offlineSelfTest,
    hostelRepository: hostelRepository,
    defaulterRepository: defaulterRepository,
    goLiveRepository: goLiveRepository,
    setupReadinessRepository: setupReadinessRepository,
    importRepository: importRepository,
    attendanceRepository: attendanceRepository,
    gateRepository: gateRepository,
    teacherRepository: teacherRepository,
    parentRepository: _buildParentRepository(database, cashBase),
    brandingRepository: brandingRepository,
    tenantBrand: brandNotifier,
    blockError: blockError,
    aboutRepository: _buildAboutRepository(
      baseUrl: cashBase,
      token: () => liveSession.accessToken,
      tenantId: device.tenantId,
      select: database.select,
    ),
    buildPrinting: () {
      final tenant = tenantIdentity.read();
      if (tenant == null) return null;
      return FeeCounterPrinting(
        tenant: tenant,
        service: printService,
        queue: printQueue,
        numbers: numberIssuer,
        audit: WorkspacePrintAudit(select: database.select),
        brandProvider: brandCache.read,
      );
    },
  );
}
