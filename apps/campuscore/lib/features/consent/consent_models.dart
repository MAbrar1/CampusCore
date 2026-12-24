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

class ConsentRecord {
  const ConsentRecord({
    required this.id,
    this.subjectType = '',
    this.subjectId = '',
    this.purpose = '',
    this.scope = '',
    this.policyVersion = '',
    this.decision = '',
    this.proof = '',
    this.expiresAt = '',
    this.mediaIncluded = false,
    this.recordedBy = '',
    this.recordedAt = '',
  });

  final String id;
  final String subjectType;
  final String subjectId;
  final String purpose;
  final String scope;
  final String policyVersion;
  final String decision;
  final String proof;
  final String expiresAt;
  final bool mediaIncluded;
  final String recordedBy;
  final String recordedAt;

  factory ConsentRecord.fromJson(Map<String, Object?> json) => ConsentRecord(
        id: '${json['id'] ?? ''}',
        subjectType: '${json['subjectType'] ?? ''}',
        subjectId: '${json['subjectId'] ?? ''}',
        purpose: '${json['purpose'] ?? ''}',
        scope: '${json['scope'] ?? ''}',
        policyVersion: '${json['policyVersion'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        proof: '${json['proof'] ?? ''}',
        expiresAt: '${json['expiresAt'] ?? ''}',
        mediaIncluded: json['mediaIncluded'] == true,
        recordedBy: '${json['recordedBy'] ?? ''}',
        recordedAt: '${json['recordedAt'] ?? ''}',
      );
}

class ConsentEffective {
  const ConsentEffective({
    this.subjectType = '',
    this.subjectId = '',
    this.purpose = '',
    this.decision = '',
    this.expiresAt = '',
    this.effective = false,
    this.recordedAt = '',
  });

  final String subjectType;
  final String subjectId;
  final String purpose;
  final String decision;
  final String expiresAt;
  final bool effective;
  final String recordedAt;

  factory ConsentEffective.fromJson(Map<String, Object?> json) => ConsentEffective(
        subjectType: '${json['subjectType'] ?? ''}',
        subjectId: '${json['subjectId'] ?? ''}',
        purpose: '${json['purpose'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        expiresAt: '${json['expiresAt'] ?? ''}',
        effective: json['effective'] == true,
        recordedAt: '${json['recordedAt'] ?? ''}',
      );
}

class ConsentMediaDeletion {
  const ConsentMediaDeletion({
    required this.id,
    this.subjectType = '',
    this.subjectId = '',
    this.purpose = '',
    this.status = '',
    this.requestedAt = '',
    this.completedAt = '',
    this.completedBy = '',
  });

  final String id;
  final String subjectType;
  final String subjectId;
  final String purpose;
  final String status;
  final String requestedAt;
  final String completedAt;
  final String completedBy;

  factory ConsentMediaDeletion.fromJson(Map<String, Object?> json) => ConsentMediaDeletion(
        id: '${json['id'] ?? ''}',
        subjectType: '${json['subjectType'] ?? ''}',
        subjectId: '${json['subjectId'] ?? ''}',
        purpose: '${json['purpose'] ?? ''}',
        status: '${json['status'] ?? ''}',
        requestedAt: '${json['requestedAt'] ?? ''}',
        completedAt: '${json['completedAt'] ?? ''}',
        completedBy: '${json['completedBy'] ?? ''}',
      );
}

class ConsentDSRExport {
  const ConsentDSRExport({required this.id, this.name = '', this.note = '', this.at = '', this.by = ''});

  final String id;
  final String name;
  final String note;
  final String at;
  final String by;

