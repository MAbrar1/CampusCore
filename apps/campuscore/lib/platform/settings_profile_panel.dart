import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_profile.dart';
import 'settings_profile_store.dart';

/// Writes a profile to a path. The default uses `writeSettingsProfileFile`.
typedef SettingsProfileFileWriter = Future<void> Function(
  String path,
  SettingsProfile profile,
);

/// Reads raw profile text from a path. The default uses
/// `readSettingsProfileFile`.
typedef SettingsProfileFileReader = Future<String> Function(String path);

/// One folder or `.json` file shown by the in-app settings profile picker.
class SettingsProfileFileEntry {
  const SettingsProfileFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
  });

  final String name;
  final String path;
  final bool isDirectory;
}

/// Lists one folder for the in-app picker. Tests inject a fake lister.
typedef SettingsProfileDirectoryLister =
    Future<List<SettingsProfileFileEntry>> Function(String path);

/// Picks one profile file and returns its path, or null when cancelled.
/// The default uses the platform file dialog. Tests inject a fake picker.
typedef SettingsProfileNativePicker = Future<String?> Function();

/// Supplies the workspace-backed settings profile store and active profile to
/// the widget tree.
class SettingsProfileStoreScope
    extends InheritedNotifier<SettingsProfileController> {
  const SettingsProfileStoreScope({
    super.key,
    this.store,
    this.controller,
    required super.child,
  }) : super(notifier: controller);

  final SettingsProfileStore? store;
  final SettingsProfileController? controller;

  static SettingsProfileStoreScope? _scopeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SettingsProfileStoreScope>();

  static SettingsProfileStore? maybeOf(BuildContext context) =>
      _scopeOf(context)?.store;

  static SettingsProfileController? controllerOf(BuildContext context) =>
      _scopeOf(context)?.controller;

  @override
  bool updateShouldNotify(SettingsProfileStoreScope oldWidget) =>
      store != oldWidget.store || controller != oldWidget.controller;
}

/// Settings panel for AP-06: export the non-secret profile, load an incoming
/// file, show the difference, and save only after explicit confirmation.
///
/// When [store] is supplied or a [SettingsProfileStoreScope] is above this
/// panel, reads and confirmed imports use `workspace_meta`. Without a store, the
/// profile stays in this panel for the current session.
/// **Browse** opens the platform file dialog first and falls back to an in-app
/// folder browser when the platform dialog is unavailable. Tests inject
/// [readFile], [writeFile], [listDirectory] and [pickFile] instead of touching
/// the file system or platform channels.
class SettingsProfilePanel extends StatefulWidget {
  const SettingsProfilePanel({
    super.key,
    this.store,
    this.initialProfile = const SettingsProfile(),
    this.initialFilePath = '',
    this.readFile,
    this.writeFile,
    this.listDirectory,
    this.pickFile,
  });

  final SettingsProfileStore? store;
  final SettingsProfile initialProfile;
  final String initialFilePath;
  final SettingsProfileFileReader? readFile;
  final SettingsProfileFileWriter? writeFile;
  final SettingsProfileDirectoryLister? listDirectory;
  final SettingsProfileNativePicker? pickFile;

  @override
  State<SettingsProfilePanel> createState() => _SettingsProfilePanelState();
}

