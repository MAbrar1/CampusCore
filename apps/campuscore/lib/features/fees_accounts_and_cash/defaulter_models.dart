List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
  if (value is List)
    for (final item in value)
      if (item is Map) Map<String, Object?>.from(item),
];

int _intOf(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

String _stringOf(Object? value) => '${value ?? ''}'.trim();

/// One promise-to-pay event state derived by the server.
class DefaulterPromise {
  const DefaulterPromise({
    this.promiseId = '',
    this.studentId = '',
    this.familyId = '',
    this.amountMinor = 0,
    this.currency = 'PKR',
    this.promisedOn = '',
    this.state = 'open',
    this.note = '',
    this.createdAt = '',
    this.decidedAt = '',
  });

  final String promiseId;
  final String studentId;
  final String familyId;
  final int amountMinor;
  final String currency;
  final String promisedOn;
  final String state;
  final String note;
  final String createdAt;
  final String decidedAt;

  bool get isOpen => state == 'open';

  factory DefaulterPromise.fromJson(Map<String, Object?> json) =>
      DefaulterPromise(
        promiseId: _stringOf(json['promiseId']),
        studentId: _stringOf(json['studentId']),
        familyId: _stringOf(json['familyId']),
        amountMinor: _intOf(json['amountMinor']),
        currency: _stringOf(json['currency']).isEmpty
            ? 'PKR'
            : _stringOf(json['currency']),
        promisedOn: _stringOf(json['promisedOn']),
        state: _stringOf(json['state']).isEmpty ? 'open' : _stringOf(json['state']),
        note: _stringOf(json['note']),
        createdAt: _stringOf(json['createdAt']),
        decidedAt: _stringOf(json['decidedAt']),
      );
}

class DefaulterStudent {
  const DefaulterStudent({
    this.studentId = '',
    this.studentName = '',
    this.classLabel = '',
    this.amountMinor = 0,
    this.daysOverdue = 0,
    this.ageingBucket = 'current',
    this.currentStage = '',
    this.nextStage = '',
    this.openPromise,
  });

  final String studentId;
  final String studentName;
  final String classLabel;
  final int amountMinor;
  final int daysOverdue;
  final String ageingBucket;
  final String currentStage;
  final String nextStage;
  final DefaulterPromise? openPromise;

  factory DefaulterStudent.fromJson(Map<String, Object?> json) {
    final promise = json['openPromise'];
    return DefaulterStudent(
      studentId: _stringOf(json['studentId']),
      studentName: _stringOf(json['studentName']),
      classLabel: _stringOf(json['classLabel']),
      amountMinor: _intOf(json['amountMinor']),
      daysOverdue: _intOf(json['daysOverdue']),
      ageingBucket: _stringOf(json['ageingBucket']).isEmpty
          ? 'current'
          : _stringOf(json['ageingBucket']),
      currentStage: _stringOf(json['currentStage']),
      nextStage: _stringOf(json['nextStage']),
      openPromise: promise is Map
          ? DefaulterPromise.fromJson(Map<String, Object?>.from(promise))
          : null,
    );
  }
}

class DefaulterCallTask {
  const DefaulterCallTask({
    this.taskId = '',
    this.studentId = '',
    this.studentName = '',
    this.stage = '',
    this.status = 'open',
    this.createdAt = '',
  });

  final String taskId;
  final String studentId;
  final String studentName;
  final String stage;
  final String status;
  final String createdAt;

  factory DefaulterCallTask.fromJson(Map<String, Object?> json) =>
      DefaulterCallTask(
        taskId: _stringOf(json['taskId']),
        studentId: _stringOf(json['studentId']),
        studentName: _stringOf(json['studentName']),
        stage: _stringOf(json['stage']),
        status: _stringOf(json['status']).isEmpty
            ? 'open'
            : _stringOf(json['status']),
        createdAt: _stringOf(json['createdAt']),
      );
}

class DefaulterFamily {
  const DefaulterFamily({
    this.familyId = '',
    this.guardianName = '',
    this.currency = 'PKR',
    this.totalOutstandingMinor = 0,
    this.oldestDueOn = '',
    this.maxDaysOverdue = 0,
    this.ageingBucket = 'current',
    this.students = const <DefaulterStudent>[],
    this.callTasks = const <DefaulterCallTask>[],
  });

  final String familyId;
  final String guardianName;
  final String currency;
  final int totalOutstandingMinor;
  final String oldestDueOn;
  final int maxDaysOverdue;
  final String ageingBucket;
  final List<DefaulterStudent> students;
  final List<DefaulterCallTask> callTasks;

  factory DefaulterFamily.fromJson(Map<String, Object?> json) =>
      DefaulterFamily(
        familyId: _stringOf(json['familyId']),
        guardianName: _stringOf(json['guardianName']),
        currency: _stringOf(json['currency']).isEmpty
            ? 'PKR'
            : _stringOf(json['currency']),
        totalOutstandingMinor: _intOf(json['totalOutstandingMinor']),
        oldestDueOn: _stringOf(json['oldestDueOn']),
        maxDaysOverdue: _intOf(json['maxDaysOverdue']),
        ageingBucket: _stringOf(json['ageingBucket']).isEmpty
            ? 'current'
            : _stringOf(json['ageingBucket']),
        students: <DefaulterStudent>[
          for (final item in _mapList(json['students']))
            DefaulterStudent.fromJson(item),
        ],
        callTasks: <DefaulterCallTask>[
          for (final item in _mapList(json['callTasks']))
            DefaulterCallTask.fromJson(item),
        ],
      );
}

class DefaulterOverview {
  const DefaulterOverview({
    this.asOf = '',
    this.generatedAt = '',
    this.families = const <DefaulterFamily>[],
  });

  final String asOf;
  final String generatedAt;
  final List<DefaulterFamily> families;

  int get openTaskCount =>
      families.fold<int>(0, (sum, family) => sum + family.callTasks.length);

  int get openPromiseCount => families.fold<int>(
    0,
    (sum, family) =>
        sum +
        family.students.where((student) => student.openPromise != null).length,
  );

  factory DefaulterOverview.fromJson(Map<String, Object?> json) =>
      DefaulterOverview(
        asOf: _stringOf(json['asOf']),
        generatedAt: _stringOf(json['generatedAt']),
        families: <DefaulterFamily>[
          for (final item in _mapList(json['families']))
            DefaulterFamily.fromJson(item),
        ],
      );
}
