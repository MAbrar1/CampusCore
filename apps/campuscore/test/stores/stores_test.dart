import 'package:campuscore_app/features/stores/stores_models.dart';
import 'package:campuscore_app/features/stores/stores_repository.dart';
import 'package:campuscore_app/features/stores/stores_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeStoresSource implements StoresDataSource {
  bool offline = false;
  Object? failWith;
  StoresOverview overview = const StoresOverview(
    suppliers: <StoreSupplier>[StoreSupplier(id: 'sup-1', name: 'Textile House', contact: '0300')],
    items: <StoreItem>[
      StoreItem(
        id: 'i-1',
        barcode: 'UNI-001',
        name: 'Shirt Small',
        category: 'uniform',
        unitPricePaisa: 120000,
        reorderLevel: 5,
        stockQty: 4,
        reservedQty: 1,
      ),
      StoreItem(
        id: 'i-2',
        barcode: 'FOOD-1',
        name: 'Peanut Bar',
        category: 'canteen',
        unitPricePaisa: 4000,
        reorderLevel: 2,
        stockQty: 10,
      ),
    ],
    sales: <StoreSale>[
      StoreSale(id: 'sale-1', itemId: 'i-1', qty: 1, unitPricePaisa: 120000, totalPaisa: 120000, counterCode: 'C1'),
    ],
    orders: <StoreOrder>[
      StoreOrder(id: 'ord-1', kind: 'preorder', studentId: 's-1', guardianId: 'g-1', itemId: 'i-1', size: 'M', slot: 'homeroom', qty: 1, unitPricePaisa: 120000),
    ],
    menu: <StoreMenuEntry>[StoreMenuEntry(id: 'menu-1', day: 'monday', itemId: 'i-2', allergens: <String>['peanuts'])],
    allergies: <StoreAllergy>[StoreAllergy(id: 'al-1', studentId: 's-1', guardianId: 'g-1', allergen: 'peanuts')],
    wallet: <StoreWalletEntry>[StoreWalletEntry(id: 'w-1', studentId: 's-1', kind: 'topup', amountPaisa: 50000)],
    accounts: <StoreWalletAccount>[
      StoreWalletAccount(studentId: 's-1', balancePaisa: 30000, dailyLimitPaisa: 20000, spentTodayPaisa: 20000),
    ],
    reorders: <StoreReorderSuggestion>[
      StoreReorderSuggestion(id: 're-1', itemId: 'i-1', status: 'open', suggestedQty: 1),
    ],
    auditCount: 3,
  );

  final List<String> calls = <String>[];
  final List<String> operationIds = <String>[];
  int loadCalls = 0;

  Future<T> _guard<T>(T Function() result) async {
    if (offline) {
      throw const StoresRepositoryException('offline', 'This device cannot reach the server.');
    }
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<StoresOverview> loadOverview() async {
    loadCalls++;
    return _guard(() => overview);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) => _guard(() {
        calls.add(kind);
        operationIds.add('${payload['operationId'] ?? ''}');
        switch (kind) {
          case 'sale_record':
            return <String, Object?>{
              'id': 'sale-new',
              'itemId': 'i-1',
              'qty': payload['qty'],
              'unitPricePaisa': 120000,
              'totalPaisa': 120000 * ((payload['qty'] as num?)?.toInt() ?? 1),
              'counterCode': payload['counterCode'],
              'override': payload['override'] == true,
            };
          case 'order_collect':
            return <String, Object?>{
              'id': payload['orderId'],
              'kind': 'preorder',
              'studentId': 's-1',
              'guardianId': 'g-1',
              'itemId': 'i-1',
              'slot': 'homeroom',
              'qty': 1,
              'unitPricePaisa': 120000,
              'status': 'collected',
            };
          case 'reorder_resolve':
            return <String, Object?>{
              'id': payload['suggestionId'],
              'itemId': 'i-1',
              'status': payload['status'],
              'suggestedQty': 1,
            };
          case 'wallet_topup':
          case 'wallet_spend':
          case 'wallet_refund':
            return <String, Object?>{
              'id': 'w-new',
              'studentId': payload['studentId'],
              'kind': kind.substring('wallet_'.length),
              'amountPaisa': payload['amountPaisa'] ?? 0,
            };
          default:
            return <String, Object?>{'id': 'new-id'};
        }
      });
}

