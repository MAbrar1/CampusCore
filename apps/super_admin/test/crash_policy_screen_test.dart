import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_super_admin/features/crash_policy/crash_policy_repository.dart';
import 'package:campuscore_super_admin/features/crash_policy/crash_policy_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _tenant = '11111111-1111-1111-1111-111111111111';

class _FakeCrashPolicies implements CrashPolicyRepository {
  _FakeCrashPolicies({this.allowed = true, this.fetchError, this.saveError});

  bool allowed;
  Object? fetchError;
  Object? saveError;
  int fetches = 0;
  final List<bool> saved = <bool>[];

  @override
  Future<CrashPolicy> fetch(String tenantId) async {
    fetches++;
    final error = fetchError;
    if (error != null) throw error;
    return CrashPolicy(tenantId: tenantId, allowed: allowed);
  }

  @override
  Future<CrashPolicy> setAllowed(
    String tenantId, {
    required bool allowed,
  }) async {
    final error = saveError;
    if (error != null) throw error;
    saved.add(allowed);
    this.allowed = allowed;
    return CrashPolicy(tenantId: tenantId, allowed: allowed);
  }
}

Widget _app(
  CrashPolicyRepository repository, {
  bool canManage = true,
  bool embedded = false,
  Locale? locale,
}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: CrashPolicyScreen(
      repository: repository,
      tenantId: _tenant,
      canManage: canManage,
      embedded: embedded,
    ),
  );
}

void main() {
  testWidgets('shows the stored policy and saves a change', (tester) async {
    final repo = _FakeCrashPolicies(allowed: true);
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(
      find.text('Crash reporting is allowed for this school.'),
      findsOneWidget,
    );
    final save = find.byKey(const Key('crash-policy-save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    await tester.tap(find.byKey(const Key('crash-policy-switch')));
    await tester.pumpAndSettle();
    expect(
      find.text('Crash reporting is off for this school.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);

    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(repo.saved, [false]);
    expect(
      find.text('Crash reporting turned off for this school.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
  });

  testWidgets('read-only access can view but not change the policy', (
    tester,
  ) async {
    final repo = _FakeCrashPolicies(allowed: false);
    await tester.pumpWidget(_app(repo, canManage: false));
    await tester.pumpAndSettle();

    expect(
      find.text('Crash reporting is off for this school.'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('crash-policy-save')), findsNothing);
    expect(find.byKey(const Key('crash-policy-read-only')), findsOneWidget);
    expect(
      tester
          .widget<SwitchListTile>(find.byKey(const Key('crash-policy-switch')))
          .onChanged,
      isNull,
    );
    expect(repo.saved, isEmpty);
  });

  testWidgets('denied callers see the reason and can recheck', (tester) async {
    final repo = _FakeCrashPolicies(
      fetchError: const CrashPolicyAccessDeniedException(
        'Permission required.',
      ),
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('Access denied'), findsOneWidget);
    expect(find.text('Permission required.'), findsOneWidget);

    repo.fetchError = null;
    await tester.tap(find.text('Recheck access'));
    await tester.pumpAndSettle();
    expect(
      find.text('Crash reporting is allowed for this school.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'offline and server errors offer retry without showing stale state',
    (tester) async {
      final repo = _FakeCrashPolicies(
        fetchError: const CrashPolicyOfflineException(),
      );
      await tester.pumpWidget(_app(repo));
      await tester.pumpAndSettle();

      expect(find.text('Console API offline'), findsOneWidget);
      repo.fetchError = const CrashPolicyRequestException(
        'Policy store unavailable.',
        code: 'policy_unavailable',
      );
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(
        find.text('Unable to load the crash-reporting policy'),
        findsOneWidget,
      );
      expect(find.text('Policy store unavailable.'), findsOneWidget);

      repo.fetchError = null;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(
        find.text('Crash reporting is allowed for this school.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('Urdu view uses right-to-left layout and Urdu labels', (
    tester,
  ) async {
    final repo = _FakeCrashPolicies(allowed: true);
    await tester.pumpWidget(_app(repo, locale: const Locale('ur')));
    await tester.pumpAndSettle();

    expect(find.text('کریش رپورٹنگ پالیسی'), findsOneWidget);
    expect(find.text('Crash reporting policy'), findsNothing);
    expect(
      find.text('اس اسکول کے لیے کریش رپورٹنگ کی اجازت ہے۔'),
      findsOneWidget,
    );
    expect(
      Directionality.of(
        tester.element(find.byKey(const Key('crash-policy-card'))),
      ),
      TextDirection.rtl,
    );
    expect(
      tester.getSize(find.byKey(const Key('crash-policy-save'))).height,
      greaterThanOrEqualTo(44),
    );

    await tester.tap(find.byKey(const Key('crash-policy-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('crash-policy-save')));
    await tester.pumpAndSettle();
    expect(
      find.text('اس اسکول کے لیے کریش رپورٹنگ بند کر دی گئی۔'),
      findsOneWidget,
    );
  });

  testWidgets('a save failure keeps the chosen value and shows the error', (
    tester,
  ) async {
    final repo = _FakeCrashPolicies(
      allowed: true,
      saveError: const CrashPolicyRequestException('Write failed.'),
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('crash-policy-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('crash-policy-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('crash-policy-save-error')), findsOneWidget);
    expect(find.text('Write failed.'), findsOneWidget);
    expect(
      find.text('Crash reporting is off for this school.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('crash-policy-save')))
          .onPressed,
      isNotNull,
    );
  });
}
