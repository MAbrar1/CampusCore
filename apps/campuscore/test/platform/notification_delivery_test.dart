import 'package:campuscore_app/platform/notification_delivery.dart';
import 'package:campuscore_app/platform/notification_preferences.dart';
import 'package:campuscore_app/platform/secure_token_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('AP-10 notification delivery', () {
    late NotificationPreferenceController prefs;
    late DateTime now;

    setUp(() async {
      prefs = NotificationPreferenceController(
        store: MemorySecureKeyValueStore(),
      );
      await prefs.load();
      now = DateTime(2026, 12, 31, 23, 0);
    });

    tearDown(() => prefs.dispose());

    NotificationDeliveryService service() =>
        NotificationDeliveryService(preferences: prefs, clock: () => now);

    test('category switches block standard alerts', () async {
      final delivery = service();
      await prefs.setCategory(NotificationCategory.fees, false);

      final decision = await delivery.deliver(
        category: NotificationCategory.fees,
        title: 'Fee reminder',
        body: 'A fee is due.',
      );
      expect(decision, AlertDeliveryDecision.blockedByCategory);
      expect(delivery.delivered, isEmpty);
      expect(delivery.latest, isNull);
    });

    test(
      'quiet hours block standard alerts but not school-critical alerts',
      () async {
        final delivery = service();
        await prefs.setQuietHoursEnabled(true);
        await prefs.setQuietHours(startMinutes: 22 * 60, endMinutes: 6 * 60);

        final blocked = await delivery.deliver(
          category: NotificationCategory.attendance,
          title: 'Missing scan',
          body: 'One missing scan.',
        );
        expect(blocked, AlertDeliveryDecision.blockedByQuietHours);

        final critical = await delivery.deliver(
          category: NotificationCategory.schoolCritical,
          title: 'School closed',
          body: 'School is closed tomorrow.',
        );
        expect(critical, AlertDeliveryDecision.delivered);
        expect(delivery.latest?.category, NotificationCategory.schoolCritical);
        expect(delivery.delivered, hasLength(1));
      },
    );

    test(
      'school-critical alerts pass when the switch cannot turn them off',
      () async {
        final delivery = service();
        await prefs.setCategory(NotificationCategory.schoolCritical, false);
        await prefs.setQuietHoursEnabled(true);
        await prefs.setQuietHours(startMinutes: 22 * 60, endMinutes: 6 * 60);
        expect(
          prefs.preferences.isEnabled(NotificationCategory.schoolCritical),
          isTrue,
        );

        final decision = await delivery.deliver(
          category: NotificationCategory.schoolCritical,
          title: 'Closure',
          body: 'Emergency closure.',
        );
        expect(decision, AlertDeliveryDecision.delivered);
        expect(delivery.delivered.single.title, 'Closure');
      },
    );

    test('standard alerts are delivered outside quiet hours', () async {
      final delivery = service();
      await prefs.setQuietHoursEnabled(true);
      now = DateTime(2026, 12, 31, 12, 0);

      final decision = await delivery.deliver(
        category: NotificationCategory.announcements,
        title: 'Notice',
        body: 'School trip forms are due.',
      );
      expect(decision, AlertDeliveryDecision.delivered);
      expect(
        delivery.delivered.single.category,
        NotificationCategory.announcements,
      );
    });

    testWidgets(
      'host shows a snackbar only for alerts that pass the preferences',
      (tester) async {
        final delivery = service();
        await prefs.setCategory(NotificationCategory.fees, false);
        await prefs.setQuietHoursEnabled(true);
        await prefs.setQuietHours(startMinutes: 22 * 60, endMinutes: 6 * 60);

        await tester.pumpWidget(
          MaterialApp(
            home: NotificationDeliveryScope(
              service: delivery,
              child: NotificationDeliveryHost(
                service: delivery,
                child: const Scaffold(body: Text('Home')),
              ),
            ),
          ),
        );
        await delivery.deliver(
          category: NotificationCategory.fees,
          title: 'Fee reminder',
          body: 'Blocked by the category switch.',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('app-alert-fees')), findsNothing);

        await delivery.deliver(
          category: NotificationCategory.schoolCritical,
          title: 'School closed',
          body: 'Closure alert.',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('app-alert-school_critical')),
          findsOneWidget,
        );
        expect(find.textContaining('School closed'), findsOneWidget);
      },
    );
  });
}
