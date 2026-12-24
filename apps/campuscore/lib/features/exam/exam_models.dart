import 'dart:math' as math;

/// Models, local rules and T1 offline queue types for FAM-05 exam operations:
/// E-10 seating/invigilation, E-11 grace/moderation, E-14 accommodations,
/// E-15 moderation/recheck/double-blind marking, E-31 session lockdown,
/// X-05 paper vault and X-06 chain of custody.

String _text(Object? value) => value == null ? '' : '$value';
int _int(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;
bool _bool(Object? value) => value == true || value == 'true';
DateTime? _date(Object? value) {
  final raw = _text(value).trim();
  if (raw.isEmpty) return null;
  return DateTime.tryParse(raw)?.toUtc();
}

Map<String, Object?> _map(Object? value) =>
    value is Map ? Map<String, Object?>.from(value) : const <String, Object?>{};

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];

List<Map<String, Object?>> _maps(Object? value) => [
      for (final item in _list(value))
        if (item is Map) Map<String, Object?>.from(item),
    ];

class ExamPaper {
  const ExamPaper({
    required this.id,
    required this.title,
    required this.classLabel,
    required this.subject,
    required this.examDate,
    required this.startTime,
    required this.endTime,
    required this.maxMarks,
    required this.status,
    required this.version,
    required this.hasContent,
    this.unlockFrom = '',
    this.unlockUntil = '',
    this.approvedBy = '',
    this.updatedBy = '',
    this.updatedAt,
  });

  final String id;
  final String title;
  final String classLabel;
  final String subject;
  final String examDate;
  final String startTime;
  final String endTime;
  final int maxMarks;
  final String unlockFrom;
  final String unlockUntil;
  final String status;
  final int version;
  final bool hasContent;
  final String approvedBy;
  final String updatedBy;
  final DateTime? updatedAt;

  factory ExamPaper.fromJson(Map<String, Object?> json) => ExamPaper(
        id: _text(json['id']),
        title: _text(json['title']),
        classLabel: _text(json['classLabel']),
        subject: _text(json['subject']),
        examDate: _text(json['examDate']),
        startTime: _text(json['startTime']),
        endTime: _text(json['endTime']),
        maxMarks: _int(json['maxMarks']),
        unlockFrom: _text(json['unlockFrom']),
        unlockUntil: _text(json['unlockUntil']),
        status: _text(json['status']).isEmpty ? 'draft' : _text(json['status']),
        version: _int(json['version']),
        hasContent: _bool(json['hasContent']),
        approvedBy: _text(json['approvedBy']),
        updatedBy: _text(json['updatedBy']),
        updatedAt: _date(json['updatedAt']),
      );
}

class SeatAccommodations {
  const SeatAccommodations({
    this.extraTimeMinutes = 0,
    this.scribe = false,
    this.reader = false,
    this.roomNeeds = '',
  });

  final int extraTimeMinutes;
  final bool scribe;
  final bool reader;
  final String roomNeeds;

  factory SeatAccommodations.fromJson(Map<String, Object?> json) => SeatAccommodations(
        extraTimeMinutes: _int(json['extraTimeMinutes']),
        scribe: _bool(json['scribe']),
        reader: _bool(json['reader']),
        roomNeeds: _text(json['roomNeeds']),
      );
}

class ExamSeat {
  const ExamSeat({
    required this.room,
    required this.seatNumber,
    required this.studentId,
    this.displayName = '',
    required this.classLabel,
    this.sectionLabel = '',
    required this.accommodations,
  });

  final String room;
  final int seatNumber;
  final String studentId;
  final String displayName;
  final String classLabel;
  final String sectionLabel;
  final SeatAccommodations accommodations;

  factory ExamSeat.fromJson(Map<String, Object?> json) => ExamSeat(
        room: _text(json['room']),
        seatNumber: _int(json['seatNumber']),
        studentId: _text(json['studentId']),
        displayName: _text(json['displayName']),
        classLabel: _text(json['classLabel']),
        sectionLabel: _text(json['sectionLabel']),
        accommodations: SeatAccommodations.fromJson(_map(json['accommodations'])),
      );
}

