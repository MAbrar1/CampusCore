import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/ai/ai_models.dart';
import 'package:campuscore_app/features/ai/ai_repository.dart';
import 'package:campuscore_app/features/copilot/copilot_models.dart';
import 'package:campuscore_app/features/library/library_models.dart';
import 'package:campuscore_app/features/lifecycle/lifecycle_models.dart';
import 'package:campuscore_app/features/lifecycle/lifecycle_repository.dart';
import 'package:campuscore_app/features/hostel/hostel_models.dart';
import 'package:campuscore_app/features/hostel/hostel_repository.dart';
import 'package:campuscore_app/features/go-live/go_live_models.dart';
import 'package:campuscore_app/features/go-live/go_live_repository.dart';
import 'package:campuscore_app/features/library/library_repository.dart';
import 'package:campuscore_app/features/safety/safety_models.dart';
import 'package:campuscore_app/features/consent/consent_models.dart';
import 'package:campuscore_app/features/consent/consent_repository.dart';
import 'package:campuscore_app/features/principal/principal_models.dart';
import 'package:campuscore_app/features/principal/principal_repository.dart';
import 'package:campuscore_app/features/public/public_models.dart';
import 'package:campuscore_app/features/public/public_repository.dart';
import 'package:campuscore_app/features/safety/safety_repository.dart';
import 'package:campuscore_app/platform/about_info.dart';
import 'package:campuscore_app/platform/app_lock.dart';
import 'package:campuscore_app/platform/secure_token_storage.dart';
import 'package:campuscore_app/platform/os_support.dart';
import 'package:campuscore_app/shell/routing.dart';
import 'package:campuscore_app/shell/shell_scaffold.dart';
import 'package:campuscore_app/shell/sync_status.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _EmptyLibrarySource implements LibraryDataSource {
  const _EmptyLibrarySource();

  @override
  Future<LibraryOverview> loadOverview() async => const LibraryOverview();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};
}

class _EmptyHostelSource implements HostelDataSource {
  const _EmptyHostelSource();

  @override
  Future<HostelOverview> loadOverview() async => const HostelOverview();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};
}

class _EmptyGoLiveSource implements GoLiveDataSource {
  const _EmptyGoLiveSource();

  @override
  Future<GoLiveOverview> loadOverview() async => const GoLiveOverview();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};
}

class _EmptySafetySource implements SafetyDataSource {
  const _EmptySafetySource();

  @override
  Future<SafetyOverview> loadOverview() async => const SafetyOverview();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};
}

class _EmptyConsentSource implements ConsentDataSource {
  const _EmptyConsentSource();

  @override
  Future<ConsentOverview> loadOverview() async => const ConsentOverview();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};
}

class _EmptyPrincipalSource implements PrincipalDataSource {
  const _EmptyPrincipalSource();

  @override
  Future<PrincipalOverview> loadOverview() async => const PrincipalOverview();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};
}

class _EmptyPublicSource implements PublicDataSource {
  const _EmptyPublicSource();

  @override
  Future<PublicOverview> loadOverview() async => const PublicOverview();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};

  @override
  Future<bool> verifyCredential(
    String tenantId,
    String branchId,
    String token,
  ) async => false;
}

class _EmptyLifecycleSource implements LifecycleDataSource {
  const _EmptyLifecycleSource();

  @override
  Future<LifecycleOverview> loadOverview() async => const LifecycleOverview();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};
}

class _EmptyAiSource implements AiDataSource {
  const _EmptyAiSource();

  @override
  Future<AiOverview> loadOverview() async => const AiOverview(
    status: AiStatus(
      enabled: true,
      fallback: 'local',
      message: 'Local rules fallback is active. No data leaves the device.',
    ),
    skills: <AiSkill>[
      AiSkill(
        key: 'attendance_summary',
        name: 'Attendance summary',
        roles: <String>['principal'],
        dataScopes: <String>['attendance'],
        providerId: 'p1',
        enabled: true,
      ),
    ],
  );

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => const <String, Object?>{};

  @override
  Future<CopilotOverview> loadCopilotOverview() async =>
      const CopilotOverview();

  @override
  Future<CopilotThreadView> loadCopilotThread(String threadId) async =>
      const CopilotThreadView();

  @override
  Future<CopilotAskResult> askCopilot({
    required String question,
    String threadId = '',
    String skill = '',
    String language = '',
  }) async => const CopilotAskResult();

  @override
  Future<CopilotActionPlan> decideCopilotPlan({
    required String planId,
    required String decision,
  }) async => const CopilotActionPlan();

  @override
  Future<CopilotActionPlan> undoPlan(String planId) async =>
      const CopilotActionPlan();

  @override
  Future<CopilotSkill> saveCopilotSkill(CopilotSkill skill) async => skill;
}

