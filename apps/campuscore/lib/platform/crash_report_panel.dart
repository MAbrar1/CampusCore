import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'crash_report_consent.dart';
import 'crash_report_log.dart';
import 'os_support.dart';
import 'os_support_text.dart';
import 'unsupported_feature_notice.dart';

const Size _touchTarget = Size(48, 48);

/// Supplies the workspace-backed crash-report consent store and log.
class CrashReportScope extends InheritedWidget {
  const CrashReportScope({
    super.key,
    this.consentStore,
    this.log,
    required super.child,
  });

  final CrashReportConsentStore? consentStore;
  final CrashLog? log;

  static CrashReportScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CrashReportScope>();

  @override
  bool updateShouldNotify(CrashReportScope oldWidget) =>
      consentStore != oldWidget.consentStore || log != oldWidget.log;
}

/// Shows the one-time crash-report consent dialog at startup when the stored
/// choice is undecided.
///
/// The dialog is shown once per app run and needs a [CrashReportScope] with a
/// consent store. Without a workspace store nothing is shown. The choice is
/// saved in `workspace_meta`; no report is sent here.
class CrashConsentStartupPrompt extends StatefulWidget {
  const CrashConsentStartupPrompt({
    super.key,
    required this.navigatorKey,
    required this.child,
    this.deviceOs,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  /// Device facts for the AP-11 gate. A limited device keeps the local log and
  /// is not asked for upload consent.
  final DeviceOs? deviceOs;

  @override
  State<CrashConsentStartupPrompt> createState() =>
      _CrashConsentStartupPromptState();
}

class _CrashConsentStartupPromptState extends State<CrashConsentStartupPrompt> {
  bool _scheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scheduled) return;
    _scheduled = true;
    final store = CrashReportScope.maybeOf(context)?.consentStore;
    if (store == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybePrompt(store));
  }

  void _maybePrompt(CrashReportConsentStore store) {
    if (!mounted) return;
    if (platformFeatureLimit(widget.deviceOs, PlatformFeature.crashReporting) !=
        null) {
      return;
    }
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null) return;
    CrashConsentState state;
    try {
      state = store.read();
    } catch (_) {
      return;
    }
    if (state != CrashConsentState.undecided) return;
    unawaited(
      showDialog<void>(
        context: navigator.context,
        barrierDismissible: false,
        builder: (_) => _StartupConsentDialog(store: store),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _StartupConsentDialog extends StatefulWidget {
  const _StartupConsentDialog({required this.store});

  final CrashReportConsentStore store;

  @override
  State<_StartupConsentDialog> createState() => _StartupConsentDialogState();
}

class _StartupConsentDialogState extends State<_StartupConsentDialog> {
  String? _error;

  void _choose(CrashConsentState next) {
    try {
      widget.store.record(next);
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(() {
        _error = l10n.crashSaveError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      child: Semantics(
        namesRoute: true,
        child: AlertDialog(
          key: const Key('crash-startup-consent-dialog'),
          title: Text(l10n.crashTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.crashStartupBody),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 8),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    key: const Key('crash-startup-consent-error'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              key: const Key('crash-startup-consent-deny'),
              style: TextButton.styleFrom(minimumSize: _touchTarget),
              onPressed: () => _choose(CrashConsentState.denied),
              child: Text(l10n.crashDeny),
            ),
            FilledButton(
              key: const Key('crash-startup-consent-allow'),
              style: FilledButton.styleFrom(minimumSize: _touchTarget),
              onPressed: () => _choose(CrashConsentState.granted),
              child: Text(l10n.crashAllow),
            ),
          ],
        ),
      ),
    );
  }
}

typedef CrashLogReader = Future<List<CrashLogEntry>> Function();
typedef CrashLogExporter = Future<String?> Function(
  String contents,
  String suggestedName,
);

Future<String?> _saveCrashLogExport(
  String contents,
  String suggestedName,
) async {
  final location = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: const <XTypeGroup>[
      XTypeGroup(label: 'JSON Lines', extensions: <String>['jsonl', 'json']),
    ],
  );
  if (location == null) return null;
  await File(location.path).writeAsString(contents, flush: true);
  return location.path;
}

/// Settings panel for AP-05: ask for crash-report consent and show the local
/// and sent logs.
///
/// The prompt is shown while the stored choice is undecided. Allow and Deny
/// save the choice through [CrashReportConsentStore] in `workspace_meta`. No
/// report is sent from this panel. Clearing removes the local log files.
class CrashReportPanel extends StatefulWidget {
  const CrashReportPanel({
    super.key,
    this.consentStore,
    this.log,
    this.readLocalLog,
    this.readSentLog,
    this.clearLog,
    this.exportLog,
    this.deviceOs,
  });

  final CrashReportConsentStore? consentStore;
  final CrashLog? log;
  final CrashLogReader? readLocalLog;
  final CrashLogReader? readSentLog;
  final Future<void> Function()? clearLog;

  /// Saves the redacted log export and returns the saved path, or null when
  /// cancelled. Null uses the platform save dialog and a UTF-8 JSONL file.
  final CrashLogExporter? exportLog;

  /// Device facts for the AP-11 gate. A limited device shows only the local
  /// diagnostic log and no consent controls or sent log.
  final DeviceOs? deviceOs;

  @override
  State<CrashReportPanel> createState() => _CrashReportPanelState();
}

class _CrashReportPanelState extends State<CrashReportPanel> {
  CrashReportConsentStore? _consentStore;
  CrashLog? _log;
  bool _resolved = false;
  CrashConsentState? _state;
  List<CrashLogEntry>? _local;
  List<CrashLogEntry>? _sent;
  String? _error;
  String? _exportNotice;
  bool _loadingLogs = true;
  bool _exporting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_resolved) return;
    _resolved = true;
    final scope = CrashReportScope.maybeOf(context);
    _consentStore = widget.consentStore ?? scope?.consentStore;
    _log = widget.log ?? scope?.log;
    _readConsent();
    unawaited(_loadLogs());
  }