class ExamDuty {
  const ExamDuty({this.paperId = '', required this.room, required this.invigilatorId});

  final String paperId;
  final String room;
  final String invigilatorId;

  factory ExamDuty.fromJson(Map<String, Object?> json) => ExamDuty(
        paperId: _text(json['paperId']),
        room: _text(json['room']),
        invigilatorId: _text(json['invigilatorId']),
      );
}

class InvigilatorLoad {
  const InvigilatorLoad({required this.invigilatorId, required this.duties});

  final String invigilatorId;
  final int duties;

  factory InvigilatorLoad.fromJson(Map<String, Object?> json) =>
      InvigilatorLoad(invigilatorId: _text(json['invigilatorId']), duties: _int(json['duties']));
}

class SeatingPlan {
  const SeatingPlan({
    required this.id,
    required this.paperId,
    this.rooms = const <String>[],
    this.seatsPerRoom = 0,
    this.seats = const <ExamSeat>[],
    this.roster = const <ExamDuty>[],
    this.loads = const <InvigilatorLoad>[],
    this.generatedBy = '',
    this.generatedAt,
  });

  final String id;
  final String paperId;
  final List<String> rooms;
  final int seatsPerRoom;
  final List<ExamSeat> seats;
  final List<ExamDuty> roster;
  final List<InvigilatorLoad> loads;
  final String generatedBy;
  final DateTime? generatedAt;

  factory SeatingPlan.fromJson(Map<String, Object?> json) => SeatingPlan(
        id: _text(json['id']),
        paperId: _text(json['paperId']),
        rooms: [for (final item in _list(json['rooms'])) '$item'],
        seatsPerRoom: _int(json['seatsPerRoom']),
        seats: [for (final item in _maps(json['seats'])) ExamSeat.fromJson(item)],
        roster: [for (final item in _maps(json['roster'])) ExamDuty.fromJson(item)],
        loads: [for (final item in _maps(json['loads'])) InvigilatorLoad.fromJson(item)],
        generatedBy: _text(json['generatedBy']),
        generatedAt: _date(json['generatedAt']),
      );
}

class ExamAccommodation {
  const ExamAccommodation({
    required this.id,
    required this.studentId,
    this.extraTimeMinutes = 0,
    this.scribe = false,
    this.reader = false,
    this.roomNeeds = '',
    this.reason = '',
    this.version = 1,
    this.updatedBy = '',
    this.updatedAt,
  });

  final String id;
  final String studentId;
  final int extraTimeMinutes;
  final bool scribe;
  final bool reader;
  final String roomNeeds;
  final String reason;
  final int version;
  final String updatedBy;
  final DateTime? updatedAt;

  factory ExamAccommodation.fromJson(Map<String, Object?> json) => ExamAccommodation(
        id: _text(json['id']),
        studentId: _text(json['studentId']),
        extraTimeMinutes: _int(json['extraTimeMinutes']),
        scribe: _bool(json['scribe']),
        reader: _bool(json['reader']),
        roomNeeds: _text(json['roomNeeds']),
        reason: _text(json['reason']),
        version: _int(json['version']),
        updatedBy: _text(json['updatedBy']),
        updatedAt: _date(json['updatedAt']),
      );
}

class AttendanceMark {
  const AttendanceMark({required this.studentId, required this.status});

  final String studentId;
  final String status;

  Map<String, Object?> toJson() => <String, Object?>{'studentId': studentId, 'status': status};
}

class GracePolicy {
  const GracePolicy({
    this.globalCapX100 = 0,
    this.moderationDeltaX100 = 0,
    this.subjectCapsX100 = const <String, int>{},
    this.subjectDeltasX100 = const <String, int>{},
    this.differenceThresholdX100 = 500,
    this.hideStudentNames = true,
  });

