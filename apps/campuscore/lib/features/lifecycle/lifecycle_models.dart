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
  const LifecycleSettings({this.graceDays = 30, this.undoDays = 7});

  final int graceDays;
  final int undoDays;

  factory LifecycleSettings.fromJson(Map<String, Object?> json) => LifecycleSettings(
        graceDays: _intOf(json['graceDays']),
        undoDays: _intOf(json['undoDays']),
      );
}

class LifecycleTransition {
  const LifecycleTransition({this.id = '', this.from = '', this.to = '', this.reason = ''});

  final String id;
  final String from;
  final String to;
  final String reason;

  factory LifecycleTransition.fromJson(Map<String, Object?> json) => LifecycleTransition(
        id: '${json['id'] ?? ''}',
        from: '${json['from'] ?? ''}',
        to: '${json['to'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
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

/// A saved graduation dry run. A commit must reference the latest preview.
class LifecycleDryRun {
  const LifecycleDryRun({this.id = '', this.ready = 0, this.blocked = 0});

  final String id;
  final int ready;
  final int blocked;

  factory LifecycleDryRun.fromJson(Map<String, Object?> json) => LifecycleDryRun(
        id: '${json['id'] ?? ''}',
        ready: _intOf(json['ready']),
        blocked: _intOf(json['blocked']),
      );
}

class LifecycleGraduationRun {
  const LifecycleGraduationRun({
    this.id = '',
    this.cohort = '',
    this.status = '',
    this.personIds = const <String>[],
    this.clearanceOverride = false,
    this.undoUntil = '',
  });

  final String id;
  final String cohort;
  final String status;
  final List<String> personIds;
  final bool clearanceOverride;
  final String undoUntil;

  factory LifecycleGraduationRun.fromJson(Map<String, Object?> json) => LifecycleGraduationRun(
        id: '${json['id'] ?? ''}',
        cohort: '${json['cohort'] ?? ''}',
        status: '${json['status'] ?? ''}',
        personIds: _stringList(json['personIds']),
        clearanceOverride: json['clearanceOverride'] == true,
        undoUntil: '${json['undoUntil'] ?? ''}',
      );
}

class LifecycleCertificate {
  const LifecycleCertificate({
    this.id = '',
    this.serial = '',
    this.personId = '',
    this.type = '',
    this.status = '',
    this.duplicate = false,
    this.watermark = '',
    this.verifyToken = '',
    this.qrPayload = '',
  });

  final String id;
  final String serial;
  final String personId;
  final String type;
  final String status;
  final bool duplicate;
  final String watermark;
  final String verifyToken;
  final String qrPayload;

  factory LifecycleCertificate.fromJson(Map<String, Object?> json) => LifecycleCertificate(
        id: '${json['id'] ?? ''}',
        serial: '${json['serial'] ?? ''}',
        personId: '${json['personId'] ?? ''}',
        type: '${json['type'] ?? ''}',
        status: '${json['status'] ?? ''}',
        duplicate: json['duplicate'] == true,
        watermark: '${json['watermark'] ?? ''}',
        verifyToken: '${json['verifyToken'] ?? ''}',
        qrPayload: '${json['qrPayload'] ?? ''}',
      );
}

class LifecycleAlumni {
  const LifecycleAlumni({this.id = '', this.reference = '', this.cohort = '', this.status = ''});

  final String id;
  final String reference;
  final String cohort;
  final String status;

  factory LifecycleAlumni.fromJson(Map<String, Object?> json) => LifecycleAlumni(
        id: '${json['id'] ?? ''}',
        reference: '${json['reference'] ?? ''}',
        cohort: '${json['cohort'] ?? ''}',
        status: '${json['status'] ?? ''}',
      );
}

class LifecycleDonation {
  const LifecycleDonation({
    this.receiptNo = '',
    this.amountMinor = 0,
    this.currency = '',
    this.journalId = '',
    this.feeTotalsExcluded = false,
  });

  final String receiptNo;
  final int amountMinor;
  final String currency;
  final String journalId;
  final bool feeTotalsExcluded;

  factory LifecycleDonation.fromJson(Map<String, Object?> json) => LifecycleDonation(
        receiptNo: '${json['receiptNo'] ?? ''}',
        amountMinor: _intOf(json['amountMinor']),
        currency: '${json['currency'] ?? ''}',
        journalId: '${json['journalId'] ?? ''}',
        feeTotalsExcluded: json['feeTotalsExcluded'] == true,
      );
}

class LifecycleRetentionRule {
  const LifecycleRetentionRule({this.dataClass = '', this.retentionDays = 0});

  final String dataClass;
  final int retentionDays;

  factory LifecycleRetentionRule.fromJson(Map<String, Object?> json) => LifecycleRetentionRule(
        dataClass: '${json['dataClass'] ?? ''}',
        retentionDays: _intOf(json['retentionDays']),
      );
}

class LifecyclePurge {
  const LifecyclePurge({
    this.id = '',
    this.dataClass = '',
    this.reason = '',
    this.status = '',
    this.scheduledFor = '',
    this.exportOffered = false,
    this.proofHash = '',
  });

  final String id;
  final String dataClass;
  final String reason;
  final String status;
  final String scheduledFor;
  final bool exportOffered;
  final String proofHash;

  factory LifecyclePurge.fromJson(Map<String, Object?> json) => LifecyclePurge(
        id: '${json['id'] ?? ''}',
        dataClass: '${json['dataClass'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
        status: '${json['status'] ?? ''}',
        scheduledFor: '${json['scheduledFor'] ?? ''}',
        exportOffered: json['exportOffered'] == true,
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
    this.certificateSerialGaps = const <String>[],
    this.certificateDuplicateSerials = const <String>[],
    this.generatedAt = '',
  });

  final LifecycleSettings settings;
  final List<LifecyclePerson> people;
  final List<LifecycleGraduationRun> graduationRuns;
  final List<LifecycleCertificate> certificates;
  final List<LifecycleAlumni> alumni;
  final List<LifecycleDonation> donations;
  final List<LifecycleRetentionRule> retention;
  final List<LifecyclePurge> purges;
  final List<String> certificateSerialGaps;
  final List<String> certificateDuplicateSerials;
  final String generatedAt;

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
        certificateSerialGaps: _stringList(json['certificateSerialGaps']),
        certificateDuplicateSerials: _stringList(json['certificateDuplicateSerials']),
        generatedAt: '${json['generatedAt'] ?? ''}',
      );
}

/// Outcome of one lifecycle command: queued offline or accepted by the server.
class LifecycleCommandResult {
  const LifecycleCommandResult({this.queued = false, this.data = const <String, Object?>{}});

  final bool queued;
  final Map<String, Object?> data;
}
