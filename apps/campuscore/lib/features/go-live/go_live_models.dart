import '../customisation_studio/setup_readiness_models.dart';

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

int _intOf(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

bool _boolOf(Object? value) => value == true || '$value' == 'true';

class GoLiveGate {
  const GoLiveGate({
    this.key = '',
    this.title = '',
    this.status = 'pending',
    this.owner = '',
    this.evidence = '',
    this.waiverReason = '',
    this.decidedBy = '',
    this.decidedAt = '',
  });

  final String key;
  final String title;
  final String status;
  final String owner;
  final String evidence;
  final String waiverReason;
  final String decidedBy;
  final String decidedAt;

  factory GoLiveGate.fromJson(Map<String, Object?> json) => GoLiveGate(
    key: '${json['key'] ?? ''}',
    title: '${json['title'] ?? ''}',
    status: '${json['status'] ?? 'pending'}',
    owner: '${json['owner'] ?? ''}',
    evidence: '${json['evidence'] ?? ''}',
    waiverReason: '${json['waiverReason'] ?? ''}',
    decidedBy: '${json['decidedBy'] ?? ''}',
    decidedAt: '${json['decidedAt'] ?? ''}',
  );
}

class GoLiveSignoff {
  const GoLiveSignoff({
    this.ownerName = '',
    this.rollbackPlan = '',
    this.signedOffBy = '',
    this.signedOffAt = '',
    this.note = '',
  });

  final String ownerName;
  final String rollbackPlan;
  final String signedOffBy;
  final String signedOffAt;
  final String note;

  bool get signed => signedOffBy.trim().isNotEmpty;

  factory GoLiveSignoff.fromJson(Map<String, Object?> json) => GoLiveSignoff(
    ownerName: '${json['ownerName'] ?? ''}',
    rollbackPlan: '${json['rollbackPlan'] ?? ''}',
    signedOffBy: '${json['signedOffBy'] ?? ''}',
    signedOffAt: '${json['signedOffAt'] ?? ''}',
    note: '${json['note'] ?? ''}',
  );
}

class GoLiveCutover {
  const GoLiveCutover({
    this.live = false,
    this.by = '',
    this.at = '',
    this.note = '',
  });

  final bool live;
  final String by;
  final String at;
  final String note;

  factory GoLiveCutover.fromJson(Map<String, Object?> json) => GoLiveCutover(
    live: _boolOf(json['live']),
    by: '${json['by'] ?? ''}',
    at: '${json['at'] ?? ''}',
    note: '${json['note'] ?? ''}',
  );
}

class GoLiveMetric {
  const GoLiveMetric({
    this.key = '',
    this.label = '',
    this.registerValue = 0,
    this.systemValue = 0,
    this.difference = 0,
  });

  final String key;
  final String label;
  final int registerValue;
  final int systemValue;
  final int difference;

  factory GoLiveMetric.fromJson(Map<String, Object?> json) => GoLiveMetric(
    key: '${json['key'] ?? ''}',
    label: '${json['label'] ?? ''}',
    registerValue: _intOf(json['registerValue']),
    systemValue: _intOf(json['systemValue']),
    difference: _intOf(json['difference']),
  );
}

class GoLiveMetricInput {
  const GoLiveMetricInput({
    required this.key,
    required this.label,
    required this.registerValue,
    required this.systemValue,
  });

  final String key;
  final String label;
  final int registerValue;
  final int systemValue;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key.trim(),
    'label': label.trim(),
    'registerValue': registerValue,
    'systemValue': systemValue,
  };
}

class GoLiveParallelDay {
  const GoLiveParallelDay({
    this.id = '',
    this.date = '',
    this.sourceLabel = '',
    this.note = '',
    this.metrics = const <GoLiveMetric>[],
    this.matched = false,
    this.varianceCount = 0,
    this.recordedBy = '',
    this.recordedAt = '',
  });

  final String id;
  final String date;
  final String sourceLabel;
  final String note;
  final List<GoLiveMetric> metrics;
  final bool matched;
  final int varianceCount;
  final String recordedBy;
  final String recordedAt;

