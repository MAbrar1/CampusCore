import 'dart:async';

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
        _errorMessage = 'The console API is unreachable.';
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
        _errorMessage = 'Failed to load the crash-reporting policy.';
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
      setState(() {
        _saved = policy.allowed;
        _allowed = policy.allowed;
        _busy = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            policy.allowed
                ? 'Crash reporting allowed for this school.'
                : 'Crash reporting turned off for this school.',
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
        _errorMessage = 'The console API is unreachable.';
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
        _saveError = 'Could not save the crash-reporting policy.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final body = switch (_status) {
      _ScreenStatus.loading => const Center(child: CircularProgressIndicator()),
      _ScreenStatus.denied => _StateView(
        icon: Icons.lock_outline,
        title: 'Access denied',
        message: _errorMessage ?? 'Crash-policy permission is required.',
        action: OutlinedButton.icon(
          onPressed: () => unawaited(_load()),
          icon: const Icon(Icons.refresh),
          label: const Text('Recheck access'),
        ),
      ),
      _ScreenStatus.offline => _StateView(
        icon: Icons.cloud_off_outlined,
        title: 'Console API offline',
        message:
            _errorMessage ??
            'Check the connection and try again. No policy change was saved.',
        action: FilledButton.icon(
          onPressed: () => unawaited(_load()),
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
        ),
      ),
      _ScreenStatus.error => _StateView(
        icon: Icons.error_outline,
        title: 'Unable to load the crash-reporting policy',
        message: _errorMessage ?? 'Something went wrong.',
        action: FilledButton.icon(
          onPressed: () => unawaited(_load()),
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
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
                      'Crash reporting policy',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  const SizedBox(height: CampusCoreSpacing.x2),
                  Text(
                    'Allow CampusCore to accept redacted crash reports from '
                    'this school. Reports contain only the build, error type '
                    'and redacted stack text. No personal, school or financial '
                    'data is sent.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: CampusCoreSpacing.x3),
                  SwitchListTile(
                    key: const Key('crash-policy-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Allow crash uploads'),
                    subtitle: Text(
                      _allowed
                          ? 'Crash reporting is allowed for this school.'
                          : 'Crash reporting is off for this school.',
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
                        'Read-only access. A platform operator with '
                        'crash-policy manage permission can change this.',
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
                    'The upload route applies a change immediately. Clients '
                    'read the policy at their next start.',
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
                      label: const Text('Save policy'),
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
        title: const Text('Crash policy'),
        actions: [
          IconButton(
            key: const Key('crash-policy-refresh'),
            onPressed: _busy ? null : () => unawaited(_load()),
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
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
