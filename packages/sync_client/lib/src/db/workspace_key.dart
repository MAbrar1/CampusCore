import 'package:sqlite3/sqlite3.dart' as sqlite3;

/// Length of the workspace database key in bytes (AES-256).
///
/// Kept in its own file so the database opener, the backup service and the OS
/// key store share one constant without importing Flutter.
const int kWorkspaceKeyLengthBytes = 32;

/// Rejects a key of the wrong length with one message everywhere.
///
/// The [label] names the caller in the error, for example `workspace key` or
/// `backup key`.
void requireWorkspaceKey(List<int> key, {String label = 'workspace key'}) {
  if (key.length != kWorkspaceKeyLengthBytes) {
    throw ArgumentError.value(
      key.length,
      'key.length',
      '$label must be $kWorkspaceKeyLengthBytes bytes',
    );
  }
}

/// Renders the key as the hex blob SQLCipher expects in `PRAGMA key`.
String workspaceKeyHex(List<int> key) {
  requireWorkspaceKey(key);
  return key.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

/// Applies `PRAGMA key` as the first statement on a connection.
///
/// The caller must not run any statement before this one.
void applyWorkspaceKey(sqlite3.Database db, List<int> key) {
  db.execute("PRAGMA key = \"x'${workspaceKeyHex(key)}'\"");
}
