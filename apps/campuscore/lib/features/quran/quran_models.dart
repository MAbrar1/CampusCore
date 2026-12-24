/// Models for the Quran and Hifz progress family (FAM-06).
///
/// Arabic text keeps its diacritics exactly as the server returns it. The
/// parent view only shows the summary level the school approved.
library;

String _text(Object? value) => value == null ? '' : '$value';

Map<String, Object?> _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : const <String, Object?>{};

List<Map<String, Object?>> _maps(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

int _int(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

class QuranLog {
  const QuranLog({
    required this.id,
    required this.studentId,
    required this.track,
    required this.kind,
    required this.portion,
    this.para = 0,
    this.ruku = 0,
    this.arabicText = '',
    this.tajweedRemark = '',
    this.qariId = '',
    this.entryDate = '',
    this.recordedBy = '',
  });

  final String id;
  final String studentId;
  final String track;
  final String kind;
  final String portion;
  final int para;
  final int ruku;
  final String arabicText;
  final String tajweedRemark;
  final String qariId;
  final String entryDate;
  final String recordedBy;

  factory QuranLog.fromJson(Map<String, Object?> json) => QuranLog(
        id: _text(json['id']),
        studentId: _text(json['studentId']),
        track: _text(json['track']),
        kind: _text(json['kind']),
        portion: _text(json['portion']),
        para: _int(json['para']),
        ruku: _int(json['ruku']),
        arabicText: _text(json['arabicText']),
        tajweedRemark: _text(json['tajweedRemark']),
        qariId: _text(json['qariId']),
        entryDate: _text(json['entryDate']),
        recordedBy: _text(json['recordedBy']),
      );
}

class QuranAssignment {
  const QuranAssignment({
    required this.id,
    required this.studentId,
    required this.qariId,
    this.track = 'hifz',
    this.fromDate = '',
    this.toDate = '',
    this.active = false,
    this.reason = '',
  });

  final String id;
  final String studentId;
  final String qariId;
  final String track;
  final String fromDate;
  final String toDate;
  final bool active;
  final String reason;

  factory QuranAssignment.fromJson(Map<String, Object?> json) => QuranAssignment(
        id: _text(json['id']),
        studentId: _text(json['studentId']),
        qariId: _text(json['qariId']),
        track: _text(json['track']),
        fromDate: _text(json['fromDate']),
        toDate: _text(json['toDate']),
        active: json['active'] == true,
        reason: _text(json['reason']),
      );
}

class QariLoad {
  const QariLoad({required this.qariId, required this.activeStudents});

  final String qariId;
  final int activeStudents;

  factory QariLoad.fromJson(Map<String, Object?> json) => QariLoad(
        qariId: _text(json['qariId']),
        activeStudents: _int(json['activeStudents']),
      );
}

class RevisionItem {
  const RevisionItem({
    required this.id,
    required this.studentId,
    required this.qariId,
    required this.portion,
    this.arabicText = '',
    this.cycleDays = 1,
    this.dueDate = '',
    this.strength = 0,
    this.weakCount = 0,
    this.status = 'scheduled',
  });

  final String id;
  final String studentId;
  final String qariId;
  final String portion;
  final String arabicText;
  final int cycleDays;
  final String dueDate;
  final int strength;
  final int weakCount;
  final String status;

  factory RevisionItem.fromJson(Map<String, Object?> json) => RevisionItem(
        id: _text(json['id']),
        studentId: _text(json['studentId']),
        qariId: _text(json['qariId']),
        portion: _text(json['portion']),
        arabicText: _text(json['arabicText']),
        cycleDays: _int(json['cycleDays']),
        dueDate: _text(json['dueDate']),
        strength: _int(json['strength']),
        weakCount: _int(json['weakCount']),
        status: _text(json['status']),
      );
}

class ParentPolicy {
  const ParentPolicy({this.visibility = 'summary', this.showRemarks = true});

  final String visibility;
  final bool showRemarks;

  Map<String, Object?> toJson() => <String, Object?>{
        'visibility': visibility,
        'showRemarks': showRemarks,
      };

  factory ParentPolicy.fromJson(Map<String, Object?> json) => ParentPolicy(
        visibility: _text(json['visibility']).isEmpty ? 'summary' : _text(json['visibility']),
        showRemarks: json['showRemarks'] != false,
      );
}

class QuranOverview {
  const QuranOverview({
    this.logs = const <QuranLog>[],
    this.assignments = const <QuranAssignment>[],
    this.workloads = const <QariLoad>[],
    this.revisions = const <RevisionItem>[],
    this.parentPolicy = const ParentPolicy(),
  });

  final List<QuranLog> logs;
  final List<QuranAssignment> assignments;
  final List<QariLoad> workloads;
  final List<RevisionItem> revisions;
  final ParentPolicy parentPolicy;

  bool get isEmpty => logs.isEmpty && assignments.isEmpty && revisions.isEmpty;

  factory QuranOverview.fromJson(Map<String, Object?> json) => QuranOverview(
        logs: [for (final item in _maps(json['logs'])) QuranLog.fromJson(item)],
        assignments: [for (final item in _maps(json['assignments'])) QuranAssignment.fromJson(item)],
        workloads: [for (final item in _maps(json['workloads'])) QariLoad.fromJson(item)],
        revisions: [for (final item in _maps(json['revisions'])) RevisionItem.fromJson(item)],
        parentPolicy: ParentPolicy.fromJson(_map(json['parentPolicy'])),
      );
}

class PortionProgress {
  const PortionProgress({
    required this.portion,
    this.para = 0,
    this.ruku = 0,
    this.lastKind = '',
    this.needsSabqi = false,
    this.needsManzil = false,
    this.arabicText = '',
    this.tajweedRemark = '',
  });

  final String portion;
  final int para;
  final int ruku;
  final String lastKind;
  final bool needsSabqi;
  final bool needsManzil;
  final String arabicText;
  final String tajweedRemark;

  factory PortionProgress.fromJson(Map<String, Object?> json) => PortionProgress(
        portion: _text(json['portion']),
        para: _int(json['para']),
        ruku: _int(json['ruku']),
        lastKind: _text(json['lastKind']),
        needsSabqi: json['needsSabqi'] == true,
        needsManzil: json['needsManzil'] == true,
        arabicText: _text(json['arabicText']),
        tajweedRemark: _text(json['tajweedRemark']),
      );
}

class StudentProgress {
  const StudentProgress({
    this.studentId = '',
    this.track = '',
    this.sabaqCount = 0,
    this.sabqiCount = 0,
    this.manzilCount = 0,
    this.revisionDebt = 0,
    this.revisionDue = 0,
    this.streakDays = 0,
    this.progressPercent = 0,
    this.weakPassages = const <String>[],
    this.latestRemark = '',
    this.portions = const <PortionProgress>[],
  });

  final String studentId;
  final String track;
  final int sabaqCount;
  final int sabqiCount;
  final int manzilCount;
  final int revisionDebt;
  final int revisionDue;
  final int streakDays;
  final int progressPercent;
  final List<String> weakPassages;
  final String latestRemark;
  final List<PortionProgress> portions;

  factory StudentProgress.fromJson(Map<String, Object?> json) => StudentProgress(
        studentId: _text(json['studentId']),
        track: _text(json['track']),
        sabaqCount: _int(json['sabaqCount']),
        sabqiCount: _int(json['sabqiCount']),
        manzilCount: _int(json['manzilCount']),
        revisionDebt: _int(json['revisionDebt']),
        revisionDue: _int(json['revisionDue']),
        streakDays: _int(json['streakDays']),
        progressPercent: _int(json['progressPercent']),
        weakPassages: [for (final item in (json['weakPassages'] as List? ?? const <Object?>[])) '$item'],
        latestRemark: _text(json['latestRemark']),
        portions: [for (final item in _maps(json['portions'])) PortionProgress.fromJson(item)],
      );
}

