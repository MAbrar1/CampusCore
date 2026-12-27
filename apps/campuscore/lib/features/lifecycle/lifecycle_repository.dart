import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'lifecycle_models.dart';

class LifecycleRepositoryException implements Exception {
  const LifecycleRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'duplicate_reference', 'invalid_transition', 'same_state', 'undo_window_expired',
  'not_latest_transition', 'nothing_to_undo', 'dry_run_stale', 'clearance_required',
  'no_eligible_people', 'already_undone', 'invalid_state_for_certificate',
  'duplicate_approval_required', 'alumni_revoked', 'retention_rule_missing',
  'export_offer_required', 'purge_not_scheduled', 'purge_not_approved',
  'purge_not_due', 'self_approval', 'operation_conflict', 'state_conflict',
  'invalid_request', 'not_found', 'permission_missing', 'branch_scope',
};

abstract interface class LifecycleDataSource {
  Future<LifecycleOverview> loadOverview();

  /// Runs one lifecycle command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload);
}

const Map<String, String> _commandPaths = <String, String>{
  'settings_update': '/v1/lifecycle/settings',
  'person_register': '/v1/lifecycle/people',
  'person_transition': '/v1/lifecycle/people/{id}/transitions',
  'person_undo': '/v1/lifecycle/people/{id}/undo',
  'graduation_preview': '/v1/lifecycle/graduation/preview',
  'graduation_commit': '/v1/lifecycle/graduation/commit',
  'graduation_undo': '/v1/lifecycle/graduation/{id}/undo',
  'certificate_issue': '/v1/lifecycle/certificates',
  'certificate_revoke': '/v1/lifecycle/certificates/{serial}/revoke',
  'donation_record': '/v1/lifecycle/alumni/{id}/donations',
  'retention_configure': '/v1/lifecycle/retention/{id}',
  'purge_schedule': '/v1/lifecycle/purges',
  'purge_approve': '/v1/lifecycle/purges/{id}/approve',
  'purge_execute': '/v1/lifecycle/purges/{id}/execute',
};

class UnavailableLifecycleDataSource implements LifecycleDataSource {
  const UnavailableLifecycleDataSource();

  Never _unavailable() => throw const LifecycleRepositoryException(
        'unavailable',
        'The lifecycle service is not connected. Check the server address and try again.',
      );

  @override
  Future<LifecycleOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => _unavailable();
}

class HttpLifecycleDataSource implements LifecycleDataSource {
  HttpLifecycleDataSource({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  })  : _token = token,
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<LifecycleOverview> loadOverview() async {
    final body = await _send('GET', '/v1/lifecycle?branchId=${Uri.encodeQueryComponent(branchId)}');
    return LifecycleOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) {
    final body = <String, Object?>{'branchId': branchId, ...payload};
    final method = kind == 'settings_update' ? 'PATCH' : (kind == 'retention_configure' ? 'PUT' : 'POST');
    return _send(method, _pathFor(kind, payload), body);
  }

  String _pathFor(String kind, Map<String, Object?> payload) {
    final path = _commandPaths[kind];
    if (path == null) {
      throw LifecycleRepositoryException('bad_command', 'The lifecycle change type ($kind) is unknown.');
    }
    String idOf(String key) => Uri.encodeComponent('${payload[key] ?? ''}'.trim());
    switch (kind) {
      case 'person_transition':
      case 'person_undo':
        return path.replaceFirst('{id}', idOf('personId'));
      case 'graduation_undo':
        return path.replaceFirst('{id}', idOf('runId'));
      case 'certificate_revoke':
        return path.replaceFirst('{serial}', idOf('serial'));
      case 'donation_record':
        return path.replaceFirst('{id}', idOf('alumniId'));
      case 'retention_configure':
        return path.replaceFirst('{id}', idOf('dataClass'));
      case 'purge_approve':
      case 'purge_execute':
        return path.replaceFirst('{id}', idOf('purgeId'));
      default:
        return path;
    }
  }

  Future<Map<String, Object?>> _send(String method, String path, [Map<String, Object?>? payload]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw LifecycleRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the lifecycle request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const LifecycleRepositoryException('bad_response', 'The server sent no lifecycle record.');
      }
      return Map<String, Object?>.from(decoded);
    } on LifecycleRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const LifecycleRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const LifecycleRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const LifecycleRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const LifecycleRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

/// Persists the lifecycle operation outbox so T1 offline changes survive a restart.
abstract interface class LifecycleOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryLifecycleOutboxStore implements LifecycleOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() {
    final raw = jsonEncode(_value);
    return Map<String, Object?>.from(jsonDecode(raw) as Map);
  }

  @override
  void write(Map<String, Object?> value) {
    _value = Map<String, Object?>.from(jsonDecode(jsonEncode(value)) as Map);
  }
}

