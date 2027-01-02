import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

import '../shell/session_identity.dart';
import 'os_support.dart';
import 'secure_token_storage.dart';

/// Result of one PIN unlock attempt.
enum PinUnlockResult {
  unlocked,
  wrongPin,
  lockedOut,
  notConfigured,
}

/// The OS biometric prompt boundary. Tests inject a deterministic fake.
abstract interface class BiometricAuthenticator {
  Future<bool> isAvailable();
  Future<bool> authenticate(String reason);
}

/// Production prompt using Face ID, Touch ID, Windows Hello or fingerprint.
class LocalAuthBiometricAuthenticator implements BiometricAuthenticator {
  LocalAuthBiometricAuthenticator({LocalAuthentication? localAuth})
      : _localAuth = localAuth ?? LocalAuthentication();

  final LocalAuthentication _localAuth;

  @override
  Future<bool> isAvailable() async {
    try {
      if (!await _localAuth.isDeviceSupported()) return false;
      if (!await _localAuth.canCheckBiometrics) return false;
      final available = await _localAuth.getAvailableBiometrics();
      return available.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      return await _localAuth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }
}

class MemoryBiometricAuthenticator implements BiometricAuthenticator {
  MemoryBiometricAuthenticator({
    this.available = true,
    this.result = true,
  });

  bool available;
  bool result;
  int calls = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate(String reason) async {
    calls++;
    return available && result;
  }
}

/// School policy for the app lock. The idle time is set by the school through
/// [AppLockController.setIdleTimeout] and survives a restart in secure storage.
class AppLockSettings {
  const AppLockSettings({
    this.enabled = false,
    this.biometricEnabled = true,
    this.idleTimeout = const Duration(minutes: 5),
    this.maxPinAttempts = 5,
    this.lockoutDuration = const Duration(minutes: 5),
  });

  final bool enabled;
  final bool biometricEnabled;
  final Duration idleTimeout;
  final int maxPinAttempts;
  final Duration lockoutDuration;

  Map<String, Object?> toJson() => <String, Object?>{
        'enabled': enabled,
        'biometricEnabled': biometricEnabled,
        'idleSeconds': idleTimeout.inSeconds,
        'maxPinAttempts': maxPinAttempts,
        'lockoutSeconds': lockoutDuration.inSeconds,
      };

  static AppLockSettings fromJson(Map<String, Object?> raw) {
    final idle = (raw['idleSeconds'] as num?)?.toInt() ?? 300;
    final lockout = (raw['lockoutSeconds'] as num?)?.toInt() ?? 300;
    final attempts = (raw['maxPinAttempts'] as num?)?.toInt() ?? 5;
    return AppLockSettings(
      enabled: raw['enabled'] == true,
      biometricEnabled: raw['biometricEnabled'] != false,
      idleTimeout: Duration(seconds: idle.clamp(15, 86400)),
      maxPinAttempts: attempts.clamp(3, 10),
      lockoutDuration: Duration(seconds: lockout.clamp(30, 3600)),
    );
  }
}

/// Verifies and creates salted PBKDF2-HMAC-SHA256 PIN digests.
class PinDigestService {
  PinDigestService({this.iterations = 120000});

  final int iterations;

  Future<String> create(String pin) async {
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    final hash = await _derive(pin, salt, iterations);
    return 'v1\$$iterations\$${base64Encode(salt)}\$${base64Encode(hash)}';
  }

  Future<bool> verify(String pin, String encoded) async {
    final parts = encoded.split(r'$');
    if (parts.length != 4 || parts[0] != 'v1') return false;
    final rounds = int.tryParse(parts[1]);
    if (rounds == null || rounds < 1000 || rounds > 1000000) return false;
    final Uint8List salt;
    final Uint8List expected;
    try {
      salt = base64Decode(parts[2]);
      expected = base64Decode(parts[3]);
    } catch (_) {
      return false;
    }
    final actual = await _derive(pin, salt, rounds);
    if (actual.length != expected.length) return false;
    var difference = 0;
    for (var i = 0; i < actual.length; i++) {
      difference |= actual[i] ^ expected[i];
    }
    return difference == 0;
  }

  Future<Uint8List> _derive(String pin, List<int> salt, int rounds) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: rounds,
      bits: 256,
    );
    final key = await pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode(pin.trim())),
      nonce: salt,
    );
    return Uint8List.fromList(await key.extractBytes());
  }
}

