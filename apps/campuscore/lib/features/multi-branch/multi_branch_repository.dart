import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'multi_branch_models.dart';

class MultiBranchRepositoryException implements Exception {
  const MultiBranchRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'self_approval',
  'same_branch',
  'invalid_status',
  'undo_window_expired',
  'duplicate_effective_date',
  'structure_not_published',
  'override_before_structure',
  'unknown_fee_head',
  'head_locked',
  'duplicate_override',
  'already_published',
  'unknown_branch',
  'branch_limit',
  'operation_conflict',
  'state_conflict',
  'delegation_locked',
};

abstract interface class MultiBranchDataSource {
  Future<MultiBranchOverview> loadOverview();

  /// Runs one group command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  );
}

const Map<String, String> _commandPaths = <String, String>{
  'branch_snapshot': '/v1/multi-branch/branches',
  'transfer_request': '/v1/multi-branch/transfers',
  'transfer_approve': '/v1/multi-branch/transfers/{id}/approve',
  'transfer_reverse': '/v1/multi-branch/transfers/{id}/reverse',
  'inter_branch_request': '/v1/multi-branch/inter-branch',
  'inter_branch_approve': '/v1/multi-branch/inter-branch/{id}/approve',
  'fee_structure_create': '/v1/multi-branch/fee-structures',
  'fee_structure_publish': '/v1/multi-branch/fee-structures/{id}/publish',
  'fee_override_set': '/v1/multi-branch/fee-structures/{id}/overrides',
  'delegation_set': '/v1/multi-branch/delegation-matrix',
};

class UnavailableMultiBranchDataSource implements MultiBranchDataSource {
  const UnavailableMultiBranchDataSource();

  Never _unavailable() => throw const MultiBranchRepositoryException(
    'unavailable',
    'The multi-branch service is not connected. Check the server address and try again.',
  );

  @override
  Future<MultiBranchOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => _unavailable();
}

class HttpMultiBranchDataSource implements MultiBranchDataSource {
  HttpMultiBranchDataSource({
    required this.baseUrl,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  }) : _token = token,
       _client = client ?? HttpClient();

  final Uri baseUrl;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<MultiBranchOverview> loadOverview() async {
    final body = await _send('GET', '/v1/multi-branch');
    return MultiBranchOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) {
    final path = _commandPaths[kind];
    if (path == null) {
      throw MultiBranchRepositoryException(
        'bad_command',
        'The group change type ($kind) is unknown.',
      );
    }
    final body = Map<String, Object?>.from(payload)
      ..remove('transferId')
      ..remove('entryId')
      ..remove('structureId');
    return _send('POST', _pathFor(kind, path, payload), body);
  }

  String _pathFor(String kind, String path, Map<String, Object?> payload) {
    String idOf(String key) =>
        Uri.encodeComponent('${payload[key] ?? ''}'.trim());
    switch (kind) {
      case 'transfer_approve':
      case 'transfer_reverse':
        return path.replaceFirst('{id}', idOf('transferId'));
      case 'inter_branch_approve':
        return path.replaceFirst('{id}', idOf('entryId'));
      case 'fee_structure_publish':
      case 'fee_override_set':
        return path.replaceFirst('{id}', idOf('structureId'));
      default:
        return path;
    }
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? payload,
  ]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(
        HttpHeaders.authorizationHeader,
        'Bearer ${_token()}',
      );
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map
            ? Map<String, Object?>.from(decoded)
            : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw MultiBranchRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                    ? 'permission_denied'
                    : 'request_failed')
              : code,
          detail.isEmpty
              ? 'The server refused the multi-branch request.'
              : detail,
        );
      }
      if (decoded is! Map) {
        throw const MultiBranchRepositoryException(
          'bad_response',
          'The server sent no multi-branch record.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on MultiBranchRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const MultiBranchRepositoryException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const MultiBranchRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const MultiBranchRepositoryException(
        'offline',
        'The connection failed.',
      );
    } on FormatException {
      throw const MultiBranchRepositoryException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}

/// Persists the multi-branch outbox so T2 changes queued offline survive a
/// restart and replay in order with the same operation id.
abstract interface class MultiBranchOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryMultiBranchOutboxStore implements MultiBranchOutboxStore {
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

class MultiBranchCommandResult {
  const MultiBranchCommandResult({
    this.queued = false,
    this.data = const <String, Object?>{},
  });

  final bool queued;
  final Map<String, Object?> data;
}

/// Multi-branch repository. Every feature is T2: a write commits on the server
/// when online; when the device is offline the change is queued with a stable
/// operation id and the UI says it is queued. Retries reuse the same id, so the
/// server deduplicates them. The last good overview is shown offline, marked
/// as not live.
class MultiBranchRepository {
  MultiBranchRepository({
    required this.source,
    MultiBranchOutboxStore? outbox,
    DateTime Function()? clock,
  }) : _outbox = outbox ?? MemoryMultiBranchOutboxStore(),
       _clock = clock ?? DateTime.now;

  final MultiBranchDataSource source;
  final MultiBranchOutboxStore _outbox;
  final DateTime Function() _clock;

  MultiBranchOverview? _cached;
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

  Future<MultiBranchOverview> loadOverview() async {
    try {
      final overview = await source.loadOverview();
      _cached = overview;
      servedFromCache = false;
      return overview;
    } on MultiBranchRepositoryException catch (error) {
      final saved = _cached;
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        return saved;
      }
      rethrow;
    }
  }

