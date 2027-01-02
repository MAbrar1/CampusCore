import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_super_admin/features/multi_branch_management/delegation_matrix_repository.dart';
import 'package:campuscore_super_admin/features/multi_branch_management/delegation_matrix_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _tenant = '11111111-1111-1111-1111-111111111111';

class _FakeMatrix implements DelegationMatrixRepository {
  _FakeMatrix({List<DelegationArea>? rows, this.fetchError})
      : rows = rows ?? const <DelegationArea>[];

  List<DelegationArea> rows;
  Object? fetchError;
  final List<String> locks = <String>[];

  @override
  Future<List<DelegationArea>> list(String tenantId) async {
    final error = fetchError;
    if (error != null) throw error;
    return rows;
  }

  @override
  Future<DelegationArea> setLock({
    required String tenantId,
    required String area,
    required bool locked,
    required String reason,
  }) async {
    locks.add('$area:$locked:$reason');
    final updated = DelegationArea(
      area: area,
      mode: 'admin_only',
      locked: locked,
      lockedBy: locked ? 'super-1' : '',
    );
    rows = <DelegationArea>[
      for (final row in rows) row.area == area ? updated : row,
    ];
    return updated;
  }
}

Widget _app(
  DelegationMatrixRepository repository, {
  bool canManage = true,
  bool embedded = false,
}) {
  return MaterialApp(
    localizationsDelegates: appLocalizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: DelegationMatrixScreen(
      repository: repository,
      tenantId: _tenant,
      canManage: canManage,
      embedded: embedded,
    ),
  );
}

void main() {
  testWidgets('locks a row with a reason and shows the locked state', (
    tester,
  ) async {
    final repo = _FakeMatrix(
      rows: const <DelegationArea>[
        DelegationArea(area: 'branding', mode: 'admin_only', locked: false),
        DelegationArea(area: 'fees', mode: 'delegable', locked: true),
      ],
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delegation-row-branding')), findsOneWidget);
    expect(find.byKey(const Key('delegation-row-fees')), findsOneWidget);

    await tester.tap(find.byKey(const Key('delegation-toggle-branding')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('delegation-lock-reason')),
      'Group policy',
    );
    await tester.tap(find.byKey(const Key('delegation-lock-confirm')));
    await tester.pumpAndSettle();

    expect(repo.locks, <String>['branding:true:Group policy']);
    expect(find.text('Row locked.'), findsOneWidget);
    expect(
      find.text('Locked by Super Admin'),
      findsWidgets,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('delegation-toggle-fees')),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('read-only access can view rows but not lock them', (
    tester,
  ) async {
    final repo = _FakeMatrix(
      rows: const <DelegationArea>[
        DelegationArea(area: 'fees', mode: 'admin_only', locked: false),
      ],
    );
    await tester.pumpWidget(_app(repo, canManage: false));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delegation-read-only')), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('delegation-toggle-fees')),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('denied and offline callers see their state and can retry', (
    tester,
  ) async {
    final repo = _FakeMatrix(
      fetchError: const DelegationAccessDeniedException('Permission required.'),
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delegation-denied')), findsOneWidget);

    repo
      ..fetchError = const DelegationOfflineException()
      ..rows = const <DelegationArea>[
        DelegationArea(area: 'staff', mode: 'admin_only', locked: false),
      ];
    await tester.tap(find.byKey(const Key('delegation-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delegation-offline')), findsOneWidget);

    repo.fetchError = null;
    await tester.tap(find.byKey(const Key('delegation-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('delegation-row-staff')), findsOneWidget);
  });
}
