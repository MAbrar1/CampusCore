import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/branding/branding_models.dart';
import 'package:campuscore_app/features/branding/branding_repository.dart';
import 'package:campuscore_app/features/branding/tenant_brand_adapter.dart';
import 'package:campuscore_app/features/branding/workspace_brand_cache.dart';
import 'package:campuscore_app/features/fees/print/receipt_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_layout.dart';
import 'package:campuscore_app/features/idstudio/idstudio_canvas.dart';
import 'package:campuscore_app/features/idstudio/idstudio_models.dart';
import 'package:campuscore_app/shell/routing.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';

const _brand = TenantBrandVersion(
  version: 2,
  tenantId: 'tenant-1',
  nameLatin: 'Test Academy',
  nameUrdu: 'ٹیسٹ اکیڈمی',
  logoUrl: 'tenant/logo.png',
  primaryColor: '#064E3B',
  receiptFooter: 'Fees once paid are non-refundable.',
  idFooter: 'Valid while enrolled.',
  active: true,
);

class _EmptyBrandingRepository implements BrandingRepository {
  @override
  Future<BrandVersion?> activeBrand() async => null;

  @override
  Future<List<BrandVersion>> listVersions() async => const <BrandVersion>[];

  @override
  Future<BrandVersion> publish(
    BrandDraft draft, {
    required String actor,
  }) async => throw UnimplementedError();

  @override
  Future<BrandVersion> rollback(int version) async =>
      throw UnimplementedError();
}

class _FakeInnerRepository implements BrandingRepository {
  @override
  Future<BrandVersion?> activeBrand() async => null;

  @override
  Future<List<BrandVersion>> listVersions() async => const <BrandVersion>[];

  @override
  Future<BrandVersion> publish(
    BrandDraft draft, {
    required String actor,
  }) async => BrandVersion(
    version: 3,
    tenantId: 'tenant-1',
    nameLatin: draft.nameLatin,
    nameUrdu: draft.nameUrdu,
    logoUrl: draft.logoUrl,
    primaryColor: draft.primaryColor,
    receiptFooter: draft.receiptFooter,
    idFooter: draft.idFooter,
    publishedBy: actor,
    active: true,
  );

  @override
  Future<BrandVersion> rollback(int version) async => BrandVersion(
    version: version,
    tenantId: 'tenant-1',
    nameLatin: 'Earlier Name',
    nameUrdu: 'پرانے نام',
    logoUrl: 'tenant/logo.png',
    primaryColor: '#0B6B58',
    active: true,
  );
}

class _OfflineSource implements TenantBrandSource {
  @override
  Future<TenantBrandVersion?> fetchActive() async => throw Exception('offline');
}

class _OnlineSource implements TenantBrandSource {
  _OnlineSource(this.brand);
  final TenantBrandVersion brand;

  @override
  Future<TenantBrandVersion?> fetchActive() async => brand;
}

