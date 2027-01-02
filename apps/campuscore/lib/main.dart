import 'dart:async';

import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:flutter/widgets.dart';

import 'app.dart';
import 'features/fees/print/fee_counter_printing.dart';
import 'features/sync/workspace_sync_bootstrap.dart';
import 'platform/about/about_repository.dart';
import 'platform/about_info.dart';
import 'platform/app_lock.dart';
import 'platform/notification_delivery.dart';
import 'platform/notification_preferences.dart';
import 'platform/permission_rationale.dart';
import 'platform/secure_token_storage.dart';
import 'platform/crash_report_handler.dart';
import 'platform/crash_report_panel.dart';
import 'platform/deep_link.dart';
import 'platform/settings_profile_panel.dart';
import 'platform/settings_profile_store.dart';
import 'shell/routing.dart';
import 'shell/session_identity.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await _start(args);
}

/// Opens the workspace and runs the app over it.
///
/// Called again after the setup screen enrols the device: enrolment writes the
/// `device_identity` row, and only then can the app build its tenant, branch and
/// device repositories and ask the server for signed receipt numbers.
Future<void> _start([List<String> args = const <String>[]]) async {
  // AP-07: tokens live in the OS secure store, never in a plain app file. A
  // build-time token (first import) is copied there once and then read back.
  final tokenStorage = SecureTokenStorage();
  String? accessToken;
  try {
    accessToken = await tokenStorage.readAccessToken();
  } catch (_) {
    accessToken = null;
  }
  const configuredToken = String.fromEnvironment('CAMPUSCORE_DEVICE_TOKEN');
  if ((accessToken ?? '').trim().isEmpty && configuredToken.trim().isNotEmpty) {
    try {
      await tokenStorage.writeAccessToken(configuredToken);
      accessToken = configuredToken;
    } catch (_) {
      // Keep going with the configured token if the OS store is unavailable.
      accessToken = configuredToken;
    }
  }

  // The live workspace session holds the in-memory token and parsed identity.
  // The app lock clears it with the secure store on a remote revoke.
  final workspaceSession = WorkspaceSession(accessToken: accessToken ?? '');

  // AP-07: OS secure storage lock. It is created before the workspace opens so
  // a server device revoke can wipe tokens and PIN material immediately.
  final appLock = AppLockController(
    storage: tokenStorage,
    workspaceSession: workspaceSession,
    deviceOs: detectDeviceOs(),
  );
  try {
    await appLock.initialize();
  } catch (_) {
    // A broken OS biometric backend must not block the app; PIN fallback stays.
  }

  // The workspace is the real source for the Sync centre, the fee counter and the
  // print queue. If it cannot be opened the screens show their error states; the
  // app never falls back to sample data.
  WorkspaceServices? services;
  try {
    services = await openWorkspaceServices(
      accessToken: accessToken,
      session: workspaceSession,
      onRemoteRevoke: appLock.wipeForRemoteRevoke,
      onWorkspaceRelocated: () => _start(),
    );
  } catch (_) {
    services = null;
  }
  final opened = services;
  if (opened != null) {
    // The server device-status check is best effort; an offline start keeps
    // working and the next start tries again.
    unawaited(opened.enrolment.checkRemoteRevoke());
  }

  // Record crashes locally and, only when consent, policy and a configured
  // endpoint all allow it, send the redacted report through the transport.
  if (opened != null) {
    CrashReportHandler.install(opened.crashReportService);
  }

  // AP-10: preferences are loaded before the first alert can be delivered.
  final notificationPreferences = NotificationPreferenceController();
  try {
    await notificationPreferences.load();
  } catch (_) {
    // Defaults are used when the secure store is unavailable.
  }
  final notificationDelivery = NotificationDeliveryService(
    preferences: notificationPreferences,
  );
  final permissionRationale = PermissionRationaleController();

  // Printing is rebuilt after the setup screen saves the school identity, so the
  // print action appears without restarting the app.
  final printing = ValueNotifier<FeeCounterPrinting?>(opened?.printing);
  final profileController = SettingsProfileController(
    store: opened?.settingsProfileStore,
  );

  runApp(
    CrashReportScope(
      consentStore: opened?.crashReportConsentStore,
      log: opened?.crashLog,
      child: SettingsProfileStoreScope(
        store: opened?.settingsProfileStore,
        controller: profileController,
        child: CampusCoreApp(
          // A fresh start builds a fresh router over the new repositories.
          key: UniqueKey(),
          // A workspace with a saved school identity opens on the first route its roles
          // may see; a new one starts at the setup form that enrols the device and writes
          // the identity.
          initialLocation: opened?.printing == null
              ? CampusCorePaths.setup
              : defaultRouteForRoles(opened?.roles ?? const <TenantRole>{}),
          syncCentreRepository: opened?.syncCentre,
          lateEntriesRepository: opened?.lateEntries,
          desktopWorkspaceRepository: opened?.desktopWorkspace,
          feeCounterRepository: opened?.feeCounter,
          feeVoidRepository: opened?.feeVoidRepository,
          actorId: opened?.actorId,
          roles: opened?.roles ?? const <TenantRole>{},
          cashRepository: opened?.cashRepository,
          cashCloseQueue: opened?.cashCloseQueue,
          cashExpenseQueue: opened?.cashExpenseQueue,
          studentRepository: opened?.studentRepository,
          admissionsRepository: opened?.admissionsRepository,
          admissionsQueue: opened?.admissionsQueue,
          admissionsQuoteCache: opened?.admissionsQuoteCache,
          academicsRepository: opened?.academicsRepository,
          timetableRepository: opened?.timetableRepository,
          examRepository: opened?.examRepository,
          quranRepository: opened?.quranRepository,
          staffRepository: opened?.staffRepository,
          workloadRepository: opened?.workloadRepository,
          payrollRepository: opened?.payrollRepository,
          transportRepository: opened?.transportRepository,
          storesRepository: opened?.storesRepository,
          libraryRepository: opened?.libraryRepository,
          safetyRepository: opened?.safetyRepository,
          consentRepository: opened?.consentRepository,
          principalRepository: opened?.principalRepository,
          publicRepository: opened?.publicRepository,
          aiRepository: opened?.aiRepository,
          privateFinanceRepository: opened?.privateFinanceRepository,
          branchId: opened?.branchId ?? '',
          lifecycleRepository: opened?.lifecycleRepository,
          multiBranchRepository: opened?.multiBranchRepository,
          offlinePlatformRepository: opened?.offlinePlatformRepository,
          offlineSelfTest: opened?.offlineSelfTest,
          hostelRepository: opened?.hostelRepository,
          defaulterRepository: opened?.defaulterRepository,
          goLiveRepository: opened?.goLiveRepository,
          setupReadinessRepository: opened?.setupReadinessRepository,
          importRepository: opened?.importRepository,
          attendanceRepository: opened?.attendanceRepository,
          gateRepository: opened?.gateRepository,
          teacherRepository: opened?.teacherRepository,
          parentRepository: opened?.parentRepository,
          brandingRepository: opened?.brandingRepository,
          tenantBrand: opened?.tenantBrand,
          reversalHistory: opened?.reversalHistory,
          feeCounterPrinting: printing,
          tenantIdentity: opened?.identity,
          deviceEnrolment: opened?.enrolment,
          initialBlockError: opened?.blockError,
          appLock: appLock,
          initialDeepLink: firstCampusCoreDeepLink(args),
          deviceOs: detectDeviceOs(),
          aboutInfoRepository:
              opened?.aboutRepository ?? AboutInfoRepository.offline(),
          notificationPreferences: notificationPreferences,
          notificationDelivery: notificationDelivery,
          permissionRationale: permissionRationale,
          onIdentitySaved: opened == null
              ? null
              : () => printing.value = opened.refreshPrinting(),
          onEnrolled: opened == null ? null : _start,
        ),
      ),
    ),
  );
}
