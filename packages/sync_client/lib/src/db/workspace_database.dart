import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart' as sqlite3lib;

import 'workspace_key.dart';
import 'workspace_schema_sql.dart';

/// Thrown when no key is available. The database must not be opened in this case.
class WorkspaceKeyMissingException implements Exception {
  const WorkspaceKeyMissingException();
  @override
  String toString() => 'WorkspaceKeyMissingException: no encryption key available';
}

/// Thrown when the SQLCipher native library cannot be loaded or the key is
/// wrong. Opening a plaintext database is never an acceptable fallback.
class WorkspaceCryptoUnavailableException implements Exception {
  WorkspaceCryptoUnavailableException(this.cause);
  final Object cause;
  @override
  String toString() => 'WorkspaceCryptoUnavailableException: $cause';
}

/// Thrown when the native library is plain SQLite, so `PRAGMA key` would be a
/// no-op. The workspace refuses to open in that case: an unencrypted database is
/// never an acceptable silent fallback (DW-03, DAT-03).
class WorkspaceEncryptionUnavailableException implements Exception {
  const WorkspaceEncryptionUnavailableException();
  @override
  String toString() =>
      'WorkspaceEncryptionUnavailableException: the SQLCipher library is not loaded';
}

/// Thrown when `PRAGMA integrity_check` does not return `ok`.
class WorkspaceIntegrityException implements Exception {
  const WorkspaceIntegrityException(this.verdict);
  final String verdict;
  @override
  String toString() => 'WorkspaceIntegrityException: integrity check said $verdict';
}

/// Workspace SQLite database, encrypted at rest with SQLCipher.
///
/// The desktop app selects the SQLCipher build through the `sqlite3` build hook
/// (`hooks: user_defines: sqlite3: source: sqlcipher` in its pubspec). The opener
/// then applies `PRAGMA key` before any other statement and refuses to continue
/// when `PRAGMA cipher_version` is empty. A plain SQLite library is never a
/// silent fallback: the caller gets
/// [WorkspaceEncryptionUnavailableException].
///
/// Opening always verifies the key by reading `sqlite_master` first, runs
/// `PRAGMA integrity_check`, and only then applies the schema. A wrong key, a
/// plaintext database opened as encrypted, or a corrupted file all fail closed.
class WorkspaceDatabase {
  WorkspaceDatabase._(this._db);

  final sqlite3lib.Database _db;
  bool _closed = false;

  bool get isClosed => _closed;

  /// Opens (or creates) the encrypted workspace database at [file].
  ///
  /// [key] must be a 32-byte key from a `SecureKeyStore`. Passing null or a
  /// wrong-length key throws [WorkspaceKeyMissingException] without touching
  /// the file. A wrong key raises [WorkspaceCryptoUnavailableException].
  ///
  /// [requireEncryption] is true for every production caller. Set it to false
  /// only in a test that runs on a plain-SQLite host; the caller then cannot
  /// claim at-rest encryption. No application code may pass false.
  static Future<WorkspaceDatabase> open({
    required File file,
    required Uint8List? key,
    bool requireEncryption = true,
  }) async {
    if (key == null || key.length != kWorkspaceKeyLengthBytes) {
      throw const WorkspaceKeyMissingException();
    }

    late sqlite3lib.Database raw;
    try {
      raw = sqlite3lib.sqlite3.open(file.path);
    } catch (e) {
      throw WorkspaceCryptoUnavailableException(e);
    }

    // PRAGMA key must be the very first statement on the connection.
    try {
      applyWorkspaceKey(raw, key);
      // Force the library to parse and verify the header; a wrong key raises here.
      raw.execute('SELECT count(*) FROM sqlite_master');
      if (requireEncryption && !_hasCipherVersion(raw)) {
        throw const WorkspaceEncryptionUnavailableException();
      }
      final check = raw.select('PRAGMA integrity_check');
      final verdict = check.isEmpty ? '' : '${check.first.values.first}'.toLowerCase();
      if (verdict != 'ok') {
        throw WorkspaceIntegrityException(verdict);
      }
      for (final statement in _splitStatements(kWorkspaceSchemaSql)) {
        final trimmed = statement.trim();
        if (trimmed.isEmpty) continue;
        raw.execute(trimmed);
      }
    } on WorkspaceEncryptionUnavailableException {
      try {
        raw.close();
      } catch (_) {}
      rethrow;
    } on WorkspaceIntegrityException {
      try {
        raw.close();
      } catch (_) {}
      rethrow;
    } catch (e) {
      try {
        raw.close();
      } catch (_) {}
      throw WorkspaceCryptoUnavailableException(e);
    }

    return WorkspaceDatabase._(raw);
  }

