import 'dart:io';

/// The seven top-level folders required by the Desktop Workspace module (DW-02).
/// Order is the canonical creation order; keep it stable so checksum/move logic
/// can rely on it.
const List<String> kWorkspaceFolders = <String>[
  'data',
  'media',
  'backups',
  'exports',
  'id-cards',
  'logs',
  'updates',
];

String _joinPath(String base, String segment) {
  final sep = Platform.pathSeparator;
  final trimmedBase = base.endsWith('/') || base.endsWith('\\')
      ? base.substring(0, base.length - 1)
      : base;
  return '$trimmedBase$sep$segment';
}

/// Owns the on-disk layout of a device workspace. The database file lives under
/// [dataDir]; everything else is sibling content. No tenant identity is stored
/// here — paths are derived from the chosen root only.
class WorkspacePaths {
  WorkspacePaths(this.root) {
    if (root.path.trim().isEmpty) {
      throw ArgumentError.value(root, 'root', 'Workspace root path must not be empty');
    }
  }

  /// Absolute root chosen by the user/admin (or the default location).
  final Directory root;

  Directory get dataDir => Directory(_joinPath(root.path, 'data'));
  Directory get mediaDir => Directory(_joinPath(root.path, 'media'));
  Directory get backupsDir => Directory(_joinPath(root.path, 'backups'));
  Directory get exportsDir => Directory(_joinPath(root.path, 'exports'));
  Directory get idCardsDir => Directory(_joinPath(root.path, 'id-cards'));
  Directory get logsDir => Directory(_joinPath(root.path, 'logs'));
  Directory get updatesDir => Directory(_joinPath(root.path, 'updates'));

  /// The encrypted SQLite file. Never open it without a key.
  File get databaseFile => File(_joinPath(dataDir.path, 'workspace.db'));

  /// Creates every required folder. Idempotent. Returns the list of directories
  /// created (or already present) so callers can log/verify.
  Future<List<Directory>> ensureLayout() async {
    final ensured = <Directory>[];
    for (final name in kWorkspaceFolders) {
      final dir = Directory(_joinPath(root.path, name));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      ensured.add(dir);
    }
    return List<Directory>.unmodifiable(ensured);
  }

  /// True only when every required folder exists. Used by the integrity check
  /// before opening the database.
  Future<bool> isComplete() async {
    for (final name in kWorkspaceFolders) {
      if (!await Directory(_joinPath(root.path, name)).exists()) {
        return false;
      }
    }
    return true;
  }
}
