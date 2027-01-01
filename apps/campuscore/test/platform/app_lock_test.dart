import 'dart:async';
import 'dart:convert';

import 'package:campuscore_app/platform/app_lock.dart';
import 'package:campuscore_app/platform/app_lock_screen.dart';
import 'package:campuscore_app/platform/app_lock_settings_panel.dart';
import 'package:campuscore_app/platform/os_support.dart';
import 'package:campuscore_app/platform/secure_token_storage.dart';
import 'package:campuscore_app/shell/session_identity.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

String _sessionToken({required String subject, required List<String> roles}) {
  String part(Map<String, Object?> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'sub': subject, 'roles': roles})}.sig';
}

class _DeleteFailingStore implements SecureKeyValueStore {
  _DeleteFailingStore({required this.failKey});

  final Map<String, String> values = <String, String>{};
  final String failKey;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    if (key == failKey) throw StateError('secure store delete failed');
    values.remove(key);
  }
}

class _FakeTimerFactory {
  final List<void Function()> callbacks = <void Function()>[];
  final List<Duration> durations = <Duration>[];
  int _cancelled = 0;

  Timer call(Duration duration, void Function() callback) {
    durations.add(duration);
    callbacks.add(callback);
    return _FakeTimer(() => _cancelled++);
  }

  void tick() {
    for (final callback in List<void Function()>.from(callbacks)) {
      callback();
    }
  }
}

class _FakeTimer implements Timer {
  _FakeTimer(this._onCancel);
  final void Function() _onCancel;
  bool _active = true;

