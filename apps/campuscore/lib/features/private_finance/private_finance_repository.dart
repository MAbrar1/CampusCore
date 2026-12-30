import 'dart:convert';
import 'dart:math';

import 'package:campuscore_private_vault/campuscore_private_vault.dart';

import 'private_finance_crypto.dart';
import 'private_finance_data_source.dart';
import 'private_finance_engine.dart';
import 'private_finance_local_store.dart';
import 'private_finance_models.dart';
import 'private_finance_security.dart';

/// Legacy fixed operation id for recovery envelopes written as vault records
/// by older builds. New envelopes go through the recovery endpoint; the
/// server migration removes old rows so a rotated code cannot be bypassed.
const String kRecoveryEnvelopeOperationId =
    '99999999-9999-4999-8999-999999999999';

class LoanStatementResult {
  const LoanStatementResult({
    required this.text,
    required this.fingerprint,
    required this.alreadySent,
  });
  final String text;
  final String fingerprint;
  final bool alreadySent;
}

class HouseholdShare {
  const HouseholdShare({
    required this.shareId,
    required this.phone,
    required this.role,
    required this.accounts,
    required this.categories,
    required this.active,
    required this.action,
    required this.at,
  });
  final String shareId;
  final String phone;
  final String role;
  final List<String> accounts;
  final List<String> categories;
  final bool active;
  final String action;
  final DateTime at;
}

/// Owner private finance repository. Handles vault lock/unlock, recovery and
/// PIN back-off, encrypted local storage with an offline outbox, the private
/// features PF-05..PF-14 and the owner draw bridge to the school side.
class PrivateFinanceRepository {
  PrivateFinanceRepository({
    required this.source,
    required this.localStore,
    this.crypto = const PrivateVaultCrypto(),
    DateTime Function()? now,
    this.ownerLabel = 'Owner',
    this.maxPinAttempts = 5,
    this.lockoutDuration = const Duration(minutes: 15),
    this.autoLock = const Duration(minutes: 5),
    PrivateVaultSecureStorage? secureStorage,
    PrivateExportStore? exportStore,
  }) : _now = now ?? DateTime.now,
       _secure = secureStorage ?? MemoryPrivateVaultSecureStorage(),
       _exportStore = exportStore ?? MemoryPrivateExportStore();

  final PrivateFinanceDataSource source;
  final PrivateVaultLocalStore localStore;
  final PrivateVaultCrypto crypto;
  final PrivateVaultSecureStorage _secure;
  final PrivateExportStore _exportStore;
  final DateTime Function() _now;
  final String ownerLabel;
  final int maxPinAttempts;
  final Duration lockoutDuration;
  final Duration autoLock;

  VaultKeyBundle? _bundle;
  VaultKey? _key;
  bool _restored = false;
  List<PrivateRecord> _records = <PrivateRecord>[];
  final List<SealedVaultRecord> _sealed = <SealedVaultRecord>[];
  final Set<String> _pending = <String>{};
  bool _pendingHeader = false;
  SealedBytes? _pendingRecovery;
  String? _deviceId;
  bool _biometricEnabled = false;
  bool _remoteWiped = false;
  bool _syncing = false;
  int _failedAttempts = 0;
  DateTime? _lockoutUntil;
  DateTime? _lastUnlockAt;
  String? lastSyncError;
  String? unlockedWith; // 'pin', 'recovery' or 'biometric'
  int assistantQuestionCount = 0;
  List<VaultDevice> _devices = const <VaultDevice>[];

  bool get hasVault => _bundle != null;
  bool get isUnlocked => _key != null && _bundle != null;
  bool get biometricEnabled => _biometricEnabled;
  bool get remoteWiped => _remoteWiped;
  String get deviceId => _deviceId ?? '';
  List<VaultDevice> get devices => List<VaultDevice>.unmodifiable(_devices);
  bool get isLocked => _bundle != null && _key == null;
  int get pendingCount => _pending.length;
  int get failedPinAttempts => _failedAttempts;
  int get remainingPinAttempts => maxPinAttempts - _failedAttempts;
  bool get isLockedOut =>
      _lockoutUntil != null && _now().toUtc().isBefore(_lockoutUntil!);
  DateTime? get lockoutUntil => _lockoutUntil;
  DateTime? get lastUnlockAt => _lastUnlockAt;
  List<PrivateRecord> get records => List<PrivateRecord>.unmodifiable(_records);

  PrivateFinanceEngine get engine =>
      PrivateFinanceEngine(List<PrivateRecord>.from(_records), now: _now);

  String _newId() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  VaultKey _requireKey() {
    final key = _key;
    if (key == null || _bundle == null) {
      throw const PrivateFinanceException(
        'locked',
        'Unlock the private vault first.',
      );
    }
    return key;
  }

  void _dropKey() {
    _key?.dispose();
    _key = null;
  }