  Future<MultiBranchCommandResult> _send(
    String kind,
    Map<String, Object?> payload,
  ) async {
    final opId = '${payload['operationId'] ?? ''}'.trim();
    final entries = _entries();
    if (opId.isEmpty) {
      throw const MultiBranchRepositoryException(
        'invalid_request',
        'An operation id is required.',
      );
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
        if (entryOp == opId)
          return MultiBranchCommandResult(queued: false, data: result);
      } on MultiBranchRepositoryException catch (error) {
        if (error.isOffline) {
          return const MultiBranchCommandResult(queued: true);
        }
        entries.removeAt(index);
        _writeEntries(entries);
        if (entryOp == opId) rethrow;
      }
    }
    return const MultiBranchCommandResult();
  }

  /// Sends queued operations in order. A network failure stops the queue and
  /// keeps the remaining entries; a rule conflict drops that entry and throws.
  Future<MultiBranchCommandResult> flushQueued() async {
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
      } on MultiBranchRepositoryException catch (error) {
        if (error.isOffline) {
          return MultiBranchCommandResult(
            queued: true,
            data: <String, Object?>{'remaining': entries.length},
          );
        }
        entries.removeAt(index);
        _writeEntries(entries);
        rethrow;
      }
    }
    return const MultiBranchCommandResult();
  }

  Future<MultiBranchCommandResult> recordBranch({
    required String operationId,
    required String branchId,
    required String branchName,
    required String asOfDate,
    required int activeStudents,
    required int feeCollectedMinor,
    required int feeExpectedMinor,
    required int attendancePresent,
    required int attendanceTotal,
    required int cashInMinor,
    required int expensesMinor,
    String syncedAt = '',
  }) => _send('branch_snapshot', <String, Object?>{
    'operationId': operationId,
    'branchId': branchId.trim(),
    'branchName': branchName.trim(),
    'asOfDate': asOfDate.trim(),
    if (syncedAt.trim().isNotEmpty) 'syncedAt': syncedAt.trim(),
    'activeStudents': activeStudents,
    'feeCollectedMinor': feeCollectedMinor,
    'feeExpectedMinor': feeExpectedMinor,
    'attendancePresent': attendancePresent,
    'attendanceTotal': attendanceTotal,
    'cashInMinor': cashInMinor,
    'expensesMinor': expensesMinor,
  });

  Future<MultiBranchCommandResult> requestTransfer({
    required String operationId,
    required String studentId,
    required String studentReference,
    required String fromBranchId,
    required String toBranchId,
    required int balanceMinor,
    required String reason,
    String currency = 'PKR',
  }) => _send('transfer_request', <String, Object?>{
    'operationId': operationId,
    'studentId': studentId.trim(),
    'studentReference': studentReference.trim(),
    'fromBranchId': fromBranchId.trim(),
    'toBranchId': toBranchId.trim(),
    'balanceMinor': balanceMinor,
    'currency': currency.trim().toUpperCase(),
    'reason': reason.trim(),
  });

  Future<MultiBranchCommandResult> approveTransfer({
    required String operationId,
    required String transferId,
  }) => _send('transfer_approve', <String, Object?>{
    'operationId': operationId,
    'transferId': transferId.trim(),
  });

  Future<MultiBranchCommandResult> reverseTransfer({
    required String operationId,
    required String transferId,
    required String reason,
  }) => _send('transfer_reverse', <String, Object?>{
    'operationId': operationId,
    'transferId': transferId.trim(),
    'reason': reason.trim(),
  });

  Future<MultiBranchCommandResult> requestInterBranch({
    required String operationId,
    required String fromBranchId,
    required String toBranchId,
    required int amountMinor,
    required String description,
    String currency = 'PKR',
  }) => _send('inter_branch_request', <String, Object?>{
    'operationId': operationId,
    'fromBranchId': fromBranchId.trim(),
    'toBranchId': toBranchId.trim(),
    'amountMinor': amountMinor,
    'currency': currency.trim().toUpperCase(),
    'description': description.trim(),
  });

  Future<MultiBranchCommandResult> approveInterBranch({
    required String operationId,
    required String entryId,
  }) => _send('inter_branch_approve', <String, Object?>{
    'operationId': operationId,
    'entryId': entryId.trim(),
  });

  Future<MultiBranchCommandResult> createFeeStructure({
    required String operationId,
    required String name,
    required String effectiveFrom,
    required List<Map<String, Object?>> heads,
    bool publish = false,
    String currency = 'PKR',
  }) => _send('fee_structure_create', <String, Object?>{
    'operationId': operationId,
    'name': name.trim(),
    'currency': currency.trim().toUpperCase(),
    'effectiveFrom': effectiveFrom.trim(),
    'heads': heads,
    'publish': publish,
  });

  Future<MultiBranchCommandResult> publishFeeStructure({
    required String operationId,
    required String structureId,
  }) => _send('fee_structure_publish', <String, Object?>{
    'operationId': operationId,
    'structureId': structureId.trim(),
  });

  Future<MultiBranchCommandResult> setDelegation({
    required String operationId,
    required String area,
    required String mode,
    String reason = '',
  }) => _send('delegation_set', <String, Object?>{
    'operationId': operationId,
    'area': area.trim(),
    'mode': mode.trim(),
    if (reason.trim().isNotEmpty) 'reason': reason.trim(),
  });

  Future<MultiBranchCommandResult> setFeeOverride({
    required String operationId,
    required String structureId,
    required String branchId,
    required String effectiveFrom,
    required String reason,
    required List<Map<String, Object?>> heads,
  }) => _send('fee_override_set', <String, Object?>{
    'operationId': operationId,
    'structureId': structureId.trim(),
    'branchId': branchId.trim(),
    'effectiveFrom': effectiveFrom.trim(),
    'reason': reason.trim(),
    'heads': heads,
  });
}
