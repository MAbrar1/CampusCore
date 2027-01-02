import 'dart:async';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'crash_policy_repository.dart';

enum _ScreenStatus { loading, ready, offline, error, denied }

/// Super Admin console: one school's crash-reporting policy. The upload route
/// reads the stored row on every request; the client fetches it at startup.
class CrashPolicyScreen extends StatefulWidget {
  const CrashPolicyScreen({
    super.key,
    required this.repository,
    required this.tenantId,
    this.canManage = true,
    this.embedded = false,
  });

  final CrashPolicyRepository repository;
  final String tenantId;
  final bool canManage;
  final bool embedded;

  @override
  State<CrashPolicyScreen> createState() => _CrashPolicyScreenState();
}

class _CrashPolicyScreenState extends State<CrashPolicyScreen> {
  _ScreenStatus _status = _ScreenStatus.loading;
  bool _saved = true;
  bool _allowed = true;
  bool _busy = false;
  String? _errorMessage;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool showLoading = true}) async {
    if (showLoading && mounted) {
      setState(() {
        _status = _ScreenStatus.loading;
        _errorMessage = null;
        _saveError = null;
      });
    }
    try {
      final policy = await widget.repository.fetch(widget.tenantId);
      if (!mounted) return;
      setState(() {
        _saved = policy.allowed;
        _allowed = policy.allowed;
        _status = _ScreenStatus.ready;
        _errorMessage = null;
        _saveError = null;
      });
    } on CrashPolicyAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } on CrashPolicyOfflineException {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.offline;
        _errorMessage = AppLocalizations.of(context).crashPolicyApiUnreachable;
      });
    } on CrashPolicyRequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _status = _ScreenStatus.error;
        _errorMessage = AppLocalizations.of(context).crashPolicyLoadError;
      });
    }
  }

  Future<void> _save() async {
    if (!widget.canManage || _busy || _allowed == _saved) return;
    setState(() {
      _busy = true;
      _saveError = null;
    });
    try {
      final policy = await widget.repository.setAllowed(
        widget.tenantId,
        allowed: _allowed,
      );
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(() {
        _saved = policy.allowed;
        _allowed = policy.allowed;
        _busy = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            policy.allowed
                ? l10n.crashPolicySavedAllowed
                : l10n.crashPolicySavedOff,
          ),
        ),
      );
    } on CrashPolicyAccessDeniedException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = _ScreenStatus.denied;
        _errorMessage = e.message;
      });
    } on CrashPolicyOfflineException {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = _ScreenStatus.offline;
        _errorMessage = AppLocalizations.of(context).crashPolicyApiUnreachable;
      });
    } on CrashPolicyRequestException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _saveError = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _saveError = AppLocalizations.of(context).crashPolicySaveError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final body = switch (_status) {
      _ScreenStatus.loading => const Center(child: CircularProgressIndicator()),
      _ScreenStatus.denied => _StateView(
        icon: Icons.lock_outline,
        title: l10n.crashPolicyDeniedTitle,
        message: _errorMessage ?? l10n.crashPolicyPermissionRequired,
        action: OutlinedButton.icon(
          onPressed: () => unawaited(_load()),
          icon: const Icon(Icons.refresh),
          label: Text(l10n.crashPolicyRecheck),
        ),
      ),
      _ScreenStatus.offline => _StateView(
        icon: Icons.cloud_off_outlined,
        title: l10n.crashPolicyOfflineTitle,
        message: _errorMessage ?? l10n.crashPolicyOfflineBody,
        action: FilledButton.icon(
          onPressed: () => unawaited(_load()),
          icon: const Icon(Icons.refresh),
          label: Text(l10n.crashPolicyRetry),
        ),
      ),
      _ScreenStatus.error => _StateView(
        icon: Icons.error_outline,
        title: l10n.crashPolicyLoadErrorTitle,
        message: _errorMessage ?? l10n.crashPolicySomethingWrong,
        action: FilledButton.icon(
          onPressed: () => unawaited(_load()),
          icon: const Icon(Icons.refresh),
          label: Text(l10n.crashPolicyRetry),
        ),
      ),
      _ScreenStatus.ready => ListView(
        padding: const EdgeInsets.all(CampusCoreSpacing.x4),
        children: [
          Card(
            key: const Key('crash-policy-card'),
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      l10n.crashPolicyCardTitle,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(height: CampusCoreSpacing.x2),
                  Text(l10n.crashPolicyBody, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: CampusCoreSpacing.x3),
                  SwitchListTile(
                    key: const Key('crash-policy-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.crashPolicyAllowTitle),
                    subtitle: Text(
                      _allowed ? l10n.crashPolicyAllowed : l10n.crashPolicyOff,
                    ),
                    value: _allowed,
                    onChanged: widget.canManage && !_busy
                        ? (value) {
                            setState(() {
                              _allowed = value;
                              _saveError = null;
                            });
                          }
                        : null,
                  ),
                  if (!widget.canManage)
                    Padding(
                      padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                      child: Text(
                        l10n.crashPolicyReadOnly,
                        key: const Key('crash-policy-read-only'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (_saveError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          _saveError!,
                          key: const Key('crash-policy-save-error'),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: CampusCoreSpacing.x3),
                  Text(
                    l10n.crashPolicyImmediateNote,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (widget.canManage) ...[
                    const SizedBox(height: CampusCoreSpacing.x4),
                    FilledButton.icon(
                      key: const Key('crash-policy-save'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _busy || _allowed == _saved
                          ? null
                          : () => unawaited(_save()),
                      icon: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.save_outlined),
                      label: Text(l10n.crashPolicySave),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    };
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.crashPolicyTitle),
        actions: [
          IconButton(
            key: const Key('crash-policy-refresh'),
            onPressed: _busy ? null : () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            tooltip: l10n.crashRefresh,
          ),
        ],
      ),
      body: body,
    );
  }
}

class _StateView extends StatelessWidget {
  const _StateView({
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: theme.colorScheme.primary),
              const SizedBox(height: CampusCoreSpacing.x4),
              Text(
                title,
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
              Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              if (action != null) ...[
                const SizedBox(height: CampusCoreSpacing.x4),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}