  Future<void> restore() async {
    if (_restored) return;
    final data = await localStore.read();
    final storedBundle = await _secure.readBundle();
    if (storedBundle != null) _bundle = storedBundle;
    if (data != null && data['bundle'] is Map) {
      final legacy = VaultKeyBundle.fromJson(
        Map<String, Object?>.from(data['bundle'] as Map),
      );
      if (_bundle == null) {
        _bundle = legacy;
        await _secure.writeBundle(legacy);
      }
    }
    if (_bundle != null) {
      final sealed = data?['sealed'];
      if (sealed is List) {
        for (final raw in sealed.whereType<Map>()) {
          final map = Map<String, Object?>.from(raw);
          final rec = SealedVaultRecord(
            operationId: '${map['operationId'] ?? ''}',
            recordType: '${map['recordType'] ?? 'note'}',
            ciphertext: _b64('${map['ciphertext'] ?? ''}'),
            nonce: _b64('${map['nonce'] ?? ''}'),
            keyVersion: (map['keyVersion'] as num?)?.toInt() ?? 1,
          );
          if (rec.operationId.isNotEmpty &&
              !_sealed.any((s) => s.operationId == rec.operationId)) {
            _sealed.add(rec);
          }
        }
      }
      final pending = data?['pending'];
      if (pending is List) {
        for (final op in pending) {
          if (op is String && op.isNotEmpty) _pending.add(op);
        }
      }
      _pendingHeader = data?['pendingHeader'] == true;
      _biometricEnabled = data?['biometricEnabled'] == true;
      final device = data?['deviceId'];
      if (device is String && device.isNotEmpty) _deviceId = device;
      final recovery = data?['pendingRecovery'];
      if (recovery is Map) {
        final map = Map<String, Object?>.from(recovery);
        _pendingRecovery = SealedBytes(
          ciphertext: _b64('${map['ciphertext'] ?? ''}'),
          nonce: _b64('${map['nonce'] ?? ''}'),
        );
      }
    }
    if (_deviceId != null) source.setDeviceId(_deviceId!);
    _restored = true;
  }

  Future<void> _persist() async {
    final bundle = _bundle;
    if (bundle == null) return;
    await _secure.writeBundle(bundle);
    if (_deviceId != null) source.setDeviceId(_deviceId!);
    await localStore.write(<String, Object?>{
      'sealed': <Map<String, Object?>>[
        for (final s in _sealed)
          <String, Object?>{
            'operationId': s.operationId,
            'recordType': s.recordType,
            'ciphertext': base64Encode(s.ciphertext),
            'nonce': base64Encode(s.nonce),
            'keyVersion': s.keyVersion,
          },
      ],
      'pending': _pending.toList(growable: false),
      'pendingHeader': _pendingHeader,
      'deviceId': _deviceId,
      'biometricEnabled': _biometricEnabled,
      if (_pendingRecovery != null)
        'pendingRecovery': <String, Object?>{
          'ciphertext': base64Encode(_pendingRecovery!.ciphertext),
          'nonce': base64Encode(_pendingRecovery!.nonce),
        },
    });
  }

  Future<void> _applyRemoteWipe() async {
    _dropKey();
    _bundle = null;
    _records = <PrivateRecord>[];
    _sealed.clear();
    _pending.clear();
    _pendingHeader = false;
    _pendingRecovery = null;
    _deviceId = null;
    _biometricEnabled = false;
    _remoteWiped = true;
    _devices = const <VaultDevice>[];
    _failedAttempts = 0;
    _lockoutUntil = null;
    unlockedWith = null;
    source.setDeviceId('');
    await _secure.deleteAll();
    await localStore.clear();
  }

  Future<void> createVault({
    required String pin,
    required String recoveryCode,
  }) async {
    await restore();
    try {
      final created = await crypto.createVault(
        pin: pin,
        recoveryCode: recoveryCode,
      );
      _dropKey();
      _bundle = created.bundle;
      _key = created.key;
      unlockedWith = 'pin';
      _records = <PrivateRecord>[];
      _sealed.clear();
      _pending.clear();
      _pendingRecovery = created.recoveryEnvelope;
      _deviceId = _newId();
      _remoteWiped = false;
      _biometricEnabled = false;
      _devices = const <VaultDevice>[];
      _pendingHeader = true;
      _failedAttempts = 0;
      _lockoutUntil = null;
      _lastUnlockAt = _now().toUtc();
      await _secure.deleteBiometricKey();
      await _persist();
      await syncPending();
    } on VaultUnlockException catch (e) {
      throw PrivateFinanceException('invalid_vault', e.message);
    }
  }

  Future<void> lock() async {
    _dropKey();
  }

  Future<void> unlock(String pin) async {
    await restore();
    final bundle = _bundle;
    if (bundle == null) {
      throw const PrivateFinanceException(
        'no_vault',
        'Create the private vault first.',
      );
    }
    final current = _now().toUtc();
    if (_lockoutUntil != null) {
      if (current.isBefore(_lockoutUntil!)) {
        final minutes = _lockoutUntil!.difference(current).inMinutes + 1;
        throw PrivateFinanceException(
          'locked_out',
          'Too many wrong PIN attempts. Try again in about $minutes minute(s).',
        );
      }
      _failedAttempts = 0;
      _lockoutUntil = null;
    }
    try {
      final opened = await crypto.unlockWithPin(bundle, pin);
      _dropKey();
      _key = opened;
      unlockedWith = 'pin';
      _failedAttempts = 0;
      _lockoutUntil = null;
      _lastUnlockAt = current;
      await _refreshRecords();
      await _persist();
      try {
        await syncPending();
      } on PrivateFinanceException {
        // Local unlock must still work if the server is unreachable.
      }
    } on VaultUnlockException {
      _failedAttempts++;
      if (_failedAttempts >= maxPinAttempts) {
        _lockoutUntil = current.add(lockoutDuration);
        throw PrivateFinanceException(
          'locked_out',
          'Too many wrong PIN attempts. Try again in ${lockoutDuration.inMinutes} minute(s).',
        );
      }
      throw PrivateFinanceException(
        'wrong_pin',
        'Wrong PIN. ${maxPinAttempts - _failedAttempts} attempt(s) left.',
      );
    }
  }

