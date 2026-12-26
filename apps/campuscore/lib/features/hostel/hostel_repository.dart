import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'hostel_models.dart';

class HostelRepositoryException implements Exception {
  const HostelRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

/// Real domain refusals and state conflicts. Permission, scope and validation
/// errors are not rule conflicts and are shown with their own message.
const Set<String> _ruleCodes = <String>{
  'unknown_room',
  'room_inactive',
  'duplicate_room',
  'capacity_below_occupancy',
  'room_full',
  'bed_occupied',
  'already_allocated',
  'unknown_resident',
  'resident_on_leave',
  'resident_checked_out',
  'duplicate_roll_call',
  'invalid_pass_type',
  'invalid_status',
  'self_approval',
  'invalid_code',
  'operation_conflict',
  'state_conflict',
};

abstract interface class HostelDataSource {
  Future<HostelOverview> loadOverview();

  /// Runs one hostel command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  );
}

const Map<String, String> _commandPaths = <String, String>{
  'room_save': '/v1/hostel/rooms',
  'resident_allocate': '/v1/hostel/residents',
  'roll_call_record': '/v1/hostel/roll-calls',
  'pass_request': '/v1/hostel/passes',
  'pass_approve': '/v1/hostel/passes/{id}/approve',
  'pass_exit': '/v1/hostel/passes/{id}/exit',
  'pass_return': '/v1/hostel/passes/{id}/return',
  'visitor_checkin': '/v1/hostel/passes/{id}/visitor-checkin',
  'visitor_checkout': '/v1/hostel/passes/{id}/visitor-checkout',
};

class UnavailableHostelDataSource implements HostelDataSource {
  const UnavailableHostelDataSource();

  Never _unavailable() => throw const HostelRepositoryException(
    'unavailable',
    'The hostel service is not connected. Check the server address and try again.',
  );

  @override
  Future<HostelOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => _unavailable();
}

class HttpHostelDataSource implements HostelDataSource {
  HttpHostelDataSource({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  }) : _token = token,
       _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<HostelOverview> loadOverview() async {
    final query = Uri(queryParameters: <String, String>{'branchId': branchId})
        .query;
    final body = await _send('GET', '/v1/hostel?$query');
    return HostelOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) {
    final path = _commandPaths[kind];
    if (path == null) {
      throw HostelRepositoryException(
        'bad_command',
        'The hostel change type ($kind) is unknown.',
      );
    }
    final body = Map<String, Object?>.from(payload)
      ..remove('passId')
      ..['branchId'] = branchId;
    var resolved = path;
    if (path.contains('{id}')) {
      resolved = path.replaceFirst(
        '{id}',
        Uri.encodeComponent('${payload['passId'] ?? ''}'.trim()),
      );
    }
    return _send('POST', resolved, body);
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
        throw HostelRepositoryException(
          code.isEmpty
              ? (response.statusCode == HttpStatus.forbidden
                    ? 'permission_denied'
                    : 'request_failed')
              : code,
          detail.isEmpty ? 'The server refused the hostel request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const HostelRepositoryException(
          'bad_response',
          'The server sent no hostel record.',
        );
      }
      return Map<String, Object?>.from(decoded);
    } on HostelRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const HostelRepositoryException(
        'offline',
        'The server did not answer in time.',
      );
    } on SocketException {
      throw const HostelRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    } on HttpException {
      throw const HostelRepositoryException(
        'offline',
        'The connection failed.',
      );
    } on FormatException {
      throw const HostelRepositoryException(
        'bad_response',
        'The server sent a reply this app cannot read.',
      );
    }
  }
}

/// Persists the hostel outbox so T1 changes queued offline survive a restart
/// and replay in order with the same operation id.
abstract interface class HostelOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryHostelOutboxStore implements HostelOutboxStore {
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

class HostelCommandResult {
  const HostelCommandResult({
    this.queued = false,
    this.data = const <String, Object?>{},
  });

  final bool queued;
  final Map<String, Object?> data;
}

/// Hostel repository. Y-01/Y-02/Y-03 include T1 offline support: writes commit
/// on the server when online; offline they are queued with a stable operation
/// id and replay in order with the same id. The last good overview is shown
/// offline, marked as not live.
class HostelRepository {
  HostelRepository({
    required this.source,
    HostelOutboxStore? outbox,
    DateTime Function()? clock,
  }) : _outbox = outbox ?? MemoryHostelOutboxStore(),
       _clock = clock ?? DateTime.now;

  final HostelDataSource source;
  final HostelOutboxStore _outbox;
  final DateTime Function() _clock;

  HostelOverview? _cached;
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

  Future<HostelOverview> loadOverview() async {
    try {
      final overview = await source.loadOverview();
      _cached = overview;
      servedFromCache = false;
      return overview;
    } on HostelRepositoryException catch (error) {
      final saved = _cached;
      if (error.isOffline && saved != null) {
        servedFromCache = true;
        return saved;
      }
      rethrow;
    }
  }

  Map<String, Object?> _payloadOf(Map<String, Object?> entry) =>
      entry['payload'] is Map
      ? Map<String, Object?>.from(entry['payload'] as Map)
      : const <String, Object?>{};

