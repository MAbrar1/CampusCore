import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'notification_preferences.dart';
import 'permission_rationale.dart';

/// Permission rationale and notification preference centre (AP-10).
///
/// Per-category switches are saved as they change. School-critical alerts are
/// marked and always on. Quiet hours use local time and may cross midnight.
class NotificationPreferenceCentreScreen extends StatefulWidget {
  const NotificationPreferenceCentreScreen({
    super.key,
    required this.controller,
    this.permissionController,
  });

  final NotificationPreferenceController controller;
  final PermissionRationaleController? permissionController;

  @override
  State<NotificationPreferenceCentreScreen> createState() =>
      _NotificationPreferenceCentreScreenState();
}

class _NotificationPreferenceCentreScreenState
    extends State<NotificationPreferenceCentreScreen> {
  late final TextEditingController _quietStart;
  late final TextEditingController _quietEnd;
  bool _busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _quietStart = TextEditingController(
      text: formatQuietTime(widget.controller.preferences.quietStartMinutes),
    );
    _quietEnd = TextEditingController(
      text: formatQuietTime(widget.controller.preferences.quietEndMinutes),
    );
    if (!widget.controller.loaded) {
      unawaited(widget.controller.load());
    }
  }

  @override
  void dispose() {
    _quietStart.dispose();
    _quietEnd.dispose();
    super.dispose();
  }

  Future<void> _saveQuietHours() async {
    final start = parseQuietTime(_quietStart.text);
    final end = parseQuietTime(_quietEnd.text);
    if (start == null || end == null) {
      setState(() => _notice = 'Use 24-hour HH:mm, for example 22:00.');
      return;
    }
    await widget.controller.setQuietHours(startMinutes: start, endMinutes: end);
    if (!mounted) return;
    setState(() {
      _notice = widget.controller.error ??
          'Quiet hours saved. [${formatQuietTime(start)} to ${formatQuietTime(end)}]';
    });
  }

  Future<void> _checkNotificationsPermission() async {
    final permissions = widget.permissionController;
    if (permissions == null) return;
    setState(() => _busy = true);
    final granted = await permissions.requestWhenNeeded(
      PermissionKind.notifications,
      showRationale: (rationale) async {
        if (!mounted) return false;
        final result = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            key: const Key('notif-permission-rationale'),
            title: Text(rationale.title),
            content: Text(rationale.reason),
            actions: [
              TextButton(
                key: const Key('notif-rationale-not-now'),
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Not now'),
              ),
              FilledButton(
                key: const Key('notif-rationale-continue'),
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Continue'),
              ),
            ],
          ),
        );
        return result == true;
      },
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _notice = granted
          ? 'OS notifications are allowed.'
          : permissions.fallbackMessage(PermissionKind.notifications);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final prefs = widget.controller.preferences;
        return ListView(
          key: const Key('notification-preferences'),
          padding: const EdgeInsets.all(24),
          children: [
            Text('Notification preferences', style: theme.textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              'Choose which alerts you get. School-critical alerts are marked and always delivered.',
              style: theme.textTheme.bodyMedium,
            ),
            if (widget.controller.error != null) ...[
              const SizedBox(height: 8),
              Text(
                widget.controller.error!,
                key: const Key('notif-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ],
            if (_notice != null) ...[
              const SizedBox(height: 8),
              Text(
                _notice!,
                key: const Key('notif-notice'),
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    for (final category in NotificationCategory.values)
                      SwitchListTile(
                        key: Key('notif-toggle-${category.wire}'),
                        title: Text(category.label),
                        subtitle: Text(
                          category.isSchoolCritical
                              ? 'School-critical · always on, even in quiet hours'
                              : 'Standard alert category',
                        ),
                        value: prefs.isEnabled(category),
                        onChanged: category.isSchoolCritical
                            ? null
                            : (value) => unawaited(
                                  widget.controller.setCategory(category, value),
                                ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Quiet hours', style: theme.textTheme.titleMedium),
                    SwitchListTile(
                      key: const Key('notif-quiet-enabled'),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Pause non-critical alerts'),
                      subtitle: const Text(
                        'Local time. School-critical alerts still arrive.',
                      ),
                      value: prefs.quietHoursEnabled,
                      onChanged: (value) => unawaited(
                        widget.controller.setQuietHoursEnabled(value),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const Key('notif-quiet-start'),
                            controller: _quietStart,
                            enabled: prefs.quietHoursEnabled,
                            decoration: const InputDecoration(
                              labelText: 'Start (HH:mm)',
                              prefixIcon: Icon(Icons.bedtime_outlined),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            key: const Key('notif-quiet-end'),
                            controller: _quietEnd,
                            enabled: prefs.quietHoursEnabled,
                            decoration: const InputDecoration(
                              labelText: 'End (HH:mm)',
                              prefixIcon: Icon(Icons.wb_sunny_outlined),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton(
                        key: const Key('notif-save'),
                        onPressed: _saveQuietHours,
                        child: const Text('Save quiet hours'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (widget.permissionController != null) ...[
              const SizedBox(height: 16),
              Card(
                child: ListTile(
                  title: const Text('Notification permission'),
                  subtitle: Text(
                    widget.permissionController!.fallbackMessage(
                      PermissionKind.notifications,
                    ),
                  ),
                  trailing: FilledButton(
                    key: const Key('notif-permission-request'),
                    onPressed: _busy ? null : _checkNotificationsPermission,
                    child: const Text('Check permission'),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Dialog wrapper used by the app header on every screen.
class NotificationPreferenceCentreDialog extends StatelessWidget {
  const NotificationPreferenceCentreDialog({
    super.key,
    required this.controller,
    this.permissionController,
  });

  final NotificationPreferenceController controller;
  final PermissionRationaleController? permissionController;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      key: const Key('notification-preferences-dialog'),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 720),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Notification preference centre'),
                  ),
                  IconButton(
                    key: const Key('notif-close'),
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: NotificationPreferenceCentreScreen(
                controller: controller,
                permissionController: permissionController,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
