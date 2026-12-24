import 'package:test/test.dart';
import 'package:campuscore_domain/campuscore_domain.dart';

void main() {
  test('there are 19 tenant roles and 6 platform roles', () {
    expect(TenantRole.values.length, 19);
    expect(PlatformRole.values.length, 6);
  });
  test('wire names are snake_case and round-trip', () {
    expect(TenantRole.feeCashier.wire, 'fee_cashier');
    for (final r in TenantRole.values) { expect(TenantRole.fromWire(r.wire), r); }
    expect(TenantRole.fromWire('super_admin'), isNull);
  });
}