  final int globalCapX100;
  final int moderationDeltaX100;
  final Map<String, int> subjectCapsX100;
  final Map<String, int> subjectDeltasX100;
  final int differenceThresholdX100;
  final bool hideStudentNames;

  factory GracePolicy.fromJson(Map<String, Object?> json) => GracePolicy(
        globalCapX100: _int(json['globalCapX100']),
        moderationDeltaX100: _int(json['moderationDeltaX100']),
        subjectCapsX100: _intMap(json['subjectCapsX100']),
        subjectDeltasX100: _intMap(json['subjectDeltasX100']),
        differenceThresholdX100: _int(json['differenceThresholdX100']) == 0 ? 500 : _int(json['differenceThresholdX100']),
        hideStudentNames: _bool(json['hideStudentNames']),
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'globalCapX100': globalCapX100,
        'moderationDeltaX100': moderationDeltaX100,
        'subjectCapsX100': subjectCapsX100,
        'subjectDeltasX100': subjectDeltasX100,
        'differenceThresholdX100': differenceThresholdX100,
        'hideStudentNames': hideStudentNames,
      };
}

Map<String, int> _intMap(Object? value) => <String, int>{
      if (value is Map)
        for (final entry in value.entries) '${entry.key}': _int(entry.value),
    };

class MarkEntry {
  const MarkEntry({
    required this.studentId,
    required this.subject,
    required this.marksX100,
    required this.maxMarksX100,
  });

  final String studentId;
  final String subject;
  final int marksX100;
  final int maxMarksX100;

  Map<String, Object?> toJson() => <String, Object?>{
        'studentId': studentId,
        'subject': subject,
        'marksX100': marksX100,
        'maxMarksX100': maxMarksX100,
      };

  factory MarkEntry.fromJson(Map<String, Object?> json) => MarkEntry(
        studentId: _text(json['studentId']),
        subject: _text(json['subject']),
        marksX100: _int(json['marksX100']),
        maxMarksX100: _int(json['maxMarksX100']),
      );
}

class MarkAdjustment {
  const MarkAdjustment({
    required this.studentId,
    required this.subject,
    required this.beforeX100,
    required this.graceX100,
    required this.moderationX100,
    required this.afterX100,
    required this.maxMarksX100,
    required this.rule,
  });

  final String studentId;
  final String subject;
  final int beforeX100;
  final int graceX100;
  final int moderationX100;
  final int afterX100;
  final int maxMarksX100;
  final String rule;

  factory MarkAdjustment.fromJson(Map<String, Object?> json) => MarkAdjustment(
        studentId: _text(json['studentId']),
        subject: _text(json['subject']),
        beforeX100: _int(json['beforeX100']),
        graceX100: _int(json['graceX100']),
        moderationX100: _int(json['moderationX100']),
        afterX100: _int(json['afterX100']),
        maxMarksX100: _int(json['maxMarksX100']),
        rule: _text(json['rule']),
      );
}

class PolicyPreview {
  const PolicyPreview({
    this.entries = const <MarkAdjustment>[],
    this.totalBeforeX100 = 0,
    this.totalAfterX100 = 0,
    this.appliedCount = 0,
  });

  final List<MarkAdjustment> entries;
  final int totalBeforeX100;
  final int totalAfterX100;
  final int appliedCount;

  factory PolicyPreview.fromJson(Map<String, Object?> json) => PolicyPreview(
        entries: [for (final item in _maps(json['entries'])) MarkAdjustment.fromJson(item)],
        totalBeforeX100: _int(json['totalBeforeX100']),
        totalAfterX100: _int(json['totalAfterX100']),
        appliedCount: _int(json['appliedCount']),
      );
}

class PolicyApplication {
  const PolicyApplication({
    required this.id,
    required this.operationId,
    required this.reason,
    required this.actor,
    this.at,
    required this.preview,
  });

  final String id;
  final String operationId;
  final String reason;
  final String actor;
  final DateTime? at;
  final PolicyPreview preview;

