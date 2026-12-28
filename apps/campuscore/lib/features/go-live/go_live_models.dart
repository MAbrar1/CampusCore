/// Go-live readiness and parallel-run models (FAM-22: Z-02, Z-03).
const List<String> goLiveGateKinds = <String>[
  'data',
  'training',
  'hardware',
  'backups',
  'approvals',
];

class GoLiveGate {
  const GoLiveGate({
    this.kind = '',
    this.status = 'pending',
    this.owner = '',
    this.note = '',
    this.waiverReason = '',
    this.signedOffBy = '',
    this.signedOffAt = '',
  });

  final String kind;
  final String status;
  final String owner;
  final String note;
  final String waiverReason;
  final String signedOffBy;
  final String signedOffAt;

  factory GoLiveGate.fromJson(Map<String, Object?> json) => GoLiveGate(
    kind: '${json['kind'] ?? ''}',
    status: '${json['status'] ?? 'pending'}',
    owner: '${json['owner'] ?? ''}',
    note: '${json['note'] ?? ''}',
    waiverReason: '${json['waiverReason'] ?? ''}',
    signedOffBy: '${json['signedOffBy'] ?? ''}',
    signedOffAt: '${json['signedOffAt'] ?? ''}',
  );
}

class GoLiveRollbackPlan {
  const GoLiveRollbackPlan({this.plan = '', this.owner = ''});

  final String plan;
  final String owner;

  bool get present => plan.trim().isNotEmpty;

  factory GoLiveRollbackPlan.fromJson(Map<String, Object?> json) =>
      GoLiveRollbackPlan(
        plan: '${json['plan'] ?? ''}',
        owner: '${json['owner'] ?? ''}',
      );
}

class GoLiveCutover {
  const GoLiveCutover({
    this.approved = false,
    this.approvedBy = '',
    this.approvedAt = '',
  });

  final bool approved;
  final String approvedBy;
  final String approvedAt;

  factory GoLiveCutover.fromJson(Map<String, Object?> json) => GoLiveCutover(
    approved: json['approved'] == true,
    approvedBy: '${json['approvedBy'] ?? ''}',
    approvedAt: '${json['approvedAt'] ?? ''}',
  );
}

class GoLiveParallelDay {
  const GoLiveParallelDay({
    this.id = '',
    this.date = '',
    this.registerCount = 0,
    this.campusCount = 0,
    this.variance = 0,
    this.note = '',
    this.explanation = '',
    this.resolvedBy = '',
    this.resolvedAt = '',
  });

  final String id;
  final String date;
  final int registerCount;
  final int campusCount;
  final int variance;
  final String note;
  final String explanation;
  final String resolvedBy;
  final String resolvedAt;

  bool get hasVariance => variance != 0;
  bool get resolved => resolvedAt.trim().isNotEmpty;

  factory GoLiveParallelDay.fromJson(Map<String, Object?> json) =>
      GoLiveParallelDay(
        id: '${json['id'] ?? ''}',
        date: '${json['date'] ?? ''}',
        registerCount: _int(json['registerCount']),
        campusCount: _int(json['campusCount']),
        variance: _int(json['variance']),
        note: '${json['note'] ?? ''}',
        explanation: '${json['explanation'] ?? ''}',
        resolvedBy: '${json['resolvedBy'] ?? ''}',
        resolvedAt: '${json['resolvedAt'] ?? ''}',
      );
}

class GoLiveSetupReadiness {
  const GoLiveSetupReadiness({
    this.readinessPercent = 100,
    this.resolved = 9,
    this.total = 9,
    this.complete = true,
    this.nextStep = '',
  });

  final int readinessPercent;
  final int resolved;
  final int total;
  final bool complete;
  final String nextStep;

  factory GoLiveSetupReadiness.fromJson(Map<String, Object?> json) =>
      GoLiveSetupReadiness(
        readinessPercent: _int(json['readinessPercent']),
        resolved: _int(json['resolved']),
        total: _int(json['total'], fallback: 9),
        complete: json['complete'] == true,
        nextStep: '${json['nextStep'] ?? ''}',
      );
}

class GoLiveOverview {
  const GoLiveOverview({
    this.gates = const <GoLiveGate>[],
    this.rollbackPlan = const GoLiveRollbackPlan(),
    this.cutover = const GoLiveCutover(),
    this.parallelDays = const <GoLiveParallelDay>[],
    this.setupReadiness = const GoLiveSetupReadiness(),
    this.readinessPercent = 0,
    this.ready = false,
    this.blocking = const <String>[],
    this.empty = false,
  });

  final List<GoLiveGate> gates;
  final GoLiveRollbackPlan rollbackPlan;
  final GoLiveCutover cutover;
  final List<GoLiveParallelDay> parallelDays;
  final GoLiveSetupReadiness setupReadiness;
  final int readinessPercent;
  final bool ready;
  final List<String> blocking;
  final bool empty;

  bool get isLive => cutover.approved;

  factory GoLiveOverview.fromJson(Map<String, Object?> json) => GoLiveOverview(
    gates: <GoLiveGate>[
      for (final item in _maps(json['gates'])) GoLiveGate.fromJson(item),
    ],
    rollbackPlan: GoLiveRollbackPlan.fromJson(_map(json['rollbackPlan'])),
    cutover: GoLiveCutover.fromJson(_map(json['cutover'])),
    parallelDays: <GoLiveParallelDay>[
      for (final item in _maps(json['parallelDays']))
        GoLiveParallelDay.fromJson(item),
    ],
    setupReadiness: json['setupReadiness'] is Map
        ? GoLiveSetupReadiness.fromJson(_map(json['setupReadiness']))
        : const GoLiveSetupReadiness(),
    readinessPercent: _int(json['readinessPercent']),
    ready: json['ready'] == true,
    blocking: <String>[for (final item in _list(json['blocking'])) '$item'],
    empty: json['empty'] == true,
  );
}

Map<String, Object?> _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : const <String, Object?>{};

List<Map<String, Object?>> _maps(Object? value) => <Map<String, Object?>>[
  for (final item in _list(value))
    if (item is Map) Map<String, Object?>.from(item),
];

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];

int _int(Object? value, {int fallback = 0}) =>
    value is num ? value.toInt() : fallback;
