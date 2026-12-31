import 'package:campuscore_app/platform/notification_preference_screen.dart';
import 'package:campuscore_app/platform/notification_preferences.dart';
import 'package:campuscore_app/platform/permission_rationale.dart';
import 'package:campuscore_app/platform/secure_token_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('AP-10 notification preferences model', () {
    test('all categories are on by default and school-critical is marked', () {
      const prefs = NotificationPreferences.defaults;
      expect(prefs.isEnabled(NotificationCategory.schoolCritical), isTrue);
      expect(NotificationCategory.schoolCritical.isSchoolCritical, isTrue);
      expect(NotificationCategory.fees.isSchoolCritical, isFalse);
      for (final category in NotificationCategory.values) {
        expect(prefs.isEnabled(category), isTrue);
      }
    });

    test('per-category switch turns only that category off', () {
      final prefs = NotificationPreferences.defaults
          .withCategory(NotificationCategory.fees, false);
      expect(
        prefs.allows(NotificationCategory.fees, DateTime(2026, 12, 31, 12)),
        isFalse,
      );
      expect(
        prefs.allows(
          NotificationCategory.attendance,
          DateTime(2026, 12, 31, 12),
        ),
        isTrue,
      );
      // The critical category cannot be switched off.
      final forced = prefs.withCategory(
        NotificationCategory.schoolCritical,
        false,
      );
      expect(forced.isEnabled(NotificationCategory.schoolCritical), isTrue);
    });

    test('quiet hours pause standard alerts and allow school-critical alerts', () {
      final prefs = NotificationPreferences.defaults.copyWith(
        quietHoursEnabled: true,
        quietStartMinutes: 22 * 60,
        quietEndMinutes: 6 * 60,
      );
      expect(prefs.allows(NotificationCategory.fees, DateTime(2026, 12, 31, 23)), isFalse);
      expect(prefs.allows(NotificationCategory.fees, DateTime(2026, 12, 31, 5, 59)), isFalse);
      expect(prefs.allows(NotificationCategory.fees, DateTime(2026, 12, 31, 6)), isTrue);
      expect(prefs.allows(NotificationCategory.fees, DateTime(2026, 12, 31, 12)), isTrue);
      expect(
        prefs.allows(
          NotificationCategory.schoolCritical,
          DateTime(2026, 12, 31, 23),
        ),
        isTrue,
        reason: 'school-critical alerts ignore quiet hours',
      );
    });

    test('quiet hours that stay inside one day work and equal times mean no window', () {
      final daytime = NotificationPreferences.defaults.copyWith(
        quietHoursEnabled: true,
        quietStartMinutes: 12 * 60,
        quietEndMinutes: 14 * 60,
      );
      expect(daytime.isQuietAt(DateTime(2026, 12, 31, 13)), isTrue);
      expect(daytime.isQuietAt(DateTime(2026, 12, 31, 14)), isFalse);
      expect(daytime.isQuietAt(DateTime(2026, 12, 31, 11)), isFalse);

      final same = NotificationPreferences.defaults.copyWith(
        quietHoursEnabled: true,
        quietStartMinutes: 600,
        quietEndMinutes: 600,
      );
      expect(same.isQuietAt(DateTime(2026, 12, 31, 10)), isFalse);
    });

    test('format and parse quiet times', () {
      expect(formatQuietTime(22 * 60 + 30), '22:30');
      expect(parseQuietTime('06:05'), 365);
      expect(parseQuietTime('25:00'), isNull);
      expect(parseQuietTime('bad'), isNull);
    });
  });

  group('AP-10 notification preference controller', () {
    test('saves and reloads categories and quiet hours', () async {
      final store = MemorySecureKeyValueStore();
      final controller = NotificationPreferenceController(store: store);
      await controller.load();
      await controller.setCategory(NotificationCategory.fees, false);
      await controller.setQuietHoursEnabled(true);
      await controller.setQuietHours(startMinutes: 21 * 60, endMinutes: 7 * 60);

      final reloaded = NotificationPreferenceController(store: store);
      await reloaded.load();
      expect(reloaded.preferences.isEnabled(NotificationCategory.fees), isFalse);
      expect(reloaded.preferences.isEnabled(NotificationCategory.attendance), isTrue);
      expect(reloaded.preferences.quietHoursEnabled, isTrue);
      expect(reloaded.preferences.quietStartMinutes, 21 * 60);
      expect(reloaded.preferences.quietEndMinutes, 7 * 60);
    });

    test('refuses equal quiet start and end with a clear error', () async {
      final controller = NotificationPreferenceController(
        store: MemorySecureKeyValueStore(),
      );
      await controller.load();
      await controller.setQuietHours(startMinutes: 600, endMinutes: 600);
      expect(controller.error, contains('different times'));
      expect(controller.preferences.quietStartMinutes, 22 * 60);
    });
  });

  group('AP-10 permission rationale', () {
    test('shows a plain reason before the OS prompt and asks only when needed', () async {
      final gateway = MemoryPermissionGateway();
      final controller = PermissionRationaleController(gateway: gateway);
      PermissionKind? askedFor;
      var rationaleShown = 0;

      final granted = await controller.requestWhenNeeded(
        PermissionKind.camera,
        showRationale: (rationale) async {
          rationaleShown++;
          askedFor = rationale.kind;
          expect(rationale.reason, isNotEmpty);
          return true;
        },
      );
      expect(granted, isTrue);
      expect(rationaleShown, 1);
      expect(askedFor, PermissionKind.camera);
      expect(gateway.requested, <PermissionKind>[PermissionKind.camera]);

      // Already granted: no reason and no second OS prompt.
      final again = await controller.requestWhenNeeded(
        PermissionKind.camera,
        showRationale: (rationale) async {
          rationaleShown++;
          return true;
        },
      );
      expect(again, isTrue);
      expect(rationaleShown, 1);
      expect(gateway.requested.length, 1);
    });

    test('denied permission returns false and a graceful fallback message', () async {
      final gateway = MemoryPermissionGateway();
      gateway.requestResults[PermissionKind.location] = PermissionStatus.denied;
      final controller = PermissionRationaleController(gateway: gateway);
      final ok = await controller.requestWhenNeeded(
        PermissionKind.location,
        showRationale: (_) async => true,
      );
      expect(ok, isFalse);
      expect(controller.statusOf(PermissionKind.location), PermissionStatus.denied);
      expect(controller.fallbackMessage(PermissionKind.location), contains('manually'));
    });

    test('declining the rationale never calls the OS prompt', () async {
      final gateway = MemoryPermissionGateway();
      final controller = PermissionRationaleController(gateway: gateway);
      final ok = await controller.requestWhenNeeded(
        PermissionKind.contacts,
        showRationale: (_) async => false,
      );
      expect(ok, isFalse);
      expect(gateway.requested, isEmpty);
      expect(controller.fallbackMessage(PermissionKind.contacts), contains('type'));
    });
  });

  group('AP-10 preference centre widget', () {
    testWidgets('switches categories, edits quiet hours and saves', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = MemorySecureKeyValueStore();
      final controller = NotificationPreferenceController(store: store);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationPreferenceCentreScreen(controller: controller),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('School-critical alerts'), findsOneWidget);
      expect(find.textContaining('always on'), findsOneWidget);
      expect(
        find.byKey(const Key('notif-toggle-school_critical')),
        findsOneWidget,
      );
      // The critical switch is disabled and stays on.
      final critical = tester.widget<SwitchListTile>(
        find.byKey(const Key('notif-toggle-school_critical')),
      );
      expect(critical.onChanged, isNull);
      expect(critical.value, isTrue);

      await tester.tap(find.byKey(const Key('notif-toggle-fees')));
      await tester.pumpAndSettle();
      expect(controller.preferences.isEnabled(NotificationCategory.fees), isFalse);

      await tester.tap(find.byKey(const Key('notif-quiet-enabled')));
      await tester.pumpAndSettle();
      expect(controller.preferences.quietHoursEnabled, isTrue);

      await tester.enterText(find.byKey(const Key('notif-quiet-start')), '21:30');
      await tester.enterText(find.byKey(const Key('notif-quiet-end')), '06:30');
      await tester.tap(find.byKey(const Key('notif-save')));
      await tester.pumpAndSettle();
      expect(controller.preferences.quietStartMinutes, 21 * 60 + 30);
      expect(controller.preferences.quietEndMinutes, 6 * 60 + 30);
      expect(find.byKey(const Key('notif-notice')), findsOneWidget);
      expect(store.values[NotificationPreferenceController.storageKey], isNotNull);
    });

    testWidgets('shows the notification rationale and handles denial gracefully', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = NotificationPreferenceController(
        store: MemorySecureKeyValueStore(),
      );
      await controller.load();
      final gateway = MemoryPermissionGateway();
      gateway.requestResults[PermissionKind.notifications] =
          PermissionStatus.denied;
      final permissions = PermissionRationaleController(gateway: gateway);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: NotificationPreferenceCentreScreen(
              controller: controller,
              permissionController: permissions,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('notif-permission-request')));
      await tester.tap(find.byKey(const Key('notif-permission-request')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notif-permission-rationale')), findsOneWidget);
      await tester.tap(find.byKey(const Key('notif-rationale-continue')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('notif-notice')), findsOneWidget);
      final notice = tester.widget<Text>(find.byKey(const Key('notif-notice')));
      expect(notice.data, contains('in-app inbox'));
    });
  });
}