/// App-wide biometric and PIN lock with auto-lock and wrong-PIN back-off.
///
/// The token and PIN digest live in [SecureTokenStorage]. The controller is a
/// [ChangeNotifier] so [AppLockGate] can show the lock screen immediately.
class AppLockController extends ChangeNotifier {
  AppLockController({
    SecureTokenStorage? storage,
    BiometricAuthenticator? biometrics,
    PinDigestService? pinDigest,
    DateTime Function()? clock,
    Timer Function(Duration duration, void Function() callback)? timerFactory,
    WorkspaceSession? workspaceSession,
    DeviceOs? deviceOs,
  })  : _storage = storage ?? SecureTokenStorage(),
        _biometrics = biometrics ?? LocalAuthBiometricAuthenticator(),
        _pinDigest = pinDigest ?? PinDigestService(),
        _clock = clock ?? DateTime.now,
        _timerFactory = timerFactory ?? _defaultPeriodicTimer,
        _workspaceSession = workspaceSession,
        _deviceOs = deviceOs;

  final SecureTokenStorage _storage;
  final BiometricAuthenticator _biometrics;
  final PinDigestService _pinDigest;
  final DateTime Function() _clock;
  final Timer Function(Duration duration, void Function() callback) _timerFactory;
  final WorkspaceSession? _workspaceSession;
  final DeviceOs? _deviceOs;

  /// AP-11: an old or unsupported OS never enables biometric unlock, even when
  /// the OS reports a sensor. PIN and recovery-code unlock stay available.
  Future<bool> _probeBiometrics() async =>
      platformFeatureLimit(_deviceOs, PlatformFeature.biometricAppLock) ==
          null &&
      await _biometrics.isAvailable();

  static Timer _defaultPeriodicTimer(
    Duration duration,
    void Function() callback,
  ) =>
      Timer.periodic(duration, (_) => callback());

  AppLockSettings _settings = const AppLockSettings();
  bool _initialized = false;
  bool _locked = false;
  bool _biometricAvailable = false;
  int _failedAttempts = 0;
  DateTime? _lockoutUntil;
  DateTime? _lastActivity;
  Timer? _timer;
  String? _error;
  String? _token;
  String? _refreshToken;
  bool _revoked = false;

  bool get initialized => _initialized;
  bool get locked => _locked;
  bool get revoked => _revoked;
  bool get enabled => _settings.enabled;
  bool get biometricEnabled => _settings.biometricEnabled;
  bool get biometricAvailable => _biometricAvailable;
  bool get hasPin => _settings.enabled;
  int get failedAttempts => _failedAttempts;
  int get remainingAttempts =>
      (_settings.maxPinAttempts - _failedAttempts).clamp(0, 1000);
  Duration get idleTimeout => _settings.idleTimeout;
  DateTime? get lockoutUntil => _lockoutUntil;
  String? get error => _error;
  bool get hasAccessToken => (_token ?? '').isNotEmpty;
  String? get refreshToken => _refreshToken;

  bool get isLockedOut =>
      _lockoutUntil != null && _clock().toUtc().isBefore(_lockoutUntil!);