  factory PolicyApplication.fromJson(Map<String, Object?> json) => PolicyApplication(
        id: _text(json['id']),
        operationId: _text(json['operationId']),
        reason: _text(json['reason']),
        actor: _text(json['actor']),
        at: _date(json['at']),
        preview: PolicyPreview.fromJson(_map(json['preview'])),
      );
}

class ModerationCase {
  const ModerationCase({
    required this.id,
    required this.paperId,
    this.studentId = '',
    required this.candidateCode,
    required this.firstMarkerId,
    required this.firstMarksX100,
    this.secondMarkerId = '',
    this.secondMarksX100 = 0,
    required this.maxMarksX100,
    this.differenceX100 = 0,
    this.thresholdX100 = 500,
    this.flagged = false,
    required this.status,
    this.finalMarksX100 = 0,
    this.resolutionReason = '',
    this.resolvedBy = '',
    this.hideNames = true,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String paperId;
  final String studentId;
  final String candidateCode;
  final String firstMarkerId;
  final int firstMarksX100;
  final String secondMarkerId;
  final int secondMarksX100;
  final int maxMarksX100;
  final int differenceX100;
  final int thresholdX100;
  final bool flagged;
  final String status;
  final int finalMarksX100;
  final String resolutionReason;
  final String resolvedBy;
  final bool hideNames;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get displayCandidate => candidateCode.isEmpty ? '—' : candidateCode;

  factory ModerationCase.fromJson(Map<String, Object?> json) => ModerationCase(
        id: _text(json['id']),
        paperId: _text(json['paperId']),
        studentId: _text(json['studentId']),
        candidateCode: _text(json['candidateCode']),
        firstMarkerId: _text(json['firstMarkerId']),
        firstMarksX100: _int(json['firstMarksX100']),
        secondMarkerId: _text(json['secondMarkerId']),
        secondMarksX100: _int(json['secondMarksX100']),
        maxMarksX100: _int(json['maxMarksX100']),
        differenceX100: _int(json['differenceX100']),
        thresholdX100: _int(json['thresholdX100']) == 0 ? 500 : _int(json['thresholdX100']),
        flagged: _bool(json['flagged']),
        status: _text(json['status']),
        finalMarksX100: _int(json['finalMarksX100']),
        resolutionReason: _text(json['resolutionReason']),
        resolvedBy: _text(json['resolvedBy']),
        hideNames: _bool(json['hideNames']),
        createdAt: _date(json['createdAt']),
        updatedAt: _date(json['updatedAt']),
      );
}

class ExamRecheck {
  const ExamRecheck({
    required this.id,
    required this.studentId,
    required this.paperId,
    required this.reason,
    this.feeMinor = 0,
    required this.status,
    this.originalMarksX100 = 0,
    this.revisedMarksX100 = 0,
    this.decisionReason = '',
    this.createdBy = '',
    this.decidedBy = '',
    this.createdAt,
    this.decidedAt,
  });

  final String id;
  final String studentId;
  final String paperId;
  final String reason;
  final int feeMinor;
  final String status;
  final int originalMarksX100;
  final int revisedMarksX100;
  final String decisionReason;
  final String createdBy;
  final String decidedBy;
  final DateTime? createdAt;
  final DateTime? decidedAt;

  factory ExamRecheck.fromJson(Map<String, Object?> json) => ExamRecheck(
        id: _text(json['id']),
        studentId: _text(json['studentId']),
        paperId: _text(json['paperId']),
        reason: _text(json['reason']),
        feeMinor: _int(json['feeMinor']),
        status: _text(json['status']),
        originalMarksX100: _int(json['originalMarksX100']),
        revisedMarksX100: _int(json['revisedMarksX100']),
        decisionReason: _text(json['decisionReason']),
        createdBy: _text(json['createdBy']),
        decidedBy: _text(json['decidedBy']),
        createdAt: _date(json['createdAt']),
        decidedAt: _date(json['decidedAt']),
      );
}

class MarkChange {
  const MarkChange({
    required this.id,
    required this.studentId,
    this.paperId = '',
    required this.beforeX100,
    required this.afterX100,
    required this.reason,
    required this.actor,
    this.at,
    required this.referenceKind,
    required this.referenceId,
  });

  final String id;
  final String studentId;
  final String paperId;
  final int beforeX100;
  final int afterX100;
  final String reason;
  final String actor;
  final DateTime? at;
  final String referenceKind;
  final String referenceId;

  factory MarkChange.fromJson(Map<String, Object?> json) => MarkChange(
        id: _text(json['id']),
        studentId: _text(json['studentId']),
        paperId: _text(json['paperId']),
        beforeX100: _int(json['beforeX100']),
        afterX100: _int(json['afterX100']),
        reason: _text(json['reason']),
        actor: _text(json['actor']),
        at: _date(json['at']),
        referenceKind: _text(json['referenceKind']),
        referenceId: _text(json['referenceId']),
      );
}

class ExamSession {
  const ExamSession({
    required this.id,
    required this.title,
    this.paperIds = const <String>[],
    this.devicePolicy = '',
    this.releaseFrom = '',
    this.releaseUntil = '',
    this.invigilators = const <String>[],
    this.roster = const <ExamDuty>[],
    this.seatingPlanIds = const <String>[],
    this.snapshotHash = '',
    required this.status,
    this.createdBy = '',
    this.createdAt,
    this.releasedBy = '',
    this.releasedAt,
  });

  final String id;
  final String title;
  final List<String> paperIds;
  final String devicePolicy;
  final String releaseFrom;
  final String releaseUntil;
  final List<String> invigilators;
  final List<ExamDuty> roster;
  final List<String> seatingPlanIds;
  final String snapshotHash;
  final String status;
  final String createdBy;
  final DateTime? createdAt;
  final String releasedBy;
  final DateTime? releasedAt;

  factory ExamSession.fromJson(Map<String, Object?> json) => ExamSession(
        id: _text(json['id']),
        title: _text(json['title']),
        paperIds: [for (final item in _list(json['paperIds'])) '$item'],
        devicePolicy: _text(json['devicePolicy']),
        releaseFrom: _text(json['releaseFrom']),
        releaseUntil: _text(json['releaseUntil']),
        invigilators: [for (final item in _list(json['invigilators'])) '$item'],
        roster: [for (final item in _maps(json['roster'])) ExamDuty.fromJson(item)],
        seatingPlanIds: [for (final item in _list(json['seatingPlanIds'])) '$item'],
        snapshotHash: _text(json['snapshotHash']),
        status: _text(json['status']),
        createdBy: _text(json['createdBy']),
        createdAt: _date(json['createdAt']),
        releasedBy: _text(json['releasedBy']),
        releasedAt: _date(json['releasedAt']),
      );
}

class SessionOpenResult {
  const SessionOpenResult({
    required this.session,
    this.papers = const <ExamPaper>[],
    this.seating = const <SeatingPlan>[],
    this.roster = const <ExamDuty>[],
    this.loads = const <InvigilatorLoad>[],
    this.devicePolicy = '',
    this.openedAt,
    this.expiresAt,
  });

  final ExamSession session;
  final List<ExamPaper> papers;
  final List<SeatingPlan> seating;
  final List<ExamDuty> roster;
  final List<InvigilatorLoad> loads;
  final String devicePolicy;
  final DateTime? openedAt;
  final DateTime? expiresAt;

  factory SessionOpenResult.fromJson(Map<String, Object?> json) => SessionOpenResult(
        session: ExamSession.fromJson(_map(json['session'])),
        papers: [for (final item in _maps(json['papers'])) ExamPaper.fromJson(item)],
        seating: [for (final item in _maps(json['seating'])) SeatingPlan.fromJson(item)],
        roster: [for (final item in _maps(json['roster'])) ExamDuty.fromJson(item)],
        loads: [for (final item in _maps(json['loads'])) InvigilatorLoad.fromJson(item)],
        devicePolicy: _text(json['devicePolicy']),
        openedAt: _date(json['openedAt']),
        expiresAt: _date(json['expiresAt']),
      );
}

class VaultOpenResult {
  const VaultOpenResult({
    required this.paperId,
    this.paperVersion = 0,
    this.sessionId = '',
    this.content = '',
    this.copyId = '',
    this.watermark = '',
    this.openedAt,
    this.expiresAt,
  });

  final String paperId;
  final int paperVersion;
  final String sessionId;
  final String content;
  final String copyId;
  final String watermark;
  final DateTime? openedAt;
  final DateTime? expiresAt;

  factory VaultOpenResult.fromJson(Map<String, Object?> json) => VaultOpenResult(
        paperId: _text(json['paperId']),
        paperVersion: _int(json['paperVersion']),
        sessionId: _text(json['sessionId']),
        content: _text(json['content']),
        copyId: _text(json['copyId']),
        watermark: _text(json['watermark']),
        openedAt: _date(json['openedAt']),
        expiresAt: _date(json['expiresAt']),
      );
}

class CustodyBundle {
  const CustodyBundle({
    required this.id,
    this.paperIds = const <String>[],
    this.sealIds = const <String>[],
    this.custodian = '',
    required this.status,
    this.held = false,
    this.createdBy = '',
    this.createdAt,
    this.updatedAt,
    this.openedAt,
    this.evidenceHash = '',
  });

  final String id;
  final List<String> paperIds;
  final List<String> sealIds;
  final String custodian;
  final String status;
  final bool held;
  final String createdBy;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? openedAt;
  final String evidenceHash;

  factory CustodyBundle.fromJson(Map<String, Object?> json) => CustodyBundle(
        id: _text(json['id']),
        paperIds: [for (final item in _list(json['paperIds'])) '$item'],
        sealIds: [for (final item in _list(json['sealIds'])) '$item'],
        custodian: _text(json['custodian']),
        status: _text(json['status']),
        held: _bool(json['held']),
        createdBy: _text(json['createdBy']),
        createdAt: _date(json['createdAt']),
        updatedAt: _date(json['updatedAt']),
        openedAt: _date(json['openedAt']),
        evidenceHash: _text(json['evidenceHash']),
      );
}

class CustodyHold {
  const CustodyHold({
    required this.id,
    this.bundleId = '',
    this.sealId = '',
    required this.reason,
    this.createdAt,
  });

  final String id;
  final String bundleId;
  final String sealId;
  final String reason;
  final DateTime? createdAt;

  factory CustodyHold.fromJson(Map<String, Object?> json) => CustodyHold(
        id: _text(json['id']),
        bundleId: _text(json['bundleId']),
        sealId: _text(json['sealId']),
        reason: _text(json['reason']),
        createdAt: _date(json['createdAt']),
      );
}

class AccessLog {
  const AccessLog({
    required this.id,
    required this.kind,
    required this.targetId,
    required this.actor,
    required this.outcome,
    this.reason = '',
    this.copyId = '',
    this.operationId = '',
    this.at,
  });

  final String id;
  final String kind;
  final String targetId;
  final String actor;
  final String outcome;
  final String reason;
  final String copyId;
  final String operationId;
  final DateTime? at;

  factory AccessLog.fromJson(Map<String, Object?> json) => AccessLog(
        id: _text(json['id']),
        kind: _text(json['kind']),
        targetId: _text(json['targetId']),
        actor: _text(json['actor']),
        outcome: _text(json['outcome']),
        reason: _text(json['reason']),
        copyId: _text(json['copyId']),
        operationId: _text(json['operationId']),
        at: _date(json['at']),
      );
}

class EvidenceItem {
  const EvidenceItem({
    required this.seq,
    required this.action,
    required this.targetType,
    required this.targetId,
    required this.actor,
    this.reason = '',
    this.operationId = '',
    this.sealHash = '',
    this.custodian = '',
    this.snapshotHash = '',
    this.at,
    required this.prevHash,
    required this.hash,
  });

  final int seq;
  final String action;
  final String targetType;
  final String targetId;
  final String actor;
  final String reason;
  final String operationId;
  final String sealHash;
  final String custodian;
  final String snapshotHash;
  final DateTime? at;
  final String prevHash;
  final String hash;

  factory EvidenceItem.fromJson(Map<String, Object?> json) => EvidenceItem(
        seq: _int(json['seq']),
        action: _text(json['action']),
        targetType: _text(json['targetType']),
        targetId: _text(json['targetId']),
        actor: _text(json['actor']),
        reason: _text(json['reason']),
        operationId: _text(json['operationId']),
        sealHash: _text(json['sealHash']),
        custodian: _text(json['custodian']),
        snapshotHash: _text(json['snapshotHash']),
        at: _date(json['at']),
        prevHash: _text(json['prevHash']),
        hash: _text(json['hash']),
      );
}

class EvidenceLog {
  const EvidenceLog({this.items = const <EvidenceItem>[], this.valid = false, this.brokenAt = -1});

  final List<EvidenceItem> items;
  final bool valid;
  final int brokenAt;

  factory EvidenceLog.fromJson(Map<String, Object?> json) => EvidenceLog(
        items: [for (final item in _maps(json['items'])) EvidenceItem.fromJson(item)],
        valid: _bool(json['valid']),
        brokenAt: _int(json['brokenAt']) == 0 && json['brokenAt'] == null ? -1 : _int(json['brokenAt']),
      );
}

class ExamOverview {
  const ExamOverview({
    this.papers = const <ExamPaper>[],
    this.seating = const <SeatingPlan>[],
    this.policy = const GracePolicy(),
    this.moderationCases = const <ModerationCase>[],
    this.rechecks = const <ExamRecheck>[],
    this.markChanges = const <MarkChange>[],
    this.sessions = const <ExamSession>[],
    this.bundles = const <CustodyBundle>[],
    this.holds = const <CustodyHold>[],
    this.evidenceCount = 0,
    this.evidenceValid = false,
  });

  final List<ExamPaper> papers;
  final List<SeatingPlan> seating;
  final GracePolicy policy;
  final List<ModerationCase> moderationCases;
  final List<ExamRecheck> rechecks;
  final List<MarkChange> markChanges;
  final List<ExamSession> sessions;
  final List<CustodyBundle> bundles;
  final List<CustodyHold> holds;
  final int evidenceCount;
  final bool evidenceValid;

  factory ExamOverview.fromJson(Map<String, Object?> json) => ExamOverview(
        papers: [for (final item in _maps(json['papers'])) ExamPaper.fromJson(item)],
        seating: [for (final item in _maps(json['seating'])) SeatingPlan.fromJson(item)],
        policy: GracePolicy.fromJson(_map(json['policy'])),
        moderationCases: [for (final item in _maps(json['moderationCases'])) ModerationCase.fromJson(item)],
        rechecks: [for (final item in _maps(json['rechecks'])) ExamRecheck.fromJson(item)],
        markChanges: [for (final item in _maps(json['markChanges'])) MarkChange.fromJson(item)],
        sessions: [for (final item in _maps(json['sessions'])) ExamSession.fromJson(item)],
        bundles: [for (final item in _maps(json['bundles'])) CustodyBundle.fromJson(item)],
        holds: [for (final item in _maps(json['holds'])) CustodyHold.fromJson(item)],
        evidenceCount: _int(json['evidenceCount']),
        evidenceValid: _bool(json['evidenceValid']),
      );
}

/// Local T1 replay helper for sensitive exam writes. The same operation id
/// replays instead of duplicating; a different payload on the same operation
/// id raises an operation conflict for human review.
class ExamOperationQueue {
  ExamOperationQueue({List<ExamQueuedOperation>? items}) : items = items ?? <ExamQueuedOperation>[];

  final List<ExamQueuedOperation> items;

  int get pendingCount => items.length;

  ExamQueuedOperation enqueue(ExamQueuedOperation operation) {
    final existing = items.indexWhere((item) => item.operationId == operation.operationId);
    if (existing >= 0) {
      final previous = items[existing];
      if (previous.kind != operation.kind || previous.payloadHash != operation.payloadHash) {
        throw StateError('operation_conflict');
      }
      return previous;
    }
    items.add(operation);
    return operation;
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'items': [for (final item in items) item.toJson()],
      };

  factory ExamOperationQueue.fromJson(Map<String, Object?> json) => ExamOperationQueue(
        items: [for (final item in _maps(json['items'])) ExamQueuedOperation.fromJson(item)],
      );
}

class ExamQueuedOperation {
  const ExamQueuedOperation({
    required this.operationId,
    required this.kind,
    required this.payloadHash,
    required this.payload,
    this.attempts = 0,
    this.lastError = '',
  });

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;
  final int attempts;
  final String lastError;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'kind': kind,
        'payloadHash': payloadHash,
        'payload': payload,
        'attempts': attempts,
        'lastError': lastError,
      };

  factory ExamQueuedOperation.fromJson(Map<String, Object?> json) => ExamQueuedOperation(
        operationId: _text(json['operationId']),
        kind: _text(json['kind']),
        payloadHash: _text(json['payloadHash']),
        payload: _map(json['payload']),
        attempts: _int(json['attempts']),
        lastError: _text(json['lastError']),
      );
}

/// Deterministic local seating preview matching the server rule: mixed-class
/// placement where possible, room needs honoured and load-balanced invigilators.
List<ExamSeat> previewSeats({
  required List<ExamSeat> candidates,
  required List<String> rooms,
  required int seatsPerRoom,
}) {
  if (rooms.isEmpty || seatsPerRoom <= 0) return const <ExamSeat>[];
  final sorted = List<ExamSeat>.from(candidates)
    ..sort((a, b) {
      final cls = a.classLabel.compareTo(b.classLabel);
      if (cls != 0) return cls;
      return a.studentId.compareTo(b.studentId);
    });
  final perRoom = <String, List<ExamSeat>>{for (final room in rooms) room: <ExamSeat>[]};
  final roomByLower = <String, String>{for (final room in rooms) room.trim().toLowerCase(): room};
  final used = <String>{};
  for (final candidate in sorted) {
    final wanted = roomByLower[candidate.accommodations.roomNeeds.trim().toLowerCase()];
    if (wanted == null || perRoom[wanted]!.length >= seatsPerRoom) continue;
    perRoom[wanted]!.add(candidate);
    used.add(candidate.studentId);
  }
  for (final candidate in sorted) {
    if (used.contains(candidate.studentId)) continue;
    String? chosen;
    for (final room in rooms) {
      if (perRoom[room]!.length >= seatsPerRoom) continue;
      if (chosen == null || perRoom[room]!.length < perRoom[chosen]!.length) chosen = room;
    }
    if (chosen == null) break;
    perRoom[chosen]!.add(candidate);
  }
  final seats = <ExamSeat>[];
  for (final room in rooms) {
    final list = List<ExamSeat>.from(perRoom[room]!);
    final columns = math.max(1, math.sqrt(list.length).ceil());
    final placed = <ExamSeat>[];
    final remaining = List<ExamSeat>.from(list);
    while (remaining.isNotEmpty) {
      var index = 0;
      for (var i = 0; i < remaining.length; i++) {
        final left = placed.isNotEmpty && placed.last.classLabel == remaining[i].classLabel;
        final above = placed.length >= columns && placed[placed.length - columns].classLabel == remaining[i].classLabel;
        if (!left && !above) {
          index = i;
          break;
        }
      }
      placed.add(remaining.removeAt(index));
    }
    for (var i = 0; i < placed.length; i++) {
      final item = placed[i];
      seats.add(ExamSeat(
        room: room,
        seatNumber: i + 1,
        studentId: item.studentId,
        displayName: item.displayName,
        classLabel: item.classLabel,
        sectionLabel: item.sectionLabel,
        accommodations: item.accommodations,
      ));
    }
  }
  return seats;
}
