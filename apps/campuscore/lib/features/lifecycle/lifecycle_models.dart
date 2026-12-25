List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

List<String> _stringList(Object? value) => <String>[
      if (value is List)
        for (final item in value)
          if (item != null) '$item',
    ];

int _intOf(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

/// Grace and undo windows in days for the branch lifecycle engine.
class LifecycleSettings {
  const LifecycleSettings({this.graceDays = 30, this.undoDays = 7, this.updatedBy = ''});

  final int graceDays;
  final int undoDays;
  final String updatedBy;

  factory LifecycleSettings.fromJson(Map<String, Object?> json) => LifecycleSettings(
        graceDays: _intOf(json['graceDays']),
        undoDays: _intOf(json['undoDays']),
        updatedBy: '${json['updatedBy'] ?? ''}',
      );
}

class LifecycleTransition {
  const LifecycleTransition({
    this.id = '',
    this.from = '',
    this.to = '',
    this.reason = '',
    this.effectiveDate = '',
    this.actor = '',
    this.at = '',
    this.undoUntil = '',
  });

  final String id;
  final String from;
  final String to;
  final String reason;
  final String effectiveDate;
  final String actor;
  final String at;
  final String undoUntil;

  factory LifecycleTransition.fromJson(Map<String, Object?> json) => LifecycleTransition(
        id: '${json['id'] ?? ''}',
        from: '${json['from'] ?? ''}',
        to: '${json['to'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        effectiveDate: '${json['effectiveDate'] ?? ''}',
        actor: '${json['actor'] ?? ''}',
        at: '${json['at'] ?? ''}',
        undoUntil: '${json['undoUntil'] ?? ''}',
      );
}

/// One person's lifecycle record. History is append-only; undo adds an entry.
class LifecyclePerson {
  const LifecyclePerson({
    this.id = '',
    this.kind = '',
    this.reference = '',
    this.cohort = '',
    this.state = '',
    this.effectiveDate = '',
    this.graceUntil = '',
    this.accessBanned = false,
    this.identifierRetired = false,
    this.parentAccessEnded = false,
    this.duesOutstandingMinor = 0,
    this.clearanceHold = false,
    this.history = const <LifecycleTransition>[],
  });

  final String id;
  final String kind;
  final String reference;
  final String cohort;
  final String state;
  final String effectiveDate;
  final String graceUntil;
  final bool accessBanned;
  final bool identifierRetired;
  final bool parentAccessEnded;
  final int duesOutstandingMinor;
  final bool clearanceHold;
  final List<LifecycleTransition> history;

  LifecycleTransition? get lastTransition => history.isEmpty ? null : history.last;

  factory LifecyclePerson.fromJson(Map<String, Object?> json) => LifecyclePerson(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        reference: '${json['reference'] ?? ''}',
        cohort: '${json['cohort'] ?? ''}',
        state: '${json['state'] ?? ''}',
        effectiveDate: '${json['effectiveDate'] ?? ''}',
        graceUntil: '${json['graceUntil'] ?? ''}',
        accessBanned: json['accessBanned'] == true,
        identifierRetired: json['identifierRetired'] == true,
        parentAccessEnded: json['parentAccessEnded'] == true,
        duesOutstandingMinor: _intOf(json['duesOutstandingMinor']),
        clearanceHold: json['clearanceHold'] == true,
        history: <LifecycleTransition>[
          for (final row in _mapList(json['history'])) LifecycleTransition.fromJson(row),
        ],
      );
}

class LifecycleDryRunPerson {
  const LifecycleDryRunPerson({
    this.personId = '',
    this.reference = '',
    this.duesOutstandingMinor = 0,
    this.clearanceHold = false,
    this.ready = false,
    this.reason = '',
  });

  final String personId;
  final String reference;
  final int duesOutstandingMinor;
  final bool clearanceHold;
  final bool ready;
  final String reason;

  factory LifecycleDryRunPerson.fromJson(Map<String, Object?> json) => LifecycleDryRunPerson(
        personId: '${json['personId'] ?? ''}',
        reference: '${json['reference'] ?? ''}',
        duesOutstandingMinor: _intOf(json['duesOutstandingMinor']),
        clearanceHold: json['clearanceHold'] == true,
        ready: json['ready'] == true,
        reason: '${json['reason'] ?? ''}',
      );
}

/// A saved graduation dry run. A commit must reference the latest preview.
class LifecycleDryRun {
  const LifecycleDryRun({
    this.id = '',
    this.cohort = '',
    this.effectiveDate = '',
    this.people = const <LifecycleDryRunPerson>[],
    this.ready = 0,
    this.blocked = 0,
    this.hash = '',
    this.createdAt = '',
  });

  final String id;
  final String cohort;
  final String effectiveDate;
  final List<LifecycleDryRunPerson> people;
  final int ready;
  final int blocked;
  final String hash;
  final String createdAt;

  factory LifecycleDryRun.fromJson(Map<String, Object?> json) => LifecycleDryRun(
        id: '${json['id'] ?? ''}',
        cohort: '${json['cohort'] ?? ''}',
        effectiveDate: '${json['effectiveDate'] ?? ''}',
        people: <LifecycleDryRunPerson>[
          for (final row in _mapList(json['people'])) LifecycleDryRunPerson.fromJson(row),
        ],
        ready: _intOf(json['ready']),
        blocked: _intOf(json['blocked']),
        hash: '${json['hash'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class LifecycleGraduationRun {
  const LifecycleGraduationRun({
    this.id = '',
    this.cohort = '',
    this.effectiveDate = '',
    this.dryRunId = '',
    this.reason = '',
    this.personIds = const <String>[],
    this.clearanceOverride = false,
    this.undoUntil = '',
    this.status = '',
    this.createdAt = '',
  });

  final String id;
  final String cohort;
  final String effectiveDate;
  final String dryRunId;
  final String reason;
  final List<String> personIds;
  final bool clearanceOverride;
  final String undoUntil;
  final String status;
  final String createdAt;

  factory LifecycleGraduationRun.fromJson(Map<String, Object?> json) => LifecycleGraduationRun(
        id: '${json['id'] ?? ''}',
        cohort: '${json['cohort'] ?? ''}',
        effectiveDate: '${json['effectiveDate'] ?? ''}',
        dryRunId: '${json['dryRunId'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        personIds: _stringList(json['personIds']),
        clearanceOverride: json['clearanceOverride'] == true,
        undoUntil: '${json['undoUntil'] ?? ''}',
        status: '${json['status'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class LifecycleCertificate {
  const LifecycleCertificate({
    this.id = '',
    this.serial = '',
    this.personId = '',
    this.type = '',
    this.status = '',
    this.reason = '',
    this.issuedAt = '',
    this.issuedBy = '',
    this.duplicate = false,
    this.watermark = '',
    this.verifyToken = '',
    this.qrPayload = '',
    this.replayed = false,
  });

  final String id;
  final String serial;
  final String personId;
  final String type;
  final String status;
  final String reason;
  final String issuedAt;
  final String issuedBy;
  final bool duplicate;
  final String watermark;
  final String verifyToken;
  final String qrPayload;
  final bool replayed;

  factory LifecycleCertificate.fromJson(Map<String, Object?> json) => LifecycleCertificate(
        id: '${json['id'] ?? ''}',
        serial: '${json['serial'] ?? ''}',
        personId: '${json['personId'] ?? ''}',
        type: '${json['type'] ?? ''}',
        status: '${json['status'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        issuedAt: '${json['issuedAt'] ?? ''}',
        issuedBy: '${json['issuedBy'] ?? ''}',
        duplicate: json['duplicate'] == true,
        watermark: '${json['watermark'] ?? ''}',
        verifyToken: '${json['verifyToken'] ?? ''}',
        qrPayload: '${json['qrPayload'] ?? ''}',
        replayed: json['replayed'] == true,
      );
}

class LifecycleAlumni {
  const LifecycleAlumni({
    this.id = '',
    this.personId = '',
    this.reference = '',
    this.cohort = '',
    this.status = '',
    this.createdAt = '',
  });

  final String id;
  final String personId;
  final String reference;
  final String cohort;
  final String status;
  final String createdAt;

  factory LifecycleAlumni.fromJson(Map<String, Object?> json) => LifecycleAlumni(
        id: '${json['id'] ?? ''}',
        personId: '${json['personId'] ?? ''}',
        reference: '${json['reference'] ?? ''}',
        cohort: '${json['cohort'] ?? ''}',
        status: '${json['status'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class LifecycleDonation {
  const LifecycleDonation({
    this.id = '',
    this.receiptNo = '',
    this.alumniId = '',
    this.personId = '',
    this.amountMinor = 0,
    this.currency = '',
    this.reason = '',
    this.journalId = '',
    this.feeTotalsExcluded = false,
    this.at = '',
    this.by = '',
  });

  final String id;
  final String receiptNo;
  final String alumniId;
  final String personId;
  final int amountMinor;
  final String currency;
  final String reason;
  final String journalId;
  final bool feeTotalsExcluded;
  final String at;
  final String by;

  factory LifecycleDonation.fromJson(Map<String, Object?> json) => LifecycleDonation(
        id: '${json['id'] ?? ''}',
        receiptNo: '${json['receiptNo'] ?? ''}',
        alumniId: '${json['alumniId'] ?? ''}',
        personId: '${json['personId'] ?? ''}',
        amountMinor: _intOf(json['amountMinor']),
        currency: '${json['currency'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        journalId: '${json['journalId'] ?? ''}',
        feeTotalsExcluded: json['feeTotalsExcluded'] == true,
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

class LifecycleRetentionRule {
  const LifecycleRetentionRule({
    this.dataClass = '',
    this.retentionDays = 0,
    this.updatedAt = '',
    this.updatedBy = '',
  });

  final String dataClass;
  final int retentionDays;
  final String updatedAt;
  final String updatedBy;

  factory LifecycleRetentionRule.fromJson(Map<String, Object?> json) => LifecycleRetentionRule(
        dataClass: '${json['dataClass'] ?? ''}',
        retentionDays: _intOf(json['retentionDays']),
        updatedAt: '${json['updatedAt'] ?? ''}',
        updatedBy: '${json['updatedBy'] ?? ''}',
      );
}

class LifecyclePurge {
  const LifecyclePurge({
    this.id = '',
    this.dataClass = '',
    this.subjectId = '',
    this.reason = '',
    this.status = '',
    this.requestedBy = '',
    this.requestedAt = '',
    this.scheduledFor = '',
    this.cutoff = '',
    this.exportOffered = false,
    this.exportRef = '',
    this.approvedBy = '',
    this.approvedAt = '',
    this.executedAt = '',
    this.purgedCount = 0,
    this.proofHash = '',
  });

  final String id;
  final String dataClass;
  final String subjectId;
  final String reason;
  final String status;
  final String requestedBy;
  final String requestedAt;
  final String scheduledFor;
  final String cutoff;
  final bool exportOffered;
  final String exportRef;
  final String approvedBy;
  final String approvedAt;
  final String executedAt;
  final int purgedCount;
  final String proofHash;

  factory LifecyclePurge.fromJson(Map<String, Object?> json) => LifecyclePurge(
        id: '${json['id'] ?? ''}',
        dataClass: '${json['dataClass'] ?? ''}',
        subjectId: '${json['subjectId'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        status: '${json['status'] ?? ''}',
        requestedBy: '${json['requestedBy'] ?? ''}',
        requestedAt: '${json['requestedAt'] ?? ''}',
        scheduledFor: '${json['scheduledFor'] ?? ''}',
        cutoff: '${json['cutoff'] ?? ''}',
        exportOffered: json['exportOffered'] == true,
        exportRef: '${json['exportRef'] ?? ''}',
        approvedBy: '${json['approvedBy'] ?? ''}',
        approvedAt: '${json['approvedAt'] ?? ''}',
        executedAt: '${json['executedAt'] ?? ''}',
        purgedCount: _intOf(json['purgedCount']),
        proofHash: '${json['proofHash'] ?? ''}',
      );
}

class LifecycleOverview {
  const LifecycleOverview({
    this.settings = const LifecycleSettings(),
    this.people = const <LifecyclePerson>[],
    this.graduationRuns = const <LifecycleGraduationRun>[],
    this.certificates = const <LifecycleCertificate>[],
    this.alumni = const <LifecycleAlumni>[],
    this.donations = const <LifecycleDonation>[],
    this.retention = const <LifecycleRetentionRule>[],
    this.purges = const <LifecyclePurge>[],
    this.generatedAt = '',
    this.auditCount = 0,
  });

  final LifecycleSettings settings;
  final List<LifecyclePerson> people;
  final List<LifecycleGraduationRun> graduationRuns;
  final List<LifecycleCertificate> certificates;
  final List<LifecycleAlumni> alumni;
  final List<LifecycleDonation> donations;
  final List<LifecycleRetentionRule> retention;
  final List<LifecyclePurge> purges;
  final String generatedAt;
  final int auditCount;

  bool get isEmpty =>
      people.isEmpty &&
      graduationRuns.isEmpty &&
      certificates.isEmpty &&
      alumni.isEmpty &&
      donations.isEmpty &&
      purges.isEmpty;

  factory LifecycleOverview.fromJson(Map<String, Object?> json) => LifecycleOverview(
        settings: LifecycleSettings.fromJson(
          json['settings'] is Map ? Map<String, Object?>.from(json['settings'] as Map) : const <String, Object?>{},
        ),
        people: <LifecyclePerson>[for (final row in _mapList(json['people'])) LifecyclePerson.fromJson(row)],
        graduationRuns: <LifecycleGraduationRun>[
          for (final row in _mapList(json['graduationRuns'])) LifecycleGraduationRun.fromJson(row),
        ],
        certificates: <LifecycleCertificate>[
          for (final row in _mapList(json['certificates'])) LifecycleCertificate.fromJson(row),
        ],
        alumni: <LifecycleAlumni>[for (final row in _mapList(json['alumni'])) LifecycleAlumni.fromJson(row)],
        donations: <LifecycleDonation>[for (final row in _mapList(json['donations'])) LifecycleDonation.fromJson(row)],
        retention: <LifecycleRetentionRule>[
          for (final row in _mapList(json['retention'])) LifecycleRetentionRule.fromJson(row),
        ],
        purges: <LifecyclePurge>[for (final row in _mapList(json['purges'])) LifecyclePurge.fromJson(row)],
        generatedAt: '${json['generatedAt'] ?? ''}',
        auditCount: _intOf(json['auditCount']),
      );
}

/// Outcome of one lifecycle command: queued offline or accepted by the server.
class LifecycleCommandResult {
  const LifecycleCommandResult({this.queued = false, this.data = const <String, Object?>{}});

  final bool queued;
  final Map<String, Object?> data;
}
