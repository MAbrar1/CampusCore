import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/academics/academics_screen.dart';
import 'package:campuscore_app/features/fees/fee_counter_screen.dart';
import 'package:campuscore_app/features/public/public_screen.dart';
import 'package:campuscore_app/features/students/student_360_screen.dart';
import 'package:campuscore_app/platform/deep_link.dart';
import 'package:campuscore_app/platform/os_support.dart';
import 'package:campuscore_app/shell/routing.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const DeviceOs _supported = DeviceOs(
  os: SupportedOs.windows,
  version: OsVersion(10, 0),
);

Future<void> _pumpApp(
  WidgetTester tester, {
  required Set<TenantRole> roles,
  String? initialDeepLink,
  DeviceOs? deviceOs = _supported,
  Locale? localeOverride,
}) async {
  tester.view.physicalSize = const Size(1400, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    CampusCoreApp(
      roles: roles,
      initialLocation: '/home',
      initialDeepLink: initialDeepLink,
      deviceOs: deviceOs,
      localeOverride: localeOverride,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('reads a quoted CampusCore link from process arguments', () {
    expect(
      firstCampusCoreDeepLink(<String>[
        '--flag',
        ' "campuscore://students/stu-1" ',
      ]),
      'campuscore://students/stu-1',
    );
    expect(firstCampusCoreDeepLink(<String>['--flag']), isNull);
  });

  testWidgets('valid student link opens the guarded student screen', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      roles: const <TenantRole>{TenantRole.tenantAdmin},
      initialDeepLink: 'campuscore://students/stu-1',
    );
    expect(find.byType(Student360Screen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('receipt link carries the receipt key to the fee counter', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      roles: const <TenantRole>{TenantRole.tenantAdmin},
      initialDeepLink: 'campuscore://receipts/receipt-link-1',
    );
    expect(find.byType(FeeCounterScreen), findsOneWidget);
    expect(
      tester
          .widget<FeeCounterScreen>(find.byType(FeeCounterScreen))
          .initialReceiptKey,
      'receipt-link-1',
    );
  });

  testWidgets('report card link carries the verify token to academics', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      roles: const <TenantRole>{TenantRole.tenantAdmin},
      initialDeepLink: 'campuscore://academics/report-cards/verify/tok-link-1',
    );
    expect(find.byType(AcademicsScreen), findsOneWidget);
    expect(
      tester
          .widget<AcademicsScreen>(find.byType(AcademicsScreen))
          .initialVerificationToken,
      'tok-link-1',
    );
  });

  testWidgets('certificate link carries tenant, branch, serial and token', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      roles: const <TenantRole>{TenantRole.tenantAdmin},
      initialDeepLink:
          'campuscore://verify/certificate/t/b/CERT-1?token=tok-link-2',
    );
    expect(find.byType(PublicScreen), findsOneWidget);
    final publicScreen = tester.widget<PublicScreen>(find.byType(PublicScreen));
    expect(publicScreen.verifyTenant, 't');
    expect(publicScreen.verifyBranch, 'b');
    expect(publicScreen.verifySerial, 'CERT-1');
    expect(publicScreen.verifyToken, 'tok-link-2');
  });

  testWidgets('certificate link is denied without public.read', (tester) async {
    await _pumpApp(
      tester,
      roles: const <TenantRole>{},
      initialDeepLink:
          'campuscore://verify/certificate/t/b/CERT-1?token=tok-link-2',
    );
    expect(find.byType(CampusCoreDeniedScreen), findsOneWidget);
    expect(find.byType(PublicScreen), findsNothing);
  });

  testWidgets('link to a forbidden screen still shows the permission guard', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      roles: const <TenantRole>{},
      initialDeepLink: 'campuscore://students/stu-1',
    );
    expect(find.byType(CampusCoreDeniedScreen), findsOneWidget);
    expect(find.byType(Student360Screen), findsNothing);
  });

  testWidgets('unknown link shows a safe notice without echoing the link', (
    tester,
  ) async {
    await _pumpApp(
      tester,
      roles: const <TenantRole>{TenantRole.tenantAdmin},
      initialDeepLink: 'campuscore://unknown/secret-token',
    );
    expect(find.byKey(const Key('cc-deep-link-notice-dialog')), findsOneWidget);
    expect(
      find.text(
        'This link is not valid or has expired. Open the screen manually.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('secret-token'), findsNothing);

    await tester.tap(find.byKey(const Key('cc-deep-link-notice-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cc-deep-link-notice-dialog')), findsNothing);
  });

  testWidgets('limited OS shows the deep-link gate notice', (tester) async {
    await _pumpApp(
      tester,
      roles: const <TenantRole>{TenantRole.tenantAdmin},
      initialDeepLink: 'campuscore://students/stu-1',
      deviceOs: const DeviceOs(
        os: SupportedOs.windows,
        version: OsVersion(6, 3),
      ),
    );
    expect(find.byKey(const Key('cc-deep-link-notice-dialog')), findsOneWidget);
    expect(
      find.text(
        'This operating system version is too old. '
        'CampusCore links cannot open on this device. '
        'Open the screen manually.',
      ),
      findsOneWidget,
    );
    expect(find.byType(Student360Screen), findsNothing);
  });

  testWidgets('native runner channel delivers links to the same dispatcher', (
    tester,
  ) async {
    await _pumpApp(tester, roles: const <TenantRole>{TenantRole.tenantAdmin});
    final message = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('open', 'campuscore://unknown/secret-token'),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('app.campuscore/deep_links', message, (_) {});
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cc-deep-link-notice-dialog')), findsOneWidget);
    expect(find.textContaining('secret-token'), findsNothing);
  });
}