  factory ConsentDSRExport.fromJson(Map<String, Object?> json) => ConsentDSRExport(
        id: '${json['id'] ?? ''}',
        name: '${json['name'] ?? ''}',
        note: '${json['note'] ?? ''}',
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

class ConsentDSREvent {
  const ConsentDSREvent({required this.id, this.action = '', this.note = '', this.at = '', this.by = ''});

  final String id;
  final String action;
  final String note;
  final String at;
  final String by;

  factory ConsentDSREvent.fromJson(Map<String, Object?> json) => ConsentDSREvent(
        id: '${json['id'] ?? ''}',
        action: '${json['action'] ?? ''}',
        note: '${json['note'] ?? ''}',
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

class ConsentDataRequest {
  const ConsentDataRequest({
    required this.id,
    this.requester = '',
    this.requesterContact = '',
    this.subjectType = '',
    this.subjectId = '',
    this.kind = '',
    this.details = '',
    this.status = 'open',
    this.dueAt = '',
    this.requiredExports = const <String>[],
    this.exports = const <ConsentDSRExport>[],
    this.events = const <ConsentDSREvent>[],
    this.createdBy = '',
    this.createdAt = '',
  });

  final String id;
  final String requester;
  final String requesterContact;
  final String subjectType;
  final String subjectId;
  final String kind;
  final String details;
  final String status;
  final String dueAt;
  final List<String> requiredExports;
  final List<ConsentDSRExport> exports;
  final List<ConsentDSREvent> events;
  final String createdBy;
  final String createdAt;

  factory ConsentDataRequest.fromJson(Map<String, Object?> json) => ConsentDataRequest(
        id: '${json['id'] ?? ''}',
        requester: '${json['requester'] ?? ''}',
        requesterContact: '${json['requesterContact'] ?? ''}',
        subjectType: '${json['subjectType'] ?? ''}',
        subjectId: '${json['subjectId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        details: '${json['details'] ?? ''}',
        status: '${json['status'] ?? 'open'}',
        dueAt: '${json['dueAt'] ?? ''}',
        requiredExports: _stringList(json['requiredExports']),
        exports: [for (final item in _mapList(json['exports'])) ConsentDSRExport.fromJson(item)],
        events: [for (final item in _mapList(json['events'])) ConsentDSREvent.fromJson(item)],
        createdBy: '${json['createdBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class ConsentPolicyVersion {
  const ConsentPolicyVersion({
    required this.id,
    this.policyKey = '',
    this.title = '',
    this.body = '',
    this.version = 0,
    this.requiresAck = false,
    this.publishedBy = '',
    this.publishedAt = '',
  });

  final String id;
  final String policyKey;
  final String title;
  final String body;
  final int version;
  final bool requiresAck;
  final String publishedBy;
  final String publishedAt;

  factory ConsentPolicyVersion.fromJson(Map<String, Object?> json) => ConsentPolicyVersion(
        id: '${json['id'] ?? ''}',
        policyKey: '${json['policyKey'] ?? ''}',
        title: '${json['title'] ?? ''}',
        body: '${json['body'] ?? ''}',
        version: json['version'] is num ? (json['version'] as num).toInt() : int.tryParse('${json['version']}') ?? 0,
        requiresAck: json['requiresAck'] == true,
        publishedBy: '${json['publishedBy'] ?? ''}',
        publishedAt: '${json['publishedAt'] ?? ''}',
      );
}

class ConsentAcknowledgement {
  const ConsentAcknowledgement({
    required this.id,
    this.policyVersionId = '',
    this.actor = '',
    this.at = '',
    this.digest = '',
  });

  final String id;
  final String policyVersionId;
  final String actor;
  final String at;
  final String digest;

  factory ConsentAcknowledgement.fromJson(Map<String, Object?> json) => ConsentAcknowledgement(
        id: '${json['id'] ?? ''}',
        policyVersionId: '${json['policyVersionId'] ?? ''}',
        actor: '${json['actor'] ?? ''}',
        at: '${json['at'] ?? ''}',
        digest: '${json['digest'] ?? ''}',
      );
}

class ConsentLegalReview {
  const ConsentLegalReview({required this.id, this.decision = '', this.note = '', this.at = '', this.by = ''});

  final String id;
  final String decision;
  final String note;
  final String at;
  final String by;

  factory ConsentLegalReview.fromJson(Map<String, Object?> json) => ConsentLegalReview(
        id: '${json['id'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        note: '${json['note'] ?? ''}',
        at: '${json['at'] ?? ''}',
        by: '${json['by'] ?? ''}',
      );
}

class ConsentLegalTemplate {
  const ConsentLegalTemplate({
    required this.id,
    this.kind = '',
    this.title = '',
    this.body = '',
    this.version = 0,
    this.mergeFields = const <String>[],
    this.status = 'draft',
    this.reviews = const <ConsentLegalReview>[],
    this.createdBy = '',
    this.createdAt = '',
  });

  final String id;
  final String kind;
  final String title;
  final String body;
  final int version;
  final List<String> mergeFields;
  final String status;
  final List<ConsentLegalReview> reviews;
  final String createdBy;
  final String createdAt;

  factory ConsentLegalTemplate.fromJson(Map<String, Object?> json) => ConsentLegalTemplate(
        id: '${json['id'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        title: '${json['title'] ?? ''}',
        body: '${json['body'] ?? ''}',
        version: json['version'] is num ? (json['version'] as num).toInt() : int.tryParse('${json['version']}') ?? 0,
        mergeFields: _stringList(json['mergeFields']),
        status: '${json['status'] ?? 'draft'}',
        reviews: [for (final item in _mapList(json['reviews'])) ConsentLegalReview.fromJson(item)],
        createdBy: '${json['createdBy'] ?? ''}',
        createdAt: '${json['createdAt'] ?? ''}',
      );
}

class ConsentOverview {
  const ConsentOverview({
    this.consents = const <ConsentRecord>[],
    this.effectiveConsents = const <ConsentEffective>[],
    this.mediaDeletions = const <ConsentMediaDeletion>[],
    this.dsrRequests = const <ConsentDataRequest>[],
    this.policies = const <ConsentPolicyVersion>[],
    this.acknowledgements = const <ConsentAcknowledgement>[],
    this.unacknowledged = const <ConsentPolicyVersion>[],
    this.legalTemplates = const <ConsentLegalTemplate>[],
    this.accessCount = 0,
    this.auditCount = 0,
  });

  final List<ConsentRecord> consents;
  final List<ConsentEffective> effectiveConsents;
  final List<ConsentMediaDeletion> mediaDeletions;
  final List<ConsentDataRequest> dsrRequests;
  final List<ConsentPolicyVersion> policies;
  final List<ConsentAcknowledgement> acknowledgements;
  final List<ConsentPolicyVersion> unacknowledged;
  final List<ConsentLegalTemplate> legalTemplates;
  final int accessCount;
  final int auditCount;

  factory ConsentOverview.fromJson(Map<String, Object?> json) => ConsentOverview(
        consents: [for (final item in _mapList(json['consents'])) ConsentRecord.fromJson(item)],
        effectiveConsents: [for (final item in _mapList(json['effectiveConsents'])) ConsentEffective.fromJson(item)],
        mediaDeletions: [for (final item in _mapList(json['mediaDeletions'])) ConsentMediaDeletion.fromJson(item)],
        dsrRequests: [for (final item in _mapList(json['dsrRequests'])) ConsentDataRequest.fromJson(item)],
        policies: [for (final item in _mapList(json['policies'])) ConsentPolicyVersion.fromJson(item)],
        acknowledgements: [for (final item in _mapList(json['acknowledgements'])) ConsentAcknowledgement.fromJson(item)],
        unacknowledged: [for (final item in _mapList(json['unacknowledged'])) ConsentPolicyVersion.fromJson(item)],
        legalTemplates: [for (final item in _mapList(json['legalTemplates'])) ConsentLegalTemplate.fromJson(item)],
        accessCount: json['accessCount'] is num ? (json['accessCount'] as num).toInt() : 0,
        auditCount: json['auditCount'] is num ? (json['auditCount'] as num).toInt() : 0,
      );
}