  @override
  void cancel() {
    if (_active) {
      _active = false;
      _onCancel();
    }
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

void main() {
  group('AP-07 secure token storage', () {
    test('stores access and refresh tokens only through the secure store', () async {
      final secure = MemorySecureKeyValueStore();
      final storage = SecureTokenStorage(store: secure);
      await storage.writeAccessToken('token-abc');
      await storage.writeRefreshToken('refresh-xyz');
      expect(await storage.readAccessToken(), 'token-abc');
      expect(await storage.readRefreshToken(), 'refresh-xyz');
      expect(secure.values[SecureTokenStorage.accessTokenKey], 'token-abc');

      await storage.wipe();
      expect(await storage.readAccessToken(), isNull);
      expect(await storage.readRefreshToken(), isNull);
      expect(await storage.readPinDigest(), isNull);
      expect(secure.values, isEmpty);
    });

    test('wipe still removes the other keys when one delete fails', () async {
      final store = _DeleteFailingStore(
        failKey: SecureTokenStorage.accessTokenKey,
      );
      final storage = SecureTokenStorage(store: store);
      await storage.writeAccessToken('access');
      await storage.writeRefreshToken('refresh');
      await storage.writePinDigest('digest');
      await storage.writeLockSettings('settings');

      await expectLater(storage.wipe(), throwsStateError);

      expect(store.values.containsKey(SecureTokenStorage.accessTokenKey), isTrue);
      expect(store.values.containsKey(SecureTokenStorage.refreshTokenKey), isFalse);
      expect(store.values.containsKey(SecureTokenStorage.pinDigestKey), isFalse);
      expect(store.values.containsKey(SecureTokenStorage.lockSettingsKey), isFalse);
    });

    test('PIN digest is salted and verifies only the same PIN', () async {
      final digest = PinDigestService(iterations: 1000);
      final first = await digest.create('4829');
      final second = await digest.create('4829');
      expect(first, isNot(second), reason: 'each PIN uses a fresh salt');
      expect(first, isNot(contains('4829')));
      expect(await digest.verify('4829', first), isTrue);
      expect(await digest.verify('0000', first), isFalse);
    });
  });

  group('AP-07 app lock', () {
    late MemorySecureKeyValueStore secure;
    late MemoryBiometricAuthenticator biometrics;
    late _FakeTimerFactory timers;
    late DateTime now;
    late AppLockController controller;

    setUp(() async {
      secure = MemorySecureKeyValueStore();
      biometrics = MemoryBiometricAuthenticator();
      timers = _FakeTimerFactory();
      now = DateTime.utc(2026, 12, 31, 9);
      controller = AppLockController(
        storage: SecureTokenStorage(store: secure),
        biometrics: biometrics,
        pinDigest: PinDigestService(iterations: 1000),
        clock: () => now,
        timerFactory: timers.call,
      );
      await controller.initialize();
    });

    tearDown(() => controller.dispose());

    test('enables the lock, stores no plain PIN and locks immediately', () async {
      expect(controller.locked, isFalse);
      await controller.enableLock(pin: '2468');
      expect(controller.enabled, isTrue);
      expect(controller.locked, isTrue);
      expect(secure.values[SecureTokenStorage.pinDigestKey], isNot(contains('2468')));
      expect(await controller.unlockWithPin('2468'), PinUnlockResult.unlocked);
      expect(controller.locked, isFalse);
    });

    test('wrong PIN locks out after the configured attempts', () async {
      await controller.enableLock(pin: '2468');
      for (var i = 0; i < 4; i++) {
        expect(await controller.unlockWithPin('1111'), PinUnlockResult.wrongPin);
      }
      expect(controller.remainingAttempts, 1);
      expect(await controller.unlockWithPin('1111'), PinUnlockResult.lockedOut);
      expect(controller.isLockedOut, isTrue);
      // Even the correct PIN is refused until the lockout ends.
      expect(await controller.unlockWithPin('2468'), PinUnlockResult.lockedOut);
      now = now.add(const Duration(minutes: 6));
      expect(controller.isLockedOut, isFalse);
      // The expired lockout gives a fresh attempt budget, then the right PIN wins.
      expect(await controller.unlockWithPin('1111'), PinUnlockResult.wrongPin);
      expect(await controller.unlockWithPin('2468'), PinUnlockResult.unlocked);
    });

    test('rejects a PIN that is too short or too long', () async {
      await expectLater(controller.enableLock(pin: '123'), throwsArgumentError);
      await expectLater(
        controller.enableLock(pin: '1' * 65),
        throwsArgumentError,
      );
      expect(controller.enabled, isFalse);
    });

    test('biometric unlock works and falls back to PIN on failure', () async {
      await controller.enableLock(pin: '2468');
      biometrics.result = false;
      expect(await controller.unlockWithBiometrics(), isFalse);
      expect(controller.locked, isTrue);
      expect(controller.error, contains('Use your PIN'));
      expect(controller.biometricAvailable, isTrue);
      // PIN still unlocks after the biometric cancellation.
      expect(await controller.unlockWithPin('2468'), PinUnlockResult.unlocked);
    });

    test('biometric is hidden when the platform has no backend', () async {
      biometrics.available = false;
      await controller.enableLock(pin: '2468');
      expect(controller.biometricAvailable, isFalse);
      expect(await controller.unlockWithBiometrics(), isFalse);
      expect(controller.locked, isTrue);
      expect(await controller.unlockWithPin('2468'), PinUnlockResult.unlocked);
    });

    test('auto-locks after the school-set idle time', () async {
      await controller.enableLock(
        pin: '2468',
        idleTimeout: const Duration(seconds: 30),
      );
      await controller.unlockWithPin('2468');
      expect(controller.locked, isFalse);
      now = now.add(const Duration(seconds: 20));
      controller.recordActivity();
      now = now.add(const Duration(seconds: 20));
      await controller.checkIdle();
      expect(controller.locked, isFalse, reason: 'activity reset the idle time');
      now = now.add(const Duration(seconds: 11));
      await controller.checkIdle();
      expect(controller.locked, isTrue);
    });

    test('school-set idle time persists across restart', () async {
      await controller.enableLock(
        pin: '2468',
        idleTimeout: const Duration(seconds: 45),
      );
      final restarted = AppLockController(
        storage: SecureTokenStorage(store: secure),
        biometrics: biometrics,
        pinDigest: PinDigestService(iterations: 1000),
        clock: () => now,
        timerFactory: timers.call,
      );
      await restarted.initialize();
      expect(restarted.idleTimeout, const Duration(seconds: 45));
      expect(restarted.locked, isTrue);
      restarted.dispose();
    });

    test('change PIN needs the current PIN and keeps the lock on', () async {
      await controller.enableLock(pin: '2468');
      expect(
        await controller.changePin(currentPin: '0000', newPin: '1357'),
        PinUnlockResult.wrongPin,
      );
      expect(
        await controller.changePin(currentPin: '2468', newPin: '1357'),
        PinUnlockResult.unlocked,
      );
      expect(controller.enabled, isTrue);
      expect(controller.locked, isTrue);
      expect(await controller.unlockWithPin('2468'), PinUnlockResult.wrongPin);
      expect(await controller.unlockWithPin('1357'), PinUnlockResult.unlocked);
      await expectLater(
        controller.changePin(currentPin: '1357', newPin: '12'),
        throwsArgumentError,
      );
    });

    test('idle timeout accepts only 15 seconds to 24 hours', () async {
      await controller.enableLock(pin: '1357');
      await expectLater(
        controller.setIdleTimeout(const Duration(seconds: 14)),
        throwsArgumentError,
      );
      await expectLater(
        controller.setIdleTimeout(const Duration(hours: 24, seconds: 1)),
        throwsArgumentError,
      );
      await controller.setIdleTimeout(const Duration(seconds: 15));
      expect(controller.idleTimeout, const Duration(seconds: 15));
      await controller.setIdleTimeout(const Duration(hours: 24));
      expect(controller.idleTimeout, const Duration(hours: 24));
    });

    test('remote revoke wipes tokens and PIN material', () async {
      await controller.saveTokens(
        accessToken: 'secret-token',
        refreshToken: 'secret-refresh',
      );
      await controller.enableLock(pin: '2468');
      await controller.wipeForRemoteRevoke();
      expect(await controller.readAccessToken(), isNull);
      expect(controller.enabled, isFalse);
      expect(controller.locked, isFalse);
      expect(controller.revoked, isTrue);
      expect(secure.values, isEmpty);
    });

    test('remote revoke clears the live token and workspace session at once', () async {
      final token = _sessionToken(
        subject: 'user-1',
        roles: const <String>['tenant_admin'],
      );
      final session = WorkspaceSession(accessToken: token);
      final lock = AppLockController(
        storage: SecureTokenStorage(store: secure),
        biometrics: biometrics,
        pinDigest: PinDigestService(iterations: 1000),
        clock: () => now,
        timerFactory: timers.call,
        workspaceSession: session,
      );
      addTearDown(lock.dispose);
      await lock.initialize();
      await lock.saveTokens(accessToken: token, refreshToken: 'refresh-live');
      expect(lock.hasAccessToken, isTrue);
      expect(session.hasAccessToken, isTrue);
      expect(session.subject, 'user-1');
      expect(session.roles, hasLength(1));

      await lock.wipeForRemoteRevoke();

      expect(lock.hasAccessToken, isFalse);
      expect(await lock.readAccessToken(), isNull);
      expect(session.accessToken, isEmpty);
      expect(session.hasAccessToken, isFalse);
      expect(session.subject, isEmpty);
      expect(session.roles, isEmpty);
      expect(session.revoked, isTrue);
      expect(lock.revoked, isTrue);
    });

    test('remote revoke clears live memory even when secure store wipe fails', () async {
      final store = _DeleteFailingStore(
        failKey: SecureTokenStorage.accessTokenKey,
      );
      final token = _sessionToken(
        subject: 'user-1',
        roles: const <String>['tenant_admin'],
      );
      final session = WorkspaceSession(accessToken: token);
      final lock = AppLockController(
        storage: SecureTokenStorage(store: store),
        biometrics: biometrics,
        pinDigest: PinDigestService(iterations: 1000),
        clock: () => now,
        timerFactory: timers.call,
        workspaceSession: session,
      );
      addTearDown(lock.dispose);
      await lock.initialize();
      await lock.saveTokens(accessToken: token);

      await expectLater(lock.wipeForRemoteRevoke(), throwsStateError);

      expect(lock.hasAccessToken, isFalse);
      expect(await lock.readAccessToken(), isNull);
      expect(session.hasAccessToken, isFalse);
      expect(session.revoked, isTrue);
      expect(session.roles, isEmpty);
    });

    test('tokens are kept in secure storage across restart', () async {
      await controller.saveTokens(accessToken: 'access-1', refreshToken: 'refresh-1');
      final restarted = AppLockController(
        storage: SecureTokenStorage(store: secure),
        biometrics: biometrics,
        pinDigest: PinDigestService(iterations: 1000),
        clock: () => now,
        timerFactory: timers.call,
      );
      await restarted.initialize();
      expect(await restarted.readAccessToken(), 'access-1');
      restarted.dispose();
    });
  });

  group('AP-07 lock gate widget', () {
    testWidgets('shows the lock screen, accepts PIN, and auto-locks', (tester) async {
      final secure = MemorySecureKeyValueStore();
      final biometrics = MemoryBiometricAuthenticator();
      final timers = _FakeTimerFactory();
      var now = DateTime.utc(2026, 12, 31, 9);
      final controller = AppLockController(
        storage: SecureTokenStorage(store: secure),
        biometrics: biometrics,
        pinDigest: PinDigestService(iterations: 1000),
        clock: () => now,
        timerFactory: timers.call,
      );
      await controller.initialize();
      await controller.enableLock(
        pin: '2468',
        idleTimeout: const Duration(seconds: 30),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: AppLockGate(
            controller: controller,
            child: const Scaffold(body: Text('Secret dashboard')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-lock-screen')), findsOneWidget);
      expect(find.text('Secret dashboard'), findsNothing);

      await tester.enterText(find.byKey(const Key('app-lock-pin')), '2468');
      await tester.tap(find.byKey(const Key('app-lock-unlock')));
      await tester.pumpAndSettle();
      expect(find.text('Secret dashboard'), findsOneWidget);

      now = now.add(const Duration(seconds: 31));
      timers.tick();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-lock-screen')), findsOneWidget);
      expect(find.text('Secret dashboard'), findsNothing);
    });

    testWidgets('shows the revoked screen instead of the workspace after remote wipe', (tester) async {
      final secure = MemorySecureKeyValueStore();
      final controller = AppLockController(
        storage: SecureTokenStorage(store: secure),
        biometrics: MemoryBiometricAuthenticator(),
        pinDigest: PinDigestService(iterations: 1000),
      );
      await controller.initialize();
      addTearDown(controller.dispose);
      await controller.saveTokens(accessToken: 'live-token');
      await controller.wipeForRemoteRevoke();

      await tester.pumpWidget(
        MaterialApp(
          home: AppLockGate(
            controller: controller,
            child: const Scaffold(body: Text('Secret workspace')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-lock-revoked')), findsOneWidget);
      expect(find.text('Secret workspace'), findsNothing);
    });

    testWidgets('biometric button unlocks and wrong PIN shows the back-off', (tester) async {
      final secure = MemorySecureKeyValueStore();
      final biometrics = MemoryBiometricAuthenticator();
      final controller = AppLockController(
        storage: SecureTokenStorage(store: secure),
        biometrics: biometrics,
        pinDigest: PinDigestService(iterations: 1000),
        timerFactory: _FakeTimerFactory().call,
      );
      await controller.initialize();
      await controller.enableLock(pin: '2468');
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: AppLockGate(
            controller: controller,
            child: const Scaffold(body: Text('Secret dashboard')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-lock-biometric')), findsOneWidget);

      await tester.tap(find.byKey(const Key('app-lock-biometric')));
      await tester.pumpAndSettle();
      expect(find.text('Secret dashboard'), findsOneWidget);

      await controller.lock();
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('app-lock-pin')), '0000');
      await tester.tap(find.byKey(const Key('app-lock-unlock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('app-lock-error')), findsOneWidget);
    });
  });

  test('AP-11 supported OS lets the runtime biometric probe decide', () async {
    final secure = MemorySecureKeyValueStore();
    final biometrics = MemoryBiometricAuthenticator();
    final controller = AppLockController(
      storage: SecureTokenStorage(store: secure),
      biometrics: biometrics,
      pinDigest: PinDigestService(iterations: 1000),
      timerFactory: _FakeTimerFactory().call,
      deviceOs: const DeviceOs(
        os: SupportedOs.windows,
        version: OsVersion(10, 0),
      ),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    expect(controller.biometricAvailable, isTrue);
  });

  test('AP-11 limited OS disables biometric unlock but keeps PIN', () async {
    final secure = MemorySecureKeyValueStore();
    final biometrics = MemoryBiometricAuthenticator();
    final controller = AppLockController(
      storage: SecureTokenStorage(store: secure),
      biometrics: biometrics,
      pinDigest: PinDigestService(iterations: 1000),
      timerFactory: _FakeTimerFactory().call,
      deviceOs: const DeviceOs(
        os: SupportedOs.windows,
        version: OsVersion(6, 3),
        hasBiometricHardware: true,
      ),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    await controller.enableLock(pin: '1357');

    expect(controller.biometricAvailable, isFalse);
    expect(await controller.unlockWithBiometrics(), isFalse);
    expect(biometrics.calls, 0);
    expect(await controller.unlockWithPin('1357'), PinUnlockResult.unlocked);
  });

  group('AP-07 app lock settings panel', () {
    late MemorySecureKeyValueStore secure;
    late MemoryBiometricAuthenticator biometrics;
    late AppLockController controller;

    Future<void> pumpPanel(
      WidgetTester tester, {
      bool canSetIdleTimeout = true,
      DeviceOs? deviceOs,
    }) async {
      tester.view.physicalSize = const Size(1000, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await controller.initialize();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: AppLockSettingsPanel(
                controller: controller,
                canSetIdleTimeout: canSetIdleTimeout,
                deviceOs: deviceOs,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    setUp(() {
      secure = MemorySecureKeyValueStore();
      biometrics = MemoryBiometricAuthenticator();
      controller = AppLockController(
        storage: SecureTokenStorage(store: secure),
        biometrics: biometrics,
        pinDigest: PinDigestService(iterations: 1000),
        timerFactory: _FakeTimerFactory().call,
      );
    });

    testWidgets('enables lock with a PIN and a biometric choice', (tester) async {
      await pumpPanel(tester);
      expect(find.byKey(const Key('app-lock-enable')), findsOneWidget);
      await tester.tap(find.byKey(const Key('app-lock-biometric-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('app-lock-set-pin')), '1357');
      await tester.enterText(find.byKey(const Key('app-lock-confirm-pin')), '1357');
      await tester.ensureVisible(find.byKey(const Key('app-lock-enable')));
      await tester.tap(find.byKey(const Key('app-lock-enable')));
      await tester.pumpAndSettle();
      expect(controller.enabled, isTrue);
      expect(controller.biometricEnabled, isFalse);
      expect(find.byKey(const Key('app-lock-change-pin')), findsOneWidget);
      await tester.tap(find.byKey(const Key('app-lock-biometric-toggle')));
      await tester.pumpAndSettle();
      expect(controller.biometricEnabled, isTrue);
    });

    testWidgets('rejects a mismatched PIN, changes PIN and saves idle timeout', (tester) async {
      await pumpPanel(tester);
      await tester.enterText(find.byKey(const Key('app-lock-set-pin')), '1357');
      await tester.enterText(find.byKey(const Key('app-lock-confirm-pin')), '2468');
      await tester.ensureVisible(find.byKey(const Key('app-lock-enable')));
      await tester.tap(find.byKey(const Key('app-lock-enable')));
      await tester.pumpAndSettle();
      expect(controller.enabled, isFalse);
      expect(find.byKey(const Key('app-lock-settings-error')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('app-lock-set-pin')), '1357');
      await tester.enterText(find.byKey(const Key('app-lock-confirm-pin')), '1357');
      await tester.tap(find.byKey(const Key('app-lock-enable')));
      await tester.pumpAndSettle();
      expect(controller.enabled, isTrue);

      await tester.enterText(find.byKey(const Key('app-lock-current-pin')), '1357');
      await tester.enterText(find.byKey(const Key('app-lock-new-pin')), '8642');
      await tester.enterText(find.byKey(const Key('app-lock-confirm-pin')), '8642');
      await tester.ensureVisible(find.byKey(const Key('app-lock-change-pin')));
      await tester.tap(find.byKey(const Key('app-lock-change-pin')));
      await tester.pumpAndSettle();
      expect(find.text('PIN changed.'), findsOneWidget);
      expect(await controller.unlockWithPin('8642'), PinUnlockResult.unlocked);

      await tester.tap(find.byKey(const Key('app-lock-idle-timeout')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 minutes').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('app-lock-save-idle')));
      await tester.tap(find.byKey(const Key('app-lock-save-idle')));
      await tester.pumpAndSettle();
      expect(controller.idleTimeout, const Duration(minutes: 15));
    });

    testWidgets('idle timeout is read-only without school settings permission', (tester) async {
      await pumpPanel(tester, canSetIdleTimeout: false);
      expect(find.byKey(const Key('app-lock-save-idle')), findsNothing);
      expect(find.byKey(const Key('app-lock-idle-readonly')), findsOneWidget);
    });

    testWidgets('limited OS keeps PIN unlock and explains biometric fallback', (
      tester,
    ) async {
      await pumpPanel(
        tester,
        deviceOs: const DeviceOs(
          os: SupportedOs.windows,
          version: OsVersion(6, 3),
          hasBiometricHardware: true,
        ),
      );

      expect(
        find.byKey(const Key('app-lock-biometric-notice')),
        findsOneWidget,
      );
      expect(
        find.textContaining('PIN and recovery-code unlock still work'),
        findsOneWidget,
      );
      final toggle = tester.widget<SwitchListTile>(
        find.byKey(const Key('app-lock-biometric-toggle')),
      );
      expect(toggle.onChanged, isNull);
      expect(
        tester
            .widget<Text>(
              find.byKey(const Key('app-lock-biometric-availability')),
            )
            .data,
        'No biometric unlock is available on this device.',
      );

      await tester.enterText(find.byKey(const Key('app-lock-set-pin')), '1357');
      await tester.enterText(
        find.byKey(const Key('app-lock-confirm-pin')),
        '1357',
      );
      await tester.ensureVisible(find.byKey(const Key('app-lock-enable')));
      await tester.tap(find.byKey(const Key('app-lock-enable')));
      await tester.pumpAndSettle();
      expect(controller.enabled, isTrue);
      expect(controller.biometricEnabled, isFalse);
      expect(await controller.unlockWithPin('1357'), PinUnlockResult.unlocked);
    });
  });
}
