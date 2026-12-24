/// Teacher app models (DAY-05, I-01, I-02 and E-02).
///
/// A marks sheet is append-only after the first publish. Every later change
/// keeps the earlier revision and adds a new revision with a mandatory reason.
class TeacherPeriod {
  const TeacherPeriod({
    required this.id,
    required this.classGroupId,
    required this.classLabel,
    required this.subject,
    required this.startsAt,
    this.assessmentId,
    this.assessmentTitle,
  });

  final String id;
  final String classGroupId;
  final String classLabel;
  final String subject;
  final String startsAt;
  final String? assessmentId;
  final String? assessmentTitle;

  String get label => '$classLabel · $subject';
}

class TeacherTask {
  const TeacherTask({
    required this.id,
    required this.title,
    required this.detail,
    this.done = false,
  });

  final String id;
  final String title;
  final String detail;
  final bool done;
}

class TeacherDay {
  const TeacherDay({
    required this.teacherName,
    required this.dateLabel,
    required this.periods,
    required this.tasks,
  });

  final String teacherName;
  final String dateLabel;
  final List<TeacherPeriod> periods;
  final List<TeacherTask> tasks;

  TeacherPeriod? get nextPeriod {
    for (final period in periods) {
      if (period.startsAt.trim().isNotEmpty) return period;
    }
    return periods.isEmpty ? null : periods.first;
  }
}

class TeacherStudent {
  const TeacherStudent({
    required this.id,
    required this.name,
    required this.rollNumber,
  });

  final String id;
  final String name;
  final String rollNumber;
}

class MarkRevision {
  const MarkRevision({
    required this.revision,
    required this.marks,
    required this.publishedAt,
    required this.publishedBy,
    required this.reason,
  });

  final int revision;
  final Map<String, int?> marks;
  final DateTime publishedAt;
  final String publishedBy;
  final String reason;
}

class MarksException implements Exception {
  const MarksException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// One class assessment sheet. Draft marks edit only the next revision; old
/// published revisions are never changed.
class MarksSheet {
  MarksSheet({
    required this.classGroupId,
    required this.assessmentId,
    required this.classLabel,
    required this.subject,
    required this.title,
    required this.maxMarks,
    required this.students,
    List<MarkRevision> revisions = const <MarkRevision>[],
  }) : _revisions = List<MarkRevision>.from(revisions) {
    final base = _revisions.isEmpty ? <String, int?>{} : _revisions.last.marks;
    _draft = <String, int?>{...base};
  }

  final String classGroupId;
  final String assessmentId;
  final String classLabel;
  final String subject;
  final String title;
  final int maxMarks;
  final List<TeacherStudent> students;
  final List<MarkRevision> _revisions;
  late final Map<String, int?> _draft;

  List<MarkRevision> get revisions => List<MarkRevision>.unmodifiable(_revisions);

  bool get isPublished => _revisions.isNotEmpty;

  Map<String, int?> get currentMarks => Map<String, int?>.unmodifiable(_draft);

  Map<String, int?> get publishedMarks =>
      isPublished ? Map<String, int?>.unmodifiable(_revisions.last.marks) : const <String, int?>{};

  bool get hasChanges {
    if (!isPublished) return _draft.values.any((value) => value != null);
    final published = _revisions.last.marks;
    for (final student in students) {
      if (_draft[student.id] != published[student.id]) return true;
    }
    return false;
  }

  int? markFor(String studentId) => _draft[studentId];

  void updateMark(String studentId, int? value) {
    final known = students.any((student) => student.id == studentId);
    if (!known) throw const MarksException('unknown_student', 'This student is not in the class.');
    if (value != null && (value < 0 || value > maxMarks)) {
      throw MarksException('invalid_mark', 'Enter a mark from 0 to $maxMarks.');
    }
    _draft[studentId] = value;
  }

  /// Publishes a new revision. The first publish has no reason; every change
  /// after publish needs a reason and appends revision N+1.
  MarkRevision publish({
    required String actor,
    String? reason,
    DateTime? at,
  }) {
    final trimmedReason = (reason ?? '').trim();
    if (isPublished) {
      if (!hasChanges) {
        throw const MarksException('no_changes', 'Change a mark before saving a new revision.');
      }
      if (trimmedReason.isEmpty) {
        throw const MarksException('reason_required', 'Write a reason for the change after publish.');
      }
    } else if (!hasChanges) {
      throw const MarksException('no_marks', 'Enter at least one mark before publishing.');
    }
    final next = _revisions.isEmpty ? 1 : _revisions.last.revision + 1;
    final revision = MarkRevision(
      revision: next,
      marks: Map<String, int?>.unmodifiable(Map<String, int?>.from(_draft)),
      publishedAt: (at ?? DateTime.now()).toUtc(),
      publishedBy: actor.trim().isEmpty ? 'Teacher' : actor.trim(),
      reason: trimmedReason,
    );
    _revisions.add(revision);
    return revision;
  }
}

/// One marks revision waiting to reach the server. It is saved before the
/// network call, so a restart or lost connection does not lose the entry.
class PendingMarkSync {
  const PendingMarkSync({
    required this.operationId,
    required this.classGroupId,
    required this.assessmentId,
    required this.revision,
    required this.marks,
    required this.reason,
    required this.publishedAt,
    required this.publishedBy,
  });

  factory PendingMarkSync.fromJson(Map<String, Object?> json) => PendingMarkSync(
        operationId: '${json['operationId'] ?? ''}',
        classGroupId: '${json['classGroupId'] ?? ''}',
        assessmentId: '${json['assessmentId'] ?? ''}',
        revision: int.tryParse('${json['revision'] ?? ''}') ?? 0,
        marks: json['marks'] is Map
            ? Map<String, Object?>.from(json['marks'] as Map).map(
                (key, value) => MapEntry(key, value is num ? value.toInt() : null),
              )
            : const <String, int?>{},
        reason: '${json['reason'] ?? ''}',
        publishedAt: DateTime.tryParse('${json['publishedAt'] ?? ''}')?.toUtc() ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        publishedBy: '${json['publishedBy'] ?? ''}',
      );

  final String operationId;
  final String classGroupId;
  final String assessmentId;
  final int revision;
  final Map<String, int?> marks;
  final String reason;
  final DateTime publishedAt;
  final String publishedBy;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'classGroupId': classGroupId,
        'assessmentId': assessmentId,
        'revision': revision,
        'marks': <String, Object?>{
          for (final entry in marks.entries) entry.key: entry.value,
        },
        'reason': reason,
        'publishedAt': publishedAt.toUtc().toIso8601String(),
        'publishedBy': publishedBy,
      };
}
