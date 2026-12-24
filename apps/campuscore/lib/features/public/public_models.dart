List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

int _intOf(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

/// Public site profile. When [published] is false the site is hidden from
/// public responses within the stated cache window.
class PublicSiteProfile {
  const PublicSiteProfile({
    this.nameEn = '',
    this.nameUr = '',
    this.taglineEn = '',
    this.taglineUr = '',
    this.published = false,
    this.publishedAt = '',
    this.unpublishedAt = '',
    this.cacheTtlSeconds = 300,
  });

  final String nameEn;
  final String nameUr;
  final String taglineEn;
  final String taglineUr;
  final bool published;
  final String publishedAt;
  final String unpublishedAt;
  final int cacheTtlSeconds;

  factory PublicSiteProfile.fromJson(Map<String, Object?> json) => PublicSiteProfile(
        nameEn: '${json['nameEn'] ?? ''}',
        nameUr: '${json['nameUr'] ?? ''}',
        taglineEn: '${json['taglineEn'] ?? ''}',
        taglineUr: '${json['taglineUr'] ?? ''}',
        published: json['published'] == true,
        publishedAt: '${json['publishedAt'] ?? ''}',
        unpublishedAt: '${json['unpublishedAt'] ?? ''}',
        cacheTtlSeconds: _intOf(json['cacheTtlSeconds']),
      );
}

/// One editable bilingual site page version.
class PublicPageVersion {
  const PublicPageVersion({
    required this.id,
    this.slug = '',
    this.titleEn = '',
    this.titleUr = '',
    this.bodyEn = '',
    this.bodyUr = '',
    this.version = 1,
    this.status = 'draft',
    this.updatedAt = '',
    this.updatedBy = '',
  });

  final String id;
  final String slug;
  final String titleEn;
  final String titleUr;
  final String bodyEn;
  final String bodyUr;
  final int version;
  final String status;
  final String updatedAt;
  final String updatedBy;

  factory PublicPageVersion.fromJson(Map<String, Object?> json) => PublicPageVersion(
        id: '${json['id'] ?? ''}',
        slug: '${json['slug'] ?? ''}',
        titleEn: '${json['titleEn'] ?? ''}',
        titleUr: '${json['titleUr'] ?? ''}',
        bodyEn: '${json['bodyEn'] ?? ''}',
        bodyUr: '${json['bodyUr'] ?? ''}',
        version: _intOf(json['version']),
        status: '${json['status'] ?? 'draft'}',
        updatedAt: '${json['updatedAt'] ?? ''}',
        updatedBy: '${json['updatedBy'] ?? ''}',
      );
}

class PublicLeadDocument {
  const PublicLeadDocument({
    this.name = '',
    this.mimeType = '',
    this.sizeBytes = 0,
    this.checksum = '',
  });

  final String name;
  final String mimeType;
  final int sizeBytes;
  final String checksum;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
        'checksum': checksum,
      };
}

/// One online admission submission that feeds the enquiry intake.
class PublicAdmissionLead {
  const PublicAdmissionLead({
    required this.id,
    this.reference = '',
    this.studentName = '',
    this.guardianName = '',
    this.guardianPhone = '',
    this.guardianEmail = '',
    this.classApplied = '',
    this.message = '',
    this.documents = const <PublicLeadDocument>[],
    this.source = 'website',
    this.stage = 'enquiry',
    this.flagged = false,
    this.flagReason = '',
    this.submittedAt = '',
  });

  final String id;
  final String reference;
  final String studentName;
  final String guardianName;
  final String guardianPhone;
  final String guardianEmail;
  final String classApplied;
  final String message;
  final List<PublicLeadDocument> documents;
  final String source;
  final String stage;
  final bool flagged;
  final String flagReason;
  final String submittedAt;

