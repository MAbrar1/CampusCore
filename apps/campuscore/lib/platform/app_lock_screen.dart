import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app_lock.dart';

/// Wraps the application and shows the lock screen while [controller] is locked.
///
/// Pointer events reset the idle timer. A timer inside the controller locks the
/// app after the school-set idle time; tests can advance a fake clock.
class AppLockGate extends StatefulWidget {
  const AppLockGate({
    super.key,
    required this.controller,
    required this.child,
  });

  final AppLockController controller;
  final Widget child;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (!widget.controller.initialized) {
      unawaited(widget.controller.initialize());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A suspended app may not run its timer. Check the idle time on every
    // lifecycle change so returning to the app locks it when the time passed.
    if (!widget.controller.initialized) return;
    unawaited(widget.controller.checkIdle());
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        if (controller.revoked) return const _RevokedScreen();
        if (!controller.initialized || !controller.locked) {
          return Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => controller.recordActivity(),
            onPointerSignal: (_) => controller.recordActivity(),
            child: Focus(
              canRequestFocus: false,
              onKeyEvent: (_, __) {
                controller.recordActivity();
                return KeyEventResult.ignored;
              },
              child: widget.child,
            ),
          );
        }
        return AppLockScreen(controller: controller);
      },
    );
  }
}

/// Shown after a remote revoke until the app starts again with a new session.
class _RevokedScreen extends StatelessWidget {
  const _RevokedScreen();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      key: const Key('app-lock-revoked'),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.block_outlined,
                      size: 40,
                      color: theme.colorScheme.error,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'This device was revoked',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Local tokens and the workspace session were cleared. Ask the school to enrol this device again, then restart the app.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// PIN fallback and biometric unlock screen for the whole app (AP-07).
class AppLockScreen extends StatefulWidget {
  const AppLockScreen({super.key, required this.controller});

  final AppLockController controller;

  @override
  State<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<AppLockScreen> {
  final TextEditingController _pin = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _unlockWithPin() async {
    if (_busy) return;
    setState(() => _busy = true);
    await widget.controller.unlockWithPin(_pin.text);
    _pin.clear();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _unlockWithBiometrics() async {
    if (_busy) return;
    setState(() => _busy = true);
    await widget.controller.unlockWithBiometrics();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final theme = Theme.of(context);
    final canBio = controller.biometricEnabled && controller.biometricAvailable;
    return Material(
      key: const Key('app-lock-screen'),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.lock_outline,
                      size: 40,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'CampusCore is locked',
                      key: const Key('app-lock-title'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Use your PIN to continue. Biometrics are an optional shortcut and always fall back to the PIN.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      key: const Key('app-lock-pin'),
                      controller: _pin,
                      obscureText: true,
                      autofocus: true,
                      enabled: !controller.isLockedOut,
                      onSubmitted: (_) => _unlockWithPin(),
                      decoration: const InputDecoration(
                        labelText: 'PIN',
                        prefixIcon: Icon(Icons.pin_outlined),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      key: const Key('app-lock-unlock'),
                      onPressed:
                          _busy || controller.isLockedOut ? null : _unlockWithPin,
                      child: const Text('Unlock with PIN'),
                    ),
                    if (canBio) ...[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('app-lock-biometric'),
                        onPressed: _busy ? null : _unlockWithBiometrics,
                        icon: const Icon(Icons.fingerprint),
                        label: const Text('Unlock with biometrics'),
                      ),
                    ],
                    if (controller.error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        controller.error!,
                        key: controller.isLockedOut
                            ? const Key('app-lock-locked-out')
                            : const Key('app-lock-error'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