  factory GoLiveParallelDay.fromJson(Map<String, Object?> json) =>
      GoLiveParallelDay(
        id: '${json['id'] ?? ''}',
        date: '${json['date'] ?? ''}',
        sourceLabel: '${json['sourceLabel'] ?? ''}',
        note: '${json['note'] ?? ''}',
        metrics: <GoLiveMetric>[
          for (final item in _mapList(json['metrics']))
            GoLiveMetric.fromJson(item),
        ],
        matched: _boolOf(json['matched']),
        varianceCount: _intOf(json['varianceCount']),
        recordedBy: '${json['recordedBy'] ?? ''}',
        recordedAt: '${json['recordedAt'] ?? ''}',
      );
}

class GoLiveVariance {
  const GoLiveVariance({
    this.id = '',
    this.dayId = '',
    this.date = '',
    this.metricKey = '',
    this.metricLabel = '',
    this.registerValue = 0,
    this.systemValue = 0,
    this.difference = 0,
    this.status = 'open',
    this.explanation = '',
    this.resolvedBy = '',
    this.resolvedAt = '',
    this.createdAt = '',
  });

  final String id;
  final String dayId;
  final String date;
  final String metricKey;
  final String metricLabel;
  final int registerValue;
  final int systemValue;
  final int difference;
  final String status;
  final String explanation;
  final String resolvedBy;
  final String resolvedAt;
  final String createdAt;

  bool get open => status == 'open';

  factory GoLiveVariance.fromJson(Map<String, Object?> json) => GoLiveVariance(
    id: '${json['id'] ?? ''}',
    dayId: '${json['dayId'] ?? ''}',
    date: '${json['date'] ?? ''}',
    metricKey: '${json['metricKey'] ?? ''}',
    metricLabel: '${json['metricLabel'] ?? ''}',
    registerValue: _intOf(json['registerValue']),
    systemValue: _intOf(json['systemValue']),
    difference: _intOf(json['difference']),
    status: '${json['status'] ?? 'open'}',
    explanation: '${json['explanation'] ?? ''}',
    resolvedBy: '${json['resolvedBy'] ?? ''}',
    resolvedAt: '${json['resolvedAt'] ?? ''}',
    createdAt: '${json['createdAt'] ?? ''}',
  );
}

class GoLiveOverview {
  const GoLiveOverview({
    this.generatedAt = '',
    this.status = 'not_ready',
    this.gates = const <GoLiveGate>[],
    this.setupReadiness = const SetupMeter(),
    this.signoff = const GoLiveSignoff(),
    this.cutover = const GoLiveCutover(),
    this.blockers = const <String>[],
    this.parallelDays = const <GoLiveParallelDay>[],
    this.variances = const <GoLiveVariance>[],
    this.openVariances = 0,
    this.auditCount = 0,
    this.empty = true,
  });

  final String generatedAt;
  final String status;
  final List<GoLiveGate> gates;
  final SetupMeter setupReadiness;
  final GoLiveSignoff signoff;
  final GoLiveCutover cutover;
  final List<String> blockers;
  final List<GoLiveParallelDay> parallelDays;
  final List<GoLiveVariance> variances;
  final int openVariances;
  final int auditCount;
  final bool empty;

  factory GoLiveOverview.fromJson(Map<String, Object?> json) => GoLiveOverview(
    generatedAt: '${json['generatedAt'] ?? ''}',
    status: '${json['status'] ?? 'not_ready'}',
    gates: <GoLiveGate>[
      for (final item in _mapList(json['gates'])) GoLiveGate.fromJson(item),
    ],
    setupReadiness: json['setupReadiness'] is Map
        ? SetupMeter.fromJson(
            Map<String, Object?>.from(json['setupReadiness'] as Map),
          )
        : const SetupMeter(),
    signoff: json['signoff'] is Map
        ? GoLiveSignoff.fromJson(
            Map<String, Object?>.from(json['signoff'] as Map),
          )
        : const GoLiveSignoff(),
    cutover: json['cutover'] is Map
        ? GoLiveCutover.fromJson(
            Map<String, Object?>.from(json['cutover'] as Map),
          )
        : const GoLiveCutover(),
    blockers: _stringList(json['blockers']),
    parallelDays: <GoLiveParallelDay>[
      for (final item in _mapList(json['parallelDays']))
        GoLiveParallelDay.fromJson(item),
    ],
    variances: <GoLiveVariance>[
      for (final item in _mapList(json['variances']))
        GoLiveVariance.fromJson(item),
    ],
    openVariances: _intOf(json['openVariances']),
    auditCount: _intOf(json['auditCount']),
    empty: _boolOf(json['empty']),
  );
}
