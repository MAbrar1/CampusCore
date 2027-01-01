import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/platform/about_info.dart';
import 'package:campuscore_app/platform/about/about_models.dart';
import 'package:campuscore_app/platform/about/about_repository.dart';
import 'package:campuscore_app/platform/os_support.dart';
import 'package:campuscore_app/platform/notification_preferences.dart';
import 'package:campuscore_app/platform/permission_rationale.dart';
import 'package:campuscore_app/platform/secure_token_storage.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeTrialSource implements TrialStatusSource {
  _FakeTrialSource(this.trial);
  AboutTrialInfo? trial;
  bool fail = false;
  int calls = 0;

  @override
  Future<AboutTrialInfo> fetch() async {
    calls++;
    if (fail || trial == null) {
      throw const AboutSourceException('offline', 'Trial offline');
    }
    return trial!;
  }
}

class _FakeUpdateSource implements UpdateStatusSource {
  _FakeUpdateSource(this.info);
  AboutUpdateInfo info;
  bool fail = false;

  @override
  Future<AboutUpdateInfo> check(AppBuildInfo build) async {
    if (fail) throw StateError('offline');
    return info;
  }
}

class _FakeHealthSource implements WorkspaceHealthSource {
  _FakeHealthSource(this.info);
  AboutWorkspaceHealthInfo info;

  @override
  Future<AboutWorkspaceHealthInfo> probe() async => info;
}

AboutTrialInfo _trial() => AboutTrialInfo(
      state: AboutTrialState.active,
      mode: 'read_write',
      endsAt: DateTime.utc(2027, 1, 14),
      graceDays: 3,
      daysLeft: 12,
      version: 3,
    );

AboutInfoRepository _repository(
  _FakeTrialSource trial,
  _FakeUpdateSource update,
  _FakeHealthSource health, {
  AboutCache? cache,
}) {
  return AboutInfoRepository(
    trialSource: trial,
    updateSource: update,
    healthSource: health,
    cache: cache,
  );
}

