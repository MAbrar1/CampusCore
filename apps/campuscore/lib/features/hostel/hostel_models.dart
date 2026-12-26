List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
  if (value is List)
    for (final item in value)
      if (item is Map) Map<String, Object?>.from(item),
];

int _intOf(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

bool _boolOf(Object? value) => value == true || '$value' == 'true';

class HostelRoom {
  const HostelRoom({
    this.id = '',
    this.name = '',
    this.capacity = 0,
    this.warden = '',
    this.wing = '',
    this.active = true,
  });

  final String id;
  final String name;
  final int capacity;
  final String warden;
  final String wing;
  final bool active;

  factory HostelRoom.fromJson(Map<String, Object?> json) => HostelRoom(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    capacity: _intOf(json['capacity']),
    warden: '${json['warden'] ?? ''}',
    wing: '${json['wing'] ?? ''}',
    active: _boolOf(json['active']),
  );
}

class ResidentHistory {
  const ResidentHistory({
    this.id = '',
    this.action = '',
    this.roomId = '',
    this.bedCode = '',
    this.at = '',
  });

  final String id;
  final String action;
  final String roomId;
  final String bedCode;
  final String at;

  factory ResidentHistory.fromJson(Map<String, Object?> json) =>
      ResidentHistory(
        id: '${json['id'] ?? ''}',
        action: '${json['action'] ?? ''}',
        roomId: '${json['roomId'] ?? ''}',
        bedCode: '${json['bedCode'] ?? ''}',
        at: '${json['at'] ?? ''}',
      );
}

class HostelResident {
  const HostelResident({
    this.id = '',
    this.studentReference = '',
    this.roomId = '',
    this.bedCode = '',
    this.guardianRef = '',
    this.status = '',
    this.history = const <ResidentHistory>[],
  });

  final String id;
  final String studentReference;
  final String roomId;
  final String bedCode;
  final String guardianRef;
  final String status;
  final List<ResidentHistory> history;

  factory HostelResident.fromJson(Map<String, Object?> json) => HostelResident(
    id: '${json['id'] ?? ''}',
    studentReference: '${json['studentReference'] ?? ''}',
    roomId: '${json['roomId'] ?? ''}',
    bedCode: '${json['bedCode'] ?? ''}',
    guardianRef: '${json['guardianRef'] ?? ''}',
    status: '${json['status'] ?? ''}',
    history: <ResidentHistory>[
      for (final item in _mapList(json['history']))
        ResidentHistory.fromJson(item),
    ],
  );
}

class HostelRollCall {
  const HostelRollCall({
    this.id = '',
    this.rollDate = '',
    this.session = '',
    this.studentReference = '',
    this.roomId = '',
    this.bedCode = '',
    this.status = '',
    this.note = '',
    this.lightsOutAt = '',
  });

  final String id;
  final String rollDate;
  final String session;
  final String studentReference;
  final String roomId;
  final String bedCode;
  final String status;
  final String note;
  final String lightsOutAt;

  factory HostelRollCall.fromJson(Map<String, Object?> json) => HostelRollCall(
    id: '${json['id'] ?? ''}',
    rollDate: '${json['rollDate'] ?? ''}',
    session: '${json['session'] ?? ''}',
    studentReference: '${json['studentReference'] ?? ''}',
    roomId: '${json['roomId'] ?? ''}',
    bedCode: '${json['bedCode'] ?? ''}',
    status: '${json['status'] ?? ''}',
    note: '${json['note'] ?? ''}',
    lightsOutAt: '${json['lightsOutAt'] ?? ''}',
  );
}

class GuardianAlert {
  const GuardianAlert({
    this.id = '',
    this.studentReference = '',
    this.message = '',
  });

  final String id;
  final String studentReference;
  final String message;

  factory GuardianAlert.fromJson(Map<String, Object?> json) => GuardianAlert(
    id: '${json['id'] ?? ''}',
    studentReference: '${json['studentReference'] ?? ''}',
    message: '${json['message'] ?? ''}',
  );
}

class HostelPass {
  const HostelPass({
    this.id = '',
    this.type = '',
    this.residentId = '',
    this.studentReference = '',
    this.fromDate = '',
    this.toDate = '',
    this.visitorName = '',
    this.purpose = '',
    this.status = '',
    this.lateReturn = false,
  });

  final String id;
  final String type;
  final String residentId;
  final String studentReference;
  final String fromDate;
  final String toDate;
  final String visitorName;
  final String purpose;
  final String status;
  final bool lateReturn;

  factory HostelPass.fromJson(Map<String, Object?> json) => HostelPass(
    id: '${json['id'] ?? ''}',
    type: '${json['type'] ?? ''}',
    residentId: '${json['residentId'] ?? ''}',
    studentReference: '${json['studentReference'] ?? ''}',
    fromDate: '${json['fromDate'] ?? ''}',
    toDate: '${json['toDate'] ?? ''}',
    visitorName: '${json['visitorName'] ?? ''}',
    purpose: '${json['purpose'] ?? ''}',
    status: '${json['status'] ?? ''}',
    lateReturn: _boolOf(json['lateReturn']),
  );
}

class HostelMovement {
  const HostelMovement({
    this.id = '',
    this.kind = '',
    this.studentReference = '',
    this.roomId = '',
    this.bedCode = '',
    this.detail = '',
    this.at = '',
  });

  final String id;
  final String kind;
  final String studentReference;
  final String roomId;
  final String bedCode;
  final String detail;
  final String at;

  factory HostelMovement.fromJson(Map<String, Object?> json) => HostelMovement(
    id: '${json['id'] ?? ''}',
    kind: '${json['kind'] ?? ''}',
    studentReference: '${json['studentReference'] ?? ''}',
    roomId: '${json['roomId'] ?? ''}',
    bedCode: '${json['bedCode'] ?? ''}',
    detail: '${json['detail'] ?? ''}',
    at: '${json['at'] ?? ''}',
  );
}

class HostelOverview {
  const HostelOverview({
    this.generatedAt = '',
    this.rooms = const <HostelRoom>[],
    this.residents = const <HostelResident>[],
    this.rollCalls = const <HostelRollCall>[],
    this.alerts = const <GuardianAlert>[],
    this.passes = const <HostelPass>[],
    this.movements = const <HostelMovement>[],
    this.auditCount = 0,
    this.empty = true,
  });

  final String generatedAt;
  final List<HostelRoom> rooms;
  final List<HostelResident> residents;
  final List<HostelRollCall> rollCalls;
  final List<GuardianAlert> alerts;
  final List<HostelPass> passes;
  final List<HostelMovement> movements;
  final int auditCount;
  final bool empty;

  int occupiedIn(String roomId) => residents
      .where((r) => r.roomId == roomId && r.status != 'checked_out')
      .length;

  factory HostelOverview.fromJson(Map<String, Object?> json) => HostelOverview(
    generatedAt: '${json['generatedAt'] ?? ''}',
    rooms: <HostelRoom>[
      for (final item in _mapList(json['rooms'])) HostelRoom.fromJson(item),
    ],
    residents: <HostelResident>[
      for (final item in _mapList(json['residents']))
        HostelResident.fromJson(item),
    ],
    rollCalls: <HostelRollCall>[
      for (final item in _mapList(json['rollCalls']))
        HostelRollCall.fromJson(item),
    ],
    alerts: <GuardianAlert>[
      for (final item in _mapList(json['alerts'])) GuardianAlert.fromJson(item),
    ],
    passes: <HostelPass>[
      for (final item in _mapList(json['passes'])) HostelPass.fromJson(item),
    ],
    movements: <HostelMovement>[
      for (final item in _mapList(json['movements']))
        HostelMovement.fromJson(item),
    ],
    auditCount: _intOf(json['auditCount']),
    empty: _boolOf(json['empty']),
  );
}
