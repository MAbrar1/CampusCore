import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Tiny key/value boundary over the operating system secure store.
///
/// The production implementation writes to Keychain, Credential Manager,
/// Keystore or libsecret through `flutter_secure_storage`. Tests use the memory
/// implementation. Tokens and PIN verifiers never go into ordinary app files.
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  FlutterSecureKeyValueStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class MemorySecureKeyValueStore implements SecureKeyValueStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

/// Stores session tokens and app-lock material in the OS secure store (AP-07).
///
/// No token, refresh token, PIN digest or lock setting is written to the
/// workspace database or a plain file. [wipe] removes every secret this class
/// owns, so a remote revoke can erase local access immediately.
class SecureTokenStorage {
  SecureTokenStorage({SecureKeyValueStore? store})
      : _store = store ?? FlutterSecureKeyValueStore();

  final SecureKeyValueStore _store;

  static const String accessTokenKey = 'campuscore.auth.access_token.v1';
  static const String refreshTokenKey = 'campuscore.auth.refresh_token.v1';
  static const String pinDigestKey = 'campuscore.applock.pin_digest.v1';
  static const String lockSettingsKey = 'campuscore.applock.settings.v1';

  Future<String?> readAccessToken() => _store.read(accessTokenKey);

  Future<void> writeAccessToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      await deleteAccessToken();
      return;
    }
    await _store.write(accessTokenKey, trimmed);
  }

  Future<void> deleteAccessToken() => _store.delete(accessTokenKey);

  Future<String?> readRefreshToken() => _store.read(refreshTokenKey);

  Future<void> writeRefreshToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      await deleteRefreshToken();
      return;
    }
    await _store.write(refreshTokenKey, trimmed);
  }

  Future<void> deleteRefreshToken() => _store.delete(refreshTokenKey);

  Future<String?> readPinDigest() => _store.read(pinDigestKey);

  Future<void> writePinDigest(String digest) =>
      _store.write(pinDigestKey, digest);

  Future<void> deletePinDigest() => _store.delete(pinDigestKey);

  Future<String?> readLockSettings() => _store.read(lockSettingsKey);

  Future<void> writeLockSettings(String encoded) =>
      _store.write(lockSettingsKey, encoded);

  Future<void> deleteLockSettings() => _store.delete(lockSettingsKey);

  /// Removes session tokens, the PIN verifier and app-lock settings.
  ///
  /// Every key is attempted even when one delete fails, then the first error
  /// is rethrown so the caller knows the OS store was not fully wiped.
  Future<void> wipe() async {
    final errors = <Object>[];
    Future<void> attempt(Future<void> Function() action) async {
      try {
        await action();
      } catch (error) {
        errors.add(error);
      }
    }

    await attempt(deleteAccessToken);
    await attempt(deleteRefreshToken);
    await attempt(deletePinDigest);
    await attempt(deleteLockSettings);
    if (errors.isNotEmpty) throw errors.first;
  }
}
