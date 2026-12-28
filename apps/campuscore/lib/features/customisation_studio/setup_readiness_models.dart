/// Guided setup readiness meter models (T-19).
const List<String> setupStepKinds = <String>[
  'campus',
  'classes',
  'subjects',
  'teachers',
  'fee_plans',
  'students',
  'id_cards',
  'attendance',
  'communication',
];

class SetupStep {
  const SetupStep({
    this.kind = '',
    this.status = 'todo',
    this.note = '',
    this.updatedBy = '',
    this.updatedAt = '',
    this.dependsOn = const <String>[],
    this.unlocks = const <String>[],
  });

  final String kind;
  final String status;
  final String note;
  final String updatedBy;
  final String updatedAt;
  final List<String> dependsOn;
  final List<String> unlocks;

  bool get isDone => status == 'done';
  bool get isSkipped => status == 'skipped';
  bool get isResolved => isDone || isSkipped;

  factory SetupStep.fromJson(Map<String, Object?> json) => SetupStep(
    kind: '${json['kind'] ?? ''}',
    status: '${json['status'] ?? 'todo'}',
    note: '${json['note'] ?? ''}',
    updatedBy: '${json['updatedBy'] ?? ''}',
    updatedAt: '${json['updatedAt'] ?? ''}',
    dependsOn: <String>[for (final item in _list(json['dependsOn'])) '$item'],
    unlocks: <String>[for (final item in _list(json['unlocks'])) '$item'],
  );
}

class SetupMeter {
  const SetupMeter({
    this.generatedAt = '',
    this.steps = const <SetupStep>[],
    this.resolved = 0,
    this.total = 9,
    this.readinessPercent = 0,
    this.complete = false,
    this.nextStep = '',
    this.started = false,
    this.auditCount = 0,
  });

  final String generatedAt;
  final List<SetupStep> steps;
  final int resolved;
  final int total;
  final int readinessPercent;
  final bool complete;
  final String nextStep;
  final bool started;
  final int auditCount;

  factory SetupMeter.fromJson(Map<String, Object?> json) => SetupMeter(
    generatedAt: '${json['generatedAt'] ?? ''}',
    steps: <SetupStep>[
      for (final item in _maps(json['steps'])) SetupStep.fromJson(item),
    ],
    resolved: _int(json['resolved']),
    total: _int(json['total'], fallback: setupStepKinds.length),
    readinessPercent: _int(json['readinessPercent']),
    complete: json['complete'] == true,
    nextStep: '${json['nextStep'] ?? ''}',
    started: json['started'] == true,
    auditCount: _int(json['auditCount']),
  );
}

List<Map<String, Object?>> _maps(Object? value) => <Map<String, Object?>>[
  for (final item in _list(value))
    if (item is Map) Map<String, Object?>.from(item),
];

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];

int _int(Object? value, {int fallback = 0}) =>
    value is num ? value.toInt() : fallback;
