int _asInt(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

class SafetyIncidentFollowUp {
  const SafetyIncidentFollowUp({required this.id, this.note = '', this.status = 'follow_up', this.parentNotice = false, this.message = '', this.at = '', this.by = ''});

  final String id;
  final String note;
  final String status;
  final bool parentNotice;
  final String message;
  final String at;
  final String by;

  factory SafetyIncidentFollowUp.fromJson(Map<String, Object?> json) => SafetyIncidentFollowUp(
        id: '${json['id'] ?? ''}',
        note: '${json['note'] ?? ''}',
        status: '${json['status'] ?? 'follow_up'}',
        parentNotice: json['parentNotice'] == true,
        message: '${json['message'] ?? ''}',
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

class SafetyIncident {
  const SafetyIncident({
    required this.id,
    this.kind = '',
    this.severity = '',
    this.title = '',
    this.description = '',
    this.studentId = '',
    this.location = '',
    this.status = 'open',
    this.followUpDueAt = '',
    this.followUps = const <SafetyIncidentFollowUp>[],
    this.parentNotified = false,
    this.createdBy = '',
    this.createdAt = '',
  });

  final String id;
  final String kind;
  final String severity;
  final String title;
  final String description;
  final String studentId;
  final String location;
  final String status;
  final String followUpDueAt;
  final List<SafetyIncidentFollowUp> followUps;
  final bool parentNotified;
  final String createdBy;
  final String createdAt;

  factory SafetyIncident.fromJson(Map<String, Object?> json) => SafetyIncident(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        severity: '${json['severity'] ?? ''}',
        title: '${json['title'] ?? ''}',
        description: '${json['description'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        location: '${json['location'] ?? ''}',
        status: '${json['status'] ?? 'open'}',
        followUpDueAt: '${json['followUpDueAt'] ?? ''}',
        followUps: [for (final item in _mapList(json['followUps'])) SafetyIncidentFollowUp.fromJson(item)],
        parentNotified: json['parentNotified'] == true,
        createdBy: '${json['createdBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class SafetyEvidenceEntry {
  const SafetyEvidenceEntry({required this.id, this.caseId = '', this.title = '', this.note = '', this.addedBy = '', this.addedAt = ''});

  final String id;
  final String caseId;
  final String title;
  final String note;
  final String addedBy;
  final String addedAt;

  factory SafetyEvidenceEntry.fromJson(Map<String, Object?> json) => SafetyEvidenceEntry(
        id: '${json['id'] ?? ''}',
        caseId: '${json['caseId'] ?? ''}',
        title: '${json['title'] ?? ''}',
        note: '${json['note'] ?? ''}',
        addedBy: '${json['addedBy'] ?? ''}',
        addedAt: '${json['addedAt'] ?? ''}',
      );
}

class SafetyProtectionStep {
  const SafetyProtectionStep({required this.id, this.kind = '', this.note = '', this.at = '', this.by = ''});

  final String id;
  final String kind;
  final String note;
  final String at;
  final String by;

  factory SafetyProtectionStep.fromJson(Map<String, Object?> json) => SafetyProtectionStep(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        note: '${json['note'] ?? ''}',
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

class SafetyProtectionCase {
  const SafetyProtectionCase({
    required this.id,
    this.studentId = '',
    this.concern = '',
    this.severity = '',
    this.safeguardingLead = '',
    this.status = 'open',
    this.steps = const <SafetyProtectionStep>[],
    this.evidence = const <SafetyEvidenceEntry>[],
    this.createdBy = '',
    this.createdAt = '',
  });

  final String id;
  final String studentId;
  final String concern;
  final String severity;
  final String safeguardingLead;
  final String status;
  final List<SafetyProtectionStep> steps;
  final List<SafetyEvidenceEntry> evidence;
  final String createdBy;
  final String createdAt;

  factory SafetyProtectionCase.fromJson(Map<String, Object?> json) => SafetyProtectionCase(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        concern: '${json['concern'] ?? ''}',
        severity: '${json['severity'] ?? ''}',
        safeguardingLead: '${json['safeguardingLead'] ?? ''}',
        status: '${json['status'] ?? 'open'}',
        steps: [for (final item in _mapList(json['steps'])) SafetyProtectionStep.fromJson(item)],
        evidence: [for (final item in _mapList(json['evidence'])) SafetyEvidenceEntry.fromJson(item)],
        createdBy: '${json['createdBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class SafetyCounsellingSession {
  const SafetyCounsellingSession({required this.id, this.studentId = '', this.sessionAt = '', this.notes = '', this.riskLevel = '', this.referral = '', this.counsellor = '', this.createdAt = ''});

  final String id;
  final String studentId;
  final String sessionAt;
  final String notes;
  final String riskLevel;
  final String referral;
  final String counsellor;
  final String createdAt;

  factory SafetyCounsellingSession.fromJson(Map<String, Object?> json) => SafetyCounsellingSession(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        sessionAt: '${json['sessionAt'] ?? ''}',
        notes: '${json['notes'] ?? ''}',
        riskLevel: '${json['riskLevel'] ?? ''}',
        referral: '${json['referral'] ?? ''}',
        counsellor: '${json['counsellor'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class SafetyConsentEvent {
  const SafetyConsentEvent({required this.id, this.studentId = '', this.guardianId = '', this.granted = false, this.note = '', this.recordedBy = '', this.at = ''});

  final String id;
  final String studentId;
  final String guardianId;
  final bool granted;
  final String note;
  final String recordedBy;
  final String at;

  factory SafetyConsentEvent.fromJson(Map<String, Object?> json) => SafetyConsentEvent(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        guardianId: '${json['guardianId'] ?? ''}',
        granted: json['granted'] == true,
        note: '${json['note'] ?? ''}',
        recordedBy: '${json['recordedBy'] ?? ''}',
        at: '${json['at'] ?? ''}',
      );
}

class SafetyHealthVisit {
  const SafetyHealthVisit({required this.id, this.studentId = '', this.complaint = '', this.care = '', this.guardianNotified = false, this.recordedBy = '', this.at = ''});

  final String id;
  final String studentId;
  final String complaint;
  final String care;
  final bool guardianNotified;
  final String recordedBy;
  final String at;

  factory SafetyHealthVisit.fromJson(Map<String, Object?> json) => SafetyHealthVisit(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        complaint: '${json['complaint'] ?? ''}',
        care: '${json['care'] ?? ''}',
        guardianNotified: json['guardianNotified'] == true,
        recordedBy: '${json['recordedBy'] ?? ''}',
        at: '${json['at'] ?? ''}',
      );
}

class SafetyMedicationLog {
  const SafetyMedicationLog({required this.id, this.studentId = '', this.medicine = '', this.dose = '', this.guardianNotified = false, this.recordedBy = '', this.at = ''});

  final String id;
  final String studentId;
  final String medicine;
  final String dose;
  final bool guardianNotified;
  final String recordedBy;
  final String at;

  factory SafetyMedicationLog.fromJson(Map<String, Object?> json) => SafetyMedicationLog(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        medicine: '${json['medicine'] ?? ''}',
        dose: '${json['dose'] ?? ''}',
        guardianNotified: json['guardianNotified'] == true,
        recordedBy: '${json['recordedBy'] ?? ''}',
        at: '${json['at'] ?? ''}',
      );
}

class SafetyHealthReminder {
  const SafetyHealthReminder({required this.id, this.studentId = '', this.kind = '', this.label = '', this.dueAt = '', this.createdBy = '', this.createdAt = ''});

  final String id;
  final String studentId;
  final String kind;
  final String label;
  final String dueAt;
  final String createdBy;
  final String createdAt;

  factory SafetyHealthReminder.fromJson(Map<String, Object?> json) => SafetyHealthReminder(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        label: '${json['label'] ?? ''}',
        dueAt: '${json['dueAt'] ?? ''}',
        createdBy: '${json['createdBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class SafetyEmergencyCard {
  const SafetyEmergencyCard({required this.id, this.studentId = '', this.bloodGroup = '', this.allergies = '', this.emergencyContact = '', this.recordedBy = '', this.createdAt = ''});

  final String id;
  final String studentId;
  final String bloodGroup;
  final String allergies;
  final String emergencyContact;
  final String recordedBy;
  final String createdAt;

  factory SafetyEmergencyCard.fromJson(Map<String, Object?> json) => SafetyEmergencyCard(
        id: '${json['id'] ?? ''}',
        studentId: '${json['studentId'] ?? ''}',
        bloodGroup: '${json['bloodGroup'] ?? ''}',
        allergies: '${json['allergies'] ?? ''}',
        emergencyContact: '${json['emergencyContact'] ?? ''}',
        recordedBy: '${json['recordedBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class SafetyOutbreakFlag {
  const SafetyOutbreakFlag({required this.id, this.condition = '', this.cases = 0, this.note = '', this.recordedBy = '', this.at = ''});

  final String id;
  final String condition;
  final int cases;
  final String note;
  final String recordedBy;
  final String at;

  factory SafetyOutbreakFlag.fromJson(Map<String, Object?> json) => SafetyOutbreakFlag(
        id: '${json['id'] ?? ''}',
        condition: '${json['condition'] ?? ''}',
        cases: _asInt(json['cases']),
        note: '${json['note'] ?? ''}',
        recordedBy: '${json['recordedBy'] ?? ''}',
        at: '${json['at'] ?? ''}',
      );
}

class SafetyOverview {
  const SafetyOverview({
    this.incidents = const <SafetyIncident>[],
    this.protectionCases = const <SafetyProtectionCase>[],
    this.counsellingSessions = const <SafetyCounsellingSession>[],
    this.healthConsents = const <SafetyConsentEvent>[],
    this.healthVisits = const <SafetyHealthVisit>[],
    this.healthMedications = const <SafetyMedicationLog>[],
    this.healthReminders = const <SafetyHealthReminder>[],
    this.healthCards = const <SafetyEmergencyCard>[],
    this.outbreaks = const <SafetyOutbreakFlag>[],
    this.accessCount = 0,
    this.auditCount = 0,
  });

  final List<SafetyIncident> incidents;
  final List<SafetyProtectionCase> protectionCases;
  final List<SafetyCounsellingSession> counsellingSessions;
  final List<SafetyConsentEvent> healthConsents;
  final List<SafetyHealthVisit> healthVisits;
  final List<SafetyMedicationLog> healthMedications;
  final List<SafetyHealthReminder> healthReminders;
  final List<SafetyEmergencyCard> healthCards;
  final List<SafetyOutbreakFlag> outbreaks;
  final int accessCount;
  final int auditCount;

  factory SafetyOverview.fromJson(Map<String, Object?> json) => SafetyOverview(
        incidents: [for (final item in _mapList(json['incidents'])) SafetyIncident.fromJson(item)],
        protectionCases: [for (final item in _mapList(json['protectionCases'])) SafetyProtectionCase.fromJson(item)],
        counsellingSessions: [for (final item in _mapList(json['counsellingSessions'])) SafetyCounsellingSession.fromJson(item)],
        healthConsents: [for (final item in _mapList(json['healthConsents'])) SafetyConsentEvent.fromJson(item)],
        healthVisits: [for (final item in _mapList(json['healthVisits'])) SafetyHealthVisit.fromJson(item)],
        healthMedications: [for (final item in _mapList(json['healthMedications'])) SafetyMedicationLog.fromJson(item)],
        healthReminders: [for (final item in _mapList(json['healthReminders'])) SafetyHealthReminder.fromJson(item)],
        healthCards: [for (final item in _mapList(json['healthCards'])) SafetyEmergencyCard.fromJson(item)],
        outbreaks: [for (final item in _mapList(json['outbreaks'])) SafetyOutbreakFlag.fromJson(item)],
        accessCount: _asInt(json['accessCount']),
        auditCount: _asInt(json['auditCount']),
      );
}
