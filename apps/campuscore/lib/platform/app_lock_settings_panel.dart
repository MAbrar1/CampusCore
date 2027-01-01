import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:material_ui/material_ui.dart';

import 'app_lock.dart';
import 'os_support.dart';
import 'os_support_text.dart';
import 'unsupported_feature_notice.dart';

const List<int> _idleMinuteOptions = <int>[1, 5, 10, 15, 30, 60];

/// App lock controls for the signed-in person, with the school idle timeout.
///
/// A person can enable the lock, set or change the PIN and choose biometrics.
/// The idle time is edited only when [canSetIdleTimeout] is true; otherwise the
/// school-set value is shown read-only.
class AppLockSettingsPanel extends StatefulWidget {
  const AppLockSettingsPanel({
    super.key,
    required this.controller,
    this.canSetIdleTimeout = false,
    this.deviceOs,
  });

  final AppLockController controller;
  final bool canSetIdleTimeout;

  /// Device facts for the AP-11 biometric gate. PIN and recovery-code unlock
  /// stay available when biometrics are refused. Null keeps direct use ungated.
  final DeviceOs? deviceOs;

  @override
  State<AppLockSettingsPanel> createState() => _AppLockSettingsPanelState();
}

class _AppLockSettingsPanelState extends State<AppLockSettingsPanel> {
  final TextEditingController _pin = TextEditingController();
  final TextEditingController _confirmPin = TextEditingController();
  final TextEditingController _currentPin = TextEditingController();
  final TextEditingController _newPin = TextEditingController();

  bool _biometricChoice = true;
  bool _busy = false;
  String? _error;
  String? _message;
  late int _idleMinutes;

  @override
  void initState() {
    super.initState();
    _idleMinutes = _initialIdleMinutes();
    _biometricChoice = widget.controller.biometricEnabled;
  }

  @override
  void dispose() {
    _pin.dispose();
    _confirmPin.dispose();
    _currentPin.dispose();
    _newPin.dispose();
    super.dispose();
  }

  bool _biometricsAvailable() =>
      widget.controller.biometricAvailable &&
      platformFeatureLimit(
        widget.deviceOs,
        PlatformFeature.biometricAppLock,
      ) ==
          null;

  int _initialIdleMinutes() {
    final minutes = widget.controller.idleTimeout.inMinutes;
    return minutes > 0 ? minutes : 5;
  }

  List<int> _idleOptions() {
    final values = <int>{..._idleMinuteOptions, _idleMinutes}.toList()..sort();
    return values;
  }

  String _idleLabel(int minutes) {
    if (minutes == 1) return '1 minute';
    if (minutes == 60) return '1 hour';
    return '$minutes minutes';
  }

  String _currentIdleLabel() {
    final timeout = widget.controller.idleTimeout;
    if (timeout.inSeconds % 60 == 0) {
      return _idleLabel(timeout.inMinutes);
    }
    return '${timeout.inSeconds} seconds';
  }

