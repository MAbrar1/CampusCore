import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'transport_models.dart';

class TransportRepositoryException implements Exception {
  const TransportRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isTransient => isOffline || code == 'request_failed' || code == 'bad_response' || code == 'internal_error' || code == 'transport_not_configured';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict => _transportRuleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _transportRuleCodes = <String>{
  'duplicate_vehicle', 'unknown_vehicle', 'unknown_driver', 'vehicle_too_small',
  'duplicate_stop', 'stop_sequence_conflict', 'route_capacity_exceeded',
  'unknown_route', 'unknown_trip', 'student_not_on_trip', 'trip_closed',
  'operation_conflict', 'state_conflict',
};

abstract interface class TransportDataSource {
  Future<TransportOverview> loadOverview();
  Future<TransportVehicle> addVehicle(VehicleDraft draft);
  Future<TransportDriver> addDriver(DriverDraft draft);
  Future<TransportRoute> createRoute(RouteDraft draft);
  Future<TransportStop> addStop(String routeId, StopDraft draft);
  Future<TransportTrip> createTrip(TripDraft draft);
  Future<TransportLiveLocation> recordLocation(String tripId, LocationDraft draft);
  Future<TransportLiveLocation> liveLocation(String tripId);
  Future<List<TransportAlert>> missingScans(String tripId);
  Future<TransportBoardingScan> recordScan(ScanDraft draft);
}

class UnavailableTransportDataSource implements TransportDataSource {
  const UnavailableTransportDataSource();

  Never _unavailable() => throw const TransportRepositoryException(
        'unavailable',
        'Transport records are not connected. Check the server address and try again.',
      );