  factory PublicAdmissionLead.fromJson(Map<String, Object?> json) => PublicAdmissionLead(
        id: '${json['id'] ?? ''}',
        reference: '${json['reference'] ?? ''}',
        studentName: '${json['studentName'] ?? ''}',
        guardianName: '${json['guardianName'] ?? ''}',
        guardianPhone: '${json['guardianPhone'] ?? ''}',
        guardianEmail: '${json['guardianEmail'] ?? ''}',
        classApplied: '${json['classApplied'] ?? ''}',
        message: '${json['message'] ?? ''}',
        documents: [for (final item in _mapList(json['documents'])) PublicLeadDocument(
          name: '${item['name'] ?? ''}',
          mimeType: '${item['mimeType'] ?? ''}',
          sizeBytes: _intOf(item['sizeBytes']),
          checksum: '${item['checksum'] ?? ''}',
        )],
        source: '${json['source'] ?? 'website'}',
        stage: '${json['stage'] ?? 'enquiry'}',
        flagged: json['flagged'] == true,
        flagReason: '${json['flagReason'] ?? ''}',
        submittedAt: '${json['submittedAt'] ?? ''}',
      );
}

class PublicFeeLine {
  const PublicFeeLine({this.head = '', this.amountMinor = 0});

  final String head;
  final int amountMinor;

  factory PublicFeeLine.fromJson(Map<String, Object?> json) => PublicFeeLine(
        head: '${json['head'] ?? ''}',
        amountMinor: _intOf(json['amountMinor']),
      );
}

class PublicFeeClassRow {
  const PublicFeeClassRow({this.className = '', this.items = const <PublicFeeLine>[], this.totalMinor = 0});

  final String className;
  final List<PublicFeeLine> items;
  final int totalMinor;

  factory PublicFeeClassRow.fromJson(Map<String, Object?> json) => PublicFeeClassRow(
        className: '${json['className'] ?? ''}',
        items: [for (final item in _mapList(json['items'])) PublicFeeLine.fromJson(item)],
        totalMinor: _intOf(json['totalMinor']),
      );
}

/// One version of the public fee disclosure tied to a fee-change reference.
class PublicFeeDisclosure {
  const PublicFeeDisclosure({
    required this.id,
    this.version = 1,
    this.effectiveFrom = '',
    this.currency = '',
    this.rows = const <PublicFeeClassRow>[],
    this.approvalRef = '',
    this.status = 'draft',
    this.createdAt = '',
    this.createdBy = '',
    this.publishedAt = '',
    this.publishedBy = '',
  });

  final String id;
  final int version;
  final String effectiveFrom;
  final String currency;
  final List<PublicFeeClassRow> rows;
  final String approvalRef;
  final String status;
  final String createdAt;
  final String createdBy;
  final String publishedAt;
  final String publishedBy;

  factory PublicFeeDisclosure.fromJson(Map<String, Object?> json) => PublicFeeDisclosure(
        id: '${json['id'] ?? ''}',
        version: _intOf(json['version']),
        effectiveFrom: '${json['effectiveFrom'] ?? ''}',
        currency: '${json['currency'] ?? ''}',
        rows: [for (final item in _mapList(json['rows'])) PublicFeeClassRow.fromJson(item)],
        approvalRef: '${json['approvalRef'] ?? ''}',
        status: '${json['status'] ?? 'draft'}',
        createdAt: '${json['createdAt'] ?? ''}',
        createdBy: '${json['createdBy'] ?? ''}',
        publishedAt: '${json['publishedAt'] ?? ''}',
        publishedBy: '${json['publishedBy'] ?? ''}',
      );
}

class PublicResultSubject {
  const PublicResultSubject({this.name = '', this.maxMarksX100 = 0, this.marksX100 = 0});

  final String name;
  final int maxMarksX100;
  final int marksX100;

  Map<String, Object?> toJson() => <String, Object?>{
        'name': name,
        'maxMarksX100': maxMarksX100,
        'marksX100': marksX100,
      };

  factory PublicResultSubject.fromJson(Map<String, Object?> json) => PublicResultSubject(
        name: '${json['name'] ?? ''}',
        maxMarksX100: _intOf(json['maxMarksX100']),
        marksX100: _intOf(json['marksX100']),
      );
}