  void _readConsent() {
    final store = _consentStore;
    if (store == null) return;
    try {
      _state = store.read();
      _error = null;
    } catch (_) {
      _state = null;
      if (!mounted) return;
      _error = AppLocalizations.of(context).crashReadChoiceError;
    }
  }

  Future<List<CrashLogEntry>> _readLocalEntries() async {
    final reader = widget.readLocalLog;
    if (reader != null) return reader();
    final log = _log;
    if (log == null) return const <CrashLogEntry>[];
    return log.read();
  }

  Future<List<CrashLogEntry>> _readSentEntries() async {
    final reader = widget.readSentLog;
    if (reader != null) return reader();
    final log = _log;
    if (log == null) return const <CrashLogEntry>[];
    return log.readSent();
  }

  Future<void> _loadLogs({bool markLoading = false}) async {
    if (markLoading) {
      setState(() {
        _loadingLogs = true;
      });
    }
    try {
      final local = await _readLocalEntries();
      final sent = await _readSentEntries();
      if (!mounted) return;
      setState(() {
        _local = local;
        _sent = sent;
        _loadingLogs = false;
        _error = null;
        _exportNotice = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = AppLocalizations.of(context).crashReadLogsError;
        _loadingLogs = false;
      });
    }
  }

  Future<void> _refresh() async {
    _readConsent();
    final consentError = _error;
    await _loadLogs(markLoading: true);
    if (!mounted || consentError == null) return;
    setState(() => _error = consentError);
  }

  bool get _canClear => widget.clearLog != null || _log != null;

  bool get _canExport => (_local?.isNotEmpty ?? false) && !_loadingLogs;

  String _redactedLine(CrashLogEntry entry) {
    final map = Map<String, Object?>.from(entry.toJson());
    final stack = map['stackTrace'];
    if (stack is String) map['stackTrace'] = redactStackTrace(stack);
    return '${jsonEncode(map)}\n';
  }

