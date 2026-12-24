import 'package:campuscore_app/setup/tenant_identity_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// Statement-level double for `workspace_meta`. It keeps the written rows so a
/// read can return them, and records the order of the writes.
class _FakeMetaSql {
  final Map<String, String> rows = <String, String>{};
  final List<String> writes = <String>[];
  final List<List<Object?>> parameters = <List<Object?>>[];

  void execute(String sql, [List<Object?> params = const []]) {
    writes.add(sql);
    parameters.add(params);
    if (sql.startsWith('INSERT INTO workspace_meta')) {
      rows['${params[0]}'] = '${params[1]}';
    } else if (sql.startsWith('DELETE FROM workspace_meta')) {
      rows.remove('${params[0]}');
    }
  }

  List<Map<String, Object?>> select(String sql, [List<Object?> params = const []]) => <Map<String, Object?>>[
        for (final key in params)
          if (rows.containsKey('$key'))
            <String, Object?>{'key': '$key', 'value': rows['$key']},
      ];
}

void main() {
  test('saves the letterhead, writes the name last and reads it back', () {
    final sql = _FakeMetaSql();
    final store = TenantIdentityStore(
      execute: sql.execute,
      select: sql.select,
      clock: () => DateTime.utc(2026, 4, 10),
    );

    store.save(const TenantIdentityDraft(
      name: ' Al-Noor Public School ',
      nameUr: 'النور پبلک اسکول',
      branchName: 'Gulberg Campus',
      phone: '042 0000 0000',
      addressLines: <String>['12-A Main Road', ' ', 'Lahore'],
    ));

    expect(sql.rows[TenantIdentityStore.nameKey], 'Al-Noor Public School');
    expect(sql.rows[TenantIdentityStore.addressKey], '["12-A Main Road","Lahore"]');
    expect(sql.writes, hasLength(5));
    expect(sql.parameters.last[0], TenantIdentityStore.nameKey);
    expect(sql.parameters.map((p) => p[0]), contains(TenantIdentityStore.addressKey));

    final tenant = store.read();
    expect(tenant, isNotNull);
    expect(tenant!.name, 'Al-Noor Public School');
    expect(tenant.nameUr, 'النور پبلک اسکول');
    expect(tenant.branchName, 'Gulberg Campus');
    expect(tenant.phone, '042 0000 0000');
    expect(tenant.addressLines, <String>['12-A Main Road', 'Lahore']);
  });

  test('an empty school name is refused, so no identity exists without it', () {
    final sql = _FakeMetaSql();
    final store = TenantIdentityStore(execute: sql.execute, select: sql.select);

    expect(() => store.save(const TenantIdentityDraft(name: '  ')), throwsArgumentError);
    expect(sql.writes, isEmpty);
    expect(store.read(), isNull);
  });

  test('a blank optional field removes its key', () {
    final sql = _FakeMetaSql();
    final store = TenantIdentityStore(execute: sql.execute, select: sql.select);
    store.save(const TenantIdentityDraft(name: 'Al-Noor', phone: '042'));

    store.save(const TenantIdentityDraft(name: 'Al-Noor', phone: ' '));

    expect(sql.rows.containsKey(TenantIdentityStore.phoneKey), isFalse);
    expect(store.read()!.name, 'Al-Noor');
  });
}
