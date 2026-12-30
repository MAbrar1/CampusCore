import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import 'private_finance_models.dart';

/// OS-backed storage for the private vault key material. The wrapped key
/// bundle and the optional biometric key live in the operating system secure
/// store (Keychain, Credential Manager, Keystore/libsecret), never in the
/// ordinary vault JSON file.
abstract interface class PrivateVaultSecureStorage {
  Future<void> writeBundle(VaultKeyBundle bundle);
  Future<VaultKeyBundle?> readBundle();
  Future<void> deleteBundle();

  Future<void> writeBiometricKey(List<int> keyBytes);
  Future<List<int>?> readBiometricKey();
  Future<void> deleteBiometricKey();

  Future<bool> isBiometricAvailable();
  Future<bool> authenticateBiometric(String reason);
  Future<void> deleteAll();
}

/// Production OS binding. FlutterSecureStorage selects the OS secure store on
/// each platform; local_auth runs the system biometric prompt where the
/// platform supports it.
class OsPrivateVaultSecureStorage implements PrivateVaultSecureStorage {
  OsPrivateVaultSecureStorage({
    FlutterSecureStorage? storage,
    LocalAuthentication? localAuth,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _localAuth = localAuth ?? LocalAuthentication();

  static const String _bundleKey = 'campuscore.private_vault.bundle.v1';
  static const String _biometricKey = 'campuscore.private_vault.biometric_key.v1';
  final FlutterSecureStorage _storage;
  final LocalAuthentication _localAuth;

  @override
  Future<void> writeBundle(VaultKeyBundle bundle) =>
      _storage.write(key: _bundleKey, value: jsonEncode(bundle.toJson()));

  @override
  Future<VaultKeyBundle?> readBundle() async {
    final encoded = await _storage.read(key: _bundleKey);
    if (encoded == null || encoded.isEmpty) return null;
    try {
      final decoded = jsonDecode(encoded);
      if (decoded is! Map) return null;
      return VaultKeyBundle.fromJson(Map<String, Object?>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> deleteBundle() => _storage.delete(key: _bundleKey);

  @override
  Future<void> writeBiometricKey(List<int> keyBytes) =>
      _storage.write(key: _biometricKey, value: base64Encode(keyBytes));

  @override
  Future<List<int>?> readBiometricKey() async {
    final encoded = await _storage.read(key: _biometricKey);
    if (encoded == null || encoded.isEmpty) return null;
    try {
      final bytes = base64Decode(encoded);
      return bytes.length == 32 ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> deleteBiometricKey() => _storage.delete(key: _biometricKey);

  @override
  Future<bool> isBiometricAvailable() async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      if (!supported) return false;
      if (!await _localAuth.canCheckBiometrics) return false;
      final available = await _localAuth.getAvailableBiometrics();
      return available.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticateBiometric(String reason) async {
    try {
      return await _localAuth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(biometricOnly: true, stickyAuth: true),
      );
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> deleteAll() async {
    await deleteBundle();
    await deleteBiometricKey();
  }
}

/// In-memory OS binding fake for tests and for the harness. It behaves like
/// the OS store: the wrapper bundle and biometric key never appear in the
/// ordinary local vault file.
class MemoryPrivateVaultSecureStorage implements PrivateVaultSecureStorage {
  VaultKeyBundle? _bundle;
  List<int>? _biometricKey;
  bool biometricAvailable = false;
  bool biometricResult = true;
  int biometricCalls = 0;

  @override
  Future<void> writeBundle(VaultKeyBundle bundle) async {
    _bundle = bundle;
  }

  @override
  Future<VaultKeyBundle?> readBundle() async => _bundle;

  @override
  Future<void> deleteBundle() async {
    _bundle = null;
  }

  @override
  Future<void> writeBiometricKey(List<int> keyBytes) async {
    _biometricKey = List<int>.from(keyBytes);
  }

  @override
  Future<List<int>?> readBiometricKey() async => _biometricKey == null ? null : List<int>.from(_biometricKey!);

  @override
  Future<void> deleteBiometricKey() async {
    _biometricKey = null;
  }

  @override
  Future<bool> isBiometricAvailable() async => biometricAvailable;

  @override
  Future<bool> authenticateBiometric(String reason) async {
    biometricCalls++;
    return biometricAvailable && biometricResult;
  }

  @override
  Future<void> deleteAll() async {
    await deleteBundle();
    await deleteBiometricKey();
  }

  bool get hasStoredBundle => _bundle != null;
  bool get hasBiometricKey => _biometricKey != null;
}