  /// Unlocks with the recovery code on this device, or restores the key bundle
  /// on a new device from the recovery envelope record and optionally sets a
  /// new PIN.
  Future<void> recoverWithCode(String recoveryCode, {String? newPin}) async {
    await restore();
    final current = _now().toUtc();
    try {
      if (_bundle != null) {
        final key = await crypto.unlockWithRecovery(_bundle!, recoveryCode);
        _dropKey();
        _key = key;
        unlockedWith = 'recovery';
        _failedAttempts = 0;
        _lockoutUntil = null;
        _lastUnlockAt = current;
        if (newPin != null && newPin.trim().isNotEmpty) {
          _bundle = await crypto.rewrapPin(
            bundle: _bundle!,
            key: key,
            newPin: newPin,
          );
          _pendingRecovery = await crypto.sealRecoveryEnvelopeForCode(
            bundle: _bundle!,
            key: key,
            recoveryCode: recoveryCode,
          );
          _pendingHeader = true;
        }
        await _refreshRecords();
        await _persist();
        try {
          await syncPending();
        } on PrivateFinanceException {
          // Keep local recovery working offline.
        }
        return;
      }
      SealedBytes? envelopeBytes;
      List<SealedVaultRecord> remote = const <SealedVaultRecord>[];
      try {
        envelopeBytes = await source.getRecoveryEnvelope();
        remote = await source.listVaultRecords();
      } on PrivateFinanceException catch (e) {
        throw PrivateFinanceException(
          e.isOffline ? 'offline' : e.code,
          e.isOffline
              ? 'Connect to the server to recover the vault on a new device.'
              : e.message,
        );
      }
      if (envelopeBytes == null) {
        for (final rec in remote) {
          if (rec.operationId == kRecoveryEnvelopeOperationId) {
            envelopeBytes = SealedBytes(
              ciphertext: rec.ciphertext,
              nonce: rec.nonce,
            );
          }
        }
      }
      if (envelopeBytes == null) {
        throw const PrivateFinanceException(
          'recovery_not_found',
          'No recovery code is saved for this account.',
        );
      }
      final recovered = await crypto.openRecoveryEnvelope(
        envelopeBytes,
        recoveryCode,
      );
      _dropKey();
      _bundle = recovered.bundle;
      _key = recovered.key;
      unlockedWith = 'recovery';
      _failedAttempts = 0;
      _lockoutUntil = null;
      _lastUnlockAt = current;
      _remoteWiped = false;
      _biometricEnabled = false;
      _deviceId = _newId();
      _sealed
        ..clear()
        ..addAll(
          remote.where((r) => r.operationId != kRecoveryEnvelopeOperationId),
        );
      _pending.clear();
      _pendingRecovery = null;
      _pendingHeader = false;
      await _secure.deleteBiometricKey();
      if (newPin != null && newPin.trim().isNotEmpty) {
        _bundle = await crypto.rewrapPin(
          bundle: _bundle!,
          key: recovered.key,
          newPin: newPin,
        );
        _pendingRecovery = await crypto.sealRecoveryEnvelopeForCode(
          bundle: _bundle!,
          key: recovered.key,
          recoveryCode: recoveryCode,
        );
        _pendingHeader = true;
      }
      await _refreshRecords();
      await _persist();
      try {
        await syncPending();
      } on PrivateFinanceException {
        // Keep local recovery working offline.
      }
    } on VaultUnlockException catch (e) {
      throw PrivateFinanceException('wrong_recovery', e.message);
    }
  }

  Future<void> setPin(String newPin) async {
    final key = _requireKey();
    try {
      _bundle = await crypto.rewrapPin(
        bundle: _bundle!,
        key: key,
        newPin: newPin,
      );
    } on VaultUnlockException catch (e) {
      throw PrivateFinanceException('invalid_pin', e.message);
    }
    _pendingHeader = true;
    await _persist();
    try {
      await syncPending();
    } on PrivateFinanceException {
      // Header sync retries later.
    }
  }

  /// Rotates the recovery code. The data key is rewrapped with the new code,
  /// the bundle gets a new recovery envelope, and the old code stops working.
  Future<void> rotateRecoveryCode(String newRecoveryCode) async {
    final key = _requireKey();
    try {
      final rotated = await crypto.rotateRecovery(
        bundle: _bundle!,
        key: key,
        newRecoveryCode: newRecoveryCode,
      );
      _bundle = rotated.bundle;
      _pendingRecovery = rotated.envelope;
      _pendingHeader = true;
      await _persist();
      try {
        await syncPending();
      } on PrivateFinanceException {
        // Queued for the next sync; local rotation already holds.
      }
    } on VaultUnlockException catch (e) {
      throw PrivateFinanceException('invalid_recovery_code', e.message);
    }
  }

  /// Enables biometric unlock by storing the data key in the OS secure store
  /// after confirming the vault PIN. The biometric prompt is required before
  /// that key is read again.
  Future<void> enableBiometricUnlock(String pin) async {
    await restore();
    final bundle = _bundle;
    if (bundle == null) {
      throw const PrivateFinanceException(
        'no_vault',
        'Create the private vault first.',
      );
    }
    VaultKey? verified;
    try {
      verified = await crypto.unlockWithPin(bundle, pin);
    } on VaultUnlockException catch (e) {
      throw PrivateFinanceException('wrong_pin', e.message);
    }
    try {
      if (!await _secure.isBiometricAvailable()) {
        throw const PrivateFinanceException(
          'biometric_unavailable',
          'Biometric unlock is not available on this device.',
        );
      }
      final keyToStore = _key ?? verified;
      await _secure.writeBiometricKey(await keyToStore.extractBytes());
      if (_key == null) {
        _key = verified;
        verified = null;
        unlockedWith = 'biometric_setup';
        _failedAttempts = 0;
        _lockoutUntil = null;
        _lastUnlockAt = _now().toUtc();
        await _refreshRecords();
      }
      _biometricEnabled = true;
      await _persist();
    } finally {
      verified?.dispose();
    }
  }