  Future<void> _enableLock() async {
    if (_busy) return;
    final pin = _pin.text.trim();
    final confirm = _confirmPin.text.trim();
    if (pin.length < 4 || pin.length > 64) {
      setState(() {
        _error = 'PIN must have 4 to 64 characters.';
        _message = null;
      });
      return;
    }
    if (pin != confirm) {
      setState(() {
        _error = 'The PIN and confirmation do not match.';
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
      await widget.controller.enableLock(
        pin: pin,
        biometricEnabled: _biometricChoice && _biometricsAvailable(),
      );
      if (!mounted) return;
      _pin.clear();
      _confirmPin.clear();
      setState(() {
        _busy = false;
        _message = 'App lock enabled.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$error';
      });
    }
  }

  Future<void> _changePin() async {
    if (_busy) return;
    final current = _currentPin.text.trim();
    final next = _newPin.text.trim();
    final confirm = _confirmPin.text.trim();
    if (next.length < 4 || next.length > 64) {
      setState(() {
        _error = 'PIN must have 4 to 64 characters.';
        _message = null;
      });
      return;
    }
    if (next != confirm) {
      setState(() {
        _error = 'The PIN and confirmation do not match.';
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
      final result = await widget.controller.changePin(
        currentPin: current,
        newPin: next,
      );
      if (!mounted) return;
      if (result == PinUnlockResult.unlocked) {
        _currentPin.clear();
        _newPin.clear();
        _confirmPin.clear();
      }
      setState(() {
        _busy = false;
        if (result == PinUnlockResult.unlocked) {
          _message = 'PIN changed.';
        } else {
          _error = widget.controller.error ?? 'The PIN was not changed.';
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$error';
      });
    }
  }

  Future<void> _setBiometrics(bool enabled) async {
    setState(() {
      _biometricChoice = enabled;
      _error = null;
      _message = null;
    });
    if (!widget.controller.enabled) return;
    setState(() => _busy = true);
    await widget.controller.setBiometricEnabled(enabled);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = enabled
          ? 'Biometric unlock is on.'
          : 'Biometric unlock is off. PIN unlock still works.';
    });
  }

  Future<void> _disableLock() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    await widget.controller.disableLock();
    if (!mounted) return;
    _currentPin.clear();
    _newPin.clear();
    _confirmPin.clear();
    setState(() {
      _busy = false;
      _message = 'App lock is off.';
    });
  }

  Future<void> _saveIdleTimeout() async {
    if (_busy || !widget.canSetIdleTimeout) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await widget.controller.setIdleTimeout(Duration(minutes: _idleMinutes));
      if (!mounted) return;
      setState(() {
        _busy = false;
        _message = 'Idle timeout saved: ${_idleLabel(_idleMinutes)}.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final l10n = AppLocalizations.of(context);
        final controller = widget.controller;
        final enabled = controller.enabled;
        final biometricLimit = platformFeatureLimit(
          widget.deviceOs,
          PlatformFeature.biometricAppLock,
        );
        final biometricAvailable =
            controller.biometricAvailable && biometricLimit == null;
        return Column(
          key: const Key('app-lock-settings-panel'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              enabled ? 'App lock is on' : 'App lock is off',
              key: const Key('app-lock-status'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              enabled
                  ? 'Unlock with your PIN. Biometrics are an optional shortcut and never replace the PIN.'
                  : 'Turn on the lock to ask for a PIN when the app opens or after the idle time.',
              style: theme.textTheme.bodySmall,
            ),
            if (biometricLimit != null) ...[
              const SizedBox(height: 8),
              UnsupportedFeatureNotice(
                key: const Key('app-lock-biometric-notice'),
                title: localizedFeatureTitle(
                  l10n,
                  PlatformFeature.biometricAppLock,
                ),
                message: localizedFeatureUnavailableMessage(
                  l10n,
                  PlatformFeature.biometricAppLock,
                  biometricLimit,
                ),
                alternativeLabel: localizedFeatureAlternative(
                  l10n,
                  PlatformFeature.biometricAppLock,
                ),
              ),
            ],
            const SizedBox(height: 12),
            if (!enabled) ...[
              TextField(
                key: const Key('app-lock-set-pin'),
                controller: _pin,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'New PIN (4 to 64 characters)',
                  prefixIcon: Icon(Icons.pin_outlined),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('app-lock-confirm-pin'),
                controller: _confirmPin,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Confirm PIN',
                  prefixIcon: Icon(Icons.pin_outlined),
                ),
              ),
              const SizedBox(height: 4),
              SwitchListTile(
                key: const Key('app-lock-biometric-toggle'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Use biometrics'),
                subtitle: Text(
                  biometricAvailable
                      ? 'Allow fingerprint, Face ID, Touch ID or Windows Hello.'
                      : 'No biometric unlock is available on this device.',
                  key: const Key('app-lock-biometric-availability'),
                ),
                value: _biometricChoice && biometricAvailable,
                onChanged: biometricAvailable && !_busy
                    ? (value) {
                        setState(() => _biometricChoice = value);
                      }
                    : null,
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('app-lock-enable'),
                onPressed: _busy ? null : _enableLock,
                icon: const Icon(Icons.lock),
                label: const Text('Enable app lock'),
              ),
            ] else ...[
              SwitchListTile(
                key: const Key('app-lock-biometric-toggle'),
                contentPadding: EdgeInsets.zero,
                title: const Text('Use biometrics'),
                subtitle: Text(
                  biometricAvailable
                      ? 'Allow fingerprint, Face ID, Touch ID or Windows Hello.'
                      : 'No biometric unlock is available on this device.',
                  key: const Key('app-lock-biometric-availability'),
                ),
                value: controller.biometricEnabled && biometricAvailable,
                onChanged: biometricAvailable && !_busy
                    ? (value) {
                        _biometricChoice = value;
                        _setBiometrics(value);
                      }
                    : null,
              ),
              const SizedBox(height: 12),
              Text('Change PIN', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              TextField(
                key: const Key('app-lock-current-pin'),
                controller: _currentPin,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Current PIN',
                  prefixIcon: Icon(Icons.lock_outline),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('app-lock-new-pin'),
                controller: _newPin,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'New PIN (4 to 64 characters)',
                  prefixIcon: Icon(Icons.pin_outlined),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('app-lock-confirm-pin'),
                controller: _confirmPin,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Confirm new PIN',
                  prefixIcon: Icon(Icons.pin_outlined),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('app-lock-change-pin'),
                onPressed: _busy ? null : _changePin,
                icon: const Icon(Icons.password),
                label: const Text('Change PIN'),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                key: const Key('app-lock-disable'),
                onPressed: _busy ? null : _disableLock,
                icon: const Icon(Icons.lock_open),
                label: const Text('Turn off app lock'),
              ),
            ],
            const Divider(height: 24),
            Text('School idle timeout', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              'Current: ${_currentIdleLabel()}. The app locks after this much time without activity.',
              key: const Key('app-lock-idle-current'),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (widget.canSetIdleTimeout) ...[
              DropdownButtonFormField<int>(
                key: const ValueKey('app-lock-idle-timeout'),
                initialValue: _idleMinutes,
                decoration: const InputDecoration(
                  labelText: 'Idle timeout',
                  prefixIcon: Icon(Icons.timer_outlined),
                ),
                items: [
                  for (final minutes in _idleOptions())
                    DropdownMenuItem<int>(
                      value: minutes,
                      child: Text(_idleLabel(minutes)),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        if (value != null) setState(() => _idleMinutes = value);
                      },
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('app-lock-save-idle'),
                onPressed: _busy ? null : _saveIdleTimeout,
                icon: const Icon(Icons.save_outlined),
                label: const Text('Save idle timeout'),
              ),
            ] else
              Text(
                'Only a school administrator can change the idle timeout.',
                key: const Key('app-lock-idle-readonly'),
                style: theme.textTheme.bodySmall,
              ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  key: const Key('app-lock-settings-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _message!,
                  key: const Key('app-lock-settings-message'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Opens the app lock controls in a dialog from the shell header.
Future<void> showAppLockSettingsDialog(
  BuildContext context, {
  required AppLockController controller,
  required bool canSetIdleTimeout,
  DeviceOs? deviceOs,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('app-lock-settings-dialog'),
      title: const Text('App lock'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: AppLockSettingsPanel(
            controller: controller,
            canSetIdleTimeout: canSetIdleTimeout,
            deviceOs: deviceOs,
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('app-lock-settings-close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
