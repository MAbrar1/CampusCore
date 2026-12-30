import 'dart:io';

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

/// Supplies the workspace-backed settings profile store to the widget tree.
class SettingsProfileStoreScope extends InheritedWidget {
  const SettingsProfileStoreScope({
    super.key,
    this.store,
    required super.child,
  });

  final SettingsProfileStore? store;

  static SettingsProfileStore? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<SettingsProfileStoreScope>()
      ?.store;

  @override
  bool updateShouldNotify(SettingsProfileStoreScope oldWidget) =>
      store != oldWidget.store;
}

/// Settings panel for AP-06: export the non-secret profile, load an incoming
/// file, show the difference, and save only after explicit confirmation.
///
/// When [store] is supplied or a [SettingsProfileStoreScope] is above this
/// panel, reads and confirmed imports use `workspace_meta`. Without a store, the
/// profile stays in this panel for the current session.
/// A native file picker is not wired; the path field takes a local file path.
/// Tests inject [readFile] and [writeFile] instead of touching the file system.
class SettingsProfilePanel extends StatefulWidget {
  const SettingsProfilePanel({
    super.key,
    this.store,
    this.initialProfile = const SettingsProfile(),
    this.initialFilePath = '',
    this.readFile,
    this.writeFile,
  });

  final SettingsProfileStore? store;
  final SettingsProfile initialProfile;
  final String initialFilePath;
  final SettingsProfileFileReader? readFile;
  final SettingsProfileFileWriter? writeFile;

  @override
  State<SettingsProfilePanel> createState() => _SettingsProfilePanelState();
}

class _SettingsProfilePanelState extends State<SettingsProfilePanel> {
  late final TextEditingController _path;
  late SettingsProfile _profile;
  SettingsProfileStore? _store;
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
    final store = widget.store ?? SettingsProfileStoreScope.maybeOf(context);
    _store = store;
    if (store == null) return;
    try {
      _profile = store.read();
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
          ? store.previewImport(raw)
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