  Future<void> disableBiometricUnlock() async {
    await restore();
    _biometricEnabled = false;
    await _secure.deleteBiometricKey();
    if (_bundle != null) await _persist();
  }

  /// Unlocks with the OS biometric prompt and the OS-stored key. This path
  /// does not use the PIN attempt counter, like recovery.
  Future<bool> unlockWithBiometrics() async {
    await restore();
    final bundle = _bundle;
    if (bundle == null) {
      throw const PrivateFinanceException(
        'no_vault',
        'Create the private vault first.',
      );
    }
    if (!_biometricEnabled || !await _secure.isBiometricAvailable()) {
      throw const PrivateFinanceException(
        'biometric_unavailable',
        'Biometric unlock is not enabled on this device.',
      );
    }
    final approved = await _secure.authenticateBiometric(
      'Unlock private finance',
    );
    if (!approved) {
      throw const PrivateFinanceException(
        'biometric_failed',
        'Biometric check failed or was cancelled.',
      );
    }
    final bytes = await _secure.readBiometricKey();
    if (bytes == null) {
      throw const PrivateFinanceException(
        'biometric_unavailable',
        'No biometric key is stored on this device.',
      );
    }
    final key = VaultKey.fromBytes(bytes);
    if (!await verifyKeyCheck(key, bundle.keyCheck)) {
      key.dispose();
      throw const PrivateFinanceException(
        'biometric_failed',
        'The stored biometric key does not open this vault.',
      );
    }
    _dropKey();
    _key = key;
    unlockedWith = 'biometric';
    _failedAttempts = 0;
    _lockoutUntil = null;
    _lastUnlockAt = _now().toUtc();
    await _refreshRecords();
    await _persist();
    try {
      await syncPending();
    } on PrivateFinanceException {
      // Local unlock still works while offline.
    }
    return true;
  }

  Future<List<VaultDevice>> loadDevices() async {
    if (_bundle == null) return const <VaultDevice>[];
    final list = await source.listDevices();
    _devices = list;
    final own = _deviceId;
    if (own != null && list.any((d) => d.deviceId == own && d.isWiped)) {
      await _applyRemoteWipe();
      return const <VaultDevice>[];
    }
    return list;
  }

  /// Refreshes the device list and wipes local key material when the server
  /// reports this device as wiped. Returns true when a wipe happened.
  Future<bool> refreshSecurityState() async {
    if (_bundle == null) return false;
    try {
      await loadDevices();
      return _remoteWiped;
    } on PrivateFinanceException catch (e) {
      if (e.code == 'device_wiped') {
        await _applyRemoteWipe();
        return true;
      }
      lastSyncError = e.message;
      return false;
    }
  }

  /// Remote wipe: marks another device as wiped on the server. Wiping this
  /// device also erases local key material immediately.
  Future<VaultDevice> wipeDevice(String targetDeviceId) async {
    _requireKey();
    final device = await source.wipeDevice(targetDeviceId);
    _devices = <VaultDevice>[
      for (final d in _devices)
        if (d.deviceId == device.deviceId) device else d,
    ];
    if (targetDeviceId == _deviceId) await _applyRemoteWipe();
    return device;
  }

  /// Saves an encrypted export envelope (no plaintext rows) and returns the
  /// path or handle used by the export store.
  Future<String> saveStatementExport(PasswordExport export) =>
      _exportStore.save(export);

  Future<PasswordExport?> readSavedExport(String fileName) =>
      _exportStore.read(fileName);

  /// Pushes the header and queued sealed records, then merges server records.
  /// Returns false when offline; the queue is kept for the next try.
  Future<bool> syncPending() async {
    final bundle = _bundle;
    if (bundle == null) return false;
    if (_syncing) return false;
    _syncing = true;
    try {
      if (_pendingHeader) {
        await source.upsertVaultHeader(
          keyVersion: bundle.keyVersion,
          wrappedKeyCheck: base64Encode(bundle.keyCheck),
        );
        _pendingHeader = false;
        await _persist();
      }
      final deviceId = _deviceId;
      if (deviceId != null && deviceId.isNotEmpty) {
        await source.registerDevice(deviceId: deviceId, deviceName: ownerLabel);
      }
      final pendingRecovery = _pendingRecovery;
      if (pendingRecovery != null) {
        await source.putRecoveryEnvelope(
          ciphertext: pendingRecovery.ciphertext,
          nonce: pendingRecovery.nonce,
          keyVersion: bundle.keyVersion,
        );
        _pendingRecovery = null;
        await _persist();
      }
      final queued = <SealedVaultRecord>[
        for (final op in _pending) ..._sealed.where((s) => s.operationId == op),
      ];
      for (final rec in queued) {
        await source.appendVaultRecord(rec);
        _pending.remove(rec.operationId);
        await _persist();
      }
      final remoteDevices = await source.listDevices();
      _devices = remoteDevices;
      if (deviceId != null &&
          remoteDevices.any((d) => d.deviceId == deviceId && d.isWiped)) {
        await _applyRemoteWipe();
        lastSyncError = 'This device was wiped by the vault owner.';
        return false;
      }
      final remote = await source.listVaultRecords();
      for (final rec in remote) {
        if (!_sealed.any((s) => s.operationId == rec.operationId)) {
          _sealed.add(rec);
        }
      }
      if (_key != null) await _refreshRecords();
      await _persist();
      lastSyncError = null;
      return true;
    } on PrivateFinanceException catch (e) {
      if (e.code == 'device_wiped') {
        await _applyRemoteWipe();
        lastSyncError = 'This device was wiped by the vault owner.';
        return false;
      }
      lastSyncError = e.message;
      if (e.isOffline) return false;
      rethrow;
    } finally {
      _syncing = false;
    }
  }