  Future<HostelCommandResult> _send(
    String kind,
    Map<String, Object?> payload,
  ) async {
    final opId = '${payload['operationId'] ?? ''}'.trim();
    final entries = _entries();
    if (opId.isEmpty) {
      throw const HostelRepositoryException(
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
      try {
        final result = await source.execute(
          '${entry['kind']}',
          _payloadOf(entry),
        );
        entries.removeAt(index);
        _writeEntries(entries);
        if (entryOp == opId)
          return HostelCommandResult(queued: false, data: result);
      } on HostelRepositoryException catch (error) {
        if (error.isOffline) {
          return const HostelCommandResult(queued: true);
        }
        entries.removeAt(index);
        _writeEntries(entries);
        rethrow;
      }
    }
    return const HostelCommandResult();
  }

  /// Sends queued operations in order. A network failure stops the queue and
  /// keeps the remaining entries; a rule conflict drops that entry and throws.
  Future<HostelCommandResult> flushQueued() async {
    final entries = _entries();
    var index = 0;
    while (index < entries.length) {
      final entry = entries[index];
      try {
        await source.execute('${entry['kind']}', _payloadOf(entry));
        entries.removeAt(index);
        _writeEntries(entries);
      } on HostelRepositoryException catch (error) {
        if (error.isOffline) {
          return HostelCommandResult(
            queued: true,
            data: <String, Object?>{'remaining': entries.length},
          );
        }
        entries.removeAt(index);
        _writeEntries(entries);
        rethrow;
      }
    }
    return const HostelCommandResult();
  }

  Future<HostelCommandResult> saveRoom({
    required String operationId,
    String roomId = '',
    required String name,
    required int capacity,
    required String warden,
    String wing = '',
    bool active = true,
  }) => _send('room_save', <String, Object?>{
    'operationId': operationId,
    if (roomId.trim().isNotEmpty) 'roomId': roomId.trim(),
    'name': name.trim(),
    'capacity': capacity,
    'warden': warden.trim(),
    'wing': wing.trim(),
    'active': active,
  });

  Future<HostelCommandResult> allocateResident({
    required String operationId,
    String studentId = '',
    required String studentReference,
    required String roomId,
    String bedCode = '',
    String guardianRef = '',
    String reason = '',
  }) => _send('resident_allocate', <String, Object?>{
    'operationId': operationId,
    'studentId': studentId.trim(),
    'studentReference': studentReference.trim(),
    'roomId': roomId.trim(),
    'bedCode': bedCode.trim(),
    'guardianRef': guardianRef.trim(),
    'reason': reason.trim(),
  });

  Future<HostelCommandResult> recordRollCall({
    required String operationId,
    required String rollDate,
    String session = 'night',
    String residentId = '',
    String status = 'present',
    String note = '',
    String lightsOutAt = '',
    String notes = '',
  }) => _send('roll_call_record', <String, Object?>{
    'operationId': operationId,
    'rollDate': rollDate.trim(),
    'session': session.trim(),
    if (residentId.trim().isNotEmpty) 'residentId': residentId.trim(),
    'status': status.trim(),
    'note': note.trim(),
    'lightsOutAt': lightsOutAt.trim(),
    'notes': notes.trim(),
  });

  Future<HostelCommandResult> requestPass({
    required String operationId,
    String type = 'leave',
    String residentId = '',
    String studentReference = '',
    String fromDate = '',
    String toDate = '',
    String reason = '',
    String visitorName = '',
    String visitorContact = '',
    String purpose = '',
  }) => _send('pass_request', <String, Object?>{
    'operationId': operationId,
    'type': type.trim(),
    if (residentId.trim().isNotEmpty) 'residentId': residentId.trim(),
    'studentReference': studentReference.trim(),
    'fromDate': fromDate.trim(),
    'toDate': toDate.trim(),
    'reason': reason.trim(),
    'visitorName': visitorName.trim(),
    'visitorContact': visitorContact.trim(),
    'purpose': purpose.trim(),
  });

  Future<HostelCommandResult> approvePass({
    required String operationId,
    required String passId,
  }) => _send('pass_approve', <String, Object?>{
    'operationId': operationId,
    'passId': passId.trim(),
  });

  Future<HostelCommandResult> exitPass({
    required String operationId,
    required String passId,
  }) => _send('pass_exit', <String, Object?>{
    'operationId': operationId,
    'passId': passId.trim(),
  });

  Future<HostelCommandResult> returnPass({
    required String operationId,
    required String passId,
  }) => _send('pass_return', <String, Object?>{
    'operationId': operationId,
    'passId': passId.trim(),
  });

  Future<HostelCommandResult> visitorCheckIn({
    required String operationId,
    required String passId,
    required String code,
  }) => _send('visitor_checkin', <String, Object?>{
    'operationId': operationId,
    'passId': passId.trim(),
    'code': code.trim(),
  });

  Future<HostelCommandResult> visitorCheckOut({
    required String operationId,
    required String passId,
  }) => _send('visitor_checkout', <String, Object?>{
    'operationId': operationId,
    'passId': passId.trim(),
  });
}