Future<void> _pump(
  WidgetTester tester,
  StoresRepository repository, {
  bool canWrite = true,
  bool canSell = true,
  bool canWallet = true,
  bool canOverride = true,
  bool urdu = false,
}) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: StoresScreen(
        key: UniqueKey(),
        repository: repository,
        canWrite: canWrite,
        canSell: canSell,
        canWallet: canWallet,
        canOverride: canOverride,
        forceUrdu: urdu,
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _enterAndTap(WidgetTester tester, String fieldKey, String text, String buttonKey) async {
  final field = find.byKey(Key(fieldKey));
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  final button = find.byKey(Key(buttonKey));
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pumpAndSettle();
}

void main() {
  group('stores repository outbox', () {
    test('sale, pre-order, canteen and wallet changes queue offline and replay with the same operation id', () async {
      final source = FakeStoresSource()..offline = true;
      final repository = StoresRepository(source: source);

      await expectLater(
        repository.recordSale(operationId: 'sale-op-1', barcode: 'UNI-001', qty: 1, counterCode: 'C1'),
        throwsA(isA<StoresRepositoryException>().having((e) => e.isOffline, 'offline', true)),
      );
      await expectLater(
        repository.createPreOrder(
          operationId: 'pre-op-1',
          studentId: 's-1',
          guardianId: 'g-1',
          itemId: 'i-1',
          size: 'M',
          slot: 'homeroom',
          qty: 1,
        ),
        throwsA(isA<StoresRepositoryException>()),
      );
      await expectLater(
        repository.createCanteenOrder(
          operationId: 'can-op-1',
          studentId: 's-2',
          guardianId: 'g-2',
          itemId: 'i-2',
          menuEntryId: 'menu-1',
          slot: 'lunch',
          qty: 1,
        ),
        throwsA(isA<StoresRepositoryException>()),
      );
      await expectLater(
        repository.walletTopUp(operationId: 'top-op-1', studentId: 's-1', amountPaisa: 5000),
        throwsA(isA<StoresRepositoryException>()),
      );
      await expectLater(
        repository.collectOrder('ord-1', 'collect-op-1'),
        throwsA(isA<StoresRepositoryException>()),
      );
      await expectLater(
        repository.resolveReorder('re-1', 'ordered', 'reorder-op-1'),
        throwsA(isA<StoresRepositoryException>()),
      );
      // Repeating the same sale while offline keeps one queued item.
      await expectLater(
        repository.recordSale(operationId: 'sale-op-1', barcode: 'UNI-001', qty: 1, counterCode: 'C1'),
        throwsA(isA<StoresRepositoryException>()),
      );
      expect(repository.pending().pendingCount, 6);

      source.offline = false;
      final result = await repository.flush();
      expect(result.sent, 6);
      expect(result.pending, 0);
      expect(result.lastError, isNull);
      expect(source.calls, <String>[
        'sale_record', 'preorder_create', 'canteen_order_create', 'wallet_topup', 'order_collect', 'reorder_resolve',
      ]);
      expect(source.operationIds.first, 'sale-op-1');
      expect(repository.pending().pendingCount, 0);
    });

    test('a different payload with the same operation id is refused before sending', () async {
      final source = FakeStoresSource()..offline = true;
      final repository = StoresRepository(source: source);
      await expectLater(
        repository.recordSale(operationId: 'sale-op-1', itemId: 'i-1', qty: 1, counterCode: 'C1'),
        throwsA(isA<StoresRepositoryException>()),
      );
      source.offline = false;
      await expectLater(
        repository.recordSale(operationId: 'sale-op-1', itemId: 'i-1', qty: 2, counterCode: 'C1'),
        throwsA(isA<StoresRepositoryException>().having((e) => e.code, 'code', 'operation_conflict')),
      );
      expect(source.calls, isEmpty);
      expect(repository.pending().pendingCount, 1);
    });

    test('a transient server error during flush keeps the item queued for retry', () async {
      final source = FakeStoresSource()..offline = true;
      final repository = StoresRepository(source: source);
      await expectLater(
        repository.recordSale(operationId: 'sale-op-1', itemId: 'i-1', qty: 1, counterCode: 'C1'),
        throwsA(isA<StoresRepositoryException>()),
      );
      source.offline = false;
      source.failWith = const StoresRepositoryException('internal_error', 'The request could not be completed.');
      final result = await repository.flush();
      expect(result.sent, 0);
      expect(result.pending, 1);
      expect(result.lastErrorCode, 'internal_error');
      source.failWith = null;
      final retry = await repository.flush();
      expect(retry.sent, 1);
      expect(retry.pending, 0);
      expect(source.operationIds, <String>['sale-op-1']);
    });

    test('a rule conflict during flush reports conflict and does not keep the rejected item', () async {
      final source = FakeStoresSource()..offline = true;
      final repository = StoresRepository(source: source);
      await expectLater(
        repository.recordSale(operationId: 'sale-op-1', itemId: 'i-1', qty: 5, counterCode: 'C1'),
        throwsA(isA<StoresRepositoryException>()),
      );
      source.offline = false;
      source.failWith = const StoresRepositoryException('insufficient_stock', 'Stock cannot go negative without an approved override.');
      final result = await repository.flush();
      expect(result.sent, 0);
      expect(result.pending, 0);
      expect(result.hasConflict, isTrue);
      expect(result.lastError, contains('approved override'));
    });
  });

  group('stores screen', () {
    testWidgets('shows stock, reorder suggestion and wallet, queues a sale offline, then syncs', (tester) async {
      final source = FakeStoresSource();
      final repository = StoresRepository(source: source);
      await _pump(tester, repository);

      expect(find.byKey(const Key('stores-title')), findsOneWidget);
      expect(find.textContaining('Shirt Small'), findsWidgets);
      expect(find.textContaining('Step 1'), findsNothing);
      expect(find.textContaining('stock: 4'), findsOneWidget);
      expect(find.textContaining('available: 3'), findsOneWidget);
      expect(find.textContaining('Shirt Small · suggested qty: 1 · open'), findsOneWidget);
      expect(find.byKey(const Key('stores-wallet-account-s-1')), findsOneWidget);
      expect(find.textContaining('balance: PKR 300.00'), findsOneWidget);
      expect(find.byKey(const Key('stores-pending-banner')), findsNothing);

      source.offline = true;
      await _enterAndTap(tester, 'stores-sale-barcode', 'UNI-001', 'stores-sale-save');
      expect(find.byKey(const Key('stores-pending-banner')), findsOneWidget);
      expect(find.byKey(const Key('stores-action-error')), findsOneWidget);
      expect(repository.pending().pendingCount, 1);

      source.offline = false;
      final sync = find.byKey(const Key('stores-sync'));
      await tester.ensureVisible(sync);
      await tester.tap(sync);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stores-pending-banner')), findsNothing);
      expect(find.byKey(const Key('stores-notice')), findsOneWidget);
      expect(source.calls, <String>['sale_record']);
      expect(repository.pending().pendingCount, 0);
    });

    testWidgets('a rule conflict shows the conflict banner and keeps the server error text', (tester) async {
      final source = FakeStoresSource();
      final repository = StoresRepository(source: source);
      await _pump(tester, repository);
      source.failWith = const StoresRepositoryException('insufficient_stock', 'Only 3 available; stock cannot go negative without an approved override.');
      await _enterAndTap(tester, 'stores-sale-barcode', 'UNI-001', 'stores-sale-save');
      expect(find.byKey(const Key('stores-conflict')), findsOneWidget);
      expect(find.byKey(const Key('stores-action-error')), findsOneWidget);
      expect(find.textContaining('Only 3 available'), findsOneWidget);
      expect(repository.pending().pendingCount, 0);
    });

    testWidgets('offline resolve of a reorder suggestion queues and replays', (tester) async {
      final source = FakeStoresSource();
      final repository = StoresRepository(source: source);
      await _pump(tester, repository);
      source.offline = true;
      final button = find.byKey(const Key('stores-reorder-ordered-re-1'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(repository.pending().pendingCount, 1);
      source.offline = false;
      await repository.flush();
      expect(source.calls, <String>['reorder_resolve']);
      expect(repository.pending().pendingCount, 0);
    });

    testWidgets('a read-only role sees no forms and a permission-denied load shows the denied state', (tester) async {
      await _pump(
        tester,
        StoresRepository(source: FakeStoresSource()),
        canWrite: false,
        canSell: false,
        canWallet: false,
        canOverride: false,
      );
      expect(find.byKey(const Key('stores-read-only')), findsOneWidget);
      expect(find.byKey(const Key('stores-sale-save')), findsNothing);
      expect(find.byKey(const Key('stores-item-save')), findsNothing);
      expect(find.byKey(const Key('stores-wallet-topup')), findsNothing);
      expect(find.byKey(const Key('stores-collect-run')), findsNothing);

      final denied = StoresRepository(source: FakeStoresSource()..failWith = const StoresRepositoryException('permission_denied', 'No access.'));
      await _pump(tester, denied);
      expect(find.byKey(const Key('stores-denied')), findsOneWidget);
    });

    testWidgets('a failed load shows an error with retry', (tester) async {
      final source = FakeStoresSource()..offline = true;
      final repository = StoresRepository(source: source);
      await _pump(tester, repository);
      expect(find.byKey(const Key('stores-error')), findsOneWidget);
      expect(find.byKey(const Key('stores-retry')), findsOneWidget);
      source.offline = false;
      await tester.tap(find.byKey(const Key('stores-retry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stores-error')), findsNothing);
      expect(find.textContaining('Shirt Small'), findsWidgets);
    });

    testWidgets('Urdu uses right-to-left layout and Urdu labels', (tester) async {
      await _pump(tester, StoresRepository(source: FakeStoresSource()), urdu: true);
      expect(find.text('اسٹورز، یونیفارم اور کینٹین'), findsOneWidget);
      expect(find.textContaining('اسٹاک'), findsWidgets);
      final directionality = tester.widget<Directionality>(
        find.ancestor(of: find.byKey(const Key('stores-title')), matching: find.byType(Directionality)).first,
      );
      expect(directionality.textDirection, TextDirection.rtl);
    });
  });
}