  Future<void> _refreshRecords() async {
    final key = _key;
    if (key == null) return;
    final byId = <String, PrivateRecord>{};
    for (final rec in _sealed) {
      if (rec.operationId == kRecoveryEnvelopeOperationId) continue;
      try {
        final opened = await crypto.openRecord(key, rec.ciphertext, rec.nonce);
        final existing = byId[opened.id];
        if (existing == null || opened.revision >= existing.revision) {
          byId[opened.id] = opened;
        }
      } catch (_) {
        // Skip damaged or foreign records without breaking unlock.
      }
    }
    final list = byId.values.toList()
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    _records = list;
  }

  Future<void> _saveRecord(PrivateRecord record) async {
    final key = _requireKey();
    final opId = record.deviceOperationId.isEmpty
        ? _newId()
        : record.deviceOperationId;
    final withOp = record.copyWith(deviceOperationId: opId);
    final sealed = await crypto.sealRecord(key, withOp);
    final rec = SealedVaultRecord(
      operationId: opId,
      recordType: withOp.kind,
      ciphertext: sealed.ciphertext,
      nonce: sealed.nonce,
      keyVersion: _bundle!.keyVersion,
    );
    _sealed.add(rec);
    _pending.add(opId);
    _records.removeWhere((r) => r.id == withOp.id);
    _records.add(withOp);
    _records.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    await _persist();
    try {
      await syncPending();
    } on PrivateFinanceException {
      // Saved locally and queued; the UI shows the sync warning.
    }
  }

  Future<PrivateRecord> _add({
    required String kind,
    int amountMinor = 0,
    String currency = 'PKR',
    DateTime? occurredAt,
    String category = 'other',
    String note = '',
    String accountId = 'cash',
    Map<String, Object?> meta = const <String, Object?>{},
  }) async {
    _requireKey();
    final at = (occurredAt ?? _now()).toUtc();
    final record = PrivateRecord(
      id: _newId(),
      kind: kind,
      amountMinor: amountMinor,
      currency: currency,
      occurredAt: at,
      category: category,
      note: note,
      accountId: accountId,
      meta: Map<String, Object?>.from(meta),
      revision: 1,
    );
    await _saveRecord(record);
    return record;
  }

  Future<PrivateRecord> addAccount({
    required String name,
    int balanceMinor = 0,
    String type = 'cash',
  }) => _add(
    kind: 'account',
    amountMinor: balanceMinor,
    note: name,
    category: type,
    meta: <String, Object?>{'name': name, 'type': type},
  );

  Future<PrivateRecord> addExpense({
    required int amountMinor,
    required String category,
    String note = '',
    DateTime? occurredAt,
    String accountId = 'cash',
  }) {
    if (amountMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Expense amount must be positive.',
      );
    return _add(
      kind: 'expense',
      amountMinor: amountMinor,
      category: category,
      note: note,
      occurredAt: occurredAt,
      accountId: accountId,
    );
  }

  Future<PrivateRecord> addIncome({
    required int amountMinor,
    required String category,
    String note = '',
    DateTime? occurredAt,
    bool expected = false,
    String accountId = 'cash',
  }) {
    if (amountMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Income amount must be positive.',
      );
    return _add(
      kind: 'income',
      amountMinor: amountMinor,
      category: category,
      note: note,
      occurredAt: occurredAt,
      accountId: accountId,
      meta: <String, Object?>{'expected': expected},
    );
  }

  Future<PrivateRecord> addBill({
    required String name,
    required int amountMinor,
    required DateTime dueOn,
    String category = 'utilities',
  }) {
    if (amountMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Bill amount must be positive.',
      );
    return _add(
      kind: 'bill',
      amountMinor: amountMinor,
      category: category,
      note: name,
      occurredAt: dueOn.toUtc(),
      meta: <String, Object?>{
        'dueOn': dueOn.toUtc().toIso8601String(),
        'paid': false,
      },
    );
  }

  Future<PrivateRecord> upsertBudget({
    required String category,
    required int limitMinor,
  }) async {
    _requireKey();
    if (limitMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Budget limit must be positive.',
      );
    final existing = _records
        .where((r) => r.kind == 'budget' && r.category == category)
        .toList();
    if (existing.isEmpty) {
      return _add(
        kind: 'budget',
        amountMinor: limitMinor,
        category: category,
        note: 'Monthly budget',
      );
    }
    final old = existing.first;
    final updated = old.copyWith(
      amountMinor: limitMinor,
      revision: old.revision + 1,
      deviceOperationId: '',
      meta: <String, Object?>{...old.meta},
    );
    await _saveRecord(updated);
    return updated;
  }