  Future<void> _exportLogs() async {
    if (_loadingLogs || _exporting || !_canExport) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _exporting = true;
      _error = null;
      _exportNotice = null;
    });
    try {
      final String contents;
      final log = _log;
      if (widget.readLocalLog == null && log != null) {
        contents = await log.exportRedacted(redact: redactStackTrace);
      } else {
        contents = (await _readLocalEntries()).map(_redactedLine).join();
      }
      if (contents.trim().isEmpty) {
        if (!mounted) return;
        setState(() => _exporting = false);
        return;
      }
      final exporter = widget.exportLog ?? _saveCrashLogExport;
      final path = await exporter(contents, 'campuscore-crash-log.jsonl');
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _exportNotice = path == null || path.trim().isEmpty
            ? null
            : l10n.crashExportSaved(path);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _error = l10n.crashExportError;
      });
    }
  }

  Future<void> _clearLogs() async {
    if (_loadingLogs || !_canClear) return;
    setState(() {
      _loadingLogs = true;
      _error = null;
    });
    try {
      final clear = widget.clearLog;
      if (clear != null) {
        await clear();
      } else {
        await _log!.clear();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = AppLocalizations.of(context).crashClearError;
        _loadingLogs = false;
      });
      return;
    }
    if (!mounted) return;
    await _loadLogs(markLoading: true);
  }

  void _choose(CrashConsentState next) {
    final store = _consentStore;
    if (store == null) return;
    try {
      store.record(next);
      setState(() {
        _state = next;
        _error = null;
      });
    } catch (_) {
      setState(() {
        _error = AppLocalizations.of(context).crashSaveError;
      });
    }
  }

  Widget _logList(
    ThemeData theme,
    AppLocalizations l10n, {
    required List<CrashLogEntry>? entries,
    required String prefix,
    required String emptyKey,
    required String emptyText,
  }) {
    if (entries == null) {
      return Semantics(
        liveRegion: true,
        child: Text(
          l10n.crashLoadingLog,
          key: Key('$prefix-loading'),
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    if (entries.isEmpty) {
      return Semantics(
        liveRegion: true,
        child: Text(
          emptyText,
          key: Key(emptyKey),
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    final children = <Widget>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      children.add(
        Semantics(
          container: true,
          child: Padding(
            key: Key('$prefix-$i'),
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${entry.kind.name} · '
                  '${l10n.crashBuildLabel(entry.buildId)}',
                  style: theme.textTheme.bodyMedium,
                ),
                if (entry.errorType != null)
                  Text(
                    l10n.crashTypeLabel(entry.errorType!),
                    style: theme.textTheme.bodySmall,
                  ),
                if (entry.reason != null)
                  Text(
                    l10n.crashReasonLabel(entry.reason!),
                    style: theme.textTheme.bodySmall,
                  ),
                if (entry.durationMs != null)
                  Text(
                    l10n.crashDurationLabel(entry.durationMs!),
                    style: theme.textTheme.bodySmall,
                  ),
                if (entry.stackTrace != null)
                  Text(
                    entry.stackTrace!,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
              ],
            ),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final store = _consentStore;
    final state = _state;
    final limit = platformFeatureLimit(
      widget.deviceOs,
      PlatformFeature.crashReporting,
    );
    return Semantics(
      container: true,
      child: Card(
        key: const Key('crash-report-card'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        l10n.crashPanelTitle,
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('crash-log-clear'),
                    style: TextButton.styleFrom(minimumSize: _touchTarget),
                    onPressed: _loadingLogs || !_canClear ? null : _clearLogs,
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text(l10n.crashClearLog),
                  ),
                  TextButton.icon(
                    key: const Key('crash-log-refresh'),
                    style: TextButton.styleFrom(minimumSize: _touchTarget),
                    onPressed: _loadingLogs ? null : _refresh,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text(l10n.crashRefresh),
                  ),
                ],
              ),
              if (limit != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: UnsupportedFeatureNotice(
                    key: const Key('crash-report-notice'),
                    title: localizedFeatureTitle(
                      l10n,
                      PlatformFeature.crashReporting,
                    ),
                    message: localizedFeatureUnavailableMessage(
                      l10n,
                      PlatformFeature.crashReporting,
                      limit,
                    ),
                    alternativeLabel: localizedFeatureAlternative(
                      l10n,
                      PlatformFeature.crashReporting,
                    ),
                  ),
                )
              else if (store == null || state == null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.crashUnavailable,
                    key: const Key('crash-consent-unavailable'),
                    style: theme.textTheme.bodyMedium,
                  ),
                )
              else ...[
                if (state == CrashConsentState.undecided)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      l10n.crashConsentPrompt,
                      key: const Key('crash-consent-prompt'),
                      style: theme.textTheme.bodyMedium,
                    ),
                  )
                else
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      state == CrashConsentState.granted
                          ? l10n.crashConsentAllowed
                          : l10n.crashConsentOff,
                      key: const Key('crash-consent-status'),
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      key: const Key('crash-consent-allow'),
                      style: FilledButton.styleFrom(minimumSize: _touchTarget),
                      onPressed: state == CrashConsentState.granted
                          ? null
                          : () => _choose(CrashConsentState.granted),
                      child: Text(l10n.crashAllow),
                    ),
                    OutlinedButton(
                      key: const Key('crash-consent-deny'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: _touchTarget,
                      ),
                      onPressed: state == CrashConsentState.denied
                          ? null
                          : () => _choose(CrashConsentState.denied),
                      child: Text(l10n.crashDeny),
                    ),
                  ],
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _error!,
                      key: const Key('crash-report-error'),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ),
              const Divider(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(
                        l10n.crashLocalLog,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('crash-log-export'),
                    style: TextButton.styleFrom(minimumSize: _touchTarget),
                    onPressed: _canExport && !_exporting ? _exportLogs : null,
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: Text(l10n.crashExportLog),
                  ),
                ],
              ),
              if (_exportNotice != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _exportNotice!,
                      key: const Key('crash-log-export-notice'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              _logList(
                theme,
                l10n,
                entries: _local,
                prefix: 'crash-log-local',
                emptyKey: 'crash-log-local-empty',
                emptyText: l10n.crashNoLocal,
              ),
              if (limit == null) ...[
                const SizedBox(height: 12),
                Semantics(
                  header: true,
                  child: Text(
                    l10n.crashSentLog,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                const SizedBox(height: 4),
                _logList(
                  theme,
                  l10n,
                  entries: _sent,
                  prefix: 'crash-log-sent',
                  emptyKey: 'crash-log-sent-empty',
                  emptyText: l10n.crashNoSent,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
