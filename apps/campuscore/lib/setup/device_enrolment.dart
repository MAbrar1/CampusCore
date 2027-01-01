import 'dart:convert';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import '../features/fees/print/receipt_block_client.dart';
import 'device_revocation_transport.dart';

/// The workspace is not enrolled, or the enrolment record is not usable.
class EnrolmentException implements Exception {
  const EnrolmentException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'EnrolmentException($code): $message';
}

/// The record the Super Admin console returns when it enrols one device.
///
/// The console owns enrolment (only a platform operator may enrol), so the
/// device never invents an id or a key fingerprint: it imports what the console
/// issued. The JSON is the console's device body, plus the API base the app
/// should ask for receipt numbers.
class DeviceEnrolment {
  const DeviceEnrolment({
    required this.tenantId,
    required this.branchId,
    required this.deviceId,
    required this.deviceKind,
    required this.publicKeyFingerprint,
    required this.apiBase,
    this.registeredAt,
  });

  /// Reads the console record. Accepts both the console's names (`id`, `kind`,
  /// `fingerprint`) and the workspace's names (`deviceId`, `deviceKind`,
  /// `publicKeyFingerprint`), so the operator can paste the console answer.
  factory DeviceEnrolment.fromJson(Map<String, Object?> json) {
    String text(List<String> keys) {
      for (final key in keys) {
        final value = '${json[key] ?? ''}'.trim();
        if (value.isNotEmpty && value != 'null') return value;
      }
      return '';
    }

    final tenantId = text(<String>['tenantId']);
    final branchId = text(<String>['branchId']);
    final deviceId = text(<String>['deviceId', 'id']);
    final deviceKind = text(<String>['deviceKind', 'kind']);
    final fingerprint = text(<String>['publicKeyFingerprint', 'fingerprint']);
    final apiBase = text(<String>['apiBase', 'api_base']);
    if (!_isUuid(tenantId) || !_isUuid(deviceId)) {
      throw const EnrolmentException(
        'missing_ids',
        'The record needs the tenant id and the device id as UUIDs.',
      );
    }
    if (!_isUuid(branchId)) {
      throw const EnrolmentException(
        'missing_branch',
        'The record needs the branch id, because receipt numbers belong to one branch.',
      );
    }
    if (deviceKind.isEmpty) {
      throw const EnrolmentException('missing_kind', 'The record needs the device kind.');
    }
    if (!_isFingerprint(fingerprint)) {
      throw const EnrolmentException(
        'bad_fingerprint',
        'The record needs the device fingerprint as 64 hex characters.',
      );
    }
    final uri = Uri.tryParse(apiBase);
    if (uri == null ||
        !(uri.isScheme('http') || uri.isScheme('https')) ||
        uri.host.isEmpty) {
      throw const EnrolmentException(
        'bad_api_base',
        'The record needs the server address, for example https://api.school.example.',
      );
    }
    final at = DateTime.tryParse(text(<String>['registeredAt'])) ??
        DateTime.now().toUtc();
    return DeviceEnrolment(
      tenantId: tenantId,
      branchId: branchId,
      deviceId: deviceId,
      deviceKind: deviceKind,
      publicKeyFingerprint: fingerprint.toLowerCase(),
      apiBase: apiBase.replaceAll(RegExp(r'/+$'), ''),
      registeredAt: at.toUtc(),
    );
  }

  /// Parses the pasted JSON text.
  static DeviceEnrolment parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) {
      throw const EnrolmentException('empty', 'Paste the device record from the console.');
    }
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) {
        throw const EnrolmentException('not_object', 'The record must be one JSON object.');
      }
      return DeviceEnrolment.fromJson(Map<String, Object?>.from(decoded));
    } on EnrolmentException {
      rethrow;
    } on FormatException {
      throw const EnrolmentException('not_json', 'The record is not valid JSON.');
    }
  }

  final String tenantId;
  final String branchId;
  final String deviceId;
  final String deviceKind;
  final String publicKeyFingerprint;
  final String apiBase;
  final DateTime? registeredAt;

  static bool _isUuid(String value) => RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
      ).hasMatch(value);

  static bool _isFingerprint(String value) =>
      RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(value);
}

/// The enrolled identity of this workspace, as the server knows it.
class DeviceIdentity {
  const DeviceIdentity({
    required this.tenantId,
    required this.deviceId,
    required this.deviceKind,
    required this.publicKeyFingerprint,
    required this.branchId,
    required this.apiBase,
    required this.registeredAt,
  });

  final String tenantId;
  final String deviceId;
  final String deviceKind;
  final String publicKeyFingerprint;
  final String branchId;
  final String apiBase;
  final DateTime registeredAt;
}