  Future<PrivateRecord> markBillPaid(
    String billId, {
    String accountId = 'cash',
  }) async {
    _requireKey();
    final bills = _records
        .where((r) => r.id == billId && r.kind == 'bill')
        .toList();
    if (bills.isEmpty)
      throw const PrivateFinanceException(
        'not_found',
        'No bill matches that id.',
      );
    final bill = bills.first;
    if (bill.meta['paid'] == true) {
      final paidExpense = _records
          .where((r) => r.kind == 'expense' && r.meta['billId'] == billId)
          .toList();
      if (paidExpense.isNotEmpty) return paidExpense.first;
    }
    final at = _now().toUtc();
    final updated = bill.copyWith(
      revision: bill.revision + 1,
      deviceOperationId: '',
      meta: <String, Object?>{
        ...bill.meta,
        'paid': true,
        'paidAt': at.toIso8601String(),
      },
    );
    await _saveRecord(updated);
    final expense = await _add(
      kind: 'expense',
      amountMinor: bill.amountMinor,
      category: bill.category,
      note: bill.note.isEmpty ? 'Bill paid' : '${bill.note} (bill paid)',
      occurredAt: at,
      accountId: accountId,
      meta: <String, Object?>{'billId': bill.id},
    );
    return expense;
  }

  Future<PrivateRecord> addLoan({
    required String person,
    required int amountMinor,
    String direction = 'given',
    String disputeNote = '',
  }) {
    if (amountMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Loan amount must be positive.',
      );
    if (direction != 'given' && direction != 'taken') {
      throw const PrivateFinanceException(
        'invalid_request',
        'Loan direction must be given or taken.',
      );
    }
    return _add(
      kind: 'loan',
      amountMinor: amountMinor,
      category: 'loan',
      note: person,
      meta: <String, Object?>{
        'person': person,
        'direction': direction,
        'repaidMinor': 0,
        'disputeNote': disputeNote,
      },
    );
  }

  Future<PrivateRecord> repayLoan(String loanId, int amountMinor) async {
    _requireKey();
    if (amountMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Repayment must be positive.',
      );
    final loans = _records
        .where(
          (r) =>
              r.id == loanId && r.kind == 'loan' && r.meta['parentId'] == null,
        )
        .toList();
    if (loans.isEmpty)
      throw const PrivateFinanceException(
        'not_found',
        'No loan matches that id.',
      );
    final loan = loans.first;
    final repaid = (loan.meta['repaidMinor'] as num?)?.toInt() ?? 0;
    if (repaid + amountMinor > loan.amountMinor) {
      throw const PrivateFinanceException(
        'invalid_request',
        'Repayment is more than the remaining balance.',
      );
    }
    final updated = loan.copyWith(
      revision: loan.revision + 1,
      deviceOperationId: '',
      meta: <String, Object?>{
        ...loan.meta,
        'repaidMinor': repaid + amountMinor,
        'lastRepaymentAt': _now().toUtc().toIso8601String(),
      },
    );
    await _saveRecord(updated);
    return updated;
  }

  /// Sends a loan statement snapshot. Once sent, the same snapshot is returned
  /// and cannot be edited; later repayments do not change it.
  Future<LoanStatementResult> sendLoanStatement(String loanId) async {
    _requireKey();
    final loans = _records
        .where((r) => r.id == loanId && r.kind == 'loan')
        .toList();
    if (loans.isEmpty)
      throw const PrivateFinanceException(
        'not_found',
        'No loan matches that id.',
      );
    final loan = loans.first;
    if (loan.meta['statementSent'] == true &&
        loan.meta['statementText'] is String) {
      return LoanStatementResult(
        text: '${loan.meta['statementText']}',
        fingerprint: '${loan.meta['statementFingerprint']}',
        alreadySent: true,
      );
    }
    final summary = engine.loanById(loanId);
    if (summary == null)
      throw const PrivateFinanceException(
        'not_found',
        'No loan matches that id.',
      );
    final text = engine.loanStatementText(summary);
    final fingerprint = _fingerprint(text);
    final updated = loan.copyWith(
      revision: loan.revision + 1,
      deviceOperationId: '',
      meta: <String, Object?>{
        ...loan.meta,
        'statementSent': true,
        'statementText': text,
        'statementFingerprint': fingerprint,
        'statementSentAt': _now().toUtc().toIso8601String(),
      },
    );
    await _saveRecord(updated);
    return LoanStatementResult(
      text: text,
      fingerprint: fingerprint,
      alreadySent: false,
    );
  }

  /// Stores a bill photo as an encrypted vault note. The bytes stay sealed on
  /// the device and queue for sync when offline; only the owner can open them.
  Future<PrivateRecord> attachBillPhoto({
    required String billId,
    required String fileName,
    required List<int> bytes,
  }) async {
    _requireKey();
    if (!_records.any((r) => r.id == billId && r.kind == 'bill')) {
      throw const PrivateFinanceException(
        'not_found',
        'No bill matches that id.',
      );
    }
    if (bytes.isEmpty) {
      throw const PrivateFinanceException(
        'invalid_request',
        'The bill photo is empty.',
      );
    }
    return _add(
      kind: 'note',
      note: 'Bill photo',
      occurredAt: _now().toUtc(),
      meta: <String, Object?>{
        'noteKind': 'bill_photo',
        'billId': billId,
        'fileName': fileName,
        'imageBase64': base64Encode(bytes),
      },
    );
  }

  Future<PrivateRecord> addGoal({
    required String name,
    required int targetMinor,
    int savedMinor = 0,
    int monthlyContributionMinor = 0,
    String goalKind = 'savings',
  }) {
    if (targetMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Goal target must be positive.',
      );
    return _add(
      kind: 'goal',
      amountMinor: targetMinor,
      category: goalKind,
      note: name,
      meta: <String, Object?>{
        'name': name,
        'goalKind': goalKind,
        'savedMinor': savedMinor,
        'monthlyContributionMinor': monthlyContributionMinor,
      },
    );
  }

