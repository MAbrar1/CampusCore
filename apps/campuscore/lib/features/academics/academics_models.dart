import 'dart:math';

/// Models for FAM-03 (E-01 diary, E-03 grading presets, E-04 report cards).
class GradeBand {
  const GradeBand({
    required this.grade,
    required this.minPercentX100,
    required this.gpaX100,
  });

  final String grade;
  final int minPercentX100;
  final int gpaX100;

  factory GradeBand.fromJson(Map<String, Object?> json) => GradeBand(
        grade: _text(json['grade']),
        minPercentX100: _int(json['minPercentX100']),
        gpaX100: _int(json['gpaX100']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'grade': grade,
        'minPercentX100': minPercentX100,
        'gpaX100': gpaX100,
      };
}

class GradingPreset {
  const GradingPreset({
    required this.code,
    required this.label,
    required this.scale,
    required this.bands,
  });

  final String code;
  final String label;
  final String scale;
  final List<GradeBand> bands;

  factory GradingPreset.fromJson(Map<String, Object?> json) => GradingPreset(
        code: _text(json['code']),
        label: _text(json['label']),
        scale: _text(json['scale']),
        bands: _bands(json['bands']),
      );
}

class GradingConfig {
  const GradingConfig({
    required this.preset,
    required this.scale,
    required this.bands,
    this.updatedBy,
    this.updatedAt,
  });

  final String preset;
  final String scale;
  final List<GradeBand> bands;
  final String? updatedBy;
  final DateTime? updatedAt;

  factory GradingConfig.fromJson(Map<String, Object?> json) => GradingConfig(
        preset: _text(json['preset']),
        scale: _text(json['scale']),
        bands: _bands(json['bands']),
        updatedBy: _optionalText(json['updatedBy']),
        updatedAt: _date(json['updatedAt']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'preset': preset,
        'scale': scale,
        'bands': [for (final band in bands) band.toJson()],
      };

  GradingConfig copyWith({
    String? preset,
    String? scale,
    List<GradeBand>? bands,
  }) =>
      GradingConfig(
        preset: preset ?? this.preset,
        scale: scale ?? this.scale,
        bands: bands ?? this.bands,
        updatedBy: updatedBy,
        updatedAt: updatedAt,
      );
}

class GradingView {
  const GradingView({required this.config, required this.presets});

  final GradingConfig config;
  final List<GradingPreset> presets;

