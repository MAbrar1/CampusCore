/// Attendance register models for DAY-03 (D-01, D-02).
///
/// Attendance is an append-only event stream. The register row is derived by
/// the server; history is newest first and keeps every mark.
enum AttendanceStatus {
  present('present', 'Present'),
  absent('absent', 'Absent'),
  late('late', 'Late'),
  excused('excused', 'Excused'),
  leftEarly('left_early', 'Left early');

  const AttendanceStatus(this.wire, this.label);

  final String wire;
  final String label;

  static AttendanceStatus fromWire(String value) => switch (value) {
        'absent' => AttendanceStatus.absent,
        'late' => AttendanceStatus.late,
        'excused' => AttendanceStatus.excused,
        'left_early' => AttendanceStatus.leftEarly,
        _ => AttendanceStatus.present,
      };
}

class AttendanceEvent {
  const AttendanceEvent({
    required this.id,
    required this.studentId,
    required this.status,
    required this.actorUserId,
    required this.source,
    required this.eventAt,
    required this.operationId,
    required this.reason,
  });

  final String id;
  final String studentId;
  final AttendanceStatus status;
  final String actorUserId;
  final String source;
  final DateTime eventAt;
  final String operationId;
  final String reason;

  factory AttendanceEvent.fromJson(Map<String, Object?> raw) => AttendanceEvent(
        id: _text(raw['id']),
        studentId: _text(raw['studentId']),
        status: AttendanceStatus.fromWire(_text(raw['status'])),
        actorUserId: _text(raw['actorUserId']),
        source: _text(raw['source']),
        eventAt: _date(raw['eventAt']),
        operationId: _text(raw['operationId']),
        reason: _text(raw['reason']),
      );
}

class AttendanceRow {
  const AttendanceRow({
    required this.studentId,
    required this.status,
    required this.eventId,
    required this.actorUserId,
    required this.eventAt,
    required this.operationId,
    required this.history,
  });

  final String studentId;
  final AttendanceStatus status;
  final String eventId;
  final String actorUserId;
  final DateTime eventAt;
  final String operationId;
  final List<AttendanceEvent> history;

  factory AttendanceRow.fromJson(Map<String, Object?> raw) {
    final rawHistory = raw['history'];
    return AttendanceRow(
      studentId: _text(raw['studentId']),
      status: AttendanceStatus.fromWire(_text(raw['status'])),
      eventId: _text(raw['eventId']),
      actorUserId: _text(raw['actorUserId']),
      eventAt: _date(raw['eventAt']),
      operationId: _text(raw['operationId']),
      history: <AttendanceEvent>[
        if (rawHistory is List)
          for (final item in rawHistory)
            if (item is Map) AttendanceEvent.fromJson(Map<String, Object?>.from(item)),
      ],
    );
  }
}

class AttendanceRegister {
  const AttendanceRegister({required this.sessionId, required this.rows});

  final String sessionId;
  final List<AttendanceRow> rows;

  factory AttendanceRegister.fromJson(Map<String, Object?> raw) {
    final rawRows = raw['rows'];
    return AttendanceRegister(
      sessionId: _text(raw['sessionId']),
      rows: <AttendanceRow>[
        if (rawRows is List)
          for (final item in rawRows)
            if (item is Map) AttendanceRow.fromJson(Map<String, Object?>.from(item)),
      ],
    );
  }
}

class AttendanceRosterStudent {
  const AttendanceRosterStudent({
    required this.studentId,
    required this.admissionNumber,
    required this.legalName,
    required this.callName,
    required this.rollNumber,
  });

  final String studentId;
  final String admissionNumber;
  final String legalName;
  final String callName;
  final String rollNumber;

  String get displayName {
    if (callName.trim().isNotEmpty) return callName.trim();
    if (legalName.trim().isNotEmpty) return legalName.trim();
    return studentId;
  }

  factory AttendanceRosterStudent.fromJson(Map<String, Object?> raw) => AttendanceRosterStudent(
        studentId: _text(raw['studentId']),
        admissionNumber: _text(raw['admissionNumber']),
        legalName: _text(raw['legalName']),
        callName: _text(raw['callName']),
        rollNumber: _text(raw['rollNumber']),
      );
}

class AttendanceRoster {
  const AttendanceRoster({
    required this.classGroupId,
    required this.sessionDate,
    required this.items,
  });

  final String classGroupId;
  final String sessionDate;
  final List<AttendanceRosterStudent> items;

  factory AttendanceRoster.fromJson(Map<String, Object?> raw) {
    final rawItems = raw['items'];
    return AttendanceRoster(
      classGroupId: _text(raw['classGroupId']),
      sessionDate: _text(raw['sessionDate']),
      items: <AttendanceRosterStudent>[
        if (rawItems is List)
          for (final item in rawItems)
            if (item is Map)
              AttendanceRosterStudent.fromJson(Map<String, Object?>.from(item)),
      ],
    );
  }
}

class AttendanceMark {
  const AttendanceMark({
    required this.sessionId,
    required this.studentId,
    required this.status,
    required this.created,
    required this.alertSent,
  });

  final String sessionId;
  final String studentId;
  final AttendanceStatus status;
  final bool created;
  final bool alertSent;

  factory AttendanceMark.fromJson(Map<String, Object?> raw) {
    final event = raw['event'] is Map
        ? Map<String, Object?>.from(raw['event'] as Map)
        : const <String, Object?>{};
    final session = raw['session'] is Map
        ? Map<String, Object?>.from(raw['session'] as Map)
        : const <String, Object?>{};
    return AttendanceMark(
      sessionId: _text(session['id']),
      studentId: _text(event['studentId']),
      status: AttendanceStatus.fromWire(_text(event['status'])),
      created: raw['created'] == true,
      alertSent: raw['alertSent'] == true,
    );
  }
}

String _text(Object? value) => value == null ? '' : '$value';

DateTime _date(Object? value) {
  final text = _text(value).trim();
  if (text.isEmpty) return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  return DateTime.tryParse(text)?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}