  Future<void> initialize() async {
    if (_initialized) return;
    final raw = await _storage.readLockSettings();
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _settings = AppLockSettings.fromJson(
            Map<String, Object?>.from(decoded),
          );
        }
      } catch (_) {
        _settings = const AppLockSettings();
      }
    }
    final digest = await _storage.readPinDigest();
    _settings = AppLockSettings(
      enabled: digest != null && digest.isNotEmpty,
      biometricEnabled: _settings.biometricEnabled,
      idleTimeout: _settings.idleTimeout,
      maxPinAttempts: _settings.maxPinAttempts,
      lockoutDuration: _settings.lockoutDuration,
    );
    _biometricAvailable = await _probeBiometrics();
    _token = await _storage.readAccessToken();
    _refreshToken = await _storage.readRefreshToken();
    _locked = _settings.enabled;
    _lastActivity = _clock().toUtc();
    _initialized = true;
    if (_settings.enabled) _scheduleAutoLock();
    notifyListeners();
  }

  /// Stores the session tokens in OS secure storage (AP-07).
  Future<void> saveTokens({
    required String accessToken,
    String? refreshToken,
  }) async {
    final access = accessToken.trim();
    if (access.isEmpty) {
      await clearTokens();
      return;
    }
    await _storage.writeAccessToken(access);
    _token = access;
    _revoked = false;
    _workspaceSession?.updateAccessToken(access);
    if (refreshToken != null) {
      final refresh = refreshToken.trim();
      if (refresh.isEmpty) {
        await _storage.deleteRefreshToken();
        _refreshToken = null;
      } else {
        await _storage.writeRefreshToken(refresh);
        _refreshToken = refresh;
      }
    }
    notifyListeners();
  }

  Future<void> clearTokens() async {
    _token = null;
    _refreshToken = null;
    _workspaceSession?.revoke();
    await _storage.deleteAccessToken();
    await _storage.deleteRefreshToken();
    notifyListeners();
  }

  Future<String?> readAccessToken() async {
    if (_revoked) return null;
    _token ??= await _storage.readAccessToken();
    return _token;
  }

  /// Enables the lock for this device and stores a salted PIN digest.
  Future<void> enableLock({
    required String pin,
    Duration? idleTimeout,
    bool biometricEnabled = true,
  }) async {
    final cleaned = _validatedPin(pin);
    final timeout = idleTimeout ?? _settings.idleTimeout;
    _validateIdleTimeout(timeout);
    _settings = AppLockSettings(
      enabled: true,
      biometricEnabled: biometricEnabled,
      idleTimeout: timeout,
      maxPinAttempts: _settings.maxPinAttempts,
      lockoutDuration: _settings.lockoutDuration,
    );
    await _storage.writePinDigest(await _pinDigest.create(cleaned));
    await _storage.writeLockSettings(jsonEncode(_settings.toJson()));
    _locked = true;
    _failedAttempts = 0;
    _lockoutUntil = null;
    _error = null;
    _lastActivity = _clock().toUtc();
    _biometricAvailable = await _probeBiometrics();
    _scheduleAutoLock();
    notifyListeners();
  }

  /// Keeps the PIN but removes the lock. Tokens stay in secure storage.
  Future<void> disableLock() async {
    _settings = AppLockSettings(
      enabled: false,
      biometricEnabled: _settings.biometricEnabled,
      idleTimeout: _settings.idleTimeout,
      maxPinAttempts: _settings.maxPinAttempts,
      lockoutDuration: _settings.lockoutDuration,
    );
    await _storage.deletePinDigest();
    await _storage.writeLockSettings(jsonEncode(_settings.toJson()));
    _locked = false;
    _failedAttempts = 0;
    _lockoutUntil = null;
    _error = null;
    _timer?.cancel();
    _timer = null;
    notifyListeners();
  }

  /// Stores the school-set idle time. It is persisted for the next start.
  Future<void> setIdleTimeout(Duration duration) async {
    _validateIdleTimeout(duration);
    _settings = AppLockSettings(
      enabled: _settings.enabled,
      biometricEnabled: _settings.biometricEnabled,
      idleTimeout: duration,
      maxPinAttempts: _settings.maxPinAttempts,
      lockoutDuration: _settings.lockoutDuration,
    );
    await _storage.writeLockSettings(jsonEncode(_settings.toJson()));
    if (_settings.enabled) {
      _lastActivity = _clock().toUtc();
      _scheduleAutoLock();
    }
    notifyListeners();
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    _settings = AppLockSettings(
      enabled: _settings.enabled,
      biometricEnabled: enabled,
      idleTimeout: _settings.idleTimeout,
      maxPinAttempts: _settings.maxPinAttempts,
      lockoutDuration: _settings.lockoutDuration,
    );
    await _storage.writeLockSettings(jsonEncode(_settings.toJson()));
    _biometricAvailable = await _probeBiometrics();
    notifyListeners();
  }

  /// Changes the PIN after checking the current PIN. A wrong current PIN uses
  /// the same back-off as an unlock attempt; the biometric choice and idle time
  /// stay in place.
  Future<PinUnlockResult> changePin({
    required String currentPin,
    required String newPin,
  }) async {
    if (!_settings.enabled) return PinUnlockResult.notConfigured;
    final cleaned = _validatedPin(newPin);
    if (_lockoutUntil != null && !isLockedOut) {
      _lockoutUntil = null;
      _failedAttempts = 0;
    }
    if (isLockedOut) {
      _error = 'Too many wrong PIN attempts. Try again later.';
      notifyListeners();
      return PinUnlockResult.lockedOut;
    }
    final encoded = await _storage.readPinDigest();
    if (encoded == null || encoded.isEmpty) {
      return PinUnlockResult.notConfigured;
    }
    final ok = await _pinDigest.verify(currentPin, encoded);
    if (!ok) {
      _failedAttempts++;
      if (_failedAttempts >= _settings.maxPinAttempts) {
        _lockoutUntil = _clock().toUtc().add(_settings.lockoutDuration);
        _error = 'Too many wrong PIN attempts. Try again later.';
        notifyListeners();
        return PinUnlockResult.lockedOut;
      }
      _error = 'Current PIN is wrong. ${remainingAttempts} attempt(s) left.';
      notifyListeners();
      return PinUnlockResult.wrongPin;
    }
    await _storage.writePinDigest(await _pinDigest.create(cleaned));
    _failedAttempts = 0;
    _lockoutUntil = null;
    _error = null;
    notifyListeners();
    return PinUnlockResult.unlocked;
  }

  String _validatedPin(String pin) {
    final cleaned = pin.trim();
    if (cleaned.length < 4 || cleaned.length > 64) {
      throw ArgumentError('PIN must have 4 to 64 digits or characters.');
    }
    return cleaned;
  }

  void _validateIdleTimeout(Duration duration) {
    if (duration.inSeconds < 15) {
      throw ArgumentError('The lock idle time must be at least 15 seconds.');
    }
    if (duration.inSeconds > 86400) {
      throw ArgumentError('The lock idle time must be at most 24 hours.');
    }
  }

  /// Locks the app now. Does nothing when no PIN is configured.
  Future<void> lock() async {
    if (!_settings.enabled) return;
    _locked = true;
    _error = null;
    notifyListeners();
  }

  /// Records user input so the idle countdown starts again.
  void recordActivity() {
    if (!_settings.enabled || _locked) return;
    _lastActivity = _clock().toUtc();
  }

  /// Called by the auto-lock timer and by tests with a controlled clock.
  Future<void> checkIdle() async {
    if (!_settings.enabled || _locked) return;
    final last = _lastActivity;
    if (last == null) {
      _lastActivity = _clock().toUtc();
      return;
    }
    if (_clock().toUtc().difference(last) >= _settings.idleTimeout) {
      await lock();
    }
  }

  Future<PinUnlockResult> unlockWithPin(String pin) async {
    if (!_settings.enabled) return PinUnlockResult.notConfigured;
    if (_lockoutUntil != null && !isLockedOut) {
      // The lockout has ended; give the full attempt budget again.
      _lockoutUntil = null;
      _failedAttempts = 0;
    }
    if (isLockedOut) {
      _error = 'Too many wrong PIN attempts. Try again later.';
      notifyListeners();
      return PinUnlockResult.lockedOut;
    }
    final encoded = await _storage.readPinDigest();
    if (encoded == null || encoded.isEmpty) {
      return PinUnlockResult.notConfigured;
    }
    final ok = await _pinDigest.verify(pin, encoded);
    if (!ok) {
      _failedAttempts++;
      if (_failedAttempts >= _settings.maxPinAttempts) {
        _lockoutUntil = _clock().toUtc().add(_settings.lockoutDuration);
        _error = 'Too many wrong PIN attempts. Try again later.';
        notifyListeners();
        return PinUnlockResult.lockedOut;
      }
      _error = 'Wrong PIN. ${remainingAttempts} attempt(s) left.';
      notifyListeners();
      return PinUnlockResult.wrongPin;
    }
    _unlocked();
    return PinUnlockResult.unlocked;
  }

  Future<bool> unlockWithBiometrics() async {
    if (!_settings.enabled) return false;
    if (isLockedOut) {
      _error = 'Too many wrong PIN attempts. Try again later.';
      notifyListeners();
      return false;
    }
    if (!_settings.biometricEnabled) return false;
    _biometricAvailable = await _probeBiometrics();
    if (!_biometricAvailable) return false;
    final ok = await _biometrics.authenticate('Unlock CampusCore');
    if (!ok) {
      _error = 'Biometric unlock was cancelled or failed. Use your PIN.';
      notifyListeners();
      return false;
    }
    _unlocked();
    return true;
  }

  void _unlocked() {
    _locked = false;
    _failedAttempts = 0;
    _lockoutUntil = null;
    _error = null;
    _lastActivity = _clock().toUtc();
    notifyListeners();
  }

  /// Applies a remote device revoke: local tokens and PIN material are erased.
  ///
  /// The live token and workspace session are cleared before the OS store wipe,
  /// so request closures stop using the revoked session even if the store fails.
  Future<void> wipeForRemoteRevoke() async {
    _timer?.cancel();
    _timer = null;
    _token = null;
    _refreshToken = null;
    _workspaceSession?.revoke();
    _settings = const AppLockSettings();
    _locked = false;
    _revoked = true;
    _failedAttempts = 0;
    _lockoutUntil = null;
    _error = null;
    _lastActivity = null;
    notifyListeners();
    await _storage.wipe();
  }

  void _scheduleAutoLock() {
    _timer?.cancel();
    _timer = null;
    if (!_settings.enabled) return;
    _timer = _timerFactory(const Duration(seconds: 1), () {
      unawaited(checkIdle());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