  @override
  Future<TransportOverview> loadOverview() async => _unavailable();
  @override
  Future<TransportVehicle> addVehicle(VehicleDraft draft) async => _unavailable();
  @override
  Future<TransportDriver> addDriver(DriverDraft draft) async => _unavailable();
  @override
  Future<TransportRoute> createRoute(RouteDraft draft) async => _unavailable();
  @override
  Future<TransportStop> addStop(String routeId, StopDraft draft) async => _unavailable();
  @override
  Future<TransportTrip> createTrip(TripDraft draft) async => _unavailable();
  @override
  Future<TransportLiveLocation> recordLocation(String tripId, LocationDraft draft) async => _unavailable();
  @override
  Future<TransportLiveLocation> liveLocation(String tripId) async => _unavailable();
  @override
  Future<List<TransportAlert>> missingScans(String tripId) async => _unavailable();
  @override
  Future<TransportBoardingScan> recordScan(ScanDraft draft) async => _unavailable();
}

class HttpTransportDataSource implements TransportDataSource {
  HttpTransportDataSource({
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
  Future<TransportOverview> loadOverview() async {
    final body = await _send('GET', '/v1/transport?branchId=${Uri.encodeQueryComponent(branchId)}');
    return TransportOverview.fromJson(body);
  }

  @override
  Future<TransportVehicle> addVehicle(VehicleDraft draft) async {
    final body = await _send('POST', '/v1/transport/vehicles', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return TransportVehicle.fromJson(body);
  }

  @override
  Future<TransportDriver> addDriver(DriverDraft draft) async {
    final body = await _send('POST', '/v1/transport/drivers', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return TransportDriver.fromJson(body);
  }

  @override
  Future<TransportRoute> createRoute(RouteDraft draft) async {
    final body = await _send('POST', '/v1/transport/routes', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return TransportRoute.fromJson(body);
  }

  @override
  Future<TransportStop> addStop(String routeId, StopDraft draft) async {
    final body = await _send('POST', '/v1/transport/routes/${Uri.encodeComponent(routeId)}/stops',
        <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return TransportStop.fromJson(body);
  }

  @override
  Future<TransportTrip> createTrip(TripDraft draft) async {
    final body = await _send('POST', '/v1/transport/trips', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return TransportTrip.fromJson(body);
  }

  @override
  Future<TransportLiveLocation> recordLocation(String tripId, LocationDraft draft) async {
    final body = await _send('POST', '/v1/transport/trips/${Uri.encodeComponent(tripId)}/location',
        <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return TransportLiveLocation.fromJson(body);
  }

  @override
  Future<TransportLiveLocation> liveLocation(String tripId) async {
    final body = await _send(
      'GET',
      '/v1/transport/trips/${Uri.encodeComponent(tripId)}/location?branchId=${Uri.encodeQueryComponent(branchId)}',
    );
    return TransportLiveLocation.fromJson(body);
  }

  @override
  Future<List<TransportAlert>> missingScans(String tripId) async {
    final body = await _send('POST', '/v1/transport/trips/${Uri.encodeComponent(tripId)}/missing-scans',
        <String, Object?>{'branchId': branchId});
    final alerts = body['alerts'];
    return <TransportAlert>[
      if (alerts is List)
        for (final item in alerts)
          if (item is Map) TransportAlert.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<TransportBoardingScan> recordScan(ScanDraft draft) async {
    final body = await _send('POST', '/v1/transport/boarding-scans', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return TransportBoardingScan.fromJson(body);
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
        throw TransportRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the transport request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const TransportRepositoryException('bad_response', 'The server sent no transport record.');
      }
      return Map<String, Object?>.from(decoded);
    } on TransportRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const TransportRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const TransportRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const TransportRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const TransportRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

class VehicleDraft {
  const VehicleDraft({
    required this.operationId,
    required this.registration,
    required this.capacity,
    this.contracted = false,
    this.costPaisa = 0,
  });

  final String operationId;
  final String registration;
  final int capacity;
  final bool contracted;
  final int costPaisa;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'registration': registration.trim(),
        'capacity': capacity,
        if (contracted) 'contracted': true,
        if (costPaisa != 0) 'costPaisa': costPaisa,
      };

  factory VehicleDraft.fromJson(Map<String, Object?> json) => VehicleDraft(
        operationId: '${json['operationId'] ?? ''}',
        registration: '${json['registration'] ?? ''}',
        capacity: (json['capacity'] as num?)?.toInt() ?? 0,
        contracted: json['contracted'] == true,
        costPaisa: (json['costPaisa'] as num?)?.toInt() ?? 0,
      );
}

class DriverDraft {
  const DriverDraft({required this.operationId, required this.name});

  final String operationId;
  final String name;

  Map<String, Object?> toJson() => <String, Object?>{'operationId': operationId, 'name': name.trim()};

  factory DriverDraft.fromJson(Map<String, Object?> json) =>
      DriverDraft(operationId: '${json['operationId'] ?? ''}', name: '${json['name'] ?? ''}');
}

class RouteDraft {
  const RouteDraft({
    required this.operationId,
    required this.name,
    required this.capacity,
    this.costPaisa = 0,
    this.vehicleId = '',
    this.driverId = '',
    this.geofenceLatMicros = 0,
    this.geofenceLngMicros = 0,
    this.geofenceRadiusMeters = 150,
    this.windowStart = '',
    this.windowEnd = '',
    this.feePerStopPaisa = 0,
  });

  final String operationId;
  final String name;
  final int capacity;
  final int costPaisa;
  final String vehicleId;
  final String driverId;
  final int geofenceLatMicros;
  final int geofenceLngMicros;
  final int geofenceRadiusMeters;
  final String windowStart;
  final String windowEnd;
  final int feePerStopPaisa;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'name': name.trim(),
        'capacity': capacity,
        if (costPaisa != 0) 'costPaisa': costPaisa,
        if (vehicleId.trim().isNotEmpty) 'vehicleId': vehicleId.trim(),
        if (driverId.trim().isNotEmpty) 'driverId': driverId.trim(),
        if (geofenceLatMicros != 0) 'geofenceLatMicros': geofenceLatMicros,
        if (geofenceLngMicros != 0) 'geofenceLngMicros': geofenceLngMicros,
        if (geofenceRadiusMeters != 150) 'geofenceRadiusMeters': geofenceRadiusMeters,
        if (windowStart.trim().isNotEmpty) 'windowStart': windowStart.trim(),
        if (windowEnd.trim().isNotEmpty) 'windowEnd': windowEnd.trim(),
        if (feePerStopPaisa != 0) 'feePerStopPaisa': feePerStopPaisa,
      };

  factory RouteDraft.fromJson(Map<String, Object?> json) => RouteDraft(
        operationId: '${json['operationId'] ?? ''}',
        name: '${json['name'] ?? ''}',
        capacity: (json['capacity'] as num?)?.toInt() ?? 0,
        costPaisa: (json['costPaisa'] as num?)?.toInt() ?? 0,
        vehicleId: '${json['vehicleId'] ?? ''}',
        driverId: '${json['driverId'] ?? ''}',
        geofenceLatMicros: (json['geofenceLatMicros'] as num?)?.toInt() ?? 0,
        geofenceLngMicros: (json['geofenceLngMicros'] as num?)?.toInt() ?? 0,
        geofenceRadiusMeters: (json['geofenceRadiusMeters'] as num?)?.toInt() ?? 150,
        windowStart: '${json['windowStart'] ?? ''}',
        windowEnd: '${json['windowEnd'] ?? ''}',
        feePerStopPaisa: (json['feePerStopPaisa'] as num?)?.toInt() ?? 0,
      );
}

class StopDraft {
  const StopDraft({
    required this.operationId,
    required this.name,
    required this.sequence,
    this.feePaisa = 0,
    this.students = const <TransportStopStudent>[],
  });

  final String operationId;
  final String name;
  final int sequence;
  final int feePaisa;
  final List<TransportStopStudent> students;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'name': name.trim(),
        'sequence': sequence,
        if (feePaisa != 0) 'feePaisa': feePaisa,
        if (students.isNotEmpty) 'students': [for (final student in students) student.toJson()],
      };

  factory StopDraft.fromJson(Map<String, Object?> json) => StopDraft(
        operationId: '${json['operationId'] ?? ''}',
        name: '${json['name'] ?? ''}',
        sequence: (json['sequence'] as num?)?.toInt() ?? 0,
        feePaisa: (json['feePaisa'] as num?)?.toInt() ?? 0,
        students: <TransportStopStudent>[
          if (json['students'] is List)
            for (final item in json['students'] as List)
              if (item is Map) TransportStopStudent.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class TripDraft {
  const TripDraft({
    required this.operationId,
    required this.routeId,
    required this.direction,
    this.studentIds = const <String>[],
  });

  final String operationId;
  final String routeId;
  final String direction;
  final List<String> studentIds;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'routeId': routeId.trim(),
        'direction': direction.trim(),
        if (studentIds.isNotEmpty) 'studentIds': studentIds,
      };

  factory TripDraft.fromJson(Map<String, Object?> json) => TripDraft(
        operationId: '${json['operationId'] ?? ''}',
        routeId: '${json['routeId'] ?? ''}',
        direction: '${json['direction'] ?? ''}',
        studentIds: <String>[
          if (json['studentIds'] is List)
            for (final item in json['studentIds'] as List)
              if ('$item'.trim().isNotEmpty) '$item',
        ],
      );
}

class LocationDraft {
  const LocationDraft({
    required this.latitudeMicros,
    required this.longitudeMicros,
    required this.batteryPercent,
  });

  final int latitudeMicros;
  final int longitudeMicros;
  final int batteryPercent;

  Map<String, Object?> toJson() => <String, Object?>{
        'latitudeMicros': latitudeMicros,
        'longitudeMicros': longitudeMicros,
        'batteryPercent': batteryPercent,
      };
}

class ScanDraft {
  const ScanDraft({
    required this.operationId,
    required this.tripId,
    required this.studentId,
    required this.kind,
    this.guardianId = '',
    this.scannedAt = '',
  });

  final String operationId;
  final String tripId;
  final String studentId;
  final String kind;
  final String guardianId;
  final String scannedAt;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'tripId': tripId.trim(),
        'studentId': studentId.trim(),
        if (guardianId.trim().isNotEmpty) 'guardianId': guardianId.trim(),
        'kind': kind.trim(),
        if (scannedAt.trim().isNotEmpty) 'scannedAt': scannedAt.trim(),
      };

  factory ScanDraft.fromJson(Map<String, Object?> json) => ScanDraft(
        operationId: '${json['operationId'] ?? ''}',
        tripId: '${json['tripId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        kind: '${json['kind'] ?? 'board'}',
        scannedAt: '${json['scannedAt'] ?? ''}',
      );
}

abstract interface class TransportOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryTransportOutboxStore implements TransportOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class TransportQueuedOperation {
  const TransportQueuedOperation({
    required this.operationId,
    required this.kind,
    required this.payloadHash,
    required this.payload,
    this.routeId = '',
  });

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;
  final String routeId;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'kind': kind,
        'payloadHash': payloadHash,
        'payload': payload,
        if (routeId.isNotEmpty) 'routeId': routeId,
      };

  factory TransportQueuedOperation.fromJson(Map<String, Object?> json) => TransportQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
        routeId: '${json['routeId'] ?? ''}',
      );
}

class TransportOperationQueue {
  TransportOperationQueue({List<TransportQueuedOperation>? items}) : items = items ?? <TransportQueuedOperation>[];

  final List<TransportQueuedOperation> items;
  int get pendingCount => items.length;

  void enqueue(TransportQueuedOperation item) {
    final index = items.indexWhere((existing) => existing.operationId == item.operationId);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{'items': [for (final item in items) item.toJson()]};

  factory TransportOperationQueue.fromJson(Map<String, Object?> json) => TransportOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) TransportQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class TransportFlushResult {
  const TransportFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null && _transportRuleCodes.contains(lastErrorCode);
}

/// Transport repository: T1 route/stop and boarding scan changes queue offline
/// under a stable operation id and replay on retry. Live GPS pings are T3 and
/// need the server.
class TransportRepository {
  TransportRepository({required this.source, TransportOutboxStore? outbox})
      : outbox = outbox ?? MemoryTransportOutboxStore();

  final TransportDataSource source;
  final TransportOutboxStore outbox;

  Future<TransportOverview> loadOverview() => source.loadOverview();
  Future<TransportLiveLocation> liveLocation(String tripId) => source.liveLocation(tripId);
  Future<List<TransportAlert>> missingScans(String tripId) => source.missingScans(tripId);

  TransportOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return TransportOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return TransportOperationQueue();
  }

  void _save(TransportOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(TransportQueuedOperation item) {
    final queue = pending();
    queue.enqueue(item);
    _save(queue);
  }

  Future<TransportFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <TransportQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await _sendQueued(item);
        sent++;
      } on TransportRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isTransient) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The transport change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = TransportOperationQueue(items: remaining);
    _save(left);
    return TransportFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
  }

  Future<Object?> _sendQueued(TransportQueuedOperation item) async {
    final payload = item.payload;
    switch (item.kind) {
      case 'vehicle_add':
        return source.addVehicle(VehicleDraft.fromJson(payload));
      case 'driver_add':
        return source.addDriver(DriverDraft.fromJson(payload));
      case 'route_create':
        return source.createRoute(RouteDraft.fromJson(payload));
      case 'stop_add':
        return source.addStop(item.routeId, StopDraft.fromJson(payload));
      case 'trip_create':
        return source.createTrip(TripDraft.fromJson(payload));
      case 'scan_record':
        return source.recordScan(ScanDraft.fromJson(payload));
      default:
        throw TransportRepositoryException('bad_outbox', 'The queued transport change type (${item.kind}) is unknown.');
    }
  }

  String _hash(Object? value) {
    final text = jsonEncode(value);
    var hash = 2166136261;
    for (final code in text.codeUnits) {
      hash ^= code;
      hash = (hash * 16777619) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  Future<T> _run<T>(
    String operationId,
    String kind,
    Map<String, Object?> payload,
    Future<T> Function() send, {
    String routeId = '',
  }) async {
    final hash = _hash(payload);
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const TransportRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await send();
      if (existing.isNotEmpty) {
        _save(TransportOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on TransportRepositoryException catch (error) {
      if (error.isOffline) {
        _enqueue(TransportQueuedOperation(operationId: operationId, kind: kind, payloadHash: hash, payload: payload, routeId: routeId));
      }
      rethrow;
    }
  }

  Future<TransportVehicle> addVehicle(VehicleDraft draft) =>
      _run(draft.operationId, 'vehicle_add', draft.toJson(), () => source.addVehicle(draft));

  Future<TransportDriver> addDriver(DriverDraft draft) =>
      _run(draft.operationId, 'driver_add', draft.toJson(), () => source.addDriver(draft));

  Future<TransportRoute> createRoute(RouteDraft draft) =>
      _run(draft.operationId, 'route_create', draft.toJson(), () => source.createRoute(draft));

  Future<TransportStop> addStop(String routeId, StopDraft draft) =>
      _run(draft.operationId, 'stop_add', draft.toJson(), () => source.addStop(routeId, draft), routeId: routeId);

  Future<TransportTrip> createTrip(TripDraft draft) =>
      _run(draft.operationId, 'trip_create', draft.toJson(), () => source.createTrip(draft));

  Future<TransportBoardingScan> recordScan(ScanDraft draft) =>
      _run(draft.operationId, 'scan_record', draft.toJson(), () => source.recordScan(draft));

  /// T3 live tracking is online-only: it never enters the offline queue.
  Future<TransportLiveLocation> recordLocation(String tripId, LocationDraft draft) =>
      source.recordLocation(tripId, draft);
}
