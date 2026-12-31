import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'about_models.dart';
import 'about_repository.dart';

typedef ExternalLinkLauncher = Future<void> Function(Uri uri);
typedef ClipboardWriter = Future<void> Function(String text);

Future<void> launchExternalUri(Uri uri) async {
  final String executable;
  final List<String> arguments;
  switch (Platform.operatingSystem) {
    case 'windows':
      executable = 'cmd.exe';
      arguments = <String>['/c', 'start', '', uri.toString()];
    case 'macos':
      executable = 'open';
      arguments = <String>[uri.toString()];
    case 'linux':
      executable = 'xdg-open';
      arguments = <String>[uri.toString()];
    default:
      throw UnsupportedError(
        'no URI launcher for ${Platform.operatingSystem}',
      );
  }
  final result = await Process.run(executable, arguments);
  if (result.exitCode != 0) {
    throw StateError('launcher exited ${result.exitCode}');
  }
}

/// Shows the About, licence and system information dialog (AP-04).
Future<void> showAboutCampusCoreDialog(
  BuildContext context, {
  required AboutInfoRepository repository,
  ExternalLinkLauncher? launcher,
  ClipboardWriter? clipboardWriter,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => CampusCoreAboutDialog(
      repository: repository,
      launcher: launcher,
      clipboardWriter: clipboardWriter,
    ),
  );
}

/// Dialog content: version, build, channel, licence, real trial state,
/// update status, workspace health and clickable support/privacy links.
class CampusCoreAboutDialog extends StatefulWidget {
  const CampusCoreAboutDialog({
    super.key,
    required this.repository,
    this.launcher,
    this.clipboardWriter,
  });

  final AboutInfoRepository repository;
  final ExternalLinkLauncher? launcher;
  final ClipboardWriter? clipboardWriter;

  @override
  State<CampusCoreAboutDialog> createState() => _CampusCoreAboutDialogState();
}

class _CampusCoreAboutDialogState extends State<CampusCoreAboutDialog> {
  AboutInfo? _info;
  String? _error;
  bool _loading = true;
  bool _copied = false;

  ExternalLinkLauncher get _launch => widget.launcher ?? launchExternalUri;
  ClipboardWriter get _clipboard =>
      widget.clipboardWriter ??
      (text) => Clipboard.setData(ClipboardData(text: text));

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await widget.repository.load();
      if (!mounted) return;
      setState(() {
        _info = info;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'System information could not be read.';
      });
    }
  }

  Future<void> _copySummary() async {
    final info = _info;
    if (info == null) return;
    await _clipboard(info.summaryText);
    if (!mounted) return;
    setState(() => _copied = true);
  }

  Future<void> _openLink(Uri uri) async {
    try {
      await _launch(uri);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not open $uri')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = _info;
    return Dialog(
      key: const Key('about-dialog'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.info_outline, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'About CampusCore',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    key: const Key('about-close'),
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _error!,
                    key: const Key('about-error'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                )
              else if (info != null)
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _row('Version', info.build.version,
                            key: const Key('about-version')),
                        _row('Build', info.build.build,
                            key: const Key('about-build')),
                        _row('Channel', info.build.channel,
                            key: const Key('about-channel')),
                        _row('Licence', info.build.licence,
                            key: const Key('about-licence')),
                        const Divider(),
                        _row(
                          'Trial state',
                          info.trialLabel,
                          key: const Key('about-trial-state'),
                          detail: info.trialDetail,
                        ),
                        _row(
                          'Update status',
                          info.update.label,
                          key: const Key('about-update-status'),
                        ),
                        _row(
                          'Workspace health',
                          info.health.label,
                          key: const Key('about-workspace-health'),
                        ),
                        const Divider(),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            TextButton.icon(
                              key: const Key('about-support-link'),
                              onPressed: () => _openLink(info.supportUri),
                              icon: const Icon(Icons.support_agent, size: 18),
                              label: const Text('Support'),
                            ),
                            TextButton.icon(
                              key: const Key('about-privacy-link'),
                              onPressed: () => _openLink(info.privacyUri),
                              icon: const Icon(Icons.privacy_tip_outlined,
                                  size: 18),
                              label: const Text('Privacy policy'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Support: ${info.supportUri}',
                          style: theme.textTheme.bodySmall,
                        ),
                        Text(
                          'Privacy: ${info.privacyUri}',
                          style: theme.textTheme.bodySmall,
                        ),
                        if (_copied)
                          Text(
                            'System summary copied. No secrets are included.',
                            key: const Key('about-copied'),
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton.icon(
                    key: const Key('about-copy-summary'),
                    onPressed: info == null ? null : _copySummary,
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy system summary'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    key: const Key('about-ok'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(
    String label,
    String value, {
    Key? key,
    String detail = '',
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          Text(value, key: key, style: theme.textTheme.bodyMedium),
          if (detail.isNotEmpty)
            Text(detail, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}