  factory GradingView.fromJson(Map<String, Object?> json) => GradingView(
        config: GradingConfig.fromJson(_map(json['config'])),
        presets: [
          for (final item in _list(json['presets']))
            if (item is Map) GradingPreset.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class GradePreview {
  const GradePreview({
    required this.percentageX100,
    required this.grade,
    required this.gpaX100,
    required this.preset,
    required this.scale,
  });

  final int percentageX100;
  final String grade;
  final int gpaX100;
  final String preset;
  final String scale;

  factory GradePreview.fromJson(Map<String, Object?> json) => GradePreview(
        percentageX100: _int(json['percentageX100']),
        grade: _text(json['grade']),
        gpaX100: _int(json['gpaX100']),
        preset: _text(json['preset']),
        scale: _text(json['scale']),
      );
}

class DiaryRead {
  const DiaryRead({required this.studentId, required this.readAt, this.readBy = ''});

  final String studentId;
  final DateTime? readAt;
  final String readBy;

  factory DiaryRead.fromJson(Map<String, Object?> json) => DiaryRead(
        studentId: _text(json['studentId']),
        readAt: _date(json['readAt']),
        readBy: _text(json['readBy']),
      );
}

class DiaryEntry {
  const DiaryEntry({
    required this.id,
    required this.classLabel,
    required this.subject,
    required this.title,
    required this.body,
    required this.dueDate,
    required this.attachments,
    required this.voiceNoteRef,
    required this.postedBy,
    required this.postedAt,
    required this.operationId,
    this.reads = const <DiaryRead>[],
    this.pending = false,
  });

  final String id;
  final String classLabel;
  final String subject;
  final String title;
  final String body;
  final String dueDate;
  final List<String> attachments;
  final String voiceNoteRef;
  final String postedBy;
  final DateTime? postedAt;
  final String operationId;
  final List<DiaryRead> reads;
  final bool pending;

  factory DiaryEntry.fromJson(Map<String, Object?> json) => DiaryEntry(
        id: _text(json['id']),
        classLabel: _text(json['classLabel']),
        subject: _text(json['subject']),
        title: _text(json['title']),
        body: _text(json['body']),
        dueDate: _text(json['dueDate']),
        attachments: _strings(json['attachments']),
        voiceNoteRef: _text(json['voiceNoteRef']),
        postedBy: _text(json['postedBy']),
        postedAt: _date(json['postedAt']),
        operationId: _text(json['operationId']),
        reads: [
          for (final item in _list(json['reads']))
            if (item is Map) DiaryRead.fromJson(Map<String, Object?>.from(item)),
        ],
      );

  factory DiaryEntry.pendingFromDraft(DiaryEntryDraft draft) => DiaryEntry(
        id: 'pending-${draft.operationId}',
        classLabel: draft.classLabel,
        subject: draft.subject,
        title: draft.title,
        body: draft.body,
        dueDate: draft.dueDate,
        attachments: draft.attachments,
        voiceNoteRef: draft.voiceNoteRef,
        postedBy: '',
        postedAt: null,
        operationId: draft.operationId,
        pending: true,
      );
}

class HomeworkLoadWarning {
  const HomeworkLoadWarning({
    required this.classLabel,
    required this.dueDate,
    required this.count,
    required this.limit,
    required this.message,
  });

  final String classLabel;
  final String dueDate;
  final int count;
  final int limit;
  final String message;

  factory HomeworkLoadWarning.fromJson(Map<String, Object?> json) => HomeworkLoadWarning(
        classLabel: _text(json['classLabel']),
        dueDate: _text(json['dueDate']),
        count: _int(json['count']),
        limit: _int(json['limit']),
        message: _text(json['message']),
      );
}

class DiaryPage {
  const DiaryPage({required this.items, required this.loadWarnings});

  final List<DiaryEntry> items;
  final List<HomeworkLoadWarning> loadWarnings;

  factory DiaryPage.fromJson(Map<String, Object?> json) => DiaryPage(
        items: [
          for (final item in _list(json['items']))
            if (item is Map) DiaryEntry.fromJson(Map<String, Object?>.from(item)),
        ],
        loadWarnings: [
          for (final item in _list(json['loadWarnings']))
            if (item is Map)
              HomeworkLoadWarning.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class DiaryReminder {
  const DiaryReminder({
    required this.id,
    required this.classLabel,
    required this.subject,
    required this.title,
    required this.dueDate,
    required this.daysUntilDue,
    required this.overdue,
    required this.readCount,
  });

  final String id;
  final String classLabel;
  final String subject;
  final String title;
  final String dueDate;
  final int daysUntilDue;
  final bool overdue;
  final int readCount;

  factory DiaryReminder.fromJson(Map<String, Object?> json) => DiaryReminder(
        id: _text(json['id']),
        classLabel: _text(json['classLabel']),
        subject: _text(json['subject']),
        title: _text(json['title']),
        dueDate: _text(json['dueDate']),
        daysUntilDue: _int(json['daysUntilDue']),
        overdue: json['overdue'] == true,
        readCount: _int(json['readCount']),
      );
}

class DiaryEntryDraft {
  const DiaryEntryDraft({
    required this.operationId,
    required this.classLabel,
    required this.subject,
    required this.title,
    required this.body,
    required this.dueDate,
    required this.attachments,
    required this.voiceNoteRef,
  });

  final String operationId;
  final String classLabel;
  final String subject;
  final String title;
  final String body;
  final String dueDate;
  final List<String> attachments;
  final String voiceNoteRef;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'classLabel': classLabel,
        'subject': subject,
        'title': title,
        'body': body,
        'dueDate': dueDate,
        'attachments': attachments,
        'voiceNoteRef': voiceNoteRef,
      };

  factory DiaryEntryDraft.fromJson(Map<String, Object?> json) => DiaryEntryDraft(
        operationId: _text(json['operationId']),
        classLabel: _text(json['classLabel']),
        subject: _text(json['subject']),
        title: _text(json['title']),
        body: _text(json['body']),
        dueDate: _text(json['dueDate']),
        attachments: _strings(json['attachments']),
        voiceNoteRef: _text(json['voiceNoteRef']),
      );
}

class SubjectComponentInput {
  const SubjectComponentInput({
    required this.name,
    required this.weightPercent,
    required this.maxMarksX100,
    required this.marksX100,
    this.status = 'present',
    this.reason = '',
  });

  final String name;
  final int weightPercent;
  final int maxMarksX100;
  final int marksX100;
  final String status;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'weightPercent': weightPercent,
        'maxMarksX100': maxMarksX100,
        'marksX100': marksX100,
        'status': status,
        'reason': reason,
      };

  factory SubjectComponentInput.fromJson(Map<String, Object?> json) =>
      SubjectComponentInput(
        name: _text(json['name']),
        weightPercent: _int(json['weightPercent']),
        maxMarksX100: _int(json['maxMarksX100']),
        marksX100: _int(json['marksX100']),
        status: _text(json['status']).isEmpty ? 'present' : _text(json['status']),
        reason: _text(json['reason']),
      );
}

class SubjectInput {
  const SubjectInput({
    required this.name,
    this.maxMarksX100 = 0,
    this.marksX100 = 0,
    this.status = 'present',
    this.reason = '',
    this.components = const <SubjectComponentInput>[],
  });

  final String name;
  final int maxMarksX100;
  final int marksX100;
  final String status;
  final String reason;
  final List<SubjectComponentInput> components;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'maxMarksX100': maxMarksX100,
        'marksX100': marksX100,
        'status': status,
        'reason': reason,
        'components': [for (final component in components) component.toJson()],
      };

  factory SubjectInput.fromJson(Map<String, Object?> json) => SubjectInput(
        name: _text(json['name']),
        maxMarksX100: _int(json['maxMarksX100']),
        marksX100: _int(json['marksX100']),
        status: _text(json['status']).isEmpty ? 'present' : _text(json['status']),
        reason: _text(json['reason']),
        components: [
          for (final item in _list(json['components']))
            if (item is Map)
              SubjectComponentInput.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class StudentReportInput {
  const StudentReportInput({
    required this.studentId,
    required this.studentName,
    required this.subjects,
    this.rollNumber = '',
    this.attendancePresent = 0,
    this.attendanceTotal = 0,
    this.remarks = '',
  });

  final String studentId;
  final String studentName;
  final String rollNumber;
  final int attendancePresent;
  final int attendanceTotal;
  final String remarks;
  final List<SubjectInput> subjects;

  Map<String, Object?> toJson() => <String, Object?>{
        'studentId': studentId,
        'studentName': studentName,
        'rollNumber': rollNumber,
        'attendancePresent': attendancePresent,
        'attendanceTotal': attendanceTotal,
        'remarks': remarks,
        'subjects': [for (final subject in subjects) subject.toJson()],
      };

  factory StudentReportInput.fromJson(Map<String, Object?> json) =>
      StudentReportInput(
        studentId: _text(json['studentId']),
        studentName: _text(json['studentName']),
        rollNumber: _text(json['rollNumber']),
        attendancePresent: _int(json['attendancePresent']),
        attendanceTotal: _int(json['attendanceTotal']),
        remarks: _text(json['remarks']),
        subjects: [
          for (final item in _list(json['subjects']))
            if (item is Map) SubjectInput.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class ReportCardBatchInput {
  const ReportCardBatchInput({
    required this.term,
    required this.classLabel,
    required this.operationId,
    required this.students,
    this.template = 'en',
  });

  final String term;
  final String classLabel;
  final String operationId;
  final String template;
  final List<StudentReportInput> students;

  Map<String, Object?> toJson() => <String, Object?>{
        'term': term,
        'classLabel': classLabel,
        'template': template,
        'operationId': operationId,
        'students': [for (final student in students) student.toJson()],
      };

  factory ReportCardBatchInput.fromJson(Map<String, Object?> json) =>
      ReportCardBatchInput(
        term: _text(json['term']),
        classLabel: _text(json['classLabel']),
        operationId: _text(json['operationId']),
        template: _text(json['template']).isEmpty ? 'en' : _text(json['template']),
        students: [
          for (final item in _list(json['students']))
            if (item is Map)
              StudentReportInput.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class ComponentResult {
  const ComponentResult({
    required this.name,
    required this.weightPercent,
    required this.marksX100,
    required this.maxMarksX100,
    required this.percentageX100,
    required this.status,
    required this.reason,
  });

  final String name;
  final int weightPercent;
  final int marksX100;
  final int maxMarksX100;
  final int percentageX100;
  final String status;
  final String reason;

  factory ComponentResult.fromJson(Map<String, Object?> json) => ComponentResult(
        name: _text(json['name']),
        weightPercent: _int(json['weightPercent']),
        marksX100: _int(json['marksX100']),
        maxMarksX100: _int(json['maxMarksX100']),
        percentageX100: _int(json['percentageX100']),
        status: _text(json['status']).isEmpty ? 'present' : _text(json['status']),
        reason: _text(json['reason']),
      );
}

class SubjectResult {
  const SubjectResult({
    required this.name,
    required this.marksX100,
    required this.maxMarksX100,
    required this.percentageX100,
    required this.grade,
    required this.gpaX100,
    required this.status,
    required this.reason,
    required this.components,
  });

  final String name;
  final int marksX100;
  final int maxMarksX100;
  final int percentageX100;
  final String grade;
  final int gpaX100;
  final String status;
  final String reason;
  final List<ComponentResult> components;

  factory SubjectResult.fromJson(Map<String, Object?> json) => SubjectResult(
        name: _text(json['name']),
        marksX100: _int(json['marksX100']),
        maxMarksX100: _int(json['maxMarksX100']),
        percentageX100: _int(json['percentageX100']),
        grade: _text(json['grade']),
        gpaX100: _int(json['gpaX100']),
        status: _text(json['status']).isEmpty ? 'present' : _text(json['status']),
        reason: _text(json['reason']),
        components: [
          for (final item in _list(json['components']))
            if (item is Map) ComponentResult.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class ReportCard {
  const ReportCard({
    required this.id,
    required this.operationId,
    required this.term,
    required this.classLabel,
    required this.template,
    required this.studentId,
    required this.studentName,
    required this.rollNumber,
    required this.subjects,
    required this.totalMarksX100,
    required this.maxMarksX100,
    required this.percentageX100,
    required this.grade,
    required this.gpaX100,
    required this.rank,
    required this.attendancePresent,
    required this.attendanceTotal,
    required this.remarks,
    required this.verificationToken,
    required this.qrPayload,
    required this.issuedAt,
    required this.issuedBy,
    this.status = 'published',
    this.version = 1,
    this.reason = '',
    this.revisionOf = '',
    this.submittedBy = '',
    this.moderatedBy = '',
    this.approvedBy = '',
    this.publishedBy = '',
    this.verificationExpiresAt,
  });

  final String id;
  final String operationId;
  final String term;
  final String classLabel;
  final String template;
  final String studentId;
  final String studentName;
  final String rollNumber;
  final List<SubjectResult> subjects;
  final int totalMarksX100;
  final int maxMarksX100;
  final int percentageX100;
  final String grade;
  final int gpaX100;
  final int rank;
  final int attendancePresent;
  final int attendanceTotal;
  final String remarks;
  final String verificationToken;
  final String qrPayload;
  final DateTime? issuedAt;
  final String issuedBy;
  final String status;
  final int version;
  final String reason;
  final String revisionOf;
  final String submittedBy;
  final String moderatedBy;
  final String approvedBy;
  final String publishedBy;
  final DateTime? verificationExpiresAt;

  StudentReportInput toRevisionInput({int? attendancePresent, int? attendanceTotal, String? remarks}) =>
      StudentReportInput(
        studentId: studentId,
        studentName: studentName,
        rollNumber: rollNumber,
        attendancePresent: attendancePresent ?? this.attendancePresent,
        attendanceTotal: attendanceTotal ?? this.attendanceTotal,
        remarks: remarks ?? this.remarks,
        subjects: [
          for (final subject in subjects)
            SubjectInput(
              name: subject.name,
              maxMarksX100: subject.maxMarksX100,
              marksX100: subject.marksX100,
              status: subject.status,
              reason: subject.reason,
              components: [
                for (final component in subject.components)
                  SubjectComponentInput(
                    name: component.name,
                    weightPercent: component.weightPercent,
                    maxMarksX100: component.maxMarksX100,
                    marksX100: component.marksX100,
                    status: component.status,
                    reason: component.reason,
                  ),
              ],
            ),
        ],
      );

  ReportCard copyWith({
    String? status,
    String? verificationToken,
    String? qrPayload,
    DateTime? verificationExpiresAt,
  }) =>
      ReportCard(
        id: id, operationId: operationId, term: term, classLabel: classLabel,
        template: template, studentId: studentId, studentName: studentName,
        rollNumber: rollNumber, subjects: subjects, totalMarksX100: totalMarksX100,
        maxMarksX100: maxMarksX100, percentageX100: percentageX100, grade: grade,
        gpaX100: gpaX100, rank: rank, attendancePresent: attendancePresent,
        attendanceTotal: attendanceTotal, remarks: remarks,
        verificationToken: verificationToken ?? this.verificationToken,
        qrPayload: qrPayload ?? this.qrPayload, issuedAt: issuedAt, issuedBy: issuedBy,
        status: status ?? this.status, version: version, reason: reason,
        revisionOf: revisionOf, submittedBy: submittedBy, moderatedBy: moderatedBy,
        approvedBy: approvedBy, publishedBy: publishedBy,
        verificationExpiresAt: verificationExpiresAt ?? this.verificationExpiresAt,
      );

  factory ReportCard.fromJson(Map<String, Object?> json) => ReportCard(
        id: _text(json['id']),
        operationId: _text(json['operationId']),
        term: _text(json['term']),
        classLabel: _text(json['classLabel']),
        template: _text(json['template']).isEmpty ? 'en' : _text(json['template']),
        studentId: _text(json['studentId']),
        studentName: _text(json['studentName']),
        rollNumber: _text(json['rollNumber']),
        subjects: [
          for (final item in _list(json['subjects']))
            if (item is Map) SubjectResult.fromJson(Map<String, Object?>.from(item)),
        ],
        totalMarksX100: _int(json['totalMarksX100']),
        maxMarksX100: _int(json['maxMarksX100']),
        percentageX100: _int(json['percentageX100']),
        grade: _text(json['grade']),
        gpaX100: _int(json['gpaX100']),
        rank: _int(json['rank']),
        attendancePresent: _int(json['attendancePresent']),
        attendanceTotal: _int(json['attendanceTotal']),
        remarks: _text(json['remarks']),
        verificationToken: _text(json['verificationToken']),
        qrPayload: _text(json['qrPayload']),
        issuedAt: _date(json['issuedAt']),
        issuedBy: _text(json['issuedBy']),
        status: _text(json['status']).isEmpty ? 'published' : _text(json['status']),
        version: _int(json['version']) == 0 ? 1 : _int(json['version']),
        reason: _text(json['reason']),
        revisionOf: _text(json['revisionOf']),
        submittedBy: _text(json['submittedBy']),
        moderatedBy: _text(json['moderatedBy']),
        approvedBy: _text(json['approvedBy']),
        publishedBy: _text(json['publishedBy']),
        verificationExpiresAt: _date(json['verificationExpiresAt']),
      );
}

class ParentDiaryChild {
  const ParentDiaryChild({
    required this.id,
    required this.displayName,
    required this.classLabel,
    required this.sectionLabel,
  });

  final String id;
  final String displayName;
  final String classLabel;
  final String sectionLabel;

  factory ParentDiaryChild.fromJson(Map<String, Object?> json) => ParentDiaryChild(
        id: _text(json['id']),
        displayName: _text(json['displayName']),
        classLabel: _text(json['classLabel']),
        sectionLabel: _text(json['sectionLabel']),
      );
}

class ParentDiaryEntry {
  const ParentDiaryEntry({
    required this.id,
    required this.classLabel,
    required this.subject,
    required this.title,
    required this.body,
    required this.dueDate,
    required this.attachments,
    required this.voiceNoteRef,
    required this.postedBy,
    required this.postedAt,
    required this.operationId,
    this.read = false,
    this.readAt,
  });

  final String id;
  final String classLabel;
  final String subject;
  final String title;
  final String body;
  final String dueDate;
  final List<String> attachments;
  final String voiceNoteRef;
  final String postedBy;
  final DateTime? postedAt;
  final String operationId;
  final bool read;
  final DateTime? readAt;

  ParentDiaryEntry copyWith({bool? read, DateTime? readAt}) => ParentDiaryEntry(
        id: id,
        classLabel: classLabel,
        subject: subject,
        title: title,
        body: body,
        dueDate: dueDate,
        attachments: attachments,
        voiceNoteRef: voiceNoteRef,
        postedBy: postedBy,
        postedAt: postedAt,
        operationId: operationId,
        read: read ?? this.read,
        readAt: readAt ?? this.readAt,
      );

  factory ParentDiaryEntry.fromJson(Map<String, Object?> json) => ParentDiaryEntry(
        id: _text(json['id']),
        classLabel: _text(json['classLabel']),
        subject: _text(json['subject']),
        title: _text(json['title']),
        body: _text(json['body']),
        dueDate: _text(json['dueDate']),
        attachments: _strings(json['attachments']),
        voiceNoteRef: _text(json['voiceNoteRef']),
        postedBy: _text(json['postedBy']),
        postedAt: _date(json['postedAt']),
        operationId: _text(json['operationId']),
        read: json['read'] == true,
        readAt: _date(json['readAt']),
      );
}

class ParentDiaryPage {
  const ParentDiaryPage({required this.child, required this.items, required this.loadWarnings});

  final ParentDiaryChild? child;
  final List<ParentDiaryEntry> items;
  final List<HomeworkLoadWarning> loadWarnings;

  factory ParentDiaryPage.fromJson(Map<String, Object?> json) => ParentDiaryPage(
        child: json['child'] is Map
            ? ParentDiaryChild.fromJson(Map<String, Object?>.from(json['child'] as Map))
            : null,
        items: [
          for (final item in _list(json['items']))
            if (item is Map) ParentDiaryEntry.fromJson(Map<String, Object?>.from(item)),
        ],
        loadWarnings: [
          for (final item in _list(json['loadWarnings']))
            if (item is Map) HomeworkLoadWarning.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class Verification {
  const Verification({
    required this.valid,
    required this.reportCardId,
    required this.studentName,
    required this.classLabel,
    required this.term,
    required this.grade,
    required this.percentageX100,
    required this.issuedAt,
    this.expiresAt,
  });

  final bool valid;
  final String reportCardId;
  final String studentName;
  final String classLabel;
  final String term;
  final String grade;
  final int percentageX100;
  final DateTime? issuedAt;
  final DateTime? expiresAt;

  factory Verification.fromJson(Map<String, Object?> json) => Verification(
        valid: json['valid'] == true,
        reportCardId: _text(json['reportCardId']),
        studentName: _text(json['studentName']),
        classLabel: _text(json['classLabel']),
        term: _text(json['term']),
        grade: _text(json['grade']),
        percentageX100: _int(json['percentageX100']),
        issuedAt: _date(json['issuedAt']),
        expiresAt: _date(json['expiresAt']),
      );
}

/// New operation id for one offline authoring attempt. Retries reuse it.
String newAcademicsOperationId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Percentage x100 with half-up rounding, identical to the server rule.
int academicsPercentageX100(int marksX100, int maxMarksX100) {
  if (maxMarksX100 <= 0) return 0;
  final numerator = marksX100 * 10000;
  return (2 * numerator + maxMarksX100) ~/ (2 * maxMarksX100);
}

GradeBand gradeForBands(List<GradeBand> bands, int percentageX100) {
  final sorted = List<GradeBand>.from(bands)
    ..sort((a, b) => b.minPercentX100.compareTo(a.minPercentX100));
  for (final band in sorted) {
    if (percentageX100 >= band.minPercentX100) return band;
  }
  if (sorted.isNotEmpty) return sorted.last;
  return const GradeBand(grade: 'F', minPercentX100: 0, gpaX100: 0);
}

/// Formats marks stored x100 as a two-decimal number.
String formatX100(int value) => (value / 100).toStringAsFixed(2);

String _text(Object? value) => value == null ? '' : '$value';

String? _optionalText(Object? value) {
  final text = _text(value);
  return text.isEmpty ? null : text;
}

int _int(Object? value) => value is num ? value.toInt() : 0;

DateTime? _date(Object? value) {
  final text = _text(value).trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toUtc();
}

Map<String, Object?> _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : const <String, Object?>{};

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];

List<String> _strings(Object? value) =>
    [for (final item in _list(value)) if (item != null) '$item'];

List<GradeBand> _bands(Object? value) => [
      for (final item in _list(value))
        if (item is Map) GradeBand.fromJson(Map<String, Object?>.from(item)),
    ];