/// A published result view. It never contains guardian, contact or date of birth.
class PublicResultView {
  const PublicResultView({
    this.rollNumber = '',
    this.studentName = '',
    this.classLabel = '',
    this.term = '',
    this.subjects = const <PublicResultSubject>[],
    this.percentageX100 = 0,
    this.grade = '',
    this.publishedAt = '',
  });

  final String rollNumber;
  final String studentName;
  final String classLabel;
  final String term;
  final List<PublicResultSubject> subjects;
  final int percentageX100;
  final String grade;
  final String publishedAt;

  factory PublicResultView.fromJson(Map<String, Object?> json) => PublicResultView(
        rollNumber: '${json['rollNumber'] ?? ''}',
        studentName: '${json['studentName'] ?? ''}',
        classLabel: '${json['classLabel'] ?? ''}',
        term: '${json['term'] ?? ''}',
        subjects: [for (final item in _mapList(json['subjects'])) PublicResultSubject.fromJson(item)],
        percentageX100: _intOf(json['percentageX100']),
        grade: '${json['grade'] ?? ''}',
        publishedAt: '${json['publishedAt'] ?? ''}',
      );
}

/// One public QR verification credential. The verify token is shown once at
/// issue and is never returned again.
class PublicCredential {
  const PublicCredential({
    required this.id,
    this.credRef = '',
    this.kind = '',
    this.status = 'active',
    this.issuedAt = '',
    this.issuedBy = '',
    this.expiresAt = '',
    this.revokedAt = '',
    this.revokedBy = '',
    this.revokeReason = '',
    this.verifyToken = '',
  });

  final String id;
  final String credRef;
  final String kind;
  final String status;
  final String issuedAt;
  final String issuedBy;
  final String expiresAt;
  final String revokedAt;
  final String revokedBy;
  final String revokeReason;
  final String verifyToken;

  factory PublicCredential.fromJson(Map<String, Object?> json) => PublicCredential(
        id: '${json['id'] ?? ''}',
        credRef: '${json['credRef'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        status: '${json['status'] ?? 'active'}',
        issuedAt: '${json['issuedAt'] ?? ''}',
        issuedBy: '${json['issuedBy'] ?? ''}',
        expiresAt: '${json['expiresAt'] ?? ''}',
        revokedAt: '${json['revokedAt'] ?? ''}',
        revokedBy: '${json['revokedBy'] ?? ''}',
        revokeReason: '${json['revokeReason'] ?? ''}',
        verifyToken: '${json['verifyToken'] ?? ''}',
      );
}

class PublicOverview {
  const PublicOverview({
    this.site = const PublicSiteProfile(),
    this.pages = const <PublicPageVersion>[],
    this.leads = const <PublicAdmissionLead>[],
    this.disclosures = const <PublicFeeDisclosure>[],
    this.results = const <PublicResultView>[],
    this.credentials = const <PublicCredential>[],
    this.generatedAt = '',
    this.auditCount = 0,
  });

  final PublicSiteProfile site;
  final List<PublicPageVersion> pages;
  final List<PublicAdmissionLead> leads;
  final List<PublicFeeDisclosure> disclosures;
  final List<PublicResultView> results;
  final List<PublicCredential> credentials;
  final String generatedAt;
  final int auditCount;

  factory PublicOverview.fromJson(Map<String, Object?> json) => PublicOverview(
        site: json['site'] is Map
            ? PublicSiteProfile.fromJson(Map<String, Object?>.from(json['site'] as Map))
            : const PublicSiteProfile(),
        pages: [for (final item in _mapList(json['pages'])) PublicPageVersion.fromJson(item)],
        leads: [for (final item in _mapList(json['leads'])) PublicAdmissionLead.fromJson(item)],
        disclosures: [for (final item in _mapList(json['disclosures'])) PublicFeeDisclosure.fromJson(item)],
        results: [for (final item in _mapList(json['results'])) PublicResultView.fromJson(item)],
        credentials: [for (final item in _mapList(json['credentials'])) PublicCredential.fromJson(item)],
        generatedAt: '${json['generatedAt'] ?? ''}',
        auditCount: _intOf(json['auditCount']),
      );
}