void main() {
  test('external links only allow http and https', () async {
    await expectLater(
      launchExternalUri(Uri.parse('file:///etc/passwd')),
      throwsArgumentError,
    );
    await expectLater(
      launchExternalUri(Uri.parse('mailto:help@example.test')),
      throwsArgumentError,
    );
    await expectLater(
      launchExternalUri(Uri.parse('javascript:alert(1)')),
      throwsArgumentError,
    );
  });

  group('AP-04 About models and repository', () {
    test('loads real trial state, update status and workspace health', () async {
      final trial = _FakeTrialSource(_trial());
      final update = _FakeUpdateSource(
        const AboutUpdateInfo(
          status: AboutUpdateStatus.updateAvailable,
          currentVersion: '9.0.0',
          latestVersion: '9.1.0',
          channel: 'stable',
        ),
      );
      final health = _FakeHealthSource(
        const AboutWorkspaceHealthInfo(
          level: AboutWorkspaceHealth.healthy,
          databaseOk: true,
          pendingOutbox: 2,
        ),
      );
      final repo = _repository(trial, update, health);
      final info = await repo.load();
      expect(info.trial?.state, AboutTrialState.active);
      expect(info.trialLabel, contains('12 day'));
      expect(info.update.status, AboutUpdateStatus.updateAvailable);
      expect(info.update.label, contains('9.1.0'));
      expect(info.health.level, AboutWorkspaceHealth.healthy);
      expect(info.health.label, contains('2 item'));
      expect(info.summaryText, contains('CampusCore 9.0.0 (build 1)'));
      expect(info.summaryText, contains('Trial: Active'));
      expect(info.summaryText, contains('Update available'));
      expect(info.summaryText, contains('Workspace: Healthy'));
      expect(info.summaryText, isNot(contains('token')));
      expect(info.summaryText, isNot(contains('PIN')));
    });

    test('works offline using the last saved trial state', () async {
      final cache = MemoryAboutCache();
      final trial = _FakeTrialSource(_trial());
      final update = _FakeUpdateSource(
        const AboutUpdateInfo(
          status: AboutUpdateStatus.upToDate,
          currentVersion: '9.0.0',
        ),
      );
      final health = _FakeHealthSource(
        const AboutWorkspaceHealthInfo(
          level: AboutWorkspaceHealth.healthy,
          databaseOk: true,
        ),
      );
      await _repository(trial, update, health, cache: cache).load();

      // Next open: trial source offline, update offline, health still local.
      trial.fail = true;
      update.info = const AboutUpdateInfo(
        status: AboutUpdateStatus.offline,
        currentVersion: '9.0.0',
      );
      final offline = await _repository(trial, update, health, cache: cache).load();
      expect(offline.trial?.state, AboutTrialState.active);
      expect(offline.trial?.daysLeft, 12);
      expect(offline.update.status, AboutUpdateStatus.offline);
      expect(offline.health.level, AboutWorkspaceHealth.healthy);
    });

    test('degrades honestly when trial, update and health fail', () async {
      final trial = _FakeTrialSource(null);
      final update = _FakeUpdateSource(AboutUpdateInfo.unknownDefault)..fail = true;
      final health = _FakeHealthSource(
        AboutWorkspaceHealthInfo.unavailableDefault,
      );
      final info = await _repository(trial, update, health).load();
      expect(info.trial, isNull);
      expect(info.trialLabel, contains('offline'));
      expect(info.update.status, AboutUpdateStatus.offline);
      expect(info.health.level, AboutWorkspaceHealth.unavailable);
    });

    test('compares versions numerically', () {
      expect(compareVersions('9.10.0', '9.9.0'), greaterThan(0));
      expect(compareVersions('9.0.0', '9.0.0'), 0);
      expect(compareVersions('9.0.0', '9.1.0'), lessThan(0));
      expect(compareVersions('9.0.0-beta.1', '9.0.0'), lessThan(0));
      expect(compareVersions('9.0.0', '9.0.0-beta.1'), greaterThan(0));
    });
  });

  group('AP-04 About dialog', () {
    testWidgets('shows real state, copies a secret-free summary and opens links', (tester) async {
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final trial = _FakeTrialSource(_trial());
      final update = _FakeUpdateSource(
        const AboutUpdateInfo(
          status: AboutUpdateStatus.upToDate,
          currentVersion: '9.0.0',
          channel: 'stable',
        ),
      );
      final health = _FakeHealthSource(
        const AboutWorkspaceHealthInfo(
          level: AboutWorkspaceHealth.healthy,
          databaseOk: true,
          pendingOutbox: 0,
        ),
      );
      final launched = <Uri>[];
      String? copied;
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
              aboutRepository: _repository(trial, update, health),
              linkLauncher: (uri) async => launched.add(uri),
              clipboardWriter: (text) async => copied = text,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cc-about-dialog')), findsOneWidget);
      expect(find.text('9.0.0 (build 1)'), findsOneWidget);
      expect(find.text('Active · 12 day(s) left'), findsOneWidget);
      expect(find.textContaining('Up to date'), findsOneWidget);
      expect(find.textContaining('Healthy'), findsOneWidget);
      expect(find.byKey(const Key('cc-about-licences')), findsOneWidget);

      await tester.tap(find.byKey(const Key('cc-about-support-link')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cc-about-privacy-link')));
      await tester.pumpAndSettle();
      expect(launched, <Uri>[
        AboutInfo.defaultSupportUri,
        AboutInfo.defaultPrivacyUri,
      ]);

      await tester.tap(find.byKey(const Key('cc-about-copy')));
      await tester.pumpAndSettle();
      expect(copied, contains('Version: 9.0.0 (1)'));
      expect(copied, contains('Trial state: Active'));
      expect(copied, contains('Workspace health: Healthy'));
      expect(copied, isNot(contains('token')));
      expect(find.byKey(const Key('cc-about-copied')), findsOneWidget);
    });
  });

  group('AP-04 header wiring', () {
    testWidgets('the shell opens About and notification preferences', (tester) async {
      tester.view.physicalSize = const Size(1400, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final trial = _FakeTrialSource(_trial());
      final update = _FakeUpdateSource(
        const AboutUpdateInfo(
          status: AboutUpdateStatus.upToDate,
          currentVersion: '9.0.0',
        ),
      );
      final health = _FakeHealthSource(AboutWorkspaceHealthInfo.unavailableDefault);
      final prefs = NotificationPreferenceController(
        store: MemorySecureKeyValueStore(),
      );
      await prefs.load();
      const roles = <TenantRole>{TenantRole.tenantAdmin};
      await tester.pumpWidget(
        CampusCoreApp(
          roles: roles,
          initialLocation: '/home',
          aboutInfoRepository: _repository(trial, update, health),
          aboutLinkLauncher: (uri) async {},
          notificationPreferences: prefs,
          permissionRationale: PermissionRationaleController(
            gateway: MemoryPermissionGateway(),
          ),
          deviceOs: const DeviceOs(
            os: SupportedOs.windows,
            version: OsVersion(10, 0, 19045),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cc-info-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cc-about-dialog')), findsOneWidget);
      expect(find.text('Active · 12 day(s) left'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cc-about-close')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cc-notification-preferences')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notification-preferences-dialog')), findsOneWidget);
    });

    testWidgets('limited OS shows a notice for notification preferences', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = NotificationPreferenceController(
        store: MemorySecureKeyValueStore(),
      );
      addTearDown(prefs.dispose);
      await prefs.load();
      await tester.pumpWidget(
        CampusCoreApp(
          roles: const <TenantRole>{TenantRole.tenantAdmin},
          initialLocation: '/home',
          notificationPreferences: prefs,
          deviceOs: const DeviceOs(
            os: SupportedOs.windows,
            version: OsVersion(6, 3),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cc-notification-preferences')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cc-notification-notice-dialog')), findsOneWidget);
      expect(find.byKey(const Key('unsupported_feature_notice')), findsOneWidget);
      expect(find.byKey(const Key('notification-preferences-dialog')), findsNothing);
      expect(find.text('Keep reading alerts inside the app'), findsOneWidget);
    });

    testWidgets('limited OS gate notices use Urdu strings', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = NotificationPreferenceController(
        store: MemorySecureKeyValueStore(),
      );
      addTearDown(prefs.dispose);
      await prefs.load();
      await tester.pumpWidget(
        CampusCoreApp(
          roles: const <TenantRole>{TenantRole.tenantAdmin},
          initialLocation: '/home',
          localeOverride: const Locale('ur'),
          notificationPreferences: prefs,
          deviceOs: const DeviceOs(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cc-info-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cc-about-notice-dialog')), findsOneWidget);
      expect(find.text('اس ڈیوائس پر تعارف دستیاب نہیں'), findsOneWidget);
      expect(
        find.text(
          'یہ پلیٹ فارم CampusCore کے لیے سپورٹڈ نہیں ہے۔ Windows، Android، iOS یا macOS کی سپورٹڈ ڈیوائس استعمال کریں۔',
        ),
        findsOneWidget,
      );
      expect(
        find.text('اس ڈیوائس کے لیے اپنے اسکول کے ایڈمنسٹریٹر سے رابطہ کریں۔'),
        findsOneWidget,
      );
      expect(
        find.text('About is not available on this device'),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('cc-about-close')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cc-notification-preferences')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cc-notification-notice-dialog')), findsOneWidget);
      expect(
        find.text('اس ڈیوائس پر اطلاعات کی ترجیحات دستیاب نہیں'),
        findsOneWidget,
      );
      expect(find.text('ایپ کے اندر الرٹس دیکھتے رہیں'), findsOneWidget);
      expect(
        find.text('Keep reading alerts inside the app'),
        findsNothing,
      );
    });
  });
}
