import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/parent/parent_models.dart';
import 'package:campuscore_app/features/parent/parent_repository.dart';
import 'package:campuscore_app/features/parent/workspace_parent_cache_store.dart';
import 'package:campuscore_app/shell/routing.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class _TransportDownSource implements ParentDataSource {
  @override
  Future<ParentSession> activate({
    required String schoolCode,
    required String activationCode,
    required String pin,
  }) async =>
      throw Exception('server is down');

  @override
  Future<ParentHome> loadHome({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async =>
      throw Exception('server is down');

  @override
  Future<ParentQuranSummary> loadQuranSummary({
    required String guardianId,
    required String childId,
    required String sessionToken,
  }) async =>
      throw Exception('server is down');
}

ParentSession _session({String token = 'sess-1'}) => ParentSession(
      guardianId: 'g1',
      guardianName: 'Mr. Raza',
      sessionToken: token,
      children: const <ParentChild>[
        ParentChild(
          id: 'c1',
          legalName: 'Hassan Raza',
          callName: 'Hassan',
          classLabel: '7',
          sectionLabel: 'B',
          admissionNumber: 'GR-2042',
        ),
      ],
    );

ParentHome _home() => const ParentHome(
      guardianId: 'g1',
      childId: 'c1',
      feeItems: <ParentFeeItem>[
        ParentFeeItem(
          id: 'fee-c1',
          title: 'Outstanding fees',
          childId: 'c1',
          amountMinor: 1200000,
          currency: 'PKR',
          dueOn: '2026-12-15',
          paymentId: 'PAY-GR-2042-PKR',
        ),
      ],
      attendance: ParentAttendanceSummary(
        percent: 91,
        presentDays: 10,
        absentDays: 1,
        lateDays: 0,
      ),
      notice: ParentNotice(title: 'Notice', body: 'Winter break starts 22 December.'),
      estimatedBytes: 8704,
    );

void main() {
  testWidgets('guardian opens the parent route from the real app shell', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(CampusCoreApp(
      roles: const {TenantRole.guardian},
      initialLocation: CampusCorePaths.parent,
      parentRepository: ParentRepository(source: const UnavailableParentDataSource()),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('parent-activation-title')), findsOneWidget);
    expect(find.byKey(const Key('cc-nav-/parent')), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
  });

  testWidgets('a role without parent.read sees the denied state', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(CampusCoreApp(
      roles: const {TenantRole.teacher},
      initialLocation: CampusCorePaths.parent,
      parentRepository: ParentRepository(source: const UnavailableParentDataSource()),
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byKey(const Key('cc-nav-/parent')), findsNothing);
  });

  test('the parent cache survives a workspace database restart', () async {
    final dir = await Directory.systemTemp.createTemp('cc_parent_cache_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}${Platform.pathSeparator}workspace.db');
    final key = Uint8List.fromList(List<int>.generate(32, (index) => index + 1));
    final cachedAt = DateTime.utc(2026, 12, 15, 8, 30);

    final first = await WorkspaceDatabase.open(
      file: file,
      key: key,
      requireEncryption: false,
    );
    final firstStore = WorkspaceParentCacheStore(
      execute: first.execute,
      select: first.select,
    );
    await firstStore.write('g1', 'c1', _home(), cachedAt);
    await first.close();

    final reopened = await WorkspaceDatabase.open(
      file: file,
      key: key,
      requireEncryption: false,
    );
    addTearDown(reopened.close);
    final reopenedStore = WorkspaceParentCacheStore(
      execute: reopened.execute,
      select: reopened.select,
    );
    final repository = ParentRepository(
      source: _TransportDownSource(),
      cache: reopenedStore,
      clock: () => DateTime.utc(2026, 12, 15, 10, 30),
    );

    final result = await repository.loadHome(session: _session(), childId: 'c1');
    expect(result.fromCache, isTrue);
    expect(result.cachedAt, cachedAt);
    expect(result.ageAt(DateTime.utc(2026, 12, 15, 10, 30)), const Duration(hours: 2));
    expect(result.home.feeItems.single.amountMinor, 1200000);
    expect(result.home.notice?.body, 'Winter break starts 22 December.');
    expect(result.home.attendance.percent, 91);

    // A guardian/child pair with no saved home stays empty after reopen.
    expect(await reopenedStore.read('g2', 'c1'), isNull);
  });
}
