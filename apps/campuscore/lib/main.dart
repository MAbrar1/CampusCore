import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:flutter/widgets.dart';

import 'app.dart';
import 'features/fees/print/fee_counter_printing.dart';
import 'features/sync/workspace_sync_bootstrap.dart';
import 'platform/about_info.dart';
import 'platform/crash_report_consent.dart';
import 'platform/crash_report_handler.dart';
import 'platform/crash_report_panel.dart';
import 'platform/settings_profile_panel.dart';
import 'platform/settings_profile_store.dart';
import 'shell/routing.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _start();
}

/// Opens the workspace and runs the app over it.
///
/// Called again after the setup screen enrols the device: enrolment writes the
/// `device_identity` row, and only then can the app build its tenant, branch and
/// device repositories and ask the server for signed receipt numbers.
Future<void> _start() async {
  // The workspace is the real source for the Sync centre, the fee counter and the
  // print queue. If it cannot be opened the screens show their error states; the
  // app never falls back to sample data.
  WorkspaceServices? services;
  try {
    services = await openWorkspaceServices();
  } catch (_) {
    services = null;
  }
  final opened = services;

  // Record crashes in the local workspace log through the consent-gated
  // service. No transport exists yet, so nothing leaves the device.
  if (opened != null) {
    CrashReportHandler.install(
      CrashReportService(
        consentStore: opened.crashReportConsentStore,
        log: opened.crashLog,
        buildId: '$campusCoreVersion+$campusCoreBuild',
        schoolPolicyAllows: true,
      ),
    );
  }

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
          hostelRepository: opened?.hostelRepository,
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
          onIdentitySaved: opened == null
              ? null
              : () => printing.value = opened.refreshPrinting(),
          onEnrolled: opened == null ? null : _start,
        ),
      ),
    ),
  );
}