class _SettingsProfilePanelState extends State<SettingsProfilePanel> {
  late final TextEditingController _path;
  late SettingsProfile _profile;
  SettingsProfileStore? _store;
  SettingsProfileController? _controller;
  bool _resolvedStore = false;
  SettingsProfilePreview? _preview;
  String? _message;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _path = TextEditingController(
      text: widget.initialFilePath.trim().isEmpty
          ? _defaultPath()
          : widget.initialFilePath,
    );
    _profile = widget.initialProfile;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_resolvedStore) return;
    _resolvedStore = true;
    final controller = SettingsProfileStoreScope.controllerOf(context);
    _controller = controller;
    final store =
        widget.store ??
        SettingsProfileStoreScope.maybeOf(context) ??
        controller?.store;
    _store = store;
    if (store == null) return;
    try {
      _profile = store.readOr(widget.initialProfile);
    } on SettingsProfileException catch (error) {
      _error = error.message;
    }
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  static String _defaultPath() {
    final home =
        Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
    if (home != null && home.trim().isNotEmpty) {
      return '$home${Platform.pathSeparator}campuscore-settings-profile.json';
    }
    return '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'campuscore-settings-profile.json';
  }

  static Future<List<SettingsProfileFileEntry>> _listDirectory(
    String path,
  ) async {
    final entries = <SettingsProfileFileEntry>[];
    await for (final entity in Directory(path).list(followLinks: false)) {
      final rawPath = entity.path;
      final index = rawPath.lastIndexOf(Platform.pathSeparator);
      final name = index < 0 ? rawPath : rawPath.substring(index + 1);
      if (name.startsWith('.')) continue;
      if (entity is Directory) {
        entries.add(
          SettingsProfileFileEntry(
            name: name,
            path: rawPath,
            isDirectory: true,
          ),
        );
      } else if (entity is File && name.toLowerCase().endsWith('.json')) {
        entries.add(
          SettingsProfileFileEntry(
            name: name,
            path: rawPath,
            isDirectory: false,
          ),
        );
      }
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  static Future<String?> _pickNativeFile() async {
    final file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[
        XTypeGroup(
          label: 'CampusCore settings profile',
          extensions: <String>['json'],
        ),
      ],
    );
    return file?.path;
  }

  Future<String?> _showInAppPicker() {
    final current = _path.text.trim().isEmpty
        ? _defaultPath()
        : _path.text.trim();
    return showDialog<String>(
      context: context,
      builder: (context) => _SettingsProfileFilePicker(
        initialDirectory: File(current).parent.path,
        listDirectory: widget.listDirectory ?? _listDirectory,
      ),
    );
  }

  Future<void> _openPicker() async {
    if (_busy) return;
    String? picked;
    try {
      picked = await (widget.pickFile ?? _pickNativeFile)();
    } catch (_) {
      picked = await _showInAppPicker();
    }
    if (picked == null || !mounted) return;
    setState(() {
      _path.text = picked!;
      _error = null;
      _message = null;
      _preview = null;
    });
  }

  Future<void> _export() async {
    if (_busy) return;
    final path = _path.text.trim();
    if (path.isEmpty) {
      setState(() {
        _error = 'Enter a file path for the export.';
        _message = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final write =
          widget.writeFile ??
          (String path, SettingsProfile profile) =>
              writeSettingsProfileFile(File(path), profile);
      await write(path, _profile);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = 'Settings profile exported to $path.';
      });
    } on SettingsProfileException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not write the settings profile file.';
      });
    }
  }

  Future<void> _loadPreview() async {
    if (_busy) return;
    final path = _path.text.trim();
    if (path.isEmpty) {
      setState(() {
        _error = 'Enter a file path to preview an import.';
        _message = null;
        _preview = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
      _preview = null;
    });
    try {
      final read =
          widget.readFile ??
          (String path) => readSettingsProfileFile(File(path));
      final raw = await read(path);
      final store = _store;
      final preview = store != null
          ? store.previewImport(raw, current: _profile)
          : previewSettingsProfileImport(
              current: _profile,
              incoming: decodeSettingsProfile(raw),
            );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _preview = preview;
        _message = null;
      });
    } on SettingsProfileException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not read the settings profile file.';
      });
    }
  }

  Future<void> _confirmImport() async {
    final preview = _preview;
    if (preview == null || !preview.hasChanges || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      final store = _store;
      final imported = store != null
          ? store.confirmImport(preview)
          : preview.incoming;
      _controller?.apply(imported);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _profile = imported;
        _preview = null;
        _message = 'Settings profile imported.';
      });
    } on SettingsProfileException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not save the imported settings profile.';
      });
    }
  }

  void _cancelImport() {
    if (_busy) return;
    setState(() {
      _preview = null;
      _error = null;
      _message = 'Import cancelled.';
    });
  }

  String _describe(SettingsProfileChange change) {
    final before = change.before ?? 'empty';
    final after = change.after ?? 'empty';
    return '${change.section}.${change.key}: $before -> $after '
        '(${change.kind.name})';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final preview = _preview;
    return Card(
      key: const Key('settings-profile-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Settings profile', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Export or import non-secret preferences, shortcuts and layouts. '
              'Files never include passwords, keys or school data.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('settings-profile-path'),
              controller: _path,
              decoration: const InputDecoration(
                labelText: 'Profile file path',
                prefixIcon: Icon(Icons.folder_outlined),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const Key('settings-profile-browse'),
                  onPressed: _busy ? null : _openPicker,
                  icon: const Icon(Icons.folder_open_outlined, size: 18),
                  label: const Text('Browse'),
                ),
                FilledButton.icon(
                  key: const Key('settings-profile-export'),
                  onPressed: _busy ? null : _export,
                  icon: const Icon(Icons.file_download_outlined, size: 18),
                  label: const Text('Export'),
                ),
                OutlinedButton.icon(
                  key: const Key('settings-profile-import-preview'),
                  onPressed: _busy ? null : _loadPreview,
                  icon: const Icon(Icons.file_upload_outlined, size: 18),
                  label: const Text('Preview import'),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  key: const Key('settings-profile-error'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _message!,
                  key: const Key('settings-profile-message'),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            if (preview != null && preview.hasChanges) ...[
              const SizedBox(height: 12),
              Text('Changes to import', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              for (var i = 0; i < preview.changes.length; i++)
                Text(
                  _describe(preview.changes[i]),
                  key: Key('settings-profile-change-$i'),
                  style: theme.textTheme.bodySmall,
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    key: const Key('settings-profile-confirm'),
                    onPressed: _busy ? null : _confirmImport,
                    child: const Text('Confirm import'),
                  ),
                  TextButton(
                    key: const Key('settings-profile-cancel'),
                    onPressed: _busy ? null : _cancelImport,
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ] else if (preview != null) ...[
              const SizedBox(height: 12),
              const Text(
                'No changes to import.',
                key: Key('settings-profile-no-changes'),
              ),
              const SizedBox(height: 8),
              TextButton(
                key: const Key('settings-profile-cancel'),
                onPressed: _busy ? null : _cancelImport,
                child: const Text('Close preview'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// In-app folder browser for `.json` settings profiles. It uses `dart:io` by
/// default; tests inject a fake [listDirectory].
class _SettingsProfileFilePicker extends StatefulWidget {
  const _SettingsProfileFilePicker({
    required this.initialDirectory,
    required this.listDirectory,
  });

  final String initialDirectory;
  final SettingsProfileDirectoryLister listDirectory;

  @override
  State<_SettingsProfileFilePicker> createState() =>
      _SettingsProfileFilePickerState();
}

class _SettingsProfileFilePickerState
    extends State<_SettingsProfileFilePicker> {
  late String _directory;
  List<SettingsProfileFileEntry>? _entries;
  String? _error;

  @override
  void initState() {
    super.initState();
    _directory = widget.initialDirectory;
    _load(_directory);
  }

  Future<void> _load(String path) async {
    setState(() {
      _directory = path;
      _entries = null;
      _error = null;
    });
    try {
      final entries = await widget.listDirectory(path);
      if (!mounted) return;
      setState(() {
        _entries = entries;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _entries = const <SettingsProfileFileEntry>[];
        _error = 'Could not open this folder.';
      });
    }
  }

  void _goUp() {
    final parent = Directory(_directory).parent.path;
    if (parent == _directory) return;
    _load(parent);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entries = _entries;
    final parent = Directory(_directory).parent.path;
    return AlertDialog(
      key: const Key('settings-profile-picker-dialog'),
      title: const Text('Choose settings profile'),
      content: SizedBox(
        width: 420,
        height: 320,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _directory,
                    key: const Key('settings-profile-picker-directory'),
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  key: const Key('settings-profile-picker-up'),
                  tooltip: 'Up one folder',
                  onPressed: parent == _directory ? null : _goUp,
                  icon: const Icon(Icons.arrow_upward, size: 18),
                ),
              ],
            ),
            if (_error != null)
              Text(
                _error!,
                key: const Key('settings-profile-picker-error'),
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            if (entries == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (entries.isEmpty && _error == null)
              Text(
                'No .json files in this folder.',
                key: const Key('settings-profile-picker-empty'),
                style: theme.textTheme.bodySmall,
              )
            else
              Expanded(
                child: ListView(
                  children: [
                    for (var i = 0; i < entries.length; i++)
                      ListTile(
                        key: Key('settings-profile-picker-entry-$i'),
                        dense: true,
                        leading: Icon(
                          entries[i].isDirectory
                              ? Icons.folder_outlined
                              : Icons.description_outlined,
                          size: 20,
                        ),
                        title: Text(entries[i].name),
                        onTap: entries[i].isDirectory
                            ? () => _load(entries[i].path)
                            : () => Navigator.of(context).pop(entries[i].path),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('settings-profile-picker-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
