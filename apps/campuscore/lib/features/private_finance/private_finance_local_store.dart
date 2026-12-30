import 'dart:convert';
import 'dart:io';

/// Local persistence for the private vault. Only ciphertext records, the
/// wrapped key bundle and pending operation ids are stored; no plaintext
/// financial data and no raw data key.
abstract interface class PrivateVaultLocalStore {
  Future<Map<String, Object?>?> read();
  Future<void> write(Map<String, Object?> data);
  Future<void> clear();
}

class MemoryPrivateVaultLocalStore implements PrivateVaultLocalStore {
  Map<String, Object?>? _data;

  @override
  Future<Map<String, Object?>?> read() async => _data == null
      ? null
      : jsonDecode(jsonEncode(_data)) as Map<String, Object?>;

  @override
  Future<void> write(Map<String, Object?> data) async {
    _data = jsonDecode(jsonEncode(data)) as Map<String, Object?>;
  }

  @override
  Future<void> clear() async {
    _data = null;
  }
}

class FilePrivateVaultLocalStore implements PrivateVaultLocalStore {
  FilePrivateVaultLocalStore(this.file);

  final File file;

  @override
  Future<Map<String, Object?>?> read() async {
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    if (text.trim().isEmpty) return null;
    final decoded = jsonDecode(text);
    return decoded is Map ? Map<String, Object?>.from(decoded) : null;
  }

  @override
  Future<void> write(Map<String, Object?> data) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(data), flush: true);
  }

  @override
  Future<void> clear() async {
    if (await file.exists()) await file.delete();
  }
}

/// Per-user vault file under the OS application data directory.
File defaultPrivateVaultFile() {
  final env = Platform.environment;
  final base =
      env['APPDATA'] ??
      env['XDG_DATA_HOME'] ??
      env['HOME'] ??
      Directory.current.path;
  return File('$base/.campuscore/private_vault.json');
}