  Future<PrivateRecord> contributeGoal(String goalId, int amountMinor) async {
    _requireKey();
    if (amountMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Contribution must be positive.',
      );
    final goals = _records
        .where((r) => r.id == goalId && r.kind == 'goal')
        .toList();
    if (goals.isEmpty)
      throw const PrivateFinanceException(
        'not_found',
        'No goal matches that id.',
      );
    final goal = goals.first;
    final saved = (goal.meta['savedMinor'] as num?)?.toInt() ?? 0;
    final updated = goal.copyWith(
      revision: goal.revision + 1,
      deviceOperationId: '',
      meta: <String, Object?>{...goal.meta, 'savedMinor': saved + amountMinor},
    );
    await _saveRecord(updated);
    return updated;
  }

  Future<PrivateRecord> addCharity({
    required int amountMinor,
    required String receiptNo,
    String note = '',
  }) {
    if (amountMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Charity amount must be positive.',
      );
    if (receiptNo.trim().isEmpty)
      throw const PrivateFinanceException(
        'invalid_request',
        'Receipt number is required.',
      );
    return _add(
      kind: 'goal',
      amountMinor: amountMinor,
      category: 'charity',
      note: note,
      occurredAt: _now().toUtc(),
      meta: <String, Object?>{
        'goalKind': 'charity',
        'name': note,
        'receiptNo': receiptNo,
      },
    );
  }

  AssistantAnswer askAssistant(String question) {
    _requireKey();
    assistantQuestionCount++;
    return engine.ask(question);
  }

  Future<PasswordExport> exportStatement({
    required String password,
    required DateTime from,
    required DateTime to,
  }) async {
    _requireKey();
    final current = _now().toUtc();
    final stamp =
        '${current.year}-${current.month.toString().padLeft(2, '0')}-${current.day.toString().padLeft(2, '0')}';
    final watermark =
        'CampusCore private statement — $ownerLabel — confidential — $stamp';
    final content = engine.statementCsv(
      from: from.toUtc(),
      to: to.toUtc(),
      ownerLabel: ownerLabel,
    );
    try {
      final export = await crypto.sealExport(
        password: password,
        fileName: 'private-statement-$stamp.csv.enc',
        content: content,
        watermark: watermark,
      );
      await _add(
        kind: 'note',
        note: 'Statement export',
        occurredAt: current,
        meta: <String, Object?>{
          'noteKind': 'export_log',
          'fileName': export.fileName,
          'watermark': watermark,
          'format': export.format,
          'exportedAt': current.toIso8601String(),
        },
      );
      return export;
    } on VaultUnlockException catch (e) {
      throw PrivateFinanceException('invalid_export_password', e.message);
    }
  }

  Future<String> openStatementExport(
    PasswordExport export,
    String password,
  ) async {
    try {
      return await crypto.openExport(export, password);
    } on VaultUnlockException catch (e) {
      throw PrivateFinanceException('wrong_export_password', e.message);
    }
  }

  Future<ImportOutcome> importStatement({
    required String fileName,
    required String content,
  }) async {
    _requireKey();
    if (content.trim().isEmpty) {
      throw const PrivateFinanceException(
        'invalid_request',
        'The statement file is empty.',
      );
    }
    final outcome = engine.matchImport(
      engine.parseStatement(content, fileName: fileName),
      fileName: fileName,
      fileContent: content,
    );
    for (final rec in outcome.imported) {
      await _saveRecord(rec);
    }
    await _saveRecord(outcome.fileRecord);
    return outcome;
  }

  Future<HouseholdShare> inviteHouseholdMember({
    required String phone,
    String role = 'view',
    List<String> accounts = const <String>[],
    List<String> categories = const <String>[],
    bool phoneVerified = false,
  }) async {
    _requireKey();
    final cleanPhone = phone.replaceAll(' ', '');
    if (!RegExp(r'^\+?[0-9]{10,15}$').hasMatch(cleanPhone)) {
      throw const PrivateFinanceException(
        'invalid_phone',
        'Enter a phone number with 10 to 15 digits.',
      );
    }
    if (!phoneVerified) {
      throw const PrivateFinanceException(
        'phone_not_verified',
        'Verify the phone number before sending an invitation.',
      );
    }
    if (role != 'view' && role != 'contribute') {
      throw const PrivateFinanceException(
        'invalid_request',
        'Role must be view or contribute.',
      );
    }
    final shareId = _newId();
    final at = _now().toUtc();
    await _add(
      kind: 'note',
      note: 'Household invite',
      occurredAt: at,
      meta: <String, Object?>{
        'noteKind': 'household_share',
        'shareId': shareId,
        'action': 'invite',
        'phone': cleanPhone,
        'role': role,
        'accounts': accounts,
        'categories': categories,
        'active': true,
        'phoneVerified': true,
      },
    );
    return HouseholdShare(
      shareId: shareId,
      phone: cleanPhone,
      role: role,
      accounts: accounts,
      categories: categories,
      active: true,
      action: 'invite',
      at: at,
    );
  }

  Future<HouseholdShare?> setHouseholdRole({
    required String shareId,
    required String role,
    List<String>? accounts,
    List<String>? categories,
  }) async {
    _requireKey();
    if (role != 'view' && role != 'contribute') {
      throw const PrivateFinanceException(
        'invalid_request',
        'Role must be view or contribute.',
      );
    }
    final current = _latestShares()[shareId];
    if (current == null || !current.active) {
      throw const PrivateFinanceException(
        'not_found',
        'No active household member matches that id.',
      );
    }
    final at = _now().toUtc();
    final nextAccounts = accounts ?? current.accounts;
    final nextCategories = categories ?? current.categories;
    await _add(
      kind: 'note',
      note: 'Household access update',
      occurredAt: at,
      meta: <String, Object?>{
        'noteKind': 'household_share',
        'shareId': shareId,
        'action': 'update',
        'phone': current.phone,
        'role': role,
        'accounts': nextAccounts,
        'categories': nextCategories,
        'active': true,
        'phoneVerified': true,
      },
    );
    return HouseholdShare(
      shareId: shareId,
      phone: current.phone,
      role: role,
      accounts: nextAccounts,
      categories: nextCategories,
      active: true,
      action: 'update',
      at: at,
    );
  }