/// Reads and writes the one `device_identity` row of this workspace.
///
/// The row is written last, after the branch and server address, so an
/// interrupted enrolment leaves no identity that cannot ask for numbers.
class DeviceEnrolmentStore {
  DeviceEnrolmentStore({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now;

  /// The branch this device may print for. `device_identity` has no branch column.
  static const String branchKey = 'device.branch_id';

  /// The server the device asks for signed receipt blocks.
  static const String apiBaseKey = 'device.api_base';

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;

  /// The stored identity, or null when this workspace is not enrolled.
  DeviceIdentity? read() {
    final rows = _select(
      'SELECT device_id, tenant_id, device_kind, public_key_fingerprint, registered_at '
      'FROM device_identity LIMIT 2',
    );
    if (rows.length != 1) return null;
    final row = rows.first;
    final meta = _select(
      'SELECT key, value FROM workspace_meta WHERE key IN (?, ?)',
      <Object?>[branchKey, apiBaseKey],
    );
    final values = <String, String>{
      for (final entry in meta)
        if (entry['key'] != null) '${entry['key']}': '${entry['value'] ?? ''}',
    };
    final registeredAt = DateTime.tryParse('${row['registered_at'] ?? ''}');
    return DeviceIdentity(
      tenantId: '${row['tenant_id'] ?? ''}',
      deviceId: '${row['device_id'] ?? ''}',
      deviceKind: '${row['device_kind'] ?? ''}',
      publicKeyFingerprint: '${row['public_key_fingerprint'] ?? ''}',
      branchId: values[branchKey] ?? '',
      apiBase: values[apiBaseKey] ?? '',
      registeredAt: registeredAt?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  /// Writes the identity from a console record. A second enrolment is refused,
  /// so a workspace never silently moves to another tenant, branch or device.
  void enrol(DeviceEnrolment enrolment) {
    if (read() != null) {
      throw const EnrolmentException(
        'already_enrolled',
        'This workspace is already enrolled. Remove its workspace to enrol another device.',
      );
    }
    final now = _clock().toUtc().toIso8601String();
    _put(branchKey, enrolment.branchId, now);
    _put(apiBaseKey, enrolment.apiBase, now);
    _execute(
      'INSERT INTO device_identity (device_id, tenant_id, device_kind, '
      'public_key_fingerprint, registered_at) VALUES (?, ?, ?, ?, ?)',
      <Object?>[
        enrolment.deviceId,
        enrolment.tenantId,
        enrolment.deviceKind,
        enrolment.publicKeyFingerprint,
        (enrolment.registeredAt ?? _clock().toUtc()).toIso8601String(),
      ],
    );
  }

  void _put(String key, String value, String now) {
    _execute(
      'INSERT INTO workspace_meta (key, value, updated_at) VALUES (?, ?, ?) '
      'ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at',
      <Object?>[key, value, now],
    );
  }
}

/// One saved range of receipt numbers, for the setup screen.
class ReceiptBlockRange {
  const ReceiptBlockRange({required this.first, required this.last});

  final int first;
  final int last;

  String get label => '$first–$last';
}

/// What one enrolment or block request produced.
class DeviceEnrolmentResult {
  const DeviceEnrolmentResult({
    required this.identity,
    this.block,
    this.blockError,
    this.revoked = false,
  });

  final DeviceIdentity identity;
  final SignedReceiptBlock? block;

  /// A plain sentence for the operator when no block arrived. Null on success.
  final String? blockError;

  /// True when the server refused the device because it was revoked.
  final bool revoked;

  bool get hasBlock => block != null;
}

/// Enrols this workspace and gets signed receipt numbers for it.
///
/// A block is stored exactly as the server issued it. When the server cannot be
/// reached the identity is kept and printing keeps its honest "no receipt
/// number block" message until a later start asks again.
class DeviceEnrolmentService {
  DeviceEnrolmentService({
    required DeviceEnrolmentStore store,
    required OutboxExecute execute,
    required OutboxSelect select,
    ReceiptBlockTransport? transport,
    DeviceRevocationTransport? revocationTransport,
    Future<void> Function()? onRemoteRevoke,
    String? bearerToken,
    String Function()? tokenProvider,
    String? apiBase,
    this.count = 1000,
  })  : _store = store,
        _execute = execute,
        _select = select,
        _transport = transport ?? HttpReceiptBlockTransport(),
        _revocationTransport =
            revocationTransport ?? HttpDeviceRevocationTransport(),
        _onRemoteRevoke = onRemoteRevoke,
        _bearerToken = bearerToken,
        _tokenProvider = tokenProvider,
        _apiBase = apiBase;

  final DeviceEnrolmentStore _store;
  final OutboxExecute _execute;
  final OutboxSelect _select;
  final ReceiptBlockTransport _transport;
  final DeviceRevocationTransport _revocationTransport;
  final Future<void> Function()? _onRemoteRevoke;
  final String? _bearerToken;
  final String Function()? _tokenProvider;
  final String? _apiBase;
  final int count;
  bool _revokeNotified = false;

  /// Reads the live bearer token. A remote revoke empties the provider at once.
  String? get _activeBearerToken {
    final provider = _tokenProvider;
    if (provider != null) {
      final live = provider().trim();
      return live.isEmpty ? null : live;
    }
    return _bearerToken;
  }

  DeviceIdentity? get identity => _store.read();

  /// Parses, validates and stores the console record, then asks for a block.
  Future<DeviceEnrolmentResult> enrol(String raw) async {
    final record = DeviceEnrolment.parse(raw);
    _store.enrol(record);
    final stored = _store.read();
    if (stored == null) {
      throw const EnrolmentException('write_failed', 'The device identity was not saved.');
    }
    return _issue(stored);
  }

  String _baseFor(DeviceIdentity stored) {
    final configured = (_apiBase ?? '').trim();
    return configured.isEmpty ? stored.apiBase.trim() : configured;
  }

  /// Checks the server for a device revoke and calls the wipe callback when the
  /// device is no longer active. An offline or inconclusive check keeps the
  /// workspace usable and returns false.
  Future<bool> checkRemoteRevoke() async {
    final stored = _store.read();
    if (stored == null) return false;
    final base = _baseFor(stored);
    if (base.isEmpty) return false;
    try {
      await _revocationTransport.checkActive(
        baseUri: Uri.parse(base),
        tenantId: stored.tenantId,
        deviceId: stored.deviceId,
        bearerToken: _activeBearerToken,
      );
      return false;
    } on ReceiptBlockException catch (error) {
      if (!error.isDeviceRevoked) return false;
      await _notifyRemoteRevoke();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _notifyRemoteRevoke() async {
    if (_revokeNotified) return;
    _revokeNotified = true;
    final callback = _onRemoteRevoke;
    if (callback == null) return;
    try {
      await callback();
    } catch (_) {
      // A failed wipe must not crash a background revoke check. Allow a later
      // check to retry the wipe instead of leaving the session active.
      _revokeNotified = false;
    }
  }

  /// Asks the server for a block for the enrolled identity, if any is missing.
  Future<DeviceEnrolmentResult> issueBlock() async {
    final stored = _store.read();
    if (stored == null) {
      throw const EnrolmentException('not_enrolled', 'This workspace is not enrolled yet.');
    }
    return _issue(stored);
  }

  /// The saved block range for the enrolled branch, or null when there is none.
  ReceiptBlockRange? blockRange() {
    final stored = _store.read();
    if (stored == null || stored.branchId.isEmpty) return null;
    final rows = _select(
      'SELECT MIN(first_number) AS first, MAX(last_number) AS last '
      'FROM receipt_blocks WHERE branch_id = ?',
      <Object?>[stored.branchId],
    );
    if (rows.isEmpty) return null;
    final first = (rows.first['first'] as num?)?.toInt() ?? 0;
    final last = (rows.first['last'] as num?)?.toInt() ?? 0;
    if (first < 1 || last < first) return null;
    return ReceiptBlockRange(first: first, last: last);
  }

  Future<DeviceEnrolmentResult> _issue(DeviceIdentity stored) async {
    final base = _baseFor(stored);
    if (base.isEmpty) {
      return DeviceEnrolmentResult(
        identity: stored,
        blockError: 'This workspace has no server address, so no receipt numbers were requested.',
      );
    }
    try {
      final block = await ReceiptBlockBootstrap(
        execute: _execute,
        select: _select,
        transport: _transport,
        apiBase: Uri.parse(base),
      ).ensureBlock(
        tenantId: stored.tenantId,
        deviceId: stored.deviceId,
        branchId: stored.branchId,
        bearerToken: _activeBearerToken,
        count: count,
      );
      return DeviceEnrolmentResult(identity: stored, block: block);
    } on ReceiptBlockException catch (error) {
      if (error.isDeviceRevoked) {
        await _notifyRemoteRevoke();
        return DeviceEnrolmentResult(
          identity: stored,
          revoked: true,
          blockError: error.message,
        );
      }
      return DeviceEnrolmentResult(identity: stored, blockError: error.message);
    } catch (_) {
      return DeviceEnrolmentResult(
        identity: stored,
        blockError: 'The receipt numbers could not be read. Try again later.',
      );
    }
  }
}