/// Lifecycle repository. Every feature is T1: a write is queued in the outbox
/// with a stable operation id and replayed in order; retries reuse the same id,
/// so the server deduplicates them. The last good overview is shown offline,
/// clearly marked as not live.
class LifecycleRepository {
  LifecycleRepository({
    required this.source,
    LifecycleOutboxStore? outbox,
    DateTime Function()? clock,
  })  : _outbox = outbox ?? MemoryLifecycleOutboxStore(),
        _clock = clock ?? DateTime.now;

  final LifecycleDataSource source;
  final LifecycleOutboxStore _outbox;
  final DateTime Function() _clock;

  LifecycleOverview? _cached;
  bool servedFromCache = false;

  List<Map<String, Object?>> _entries() {
    final raw = _outbox.read()['entries'];
    if (raw is! List) return <Map<String, Object?>>[];
    return <Map<String, Object?>>[
      for (final item in raw)
        if (item is Map) Map<String, Object?>.from(item),
    ];
  }

  void _writeEntries(List<Map<String, Object?>> entries) {
    _outbox.write(<String, Object?>{'entries': entries});
  }

  int get queuedCount => _entries().length;

  Future<LifecycleOverview> loadOverview() async {
    try {
      final overview = await source.loadOverview();
      _cached = overview;
      servedFromCache = false;
      return overview;
    } on LifecycleRepositoryException catch (error) {
      final saved = _cached;
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        return saved;
      }
      rethrow;
    }
  }

  Future<LifecycleCommandResult> _send(String kind, Map<String, Object?> payload) async {
    final opId = '${payload['operationId'] ?? ''}'.trim();
    final entries = _entries();
    if (opId.isEmpty) {
      throw const LifecycleRepositoryException('invalid_request', 'An operation id is required.');
    }
    if (!entries.any((entry) => '${entry['opId']}' == opId)) {
      entries.add(<String, Object?>{
        'opId': opId,
        'kind': kind,
        'payload': payload,
        'queuedAt': _clock().toUtc().toIso8601String(),
      });
      _writeEntries(entries);
    }
    var index = 0;
    while (index < entries.length) {
      final entry = entries[index];
      final entryOp = '${entry['opId']}';
      final entryPayload = entry['payload'] is Map
          ? Map<String, Object?>.from(entry['payload'] as Map)
          : const <String, Object?>{};
      try {
        final result = await source.execute('${entry['kind']}', entryPayload);
        entries.removeAt(index);
        _writeEntries(entries);
        if (entryOp == opId) return LifecycleCommandResult(queued: false, data: result);
      } on LifecycleRepositoryException catch (error) {
        if (error.isOffline) {
          return LifecycleCommandResult(queued: true, data: const <String, Object?>{});
        }
        entries.removeAt(index);
        _writeEntries(entries);
        if (entryOp == opId) rethrow;
      }
    }
    return const LifecycleCommandResult();
  }

  /// Sends queued operations in order. A network failure stops the queue and
  /// keeps the remaining entries; a rule conflict drops that entry and throws.
  Future<LifecycleCommandResult> flushQueued() async {
    final entries = _entries();
    var index = 0;
    while (index < entries.length) {
      final entry = entries[index];
      final payload = entry['payload'] is Map
          ? Map<String, Object?>.from(entry['payload'] as Map)
          : const <String, Object?>{};
      try {
        await source.execute('${entry['kind']}', payload);
        entries.removeAt(index);
        _writeEntries(entries);
      } on LifecycleRepositoryException catch (error) {
        if (error.isOffline) {
          return LifecycleCommandResult(queued: true, data: <String, Object?>{'remaining': entries.length});
        }
        entries.removeAt(index);
        _writeEntries(entries);
        rethrow;
      }
    }
    return const LifecycleCommandResult();
  }

  Future<LifecycleCommandResult> configureSettings({
    required String operationId,
    required int graceDays,
    required int undoDays,
  }) =>
      _send('settings_update', <String, Object?>{
        'operationId': operationId,
        'graceDays': graceDays,
        'undoDays': undoDays,
      });

  Future<LifecycleCommandResult> registerPerson({
    required String operationId,
    required String kind,
    required String reference,
    required String cohort,
    int duesOutstandingMinor = 0,
    bool clearanceHold = false,
  }) =>
      _send('person_register', <String, Object?>{
        'operationId': operationId,
        'kind': kind.trim(),
        'reference': reference.trim(),
        'cohort': cohort.trim(),
        'duesOutstandingMinor': duesOutstandingMinor,
        'clearanceHold': clearanceHold,
      });

  Future<LifecycleCommandResult> transitionPerson({
    required String operationId,
    required String personId,
    required String toState,
    required String reason,
    String effectiveDate = '',
  }) =>
      _send('person_transition', <String, Object?>{
        'operationId': operationId,
        'personId': personId.trim(),
        'toState': toState.trim(),
        'reason': reason.trim(),
        if (effectiveDate.trim().isNotEmpty) 'effectiveDate': effectiveDate.trim(),
      });

  Future<LifecycleCommandResult> undoTransition({
    required String operationId,
    required String personId,
    required String transitionId,
    required String reason,
  }) =>
      _send('person_undo', <String, Object?>{
        'operationId': operationId,
        'personId': personId.trim(),
        'transitionId': transitionId.trim(),
        'reason': reason.trim(),
      });

  Future<LifecycleCommandResult> previewGraduation({
    required String operationId,
    required String cohort,
    String effectiveDate = '',
  }) =>
      _send('graduation_preview', <String, Object?>{
        'operationId': operationId,
        'cohort': cohort.trim(),
        if (effectiveDate.trim().isNotEmpty) 'effectiveDate': effectiveDate.trim(),
      });

  Future<LifecycleCommandResult> commitGraduation({
    required String operationId,
    required String dryRunId,
    required String reason,
    String overrideReason = '',
    String overrideApprovedBy = '',
  }) =>
      _send('graduation_commit', <String, Object?>{
        'operationId': operationId,
        'dryRunId': dryRunId.trim(),
        'reason': reason.trim(),
        if (overrideReason.trim().isNotEmpty) 'overrideReason': overrideReason.trim(),
        if (overrideApprovedBy.trim().isNotEmpty) 'overrideApprovedBy': overrideApprovedBy.trim(),
      });

  Future<LifecycleCommandResult> undoGraduation({
    required String operationId,
    required String runId,
    required String reason,
  }) =>
      _send('graduation_undo', <String, Object?>{
        'operationId': operationId,
        'runId': runId.trim(),
        'reason': reason.trim(),
      });

  Future<LifecycleCommandResult> issueCertificate({
    required String operationId,
    required String personId,
    required String type,
    required String reason,
    String duplicateApprovedBy = '',
    String duplicateReason = '',
  }) =>
      _send('certificate_issue', <String, Object?>{
        'operationId': operationId,
        'personId': personId.trim(),
        'type': type.trim(),
        'reason': reason.trim(),
        if (duplicateApprovedBy.trim().isNotEmpty) 'duplicateApprovedBy': duplicateApprovedBy.trim(),
        if (duplicateReason.trim().isNotEmpty) 'duplicateReason': duplicateReason.trim(),
      });

  Future<LifecycleCommandResult> revokeCertificate({
    required String operationId,
    required String serial,
    required String reason,
  }) =>
      _send('certificate_revoke', <String, Object?>{
        'operationId': operationId,
        'serial': serial.trim(),
        'reason': reason.trim(),
      });

  Future<LifecycleCommandResult> recordDonation({
    required String operationId,
    required String alumniId,
    required int amountMinor,
    required String currency,
    required String reason,
  }) =>
      _send('donation_record', <String, Object?>{
        'operationId': operationId,
        'alumniId': alumniId.trim(),
        'amountMinor': amountMinor,
        'currency': currency.trim().toUpperCase(),
        'reason': reason.trim(),
      });

  Future<LifecycleCommandResult> configureRetention({
    required String operationId,
    required String dataClass,
    required int retentionDays,
  }) =>
      _send('retention_configure', <String, Object?>{
        'operationId': operationId,
        'dataClass': dataClass.trim(),
        'retentionDays': retentionDays,
      });

  Future<LifecycleCommandResult> schedulePurge({
    required String operationId,
    required String dataClass,
    required String reason,
    required bool exportOffered,
  }) =>
      _send('purge_schedule', <String, Object?>{
        'operationId': operationId,
        'dataClass': dataClass.trim(),
        'reason': reason.trim(),
        'exportOffered': exportOffered,
      });

  Future<LifecycleCommandResult> approvePurge({
    required String operationId,
    required String purgeId,
    String reason = '',
  }) =>
      _send('purge_approve', <String, Object?>{
        'operationId': operationId,
        'purgeId': purgeId.trim(),
        if (reason.trim().isNotEmpty) 'reason': reason.trim(),
      });

  Future<LifecycleCommandResult> executePurge({
    required String operationId,
    required String purgeId,
  }) =>
      _send('purge_execute', <String, Object?>{
        'operationId': operationId,
        'purgeId': purgeId.trim(),
      });
}