  Future<void> removeHouseholdMember(String shareId) async {
    _requireKey();
    final current = _latestShares()[shareId];
    if (current == null)
      throw const PrivateFinanceException(
        'not_found',
        'No household member matches that id.',
      );
    if (!current.active) return;
    await _add(
      kind: 'note',
      note: 'Household access removed',
      occurredAt: _now().toUtc(),
      meta: <String, Object?>{
        'noteKind': 'household_share',
        'shareId': shareId,
        'action': 'remove',
        'phone': current.phone,
        'role': current.role,
        'accounts': current.accounts,
        'categories': current.categories,
        'active': false,
        'phoneVerified': true,
      },
    );
  }

  Map<String, HouseholdShare> _latestShares() {
    final events = householdAccessLog();
    final latest = <String, HouseholdShare>{};
    for (final event in events) {
      latest[event.shareId] = event;
    }
    return latest;
  }

  List<HouseholdShare> householdAccessLog() {
    final list =
        _records.where((r) => r.meta['noteKind'] == 'household_share').map((r) {
          return HouseholdShare(
            shareId: '${r.meta['shareId'] ?? ''}',
            phone: '${r.meta['phone'] ?? ''}',
            role: '${r.meta['role'] ?? 'view'}',
            accounts: stringListOf(r.meta['accounts']),
            categories: stringListOf(r.meta['categories']),
            active: r.meta['active'] == true,
            action: '${r.meta['action'] ?? 'invite'}',
            at: r.occurredAt,
          );
        }).toList()..sort((a, b) => a.at.compareTo(b.at));
    return list;
  }

  List<HouseholdShare> householdMembers({bool includeRemoved = false}) {
    final latest = _latestShares().values.toList()
      ..sort((a, b) => a.phone.compareTo(b.phone));
    if (includeRemoved) return latest;
    return latest.where((s) => s.active).toList(growable: false);
  }

  /// Creates a school-side owner draw request and appends the matching sealed
  /// entry to the owner's vault. The school sees only amount, direction,
  /// purpose and the opaque vault reference; approval needs a second person.
  Future<OwnerDrawRequest> requestOwnerDraw({
    required String branchId,
    required String direction,
    required int amountMinor,
    required String purpose,
    String currency = 'PKR',
  }) async {
    final key = _requireKey();
    if (amountMinor <= 0)
      throw const PrivateFinanceException(
        'invalid_request',
        'Amount must be positive.',
      );
    if (purpose.trim().isEmpty)
      throw const PrivateFinanceException(
        'invalid_request',
        'Purpose is required.',
      );
    if (direction != 'draw' &&
        direction != 'loan_to_school' &&
        direction != 'repayment') {
      throw const PrivateFinanceException(
        'invalid_request',
        'Direction must be draw, loan_to_school or repayment.',
      );
    }
    final vaultRef = _newId();
    final recordType = direction == 'loan_to_school' ? 'loan' : 'income';
    final current = _now().toUtc();
    final record = PrivateRecord(
      id: _newId(),
      kind: recordType,
      amountMinor: amountMinor,
      currency: currency,
      occurredAt: current,
      category: direction == 'draw'
          ? 'owner_draw'
          : direction == 'loan_to_school'
          ? 'owner_loan'
          : 'loan_repayment',
      note: purpose.trim(),
      meta: <String, Object?>{
        'ownerDraw': direction,
        'vaultRef': vaultRef,
        'purpose': purpose.trim(),
        'branchId': branchId,
      },
    );
    final sealed = await crypto.sealRecord(key, record);
    final request = await source.createDrawRequest(
      branchId: branchId,
      operationId: _newId(),
      direction: direction,
      amountMinor: amountMinor,
      currency: currency,
      purpose: purpose.trim(),
      vaultRef: vaultRef,
      ciphertext: sealed.ciphertext,
      nonce: sealed.nonce,
      keyVersion: _bundle!.keyVersion,
    );
    _sealed.add(
      SealedVaultRecord(
        operationId: vaultRef,
        recordType: recordType,
        ciphertext: sealed.ciphertext,
        nonce: sealed.nonce,
        keyVersion: _bundle!.keyVersion,
      ),
    );
    _records.add(record);
    _records.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    await _persist();
    return request;
  }

  Future<List<OwnerDrawRequest>> listDrawRequests(String branchId) =>
      source.listDrawRequests(branchId);

  Future<List<OwnerDraw>> listDraws(String branchId) =>
      source.listDraws(branchId);

  Future<OwnerDrawDecisionResult> approveDraw(
    String requestId, {
    required String branchId,
  }) =>
      source.approveDraw(requestId, branchId: branchId, operationId: _newId());

  Future<OwnerDrawDecisionResult> rejectDraw(
    String requestId, {
    required String branchId,
  }) => source.rejectDraw(requestId, branchId: branchId, operationId: _newId());
}

List<int> _b64(String value) {
  if (value.isEmpty) return const <int>[];
  try {
    return base64Decode(value);
  } catch (_) {
    return const <int>[];
  }
}

String _fingerprint(String text) {
  var hash = 0x811c9dc5;
  for (final code in utf8.encode(text)) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}
