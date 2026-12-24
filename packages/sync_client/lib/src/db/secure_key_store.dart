import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'workspace_key.dart';

export 'workspace_key.dart';

/// Contract for storing the 32-byte SQLCipher key. Implementations must never
/// return a key derived from a password the user typed into a log, and must
/// never fall back to a hard-coded or empty key.
abstract interface class SecureKeyStore {
  /// Returns the existing key, or null if none has been generated yet.
  Future<Uint8List?> readKey();

  /// Generates and persists a fresh 32-byte key, then returns it. Must be
  /// called once during first-run setup after user consent, or idempotently
  /// if already present.
  Future<Uint8List> createKey();

  /// Convenience: read if present, otherwise create.
  Future<Uint8List> readOrCreateKey();

  /// Removes the key. Used only by the verified-wipe flow; never during normal
  /// operation.
  Future<void> deleteKey();
}

Uint8List _generateSecureKeyBytes() {
  final random = Random.secure();
  final bytes = Uint8List(kWorkspaceKeyLengthBytes);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = random.nextInt(256);
  }
  return bytes;
}

/// Production implementation backed by the OS secure storage (Keychain on macOS,
/// Credential Manager on Windows, Keystore on Android, libsecret on Linux).
class OsSecureKeyStore implements SecureKeyStore {
  OsSecureKeyStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  static const String _keyName = 'campuscore.workspace.db.key.v1';
  final FlutterSecureStorage _storage;

  @override
  Future<Uint8List?> readKey() async {
    final encoded = await _storage.read(key: _keyName);
    if (encoded == null || encoded.isEmpty) return null;
    try {
      final bytes = base64Decode(encoded);
      if (bytes.length != kWorkspaceKeyLengthBytes) return null;
      return Uint8List.fromList(bytes);
    } on FormatException {
      return null;
    }
  }

  @override
  Future<Uint8List> createKey() async {
    final existing = await readKey();
    if (existing != null) return existing;
    final bytes = _generateSecureKeyBytes();
    await _storage.write(key: _keyName, value: base64Encode(bytes));
    return Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> readOrCreateKey() async {
    final existing = await readKey();
    if (existing != null) return existing;
    return createKey();
  }

  @override
  Future<void> deleteKey() async {
    await _storage.delete(key: _keyName);
  }
}

/// In-memory store for tests and for the first-run wizard before the OS store
/// is available. Not for production use.
class InMemoryKeyStore implements SecureKeyStore {
  Uint8List? _key;

  @override
  Future<Uint8List?> readKey() async =>
      _key == null ? null : Uint8List.fromList(_key!);

  @override
  Future<Uint8List> createKey() async {
    if (_key != null) return Uint8List.fromList(_key!);
    final bytes = _generateSecureKeyBytes();
    _key = Uint8List.fromList(bytes);
    return bytes;
  }

  @override
  Future<Uint8List> readOrCreateKey() async {
    final existing = await readKey();
    if (existing != null) return existing;
    return createKey();
  }

  @override
  Future<void> deleteKey() async {
    if (_key != null) {
      _key!.fillRange(0, _key!.length, 0);
      _key = null;
    }
  }
}