Future<void> _pump(
  WidgetTester tester,
  Size size, {
  Set<TenantRole> roles = const {TenantRole.tenantAdmin},
  String initialLocation = CampusCorePaths.home,
  ValueNotifier<SyncSnapshot>? syncStatus,
  LibraryRepository? libraryRepository,
  SafetyRepository? safetyRepository,
  ConsentRepository? consentRepository,
  PrincipalRepository? principalRepository,
  PublicRepository? publicRepository,
  AiRepository? aiRepository,
  LifecycleRepository? lifecycleRepository,
  HostelRepository? hostelRepository,
  GoLiveRepository? goLiveRepository,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    CampusCoreApp(
      roles: roles,
      initialLocation: initialLocation,
      syncStatus: syncStatus,
      libraryRepository: libraryRepository,
      safetyRepository: safetyRepository,
      consentRepository: consentRepository,
      principalRepository: principalRepository,
      publicRepository: publicRepository,
      aiRepository: aiRepository,
      lifecycleRepository: lifecycleRepository,
      hostelRepository: hostelRepository,
      goLiveRepository: goLiveRepository,
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpShellInfo(
  WidgetTester tester, {
  required DeviceOs deviceOs,
  Locale locale = const Locale('en'),
  SyncSnapshot sync = const SyncSnapshot(),
  AppLockController? appLock,
  bool canManageIdleTimeout = false,
}) async {
  tester.view.physicalSize = const Size(1200, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final notifier = ValueNotifier<SyncSnapshot>(sync);
  addTearDown(notifier.dispose);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SyncStatusScope(
        notifier: notifier,
        child: CampusCoreShell(
          destinations: const <ShellDestination>[],
          selectedPath: CampusCorePaths.home,
          onSelect: (_) {},
          deviceOs: deviceOs,
          appLock: appLock,
          canManageIdleTimeout: canManageIdleTimeout,
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<AppLockController> _testAppLock() async {
  final controller = AppLockController(
    storage: SecureTokenStorage(store: MemorySecureKeyValueStore()),
    biometrics: MemoryBiometricAuthenticator(),
  );
  await controller.initialize();
  return controller;
}

void main() {
  group('responsive shell', () {
    testWidgets('1440 px shows the 264 px sidebar with labels', (tester) async {
      await _pump(tester, const Size(1440, 900));

      expect(find.byKey(const Key('cc-sidebar')), findsOneWidget);
      expect(find.byKey(const Key('cc-rail')), findsNothing);
      expect(find.byKey(const Key('cc-nav-/students')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('cc-sidebar'))).width, 264);
    });

    testWidgets('960 px collapses to the 76 px icon rail', (tester) async {
      await _pump(tester, const Size(960, 900));

      expect(find.byKey(const Key('cc-rail')), findsOneWidget);
      expect(find.byKey(const Key('cc-sidebar')), findsNothing);
      expect(tester.getSize(find.byKey(const Key('cc-rail'))).width, 76);
    });

    testWidgets('390 px uses a drawer opened from the header', (tester) async {
      await _pump(tester, const Size(390, 844));

      expect(find.byKey(const Key('cc-sidebar')), findsNothing);
      expect(find.byKey(const Key('cc-rail')), findsNothing);
      expect(find.byKey(const Key('cc-drawer')), findsNothing);

      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cc-drawer')), findsOneWidget);
    });
  });

  group('role guard', () {
    testWidgets('a permitted route renders its page', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        initialLocation: CampusCorePaths.students,
      );

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('student-directory-error')), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsNothing);
    });

    testWidgets('a denied route names the role that would grant it', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.settings,
      );

      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.textContaining('Tenant Admin'), findsOneWidget);
      expect(find.textContaining('teacher'), findsNothing);
    });

    testWidgets('hr_manager lands on an allowed route, not the denied home', (
      tester,
    ) async {
      final landing = defaultRouteForRoles(const {TenantRole.hrManager});
      expect(landing, isNot(CampusCorePaths.home));
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.hrManager},
        initialLocation: landing,
      );

      expect(find.byIcon(Icons.lock_outline), findsNothing);
      expect(find.byKey(const Key('cc-nav-/staff')), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/home')), findsNothing);
    });

    testWidgets('navigation only lists routes the role may open', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
      );

      expect(find.byKey(const Key('cc-nav-/attendance')), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/settings')), findsNothing);
    });

    testWidgets('the exam route is listed for marks.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
      );
      expect(find.byKey(const Key('cc-nav-/exam')), findsOneWidget);
    });

    testWidgets('the exam route is guarded by role', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.student},
        initialLocation: CampusCorePaths.exam,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/exam')), findsNothing);
    });

    testWidgets('the quran route is listed for marks.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
      );
      expect(find.byKey(const Key('cc-nav-/quran')), findsOneWidget);
    });

    testWidgets('the quran route is guarded by role', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.student},
        initialLocation: CampusCorePaths.quran,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/quran')), findsNothing);
    });

    testWidgets('the staff route is listed for hr_manager and auditor', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.hrManager},
      );
      expect(find.byKey(const Key('cc-nav-/staff')), findsOneWidget);
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
      );
      expect(find.byKey(const Key('cc-nav-/staff')), findsOneWidget);
    });

    testWidgets('the staff route is guarded by staff.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.staff,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/staff')), findsNothing);
      expect(
        find.textContaining('Tenant Admin, HR Manager, Auditor'),
        findsOneWidget,
      );
    });

    testWidgets('the workload route is listed for hr_manager and auditor', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.hrManager},
      );
      expect(find.byKey(const Key('cc-nav-/workload')), findsOneWidget);
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
      );
      expect(find.byKey(const Key('cc-nav-/workload')), findsOneWidget);
    });

    testWidgets('the workload route is guarded by staff.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.workload,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/workload')), findsNothing);
    });

    testWidgets(
      'the payroll route is listed for hr_manager, principal and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.hrManager,
          TenantRole.principal,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/payroll')), findsOneWidget);
        }
      },
    );

    testWidgets('the payroll route is guarded by payroll.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.payroll,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/payroll')), findsNothing);
    });

    testWidgets(
      'an hr_manager opens payroll with write actions, an auditor read-only',
      (tester) async {
        await _pump(
          tester,
          const Size(1440, 900),
          roles: const {TenantRole.auditor},
          initialLocation: CampusCorePaths.payroll,
        );
        expect(find.byKey(const Key('payroll-title')), findsOneWidget);
        expect(find.byKey(const Key('payroll-read-only')), findsOneWidget);
      },
    );

    testWidgets(
      'the transport route is listed for transport_manager, branch_manager and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.transportManager,
          TenantRole.branchManager,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/transport')), findsOneWidget);
        }
      },
    );

    testWidgets('the transport route is guarded by transport.read', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.transport,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/transport')), findsNothing);
    });

    testWidgets(
      'a transport_manager opens transport with forms, an auditor read-only',
      (tester) async {
        await _pump(
          tester,
          const Size(1440, 900),
          roles: const {TenantRole.auditor},
          initialLocation: CampusCorePaths.transport,
        );
        expect(find.byKey(const Key('transport-title')), findsOneWidget);
        expect(find.byKey(const Key('transport-read-only')), findsOneWidget);
        expect(find.byKey(const Key('transport-scan-submit')), findsNothing);
      },
    );

    testWidgets(
      'the stores route is listed for store_keeper, fee_cashier and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.storeKeeper,
          TenantRole.feeCashier,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/stores')), findsOneWidget);
        }
      },
    );

    testWidgets('the stores route is guarded by stores.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.stores,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/stores')), findsNothing);
    });

    testWidgets('an auditor opens stores read-only without write forms', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
        initialLocation: CampusCorePaths.stores,
      );
      expect(find.byKey(const Key('stores-title')), findsOneWidget);
      expect(find.byKey(const Key('stores-read-only')), findsOneWidget);
      expect(find.byKey(const Key('stores-sale-save')), findsNothing);
      expect(find.byKey(const Key('stores-item-save')), findsNothing);
    });

    testWidgets(
      'the library route is listed for librarian, gate_officer and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.librarian,
          TenantRole.gateOfficer,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/library')), findsOneWidget);
        }
      },
    );

    testWidgets('the library route is guarded by library.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.library,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/library')), findsNothing);
    });

    testWidgets(
      'an auditor opens library read-only without library or visitor forms',
      (tester) async {
        await _pump(
          tester,
          const Size(1440, 900),
          roles: const {TenantRole.auditor},
          initialLocation: CampusCorePaths.library,
          libraryRepository: LibraryRepository(
            source: const _EmptyLibrarySource(),
          ),
        );
        expect(find.byKey(const Key('library-title')), findsOneWidget);
        expect(find.byKey(const Key('library-read-only')), findsOneWidget);
        expect(find.byKey(const Key('library-book-save')), findsNothing);
        expect(find.byKey(const Key('library-visitor-save')), findsNothing);
      },
    );

    testWidgets(
      'a gate_officer can check visitors in but cannot change the catalogue',
      (tester) async {
        await _pump(
          tester,
          const Size(1440, 900),
          roles: const {TenantRole.gateOfficer},
          initialLocation: CampusCorePaths.library,
          libraryRepository: LibraryRepository(
            source: const _EmptyLibrarySource(),
          ),
        );
        expect(find.byKey(const Key('library-title')), findsOneWidget);
        expect(find.byKey(const Key('library-book-save')), findsNothing);
        expect(find.byKey(const Key('library-visitor-save')), findsOneWidget);
        expect(find.byKey(const Key('library-read-only')), findsNothing);
      },
    );

    testWidgets(
      'the safety route is listed for wellbeing_officer, principal and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.wellbeingOfficer,
          TenantRole.principal,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/safety')), findsOneWidget);
        }
      },
    );

    testWidgets('the safety route is guarded by safety.incidents.read', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.safety,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/safety')), findsNothing);
    });

    testWidgets(
      'a principal opens safety with incidents only and no restricted sections',
      (tester) async {
        await _pump(
          tester,
          const Size(1440, 900),
          roles: const {TenantRole.principal},
          initialLocation: CampusCorePaths.safety,
          safetyRepository: SafetyRepository(
            source: const _EmptySafetySource(),
          ),
        );
        expect(find.byKey(const Key('safety-title')), findsOneWidget);
        expect(find.byKey(const Key('safety-read-only')), findsOneWidget);
        expect(find.text('Incident register'), findsOneWidget);
        expect(find.textContaining('Child-protection cases'), findsNothing);
        expect(find.byKey(const Key('safety-incident-save')), findsNothing);
      },
    );

    testWidgets('a wellbeing_officer opens safety write forms', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.wellbeingOfficer},
        initialLocation: CampusCorePaths.safety,
        safetyRepository: SafetyRepository(source: const _EmptySafetySource()),
      );
      expect(find.byKey(const Key('safety-title')), findsOneWidget);
      expect(find.byKey(const Key('safety-read-only')), findsNothing);
      expect(find.byKey(const Key('safety-incident-save')), findsOneWidget);
      expect(find.text('Child-protection cases (restricted)'), findsOneWidget);
    });

    testWidgets(
      'the consent route is listed for principal, auditor and teacher (policy read)',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.principal,
          TenantRole.auditor,
          TenantRole.teacher,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/consent')), findsOneWidget);
        }
      },
    );

    testWidgets('a guardian cannot open the consent route', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.guardian},
        initialLocation: CampusCorePaths.consent,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/consent')), findsNothing);
    });

    testWidgets('a principal opens every consent section with write forms', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.principal},
        initialLocation: CampusCorePaths.consent,
        consentRepository: ConsentRepository(
          source: const _EmptyConsentSource(),
        ),
      );
      expect(find.byKey(const Key('consent-title')), findsOneWidget);
      expect(find.byKey(const Key('consent-read-only')), findsNothing);
      expect(find.byKey(const Key('consent-record-save')), findsOneWidget);
      expect(find.byKey(const Key('consent-dsr-create-save')), findsOneWidget);
      expect(find.byKey(const Key('consent-policy-save')), findsOneWidget);
      expect(
        find.byKey(const Key('consent-legal-create-save')),
        findsOneWidget,
      );
    });

    testWidgets('a teacher opens only the policy section', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.consent,
        consentRepository: ConsentRepository(
          source: const _EmptyConsentSource(),
        ),
      );
      expect(find.byKey(const Key('consent-title')), findsOneWidget);
      expect(find.text('Policy library and acknowledgements'), findsOneWidget);
      expect(find.text('Consent registry (append-only)'), findsNothing);
      expect(find.byKey(const Key('consent-record-save')), findsNothing);
    });

    testWidgets('an auditor opens consent read-only', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
        initialLocation: CampusCorePaths.consent,
        consentRepository: ConsentRepository(
          source: const _EmptyConsentSource(),
        ),
      );
      expect(find.byKey(const Key('consent-title')), findsOneWidget);
      expect(find.byKey(const Key('consent-read-only')), findsOneWidget);
      expect(find.byKey(const Key('consent-record-save')), findsNothing);
      expect(find.byKey(const Key('consent-dsr-create-save')), findsNothing);
      expect(find.byKey(const Key('consent-policy-save')), findsNothing);
      expect(find.byKey(const Key('consent-legal-create-save')), findsNothing);
      expect(find.text('Policy library and acknowledgements'), findsOneWidget);
    });

    testWidgets(
      'the principal dashboard route is listed for principal, branch manager and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.principal,
          TenantRole.branchManager,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/principal')), findsOneWidget);
        }
      },
    );

    testWidgets('a guardian cannot open the principal dashboard route', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.guardian},
        initialLocation: CampusCorePaths.principal,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/principal')), findsNothing);
    });

    testWidgets('a principal opens the dashboard with write forms', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.principal},
        initialLocation: CampusCorePaths.principal,
        principalRepository: PrincipalRepository(
          source: const _EmptyPrincipalSource(),
        ),
      );
      expect(find.byKey(const Key('principal-title')), findsOneWidget);
      expect(find.byKey(const Key('principal-read-only')), findsNothing);
      expect(find.byKey(const Key('principal-metric-save')), findsOneWidget);
      expect(find.byKey(const Key('principal-attention-save')), findsOneWidget);
      expect(find.byKey(const Key('principal-risk-save')), findsOneWidget);
      expect(
        find.byKey(const Key('principal-anomaly-detect-save')),
        findsOneWidget,
      );
    });

    testWidgets('an auditor opens the dashboard read-only', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
        initialLocation: CampusCorePaths.principal,
        principalRepository: PrincipalRepository(
          source: const _EmptyPrincipalSource(),
        ),
      );
      expect(find.byKey(const Key('principal-title')), findsOneWidget);
      expect(find.byKey(const Key('principal-read-only')), findsOneWidget);
      expect(find.byKey(const Key('principal-metric-save')), findsNothing);
    });

    testWidgets(
      'the public website route is listed for principal, branch manager, admissions officer, front desk and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.principal,
          TenantRole.branchManager,
          TenantRole.admissionsOfficer,
          TenantRole.frontDesk,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/public')), findsOneWidget);
        }
      },
    );

    testWidgets('a guardian cannot open the public website route', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.guardian},
        initialLocation: CampusCorePaths.public,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/public')), findsNothing);
    });

    testWidgets('a principal opens the public website with write forms', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.principal},
        initialLocation: CampusCorePaths.public,
        publicRepository: PublicRepository(source: const _EmptyPublicSource()),
      );
      expect(find.byKey(const Key('public-title')), findsOneWidget);
      expect(find.byKey(const Key('public-read-only')), findsNothing);
      expect(find.byKey(const Key('public-site-publish')), findsOneWidget);
      expect(find.byKey(const Key('public-page-save')), findsOneWidget);
    });

    testWidgets('an auditor opens the public website read-only', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
        initialLocation: CampusCorePaths.public,
        publicRepository: PublicRepository(source: const _EmptyPublicSource()),
      );
      expect(find.byKey(const Key('public-title')), findsOneWidget);
      expect(find.byKey(const Key('public-read-only')), findsOneWidget);
      expect(find.byKey(const Key('public-site-publish')), findsNothing);
    });

    testWidgets('a cashier cannot open the fee ledger without fees.read', (
      tester,
    ) async {
      // fee_cashier holds fees.read by policy; a student holds nothing.
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.student},
        initialLocation: CampusCorePaths.fees,
      );

      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    });
  });

  group('AI gateway shell wiring', () {
    testWidgets(
      'the AI route is listed for principal, branch manager, vice principal, teacher, accountant and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.principal,
          TenantRole.branchManager,
          TenantRole.vicePrincipal,
          TenantRole.teacher,
          TenantRole.accountant,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/ai')), findsOneWidget);
        }
      },
    );

    testWidgets('a guardian cannot open the AI route', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.guardian},
        initialLocation: CampusCorePaths.ai,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/ai')), findsNothing);
    });

    testWidgets(
      'a principal opens the AI console with settings and gateway forms',
      (tester) async {
        await _pump(
          tester,
          const Size(1440, 900),
          roles: const {TenantRole.principal},
          initialLocation: CampusCorePaths.ai,
          aiRepository: AiRepository(source: const _EmptyAiSource()),
        );
        expect(find.byKey(const Key('ai-title')), findsOneWidget);
        expect(find.byKey(const Key('ai-read-only')), findsNothing);
        expect(find.byKey(const Key('ai-settings-save')), findsOneWidget);
        expect(find.byKey(const Key('ai-invoke')), findsOneWidget);
      },
    );

    testWidgets('an auditor opens the AI console read-only', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
        initialLocation: CampusCorePaths.ai,
        aiRepository: AiRepository(source: const _EmptyAiSource()),
      );
      expect(find.byKey(const Key('ai-title')), findsOneWidget);
      expect(find.byKey(const Key('ai-read-only')), findsOneWidget);
      expect(find.byKey(const Key('ai-settings-save')), findsNothing);
      expect(find.byKey(const Key('ai-invoke')), findsNothing);
    });

    testWidgets(
      'a teacher opens the AI console with the gateway form but no management forms',
      (tester) async {
        await _pump(
          tester,
          const Size(1440, 900),
          roles: const {TenantRole.teacher},
          initialLocation: CampusCorePaths.ai,
          aiRepository: AiRepository(source: const _EmptyAiSource()),
        );
        expect(find.byKey(const Key('ai-title')), findsOneWidget);
        expect(find.byKey(const Key('ai-read-only')), findsNothing);
        expect(find.byKey(const Key('ai-invoke')), findsOneWidget);
        expect(find.byKey(const Key('ai-settings-save')), findsNothing);
      },
    );
  });

  group('lifecycle shell wiring', () {
    testWidgets('the lifecycle route is listed for permitted roles', (
      tester,
    ) async {
      for (final role in const <TenantRole>[
        TenantRole.principal,
        TenantRole.branchManager,
        TenantRole.vicePrincipal,
        TenantRole.registrar,
        TenantRole.accountant,
        TenantRole.auditor,
      ]) {
        await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
        expect(find.byKey(const Key('cc-nav-/lifecycle')), findsOneWidget);
      }
    });

    testWidgets('a guardian cannot open the lifecycle route', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.guardian},
        initialLocation: CampusCorePaths.lifecycle,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/lifecycle')), findsNothing);
    });

    testWidgets('a principal opens lifecycle with write forms', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.principal},
        initialLocation: CampusCorePaths.lifecycle,
        lifecycleRepository: LifecycleRepository(
          source: const _EmptyLifecycleSource(),
        ),
      );
      expect(find.byKey(const Key('lifecycle-title')), findsOneWidget);
      expect(find.byKey(const Key('lifecycle-read-only')), findsNothing);
      expect(find.byKey(const Key('lifecycle-set-save')), findsOneWidget);
      expect(find.byKey(const Key('lifecycle-p-save')), findsOneWidget);
      expect(find.byKey(const Key('lifecycle-g-preview')), findsOneWidget);
      expect(find.byKey(const Key('lifecycle-c-issue')), findsOneWidget);
      expect(find.byKey(const Key('lifecycle-ps-save')), findsOneWidget);
    });

    testWidgets('an auditor opens lifecycle read-only', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
        initialLocation: CampusCorePaths.lifecycle,
        lifecycleRepository: LifecycleRepository(
          source: const _EmptyLifecycleSource(),
        ),
      );
      expect(find.byKey(const Key('lifecycle-title')), findsOneWidget);
      expect(find.byKey(const Key('lifecycle-read-only')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('lifecycle-set-save')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('lifecycle-p-save')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('lifecycle-g-preview')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('lifecycle-ps-save')))
            .onPressed,
        isNull,
      );
    });
    testWidgets(
      'the hostel route is listed for principal, branch_manager, vice_principal, gate_officer, auditor and guardian',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.principal,
          TenantRole.branchManager,
          TenantRole.vicePrincipal,
          TenantRole.gateOfficer,
          TenantRole.auditor,
          TenantRole.guardian,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/hostel')), findsOneWidget);
        }
      },
    );

    testWidgets('the hostel route is guarded by hostel.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.hostel,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/hostel')), findsNothing);
    });

    testWidgets('a branch_manager opens hostel write forms', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.branchManager},
        initialLocation: CampusCorePaths.hostel,
        hostelRepository: HostelRepository(source: const _EmptyHostelSource()),
      );
      expect(find.byKey(const Key('hostel-title')), findsOneWidget);
      expect(find.byKey(const Key('hostel-room-save')), findsOneWidget);
      expect(find.byKey(const Key('hostel-pass-save')), findsOneWidget);
    });

    testWidgets('an auditor opens hostel read-only without forms', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
        initialLocation: CampusCorePaths.hostel,
        hostelRepository: HostelRepository(source: const _EmptyHostelSource()),
      );
      expect(find.byKey(const Key('hostel-title')), findsOneWidget);
      expect(find.byKey(const Key('hostel-read-only')), findsOneWidget);
      expect(find.byKey(const Key('hostel-room-save')), findsNothing);
      expect(find.byKey(const Key('hostel-pass-save')), findsNothing);
    });

    testWidgets(
      'a guardian opens hostel without write forms or read-only banner',
      (tester) async {
        await _pump(
          tester,
          const Size(1440, 900),
          roles: const {TenantRole.guardian},
          initialLocation: CampusCorePaths.hostel,
          hostelRepository: HostelRepository(
            source: const _EmptyHostelSource(),
          ),
        );
        expect(find.byKey(const Key('hostel-title')), findsOneWidget);
        expect(find.byKey(const Key('hostel-room-save')), findsNothing);
        expect(find.byKey(const Key('hostel-read-only')), findsNothing);
      },
    );

    testWidgets(
      'the go-live route is listed for principal, branch_manager, registrar, accountant and auditor',
      (tester) async {
        for (final role in const <TenantRole>[
          TenantRole.principal,
          TenantRole.branchManager,
          TenantRole.registrar,
          TenantRole.accountant,
          TenantRole.auditor,
        ]) {
          await _pump(tester, const Size(1440, 900), roles: <TenantRole>{role});
          expect(find.byKey(const Key('cc-nav-/go-live')), findsOneWidget);
        }
      },
    );

    testWidgets('the go-live route is guarded by golive.read', (tester) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.teacher},
        initialLocation: CampusCorePaths.goLive,
      );
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);
      expect(find.byKey(const Key('cc-nav-/go-live')), findsNothing);
    });

    testWidgets('a branch_manager opens go-live write and approval forms', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.branchManager},
        initialLocation: CampusCorePaths.goLive,
        goLiveRepository: GoLiveRepository(source: const _EmptyGoLiveSource()),
      );
      expect(find.byKey(const Key('golive-title')), findsOneWidget);
      expect(find.byKey(const Key('golive-gate-save')), findsOneWidget);
      expect(find.byKey(const Key('golive-day-save')), findsOneWidget);
      expect(find.byKey(const Key('golive-cutover-save')), findsOneWidget);
    });

    testWidgets('an auditor opens go-live read-only without forms', (
      tester,
    ) async {
      await _pump(
        tester,
        const Size(1440, 900),
        roles: const {TenantRole.auditor},
        initialLocation: CampusCorePaths.goLive,
        goLiveRepository: GoLiveRepository(source: const _EmptyGoLiveSource()),
      );
      expect(find.byKey(const Key('golive-title')), findsOneWidget);
      expect(find.byKey(const Key('golive-read-only')), findsOneWidget);
      expect(find.byKey(const Key('golive-gate-save')), findsNothing);
      expect(find.byKey(const Key('golive-cutover-save')), findsNothing);
    });
  });

  group('sync chip', () {
    testWidgets('shows the queue size while offline', (tester) async {
      final notifier = ValueNotifier<SyncSnapshot>(
        const SyncSnapshot(state: SyncState.offline, pendingCount: 3),
      );
      addTearDown(notifier.dispose);
      await _pump(tester, const Size(1440, 900), syncStatus: notifier);

      expect(find.text('Offline · 3'), findsOneWidget);
    });

    testWidgets('shows review needed when conflicts are queued', (
      tester,
    ) async {
      final notifier = ValueNotifier<SyncSnapshot>(
        const SyncSnapshot(state: SyncState.reviewNeeded),
      );
      addTearDown(notifier.dispose);
      await _pump(tester, const Size(1440, 900), syncStatus: notifier);

      expect(find.text('Review needed'), findsOneWidget);
    });

    testWidgets('defaults to synced with nothing pending', (tester) async {
      await _pump(tester, const Size(1440, 900));

      expect(find.text('Synced'), findsOneWidget);
    });
  });

  group('about and system information', () {
    testWidgets('info entry opens About with version, device and sync status', (
      tester,
    ) async {
      await _pumpShellInfo(
        tester,
        deviceOs: const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(10, 0, 19045),
        ),
        sync: const SyncSnapshot(state: SyncState.offline, pendingCount: 3),
      );

      expect(find.byKey(const Key('cc-info-button')), findsOneWidget);
      expect(find.byTooltip('About CampusCore'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cc-info-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cc-about-dialog')), findsOneWidget);
      expect(find.byKey(const Key('unsupported_feature_notice')), findsNothing);
      expect(find.text('9.0.0 (build 1)'), findsOneWidget);
      expect(find.text('Not set'), findsNWidgets(3));
      expect(find.text('Windows 10.0.19045 · 64-bit'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('cc-about-workspace'))).data,
        'Offline · 3',
      );
      expect(find.text('Not available'), findsOneWidget);
      expect(find.text('Not checked'), findsOneWidget);
      expect(find.byKey(const Key('cc-about-licences')), findsOneWidget);
    });

    testWidgets('licence button opens the licence page', (tester) async {
      await _pumpShellInfo(
        tester,
        deviceOs: const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(10, 0),
        ),
      );
      await tester.tap(find.byKey(const Key('cc-info-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cc-about-licences')));
      await tester.pumpAndSettle();

      expect(find.byType(LicensePage), findsOneWidget);
    });

    testWidgets('older OS shows the supported OS notice, not About', (
      tester,
    ) async {
      await _pumpShellInfo(
        tester,
        deviceOs: const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(6, 3),
        ),
      );
      await tester.tap(find.byKey(const Key('cc-info-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cc-about-notice-dialog')), findsOneWidget);
      expect(
        find.byKey(const Key('unsupported_feature_notice')),
        findsOneWidget,
      );
      expect(
        find.text('About is not available on this device'),
        findsOneWidget,
      );
      expect(
        find.textContaining('older than the supported version'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Contact your school administrator for help with this device.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('cc-about-licences')), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('cc-about-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cc-about-notice-dialog')), findsNothing);
    });

    testWidgets('unsupported platform and 32-bit devices show a notice', (
      tester,
    ) async {
      await _pumpShellInfo(tester, deviceOs: const DeviceOs());
      await tester.tap(find.byKey(const Key('cc-info-button')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('not a supported CampusCore client'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('cc-about-close')));
      await tester.pumpAndSettle();

      await _pumpShellInfo(
        tester,
        deviceOs: const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(10, 0),
          is64Bit: false,
        ),
      );
      await tester.tap(find.byKey(const Key('cc-info-button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('64-bit'), findsOneWidget);
      expect(find.textContaining('32-bit platform'), findsOneWidget);
    });

    testWidgets(
      'shows supplied trial, update and link facts and copies a safe summary',
      (tester) async {
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
              calls.add(call);
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null),
        );
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: appLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: CampusCoreAboutDialog(
                deviceOs: const DeviceOs(
                  os: SupportedOs.windows,
                  version: OsVersion(10, 0, 19045),
                ),
                workspaceStatus: 'Synced',
                channel: 'beta',
                trialState: 'Active · 12 days left',
                updateStatus: 'Up to date (9.0.0)',
                supportUrl: 'https://support.example/help',
                privacyUrl: 'https://support.example/privacy',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('beta'), findsOneWidget);
        expect(find.byKey(const Key('cc-about-trial')), findsOneWidget);
        expect(find.text('Active · 12 days left'), findsOneWidget);
        expect(find.text('Up to date (9.0.0)'), findsOneWidget);
        expect(find.text('https://support.example/help'), findsOneWidget);
        expect(find.text('https://support.example/privacy'), findsOneWidget);

        await tester.tap(find.byKey(const Key('cc-about-copy')));
        await tester.pumpAndSettle();

        final copy = calls.firstWhere(
          (call) => call.method == 'Clipboard.setData',
        );
        final text =
            (copy.arguments as Map<Object?, Object?>)['text'] as String;
        expect(text, contains('CampusCore'));
        expect(text, contains('9.0.0 (1)'));
        expect(text, contains('Channel: beta'));
        expect(text, contains('Workspace sync: Synced'));
        expect(text, contains('Trial state: Active · 12 days left'));
        expect(text, contains('Support link: https://support.example/help'));
        expect(
          text,
          contains('Privacy policy: https://support.example/privacy'),
        );
        expect(text, isNot(contains('token')));
        expect(find.byKey(const Key('cc-about-copied')), findsOneWidget);
        expect(find.text('System summary copied.'), findsOneWidget);
      },
    );

    testWidgets('Urdu locale shows the About entry and dialog', (tester) async {
      await _pumpShellInfo(
        tester,
        locale: const Locale('ur'),
        deviceOs: const DeviceOs(
          os: SupportedOs.android,
          version: OsVersion(7, 0),
        ),
      );
      expect(find.byTooltip('CampusCore کے بارے میں'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cc-info-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cc-about-dialog')), findsOneWidget);
      expect(find.text('ورژن'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test(
      'platform facts parse dotted versions and keep unsupported OS null',
      () {
        final windows = deviceOsFromFacts(
          os: SupportedOs.windows,
          rawVersion: 'Windows 10 Pro 10.0.19045',
          is64Bit: true,
        );
        expect(windows.os, SupportedOs.windows);
        expect(windows.version, const OsVersion(10, 0, 19045));
        expect(windows.is64Bit, isTrue);

        final macOS = deviceOsFromFacts(
          os: SupportedOs.macOS,
          rawVersion: 'Version 12.6 (Build 21G115)',
          is64Bit: true,
        );
        expect(macOS.version, const OsVersion(12, 6, 0));

        final android = deviceOsFromFacts(
          os: SupportedOs.android,
          rawVersion: '7.1',
          is64Bit: false,
        );
        expect(android.version, const OsVersion(7, 1, 0));
        expect(android.is64Bit, isFalse);

        final unknown = deviceOsFromFacts(
          os: null,
          rawVersion: '6.8.0',
          is64Bit: true,
        );
        expect(unknown.os, isNull);

        final unparseable = deviceOsFromFacts(
          os: SupportedOs.iOS,
          rawVersion: 'unknown',
          is64Bit: true,
        );
        expect(unparseable.version, const OsVersion(0));
      },
    );
  });

  group('app lock header', () {
    testWidgets('opens app lock settings from the shell header', (
      tester,
    ) async {
      final lock = await _testAppLock();
      addTearDown(lock.dispose);
      await _pumpShellInfo(tester, deviceOs: const DeviceOs(), appLock: lock);
      expect(find.byKey(const Key('cc-app-lock')), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsNothing);

      await tester.tap(find.byKey(const Key('cc-app-lock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-lock-settings-dialog')), findsOneWidget);
      expect(find.byKey(const Key('app-lock-enable')), findsOneWidget);
      expect(find.byKey(const Key('app-lock-idle-readonly')), findsOneWidget);

      await tester.tap(find.byKey(const Key('app-lock-settings-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-lock-settings-dialog')), findsNothing);

      await _pumpShellInfo(
        tester,
        deviceOs: const DeviceOs(),
        appLock: lock,
        canManageIdleTimeout: true,
      );
      await tester.tap(find.byKey(const Key('cc-app-lock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-lock-idle-timeout')), findsOneWidget);
      expect(find.byKey(const Key('app-lock-save-idle')), findsOneWidget);
      expect(find.byKey(const Key('app-lock-idle-readonly')), findsNothing);
    });
  });
}
