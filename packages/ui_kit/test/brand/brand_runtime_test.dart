import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter_test/flutter_test.dart';

const _brand = TenantBrandVersion(
  version: 2,
  tenantId: 'tenant-1',
  nameLatin: 'Test Academy',
  nameUrdu: 'ٹیسٹ اکیڈمی',
  logoUrl: 'tenant/logo.png',
  primaryColor: '#064E3B',
  receiptFooter: 'Receipt footer',
  idFooter: 'ID footer',
);

class _CountingSource implements TenantBrandSource {
  _CountingSource(this.brand);

  TenantBrandVersion? brand;
  bool fail = false;
  int calls = 0;

  @override
  Future<TenantBrandVersion?> fetchActive() async {
    calls++;
    if (fail) throw Exception('offline');
    return brand;
  }
}

void main() {
  test('brand colours match the token contrast gate', () {
    expect(kTenantBrandTextThreshold, 4.5);
    expect(tenantContrastRatio('#000000', '#FFFFFF'), closeTo(21.0, 0.001));
    final scheme = CampusCoreTheme.light().colorScheme;
    expect(tenantBrandPasses('#0B6B58', scheme.surface, scheme.onPrimary), isTrue);
    expect(tenantBrandPasses('#F0CF7A', scheme.surface, scheme.onPrimary), isFalse);
    expect(tenantBrandPasses('green', scheme.surface, scheme.onPrimary), isFalse);
  });

  test('tenant scheme changes only primary and falls back when contrast fails', () {
    final platform = CampusCoreTheme.light().colorScheme;
    final themed = tenantBrandColorScheme(platform, _brand);
    expect(tenantColorHex(themed.primary), '#064E3B');
    expect(themed.surface, platform.surface);
    expect(themed.error, platform.error);
    expect(themed.onSurface, platform.onSurface);

    final low = tenantBrandColorScheme(
      platform,
      const TenantBrandVersion(
        version: 3,
        tenantId: 'tenant-1',
        nameLatin: 'Low Contrast',
        nameUrdu: 'کم',
        logoUrl: 'tenant/logo.png',
        primaryColor: '#F0CF7A',
      ),
    );
    expect(low.primary, platform.primary);
  });

  test('loader caches remote brand and falls back offline', () async {
    final cache = MemoryTenantBrandCache();
    final source = _CountingSource(_brand);
    final loader = TenantBrandLoader(source: source, cache: cache);

    expect(loader.cached, isNull);
    expect((await loader.load())!.version, 2);
    expect(cache.read()!.version, 2);

    source.fail = true;
    expect((await loader.load())!.nameLatin, 'Test Academy');
    expect(source.calls, 2);
  });

  test('brand bindings resolve from one version', () {
    final bindings = resolveTenantBrandBindings(_brand, accentHex: '#F0CF7A');
    expect(bindings['primary'], '#064E3B');
    expect(bindings['accent'], '#F0CF7A');
    expect(bindings['logo'], 'tenant/logo.png');
    expect(bindings['schoolName'], 'Test Academy');
  });
}
