/// Models for workload, substitution and duty roster (FAM-08: J-04, J-05, J-08).
library;

String _text(Object? value) => value == null ? '' : '$value';
List<Map<String, Object?>> _maps(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];
int _int(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

class WorkloadSlot {
  const WorkloadSlot({
    required this.id,
    required this.staffId,
    required this.subject,
    required this.day,
    required this.period,
  });

  factory WorkloadSlot.fromJson(Map<String, Object?> json) => WorkloadSlot(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        subject: _text(json['subject']),
        day: _text(json['day']),
        period: _int(json['period']),
      );

  final String id;
  final String staffId;
  final String subject;
  final String day;
  final int period;
}

class WorkloadLoad {
  const WorkloadLoad({
    required this.staffId,
    this.subjects = const <String>[],
    required this.periodsPerWeek,
    required this.maxPeriods,
    required this.freePeriods,
    this.overloaded = false,
  });

  factory WorkloadLoad.fromJson(Map<String, Object?> json) => WorkloadLoad(
        staffId: _text(json['staffId']),
        subjects: [
          for (final item in (json['subjects'] as List? ?? const <Object?>[])) '$item',
        ],
        periodsPerWeek: _int(json['periodsPerWeek']),
        maxPeriods: _int(json['maxPeriods']),
        freePeriods: _int(json['freePeriods']),
        overloaded: json['overloaded'] == true,
      );

  final String staffId;
  final List<String> subjects;
  final int periodsPerWeek;
  final int maxPeriods;
  final int freePeriods;
  final bool overloaded;
}

class WorkloadSubstitution {
  const WorkloadSubstitution({
    required this.id,
    required this.absentStaffId,
    required this.suggestedStaffId,
    required this.date,
    required this.day,
    required this.period,
    required this.subject,
    required this.status,
    this.reason = '',
  });

  factory WorkloadSubstitution.fromJson(Map<String, Object?> json) => WorkloadSubstitution(
        id: _text(json['id']),
        absentStaffId: _text(json['absentStaffId']),
        suggestedStaffId: _text(json['suggestedStaffId']),
        date: _text(json['date']),
        day: _text(json['day']),
        period: _int(json['period']),
        subject: _text(json['subject']),
        status: _text(json['status']),
        reason: _text(json['reason']),
      );

  final String id;
  final String absentStaffId;
  final String suggestedStaffId;
  final String date;
  final String day;
  final int period;
  final String subject;
  final String status;
  final String reason;
}

class WorkloadDuty {
  const WorkloadDuty({
    required this.id,
    required this.staffId,
    required this.kind,
    required this.date,
    this.note = '',
  });

  factory WorkloadDuty.fromJson(Map<String, Object?> json) => WorkloadDuty(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        kind: _text(json['kind']),
        date: _text(json['date']),
        note: _text(json['note']),
      );

  final String id;
  final String staffId;
  final String kind;
  final String date;
  final String note;
}

class WorkloadSwap {
  const WorkloadSwap({
    required this.id,
    required this.dutyId,
    required this.fromStaffId,
    required this.toStaffId,
    required this.status,
    this.reason = '',
  });

  factory WorkloadSwap.fromJson(Map<String, Object?> json) => WorkloadSwap(
        id: _text(json['id']),
        dutyId: _text(json['dutyId']),
        fromStaffId: _text(json['fromStaffId']),
        toStaffId: _text(json['toStaffId']),
        status: _text(json['status']),
        reason: _text(json['reason']),
      );

  final String id;
  final String dutyId;
  final String fromStaffId;
  final String toStaffId;
  final String status;
  final String reason;
}

class WorkloadAlert {
  const WorkloadAlert({
    required this.id,
    required this.staffId,
    required this.kind,
    required this.message,
    required this.refId,
  });

  factory WorkloadAlert.fromJson(Map<String, Object?> json) => WorkloadAlert(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        kind: _text(json['kind']),
        message: _text(json['message']),
        refId: _text(json['refId']),
      );

  final String id;
  final String staffId;
  final String kind;
  final String message;
  final String refId;
}

class WorkloadStaffCount {
  const WorkloadStaffCount({required this.staffId, required this.count});

  factory WorkloadStaffCount.fromJson(Map<String, Object?> json) => WorkloadStaffCount(
        staffId: _text(json['staffId']),
        count: _int(json['count']),
      );

  final String staffId;
  final int count;
}

class WorkloadFairness {
  const WorkloadFairness({
    this.dutyCounts = const <WorkloadStaffCount>[],
    this.min = 0,
    this.max = 0,
    this.range = 0,
  });

  factory WorkloadFairness.fromJson(Map<String, Object?> json) => WorkloadFairness(
        dutyCounts: [
          for (final item in _maps(json['dutyCounts'])) WorkloadStaffCount.fromJson(item),
        ],
        min: _int(json['min']),
        max: _int(json['max']),
        range: _int(json['range']),
      );

  final List<WorkloadStaffCount> dutyCounts;
  final int min;
  final int max;
  final int range;
}

class WorkloadOverview {
  const WorkloadOverview({
    this.slots = const <WorkloadSlot>[],
    this.loads = const <WorkloadLoad>[],
    this.substitutions = const <WorkloadSubstitution>[],
    this.duties = const <WorkloadDuty>[],
    this.swaps = const <WorkloadSwap>[],
    this.alerts = const <WorkloadAlert>[],
    this.fairness = const WorkloadFairness(),
  });

  final List<WorkloadSlot> slots;
  final List<WorkloadLoad> loads;
  final List<WorkloadSubstitution> substitutions;
  final List<WorkloadDuty> duties;
  final List<WorkloadSwap> swaps;
  final List<WorkloadAlert> alerts;
  final WorkloadFairness fairness;

  factory WorkloadOverview.fromJson(Map<String, Object?> json) => WorkloadOverview(
        slots: [for (final item in _maps(json['slots'])) WorkloadSlot.fromJson(item)],
        loads: [for (final item in _maps(json['loads'])) WorkloadLoad.fromJson(item)],
        substitutions: [
          for (final item in _maps(json['substitutions'])) WorkloadSubstitution.fromJson(item),
        ],
        duties: [for (final item in _maps(json['duties'])) WorkloadDuty.fromJson(item)],
        swaps: [for (final item in _maps(json['swaps'])) WorkloadSwap.fromJson(item)],
        alerts: [for (final item in _maps(json['alerts'])) WorkloadAlert.fromJson(item)],
        fairness: WorkloadFairness.fromJson(
          json['fairness'] is Map ? Map<String, Object?>.from(json['fairness'] as Map) : const <String, Object?>{},
        ),
      );
}
