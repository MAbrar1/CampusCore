import 'dart:convert';
import 'dart:io';

import 'private_finance_crypto.dart';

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

/// Stores password-protected exports as opaque envelope JSON. Plaintext rows
/// never leave memory; only the encrypted envelope is written to disk.
abstract interface class PrivateExportStore {
  Future<String> save(PasswordExport export);
  Future<PasswordExport?> read(String fileName);
}

class MemoryPrivateExportStore implements PrivateExportStore {
  final Map<String, Map<String, Object?>> files =
      <String, Map<String, Object?>>{};

  @override
  Future<String> save(PasswordExport export) async {
    files[export.fileName] = export.toJson();
    return 'memory://exports/${export.fileName}';
  }

  @override
  Future<PasswordExport?> read(String fileName) async {
    final data = files[fileName];
    return data == null ? null : PasswordExport.fromJson(data);
  }
}

String _safeExportName(String fileName) {
  final trimmed = fileName.trim();
  if (trimmed.isEmpty ||
      trimmed == '.' ||
      trimmed == '..' ||
      trimmed.contains('/') ||
      trimmed.contains('\\') ||
      RegExp(r'[\x00-\x1f]').hasMatch(trimmed)) {
    throw ArgumentError.value(
      fileName,
      'fileName',
      'Export file name must be a plain file name.',
    );
  }
  return trimmed;
}

class FilePrivateExportStore implements PrivateExportStore {
  FilePrivateExportStore(this.directory);

  final Directory directory;

  @override
  Future<String> save(PasswordExport export) async {
    final name = _safeExportName(export.fileName);
    await directory.create(recursive: true);
    final file = File('${directory.path}/$name');
    await file.writeAsString(jsonEncode(export.toJson()), flush: true);
    return file.path;
  }

  @override
  Future<PasswordExport?> read(String fileName) async {
    final name = _safeExportName(fileName);
    final file = File('${directory.path}/$name');
    if (!await file.exists()) return null;
    final decoded = jsonDecode(await file.readAsString());
    return decoded is Map
        ? PasswordExport.fromJson(Map<String, Object?>.from(decoded))
        : null;
  }
}

/// Per-user export directory under the OS application data directory.
Directory defaultPrivateExportDirectory() {
  final env = Platform.environment;
  final base =
      env['APPDATA'] ??
      env['XDG_DATA_HOME'] ??
      env['HOME'] ??
      Directory.current.path;
  return Directory('$base/.campuscore/private_exports');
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
