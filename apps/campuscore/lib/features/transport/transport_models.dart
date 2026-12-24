int _asInt(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

List<String> _stringList(Object? value) => <String>[
      if (value is List)
        for (final item in value)
          if (item != null && '$item'.trim().isNotEmpty) '$item',
    ];

class TransportStopStudent {
  const TransportStopStudent({
    required this.studentId,
    required this.guardianId,
    this.homePinConsent = false,
    this.homeLatMicros = 0,
    this.homeLngMicros = 0,
  });

  final String studentId;
  final String guardianId;
  final bool homePinConsent;
  final int homeLatMicros;
  final int homeLngMicros;

  Map<String, Object?> toJson() => <String, Object?>{
        'studentId': studentId.trim(),
        'guardianId': guardianId.trim(),
        if (homePinConsent) 'homePinConsent': true,
        if (homePinConsent && homeLatMicros != 0) 'homeLatMicros': homeLatMicros,
        if (homePinConsent && homeLngMicros != 0) 'homeLngMicros': homeLngMicros,
      };

  factory TransportStopStudent.fromJson(Map<String, Object?> json) => TransportStopStudent(
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        homePinConsent: json['homePinConsent'] == true,
        homeLatMicros: _asInt(json['homeLatMicros']),
        homeLngMicros: _asInt(json['homeLngMicros']),
      );
}

class TransportStop {
  const TransportStop({
    required this.id,
    required this.routeId,
    required this.name,
    required this.sequence,
    required this.feePaisa,
    this.students = const <TransportStopStudent>[],
  });

  final String id;
  final String routeId;
  final String name;
  final int sequence;
  final int feePaisa;
  final List<TransportStopStudent> students;

  factory TransportStop.fromJson(Map<String, Object?> json) => TransportStop(
        id: '${json['id'] ?? ''}',
        routeId: '${json['routeId'] ?? ''}',
        name: '${json['name'] ?? ''}',
        sequence: _asInt(json['sequence']),
        feePaisa: _asInt(json['feePaisa']),
        students: [for (final item in _mapList(json['students'])) TransportStopStudent.fromJson(item)],
      );
}

class TransportRoute {
  const TransportRoute({
    required this.id,
    required this.name,
    required this.capacity,
    required this.costPaisa,
    this.vehicleId = '',
    this.driverId = '',
    this.geofenceLatMicros = 0,
    this.geofenceLngMicros = 0,
    this.geofenceRadiusMeters = 150,
    this.windowStart = '',
    this.windowEnd = '',
    this.feePerStopPaisa = 0,
    this.stops = const <TransportStop>[],
    this.suggestedOrder = const <String>[],
    this.estimatedSavingMeters = 0,
  });

  final String id;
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
  final List<TransportStop> stops;
  final List<String> suggestedOrder;
  final int estimatedSavingMeters;

  factory TransportRoute.fromJson(Map<String, Object?> json) => TransportRoute(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        capacity: _asInt(json['capacity']),
        costPaisa: _asInt(json['costPaisa']),
        vehicleId: '${json['vehicleId'] ?? ''}',
        driverId: '${json['driverId'] ?? ''}',
        geofenceLatMicros: _asInt(json['geofenceLatMicros']),
        geofenceLngMicros: _asInt(json['geofenceLngMicros']),
        geofenceRadiusMeters: _asInt(json['geofenceRadiusMeters']),
        windowStart: '${json['windowStart'] ?? ''}',
        windowEnd: '${json['windowEnd'] ?? ''}',
        feePerStopPaisa: _asInt(json['feePerStopPaisa']),
        stops: [for (final item in _mapList(json['stops'])) TransportStop.fromJson(item)],
        suggestedOrder: _stringList(json['suggestedOrder']),
        estimatedSavingMeters: _asInt(json['estimatedSavingMeters']),
      );
}

class TransportVehicle {
  const TransportVehicle({
    required this.id,
    required this.registration,
    required this.capacity,
    this.contracted = false,
    this.costPaisa = 0,
  });

  final String id;
  final String registration;
  final int capacity;
  final bool contracted;
  final int costPaisa;

  factory TransportVehicle.fromJson(Map<String, Object?> json) => TransportVehicle(
        id: '${json['id'] ?? ''}',
        registration: '${json['registration'] ?? ''}',
        capacity: _asInt(json['capacity']),
        contracted: json['contracted'] == true,
        costPaisa: _asInt(json['costPaisa']),
      );
}

class TransportDriver {
  const TransportDriver({required this.id, required this.name});

  final String id;
  final String name;

  factory TransportDriver.fromJson(Map<String, Object?> json) =>
      TransportDriver(id: '${json['id'] ?? ''}', name: '${json['name'] ?? ''}');
}

class TransportTrip {
  const TransportTrip({
    required this.id,
    required this.routeId,
    required this.direction,
    this.studentIds = const <String>[],
    this.status = 'open',
    this.createdAt = '',
  });

  final String id;
  final String routeId;
  final String direction;
  final List<String> studentIds;
  final String status;
  final String createdAt;

  factory TransportTrip.fromJson(Map<String, Object?> json) => TransportTrip(
        id: '${json['id'] ?? ''}',
        routeId: '${json['routeId'] ?? ''}',
        direction: '${json['direction'] ?? ''}',
        studentIds: _stringList(json['studentIds']),
        status: '${json['status'] ?? 'open'}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class TransportBoardingScan {
  const TransportBoardingScan({
    required this.id,
    required this.tripId,
    required this.studentId,
    this.guardianId = '',
    this.kind = 'board',
    this.scannedAt = '',
    this.recordedAt = '',
    this.actor = '',
  });

  final String id;
  final String tripId;
  final String studentId;
  final String guardianId;
  final String kind;
  final String scannedAt;
  final String recordedAt;
  final String actor;

  factory TransportBoardingScan.fromJson(Map<String, Object?> json) => TransportBoardingScan(
        id: '${json['id'] ?? ''}',
        tripId: '${json['tripId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        scannedAt: '${json['scannedAt'] ?? ''}',
        recordedAt: '${json['recordedAt'] ?? ''}',
        actor: '${json['actor'] ?? ''}',
      );
}

class TransportNotification {
  const TransportNotification({
    required this.id,
    required this.kind,
    required this.recipientId,
    required this.studentId,
    this.message = '',
    this.createdAt = '',
  });

  final String id;
  final String kind;
  final String recipientId;
  final String studentId;
  final String message;
  final String createdAt;

  factory TransportNotification.fromJson(Map<String, Object?> json) => TransportNotification(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        recipientId: '${json['recipientId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        message: '${json['message'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class TransportAlert {
  const TransportAlert({
    required this.id,
    required this.kind,
    required this.tripId,
    this.routeId = '',
    this.studentId = '',
    this.message = '',
    this.createdAt = '',
  });

  final String id;
  final String kind;
  final String tripId;
  final String routeId;
  final String studentId;
  final String message;
  final String createdAt;

  factory TransportAlert.fromJson(Map<String, Object?> json) => TransportAlert(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        tripId: '${json['tripId'] ?? ''}',
        routeId: '${json['routeId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        message: '${json['message'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class TransportFeeChange {
  const TransportFeeChange({
    required this.id,
    required this.routeId,
    required this.stopId,
    required this.studentId,
    required this.amountPaisa,
    required this.effectivePeriod,
    this.createdAt = '',
  });

  final String id;
  final String routeId;
  final String stopId;
  final String studentId;
  final int amountPaisa;
  final String effectivePeriod;
  final String createdAt;

  factory TransportFeeChange.fromJson(Map<String, Object?> json) => TransportFeeChange(
        id: '${json['id'] ?? ''}',
        routeId: '${json['routeId'] ?? ''}',
        stopId: '${json['stopId'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        amountPaisa: _asInt(json['amountPaisa']),
        effectivePeriod: '${json['effectivePeriod'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class TransportLiveLocation {
  const TransportLiveLocation({
    required this.visible,
    required this.stale,
    required this.samplingSeconds,
    this.latitudeMicros = 0,
    this.longitudeMicros = 0,
    this.updatedAt = '',
    this.message = '',
  });

  final bool visible;
  final bool stale;
  final int samplingSeconds;
  final int latitudeMicros;
  final int longitudeMicros;
  final String updatedAt;
  final String message;

  factory TransportLiveLocation.fromJson(Map<String, Object?> json) => TransportLiveLocation(
        visible: json['visible'] == true,
        stale: json['stale'] == true,
        samplingSeconds: _asInt(json['samplingSeconds']),
        latitudeMicros: _asInt(json['latitudeMicros']),
        longitudeMicros: _asInt(json['longitudeMicros']),
        updatedAt: '${json['updatedAt'] ?? ''}',
        message: '${json['message'] ?? ''}',
      );
}

class TransportOverview {
  const TransportOverview({
    this.routes = const <TransportRoute>[],
    this.vehicles = const <TransportVehicle>[],
    this.drivers = const <TransportDriver>[],
    this.trips = const <TransportTrip>[],
    this.scans = const <TransportBoardingScan>[],
    this.notifications = const <TransportNotification>[],
    this.alerts = const <TransportAlert>[],
    this.feeChanges = const <TransportFeeChange>[],
    this.auditCount = 0,
  });

  final List<TransportRoute> routes;
  final List<TransportVehicle> vehicles;
  final List<TransportDriver> drivers;
  final List<TransportTrip> trips;
  final List<TransportBoardingScan> scans;
  final List<TransportNotification> notifications;
  final List<TransportAlert> alerts;
  final List<TransportFeeChange> feeChanges;
  final int auditCount;

  factory TransportOverview.fromJson(Map<String, Object?> json) => TransportOverview(
        routes: [for (final item in _mapList(json['routes'])) TransportRoute.fromJson(item)],
        vehicles: [for (final item in _mapList(json['vehicles'])) TransportVehicle.fromJson(item)],
        drivers: [for (final item in _mapList(json['drivers'])) TransportDriver.fromJson(item)],
        trips: [for (final item in _mapList(json['trips'])) TransportTrip.fromJson(item)],
        scans: [for (final item in _mapList(json['scans'])) TransportBoardingScan.fromJson(item)],
        notifications: [for (final item in _mapList(json['notifications'])) TransportNotification.fromJson(item)],
        alerts: [for (final item in _mapList(json['alerts'])) TransportAlert.fromJson(item)],
        feeChanges: [for (final item in _mapList(json['feeChanges'])) TransportFeeChange.fromJson(item)],
        auditCount: _asInt(json['auditCount']),
      );
}