  static bool _hasCipherVersion(sqlite3lib.Database db) {
    try {
      final rows = db.select('PRAGMA cipher_version');
      if (rows.isEmpty) return false;
      final version = rows.first.values.first?.toString().trim() ?? '';
      return version.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// True when the underlying native library is a SQLCipher build. On plain
  /// SQLite, `PRAGMA cipher_version` returns nothing.
  static bool get isSqlCipherAvailable {
    try {
      final db = sqlite3lib.sqlite3.openInMemory();
      try {
        return _hasCipherVersion(db);
      } finally {
        db.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// Verifies that [key] can open [file].
  static Future<bool> canOpen({
    required File file,
    required Uint8List key,
    bool requireEncryption = true,
  }) async {
    try {
      final db = await open(file: file, key: key, requireEncryption: requireEncryption);
      try {
        db.select('SELECT 1');
      } finally {
        await db.close();
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  void execute(String sql, [List<Object?> parameters = const []]) {
    _ensureOpen();
    _db.execute(sql, parameters);
  }

  List<Map<String, Object?>> select(
    String sql, [
    List<Object?> parameters = const [],
  ]) {
    _ensureOpen();
    final result = _db.select(sql, parameters);
    return result
        .map((r) => Map<String, Object?>.from(r))
        .toList(growable: false);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _db.close();
  }

  void _ensureOpen() {
    if (_closed) {
      throw StateError('WorkspaceDatabase is closed');
    }
  }
}

List<String> _splitStatements(String sql) {
  final statements = <String>[];
  final buffer = StringBuffer();
  var inSingleQuote = false;
  var inDoubleQuote = false;
  var inLineComment = false;

  for (var i = 0; i < sql.length; i++) {
    final ch = sql[i];
    // A `--` comment may contain a semicolon; it is not a statement break.
    if (inLineComment) {
      buffer.write(ch);
      if (ch == '\n') inLineComment = false;
      continue;
    }
    if (ch == '-' && !inSingleQuote && !inDoubleQuote && i + 1 < sql.length && sql[i + 1] == '-') {
      inLineComment = true;
      buffer.write('--');
      i++;
      continue;
    }
    if (ch == "'" && !inDoubleQuote) {
      if (inSingleQuote && i + 1 < sql.length && sql[i + 1] == "'") {
        buffer.write("''");
        i++;
        continue;
      }
      inSingleQuote = !inSingleQuote;
      buffer.write(ch);
      continue;
    }
    if (ch == '"' && !inSingleQuote) {
      if (inDoubleQuote && i + 1 < sql.length && sql[i + 1] == '"') {
        buffer.write('""');
        i++;
        continue;
      }
      inDoubleQuote = !inDoubleQuote;
      buffer.write(ch);
      continue;
    }
    if (ch == ';' && !inSingleQuote && !inDoubleQuote) {
      final stmt = buffer.toString().trim();
      if (stmt.isNotEmpty) {
        statements.add('$stmt;');
      }
      buffer.clear();
      continue;
    }
    buffer.write(ch);
  }

  final trailing = buffer.toString().trim();
  if (trailing.isNotEmpty) {
    statements.add(trailing);
  }
  return List<String>.unmodifiable(statements);
}
