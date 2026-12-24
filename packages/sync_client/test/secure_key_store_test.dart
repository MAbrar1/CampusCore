import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:test/test.dart';

void main() {
  test('readKey is null before creation', () async {
    final store = InMemoryKeyStore();
    expect(await store.readKey(), isNull);
  });

  test('createKey returns 32 bytes and is readable afterwards', () async {
    final store = InMemoryKeyStore();
    final key = await store.createKey();
    expect(key, hasLength(32));
    final read = await store.readKey();
    expect(read, isNotNull);
    expect(read, equals(key));
  });

  test('createKey is idempotent', () async {
    final store = InMemoryKeyStore();
    final first = await store.createKey();
    final second = await store.createKey();
    expect(second, equals(first));
  });

  test('readOrCreateKey creates when absent', () async {
    final store = InMemoryKeyStore();
    final key = await store.readOrCreateKey();
    expect(key, hasLength(32));
    expect(await store.readKey(), equals(key));
  });

  test('deleteKey clears the key', () async {
    final store = InMemoryKeyStore();
    await store.createKey();
    await store.deleteKey();
    expect(await store.readKey(), isNull);
  });
}