Future<void> _pumpApp(
  WidgetTester tester, {
  Set<TenantRole> roles = const {TenantRole.tenantAdmin},
  String initialLocation = CampusCorePaths.settings,
  BrandingRepository? branding,
  ValueListenable<TenantBrandVersion?>? brand,
}) async {
  tester.view.physicalSize = const Size(1440, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    CampusCoreApp(
      roles: roles,
      initialLocation: initialLocation,
      brandingRepository: branding,
      tenantBrand: brand,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('tenant admin opens branding studio from the shell', (
    tester,
  ) async {
    await _pumpApp(tester, branding: _EmptyBrandingRepository());
    expect(find.byKey(const Key('brand-versions-empty')), findsOneWidget);
    expect(find.byKey(const Key('cc-nav-/settings')), findsOneWidget);
    expect(find.byIcon(Icons.lock_outline), findsNothing);
  });

  testWidgets('branch manager cannot open branding studio', (tester) async {
    await _pumpApp(
      tester,
      roles: const {TenantRole.branchManager},
      branding: _EmptyBrandingRepository(),
    );
    expect(find.byIcon(Icons.lock_outline), findsOneWidget);
    expect(find.byKey(const Key('cc-nav-/settings')), findsNothing);
    expect(find.byKey(const Key('brand-versions-empty')), findsNothing);
  });

  test(
    'brand cache survives a workspace database restart and loads offline',
    () async {
      final dir = await Directory.systemTemp.createTemp('cc_brand_cache_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}workspace.db');
      final key = Uint8List.fromList(
        List<int>.generate(32, (index) => index + 1),
      );

      final first = await WorkspaceDatabase.open(
        file: file,
        key: key,
        requireEncryption: false,
      );
      WorkspaceTenantBrandCache cacheFor(WorkspaceDatabase db) =>
          WorkspaceTenantBrandCache(execute: db.execute, select: db.select);
      cacheFor(first).write(_brand);
      await first.close();

      final reopened = await WorkspaceDatabase.open(
        file: file,
        key: key,
        requireEncryption: false,
      );
      addTearDown(reopened.close);
      final cache = cacheFor(reopened);
      final cached = cache.read();
      expect(cached, isNotNull);
      expect(cached!.version, 2);
      expect(cached.nameLatin, 'Test Academy');
      expect(cached.primaryColor, '#064E3B');
      expect(cached.receiptFooter, 'Fees once paid are non-refundable.');

      // Offline start returns the cached version without a server.
      final loader = TenantBrandLoader(source: _OfflineSource(), cache: cache);
      expect((await loader.load())!.version, 2);

      // A successful refresh updates the cache for the next offline start.
      final next = TenantBrandVersion.fromJson({
        ..._brand.toJson(),
        'version': 4,
        'nameLatin': 'Remote Academy',
      });
      final refreshed = TenantBrandLoader(
        source: _OnlineSource(next),
        cache: cache,
      );
      expect((await refreshed.refresh())!.version, 4);
      expect(cache.read()!.nameLatin, 'Remote Academy');
      expect((await loader.load())!.version, 4);
    },
  );

  test('publish and rollback update cache and runtime notifier', () async {
    final cache = MemoryTenantBrandCache();
    final notifier = ValueNotifier<TenantBrandVersion?>(null);
    addTearDown(notifier.dispose);
    final repository = WorkspaceBrandingRepository(
      inner: _FakeInnerRepository(),
      cache: cache,
      notifier: notifier,
    );

    final published = await repository.publish(
      const BrandDraft(
        nameLatin: 'Published Academy',
        nameUrdu: 'شائع',
        logoUrl: 'tenant/logo.png',
        primaryColor: '#064E3B',
      ),
      actor: 'admin-1',
    );
    expect(published.version, 3);
    expect(cache.read()!.nameLatin, 'Published Academy');
    expect(notifier.value!.nameLatin, 'Published Academy');

    final rolled = await repository.rollback(1);
    expect(rolled.version, 1);
    expect(cache.read()!.nameLatin, 'Earlier Name');
    expect(notifier.value!.nameLatin, 'Earlier Name');
  });

  testWidgets(
    'offline cached brand sets shell title and passes valid theme primary',
    (tester) async {
      final notifier = ValueNotifier<TenantBrandVersion?>(_brand);
      addTearDown(notifier.dispose);
      await _pumpApp(
        tester,
        initialLocation: CampusCorePaths.home,
        brand: notifier,
      );

      expect(find.text('Test Academy'), findsOneWidget);
      final titleContext = tester.element(
        find.byKey(const Key('cc-shell-title')),
      );
      expect(
        Theme.of(titleContext).colorScheme.primary,
        tenantColorFromHex('#064E3B'),
      );
      expect(
        Theme.of(titleContext).colorScheme.surface,
        CampusCoreTheme.light().colorScheme.surface,
      );

      // A low-contrast cached brand must not poison the app theme.
      notifier.value = const TenantBrandVersion(
        version: 3,
        tenantId: 'tenant-1',
        nameLatin: 'Guardrail Academy',
        nameUrdu: 'حفاظت',
        logoUrl: 'tenant/logo.png',
        primaryColor: '#F0CF7A',
      );
      await tester.pumpAndSettle();
      expect(find.text('Guardrail Academy'), findsOneWidget);
      final nextContext = tester.element(
        find.byKey(const Key('cc-shell-title')),
      );
      expect(
        Theme.of(nextContext).colorScheme.primary,
        CampusCoreTheme.light().colorScheme.primary,
      );
    },
  );

  testWidgets('receipt and ID canvas read the same active brand version', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final receipt = ReceiptDocument(
      tenant: const TenantIdentity(name: 'Setup Letterhead'),
      brand: _brand,
      number: 7,
      issuedAt: DateTime.utc(2026, 12, 16),
      currency: 'PKR',
      amountMinor: 100000,
      methodLabel: 'Cash',
      lines: const <ReceiptPrintLine>[
        ReceiptPrintLine(label: 'Tuition', amountMinor: 100000),
      ],
    );
    final template = starterIdStudioTemplate(
      subjectType: 'student',
      orientation: 'landscape',
    );

    await tester.pumpWidget(
      TenantBrandScope(
        brand: _brand,
        child: MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: CampusCoreTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  ReceiptPrintPreview(
                    document: receipt,
                    paper: ReceiptPaper.a5,
                  ),
                  SizedBox(
                    width: 600,
                    height: 420,
                    child: IdStudioCanvas(
                      template: template,
                      side: 'front',
                      selectedIdentity: null,
                      lockedIdentities: const <String>{},
                      onSelect: (_) {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Test Academy'), findsWidgets);
    expect(find.text('Setup Letterhead'), findsNothing);
    expect(find.byKey(const Key('receipt-brand-footer')), findsOneWidget);
    expect(find.text('Fees once paid are non-refundable.'), findsOneWidget);
    expect(template.resolveBrand(_brand)['schoolName'], 'Test Academy');
    expect(template.resolveBrand(_brand)['logo'], 'tenant/logo.png');
  });
}
