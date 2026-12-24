import 'package:campuscore_app/features/fees/print/receipt_block_client.dart';
import 'package:campuscore_app/setup/device_enrolment.dart';
import 'package:campuscore_app/setup/tenant_identity_setup_screen.dart';
import 'package:campuscore_app/setup/tenant_identity_store.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_device_workspace.dart';

/// Opens the setup screen over the fake workspace. Nothing opens a socket.
Future<DeviceEnrolmentService> _pumpSetup(
  WidgetTester tester,
  FakeDeviceWorkspace sql,
  FakeBlockTransport transport, {
  Size size = const Size(900, 900),
  String? initialBlockError,
  Future<void> Function()? onEnrolled,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final service = DeviceEnrolmentService(
    store: DeviceEnrolmentStore(execute: sql.execute, select: sql.select),
    execute: sql.execute,
    select: sql.select,
    transport: transport,
  );
  await tester.pumpWidget(MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: CampusCoreTheme.light(),
    home: TenantIdentitySetupScreen(
      store: TenantIdentityStore(execute: sql.execute, select: sql.select),
      enrolment: service,
      initialBlockError: initialBlockError,
      onEnrolled: onEnrolled,
    ),
  ));
  await tester.pumpAndSettle();
  return service;
}

Future<void> _enrol(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('setup-enrolment-json')),
    enrolmentRecord(),
  );
  await tester.ensureVisible(find.byKey(const Key('setup-enrol')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('setup-enrol')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('pasting a device record enrols it and shows the branch and range',
      (tester) async {
    final sql = FakeDeviceWorkspace();
    var enrolled = 0;
    await _pumpSetup(
      tester,
      sql,
      FakeBlockTransport(),
      onEnrolled: () async => enrolled++,
    );

    expect(find.byKey(const Key('setup-enrolment-card')), findsOneWidget);
    expect(find.byKey(const Key('setup-device-card')), findsNothing);
    expect(find.byKey(const Key('setup-name')), findsNothing);

    await _enrol(tester);

    expect(enrolled, 1);
    expect(sql.device!['device_id'], enrolDeviceId);
    expect(find.byKey(const Key('setup-enrolment-card')), findsNothing);
    expect(find.byKey(const Key('setup-device-card')), findsOneWidget);
    expect(find.textContaining('branch $enrolBranchId'), findsOneWidget);
    expect(find.text('Receipt numbers 1–1000 are saved on this device.'), findsOneWidget);
    expect(find.byKey(const Key('setup-get-block')), findsNothing);
    // The school identity form is now the next step, with nothing invented.
    expect(find.byKey(const Key('setup-name')), findsOneWidget);
  });

  testWidgets('a refused block shows the server reason and a retry works',
      (tester) async {
    final sql = FakeDeviceWorkspace();
    final transport = FakeBlockTransport(
      error: const ReceiptBlockException(
        'device_not_active',
        'this device is not active in the tenant.',
      ),
    );
    await _pumpSetup(tester, sql, transport);

    await _enrol(tester);

    expect(find.byKey(const Key('setup-device-card')), findsOneWidget);
    expect(find.text('this device is not active in the tenant.'), findsOneWidget);
    expect(find.byKey(const Key('setup-get-block')), findsOneWidget);
    expect(sql.blocks, isEmpty);

    // The server now accepts the same device, so the retry stores its block.
    transport.error = null;
    await tester.tap(find.byKey(const Key('setup-get-block')));
    await tester.pumpAndSettle();

    expect(find.text('Receipt numbers 1–1000 are saved on this device.'), findsOneWidget);
    expect(find.byKey(const Key('setup-get-block')), findsNothing);
    expect(sql.blocks, hasLength(1));
  });

  testWidgets('the enrolment card fits 360 px without an overflow', (tester) async {
    await _pumpSetup(
      tester,
      FakeDeviceWorkspace(),
      FakeBlockTransport(),
      size: const Size(360, 800),
    );

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('setup-enrolment-card')), findsOneWidget);
    // The long hint and the button stay inside the page and remain reachable.
    await tester.ensureVisible(find.byKey(const Key('setup-enrolment-json')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('setup-enrol')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the device card fits 360 px without an overflow', (tester) async {
    await _pumpSetup(
      tester,
      FakeDeviceWorkspace(),
      FakeBlockTransport(),
      size: const Size(360, 800),
    );

    await _enrol(tester);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('setup-device-card')), findsOneWidget);
    expect(find.textContaining('branch $enrolBranchId'), findsOneWidget);
    expect(find.text('Receipt numbers 1–1000 are saved on this device.'), findsOneWidget);
  });

  testWidgets('the refused-block device card fits 360 px without an overflow',
      (tester) async {
    await _pumpSetup(
      tester,
      FakeDeviceWorkspace(),
      FakeBlockTransport(
        error: const ReceiptBlockException(
          'timeout',
          'the server did not answer in time and will be asked again on the next start.',
        ),
      ),
      size: const Size(360, 800),
      initialBlockError: 'the server did not answer in time',
    );

    await _enrol(tester);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('setup-get-block')), findsOneWidget);
    expect(
      find.textContaining('the server did not answer in time'),
      findsOneWidget,
    );
  });
}
