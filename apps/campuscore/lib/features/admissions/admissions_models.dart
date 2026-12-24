/// Admissions pipeline models for FAM-01 (A-01 to A-05).
///
/// Money is integer minor units. Stage values match the server contract.
enum AdmissionStage {
  enquiry('enquiry', 'Enquiry', 'انکوائری'),
  test('test', 'Test', 'ٹیسٹ'),
  result('result', 'Result', 'نتیجہ'),
  admission('admission', 'Admission', 'داخلہ'),
  feePaid('fee_paid', 'Fee paid', 'فیس ادا'),
  lost('lost', 'Lost', 'ضائع');

  const AdmissionStage(this.wire, this.label, this.urdu);
  final String wire;
  final String label;
  final String urdu;

  String labelFor(bool isUrdu) => isUrdu ? urdu : label;

  static AdmissionStage fromWire(String value) => switch (value) {
        'test' => AdmissionStage.test,
        'result' => AdmissionStage.result,
        'admission' => AdmissionStage.admission,
        'fee_paid' => AdmissionStage.feePaid,
        'lost' => AdmissionStage.lost,
        _ => AdmissionStage.enquiry,
      };
}

/// The five mandatory stages in order. A forward move may only take the next one.
const List<AdmissionStage> admissionPipeline = [
  AdmissionStage.enquiry,
  AdmissionStage.test,
  AdmissionStage.result,
  AdmissionStage.admission,
  AdmissionStage.feePaid,
];

enum AdmissionSource {
  walkIn('walk_in', 'Walk-in', 'واک اِن'),
  phone('phone', 'Phone', 'فون'),
  whatsApp('whatsapp', 'WhatsApp', 'واٹس ایپ'),
  qrPoster('qr_poster', 'QR poster', 'کیو آر پوسٹر'),
  web('web', 'Web', 'ویب');

  const AdmissionSource(this.wire, this.label, this.urdu);
  final String wire;
  final String label;
  final String urdu;

  String labelFor(bool isUrdu) => isUrdu ? urdu : label;

  static AdmissionSource fromWire(String value) => switch (value) {
        'phone' => AdmissionSource.phone,
        'whatsapp' => AdmissionSource.whatsApp,
        'qr_poster' => AdmissionSource.qrPoster,
        'web' => AdmissionSource.web,
        _ => AdmissionSource.walkIn,
      };
}

class AdmissionEnquiry {
  const AdmissionEnquiry({
    required this.id,
    required this.reference,
    required this.childName,
    this.childNameUrdu = '',
    this.previousSchool = '',
    required this.guardianName,
    required this.guardianPhone,
    required this.source,
    required this.ownerUserId,
    required this.classLabel,
    this.academicYear = '',
    required this.stage,
    this.notes = '',
    this.familyId = '',
    this.lostReason = '',
    this.followUpAt,
    this.followUpNote = '',
    this.stageEnteredAt,
    this.revision = 1,
    this.operationId = '',
    required this.createdBy,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String reference;
  final String childName;
  final String childNameUrdu;
  final String previousSchool;
  final String guardianName;
  final String guardianPhone;
  final AdmissionSource source;
  final String ownerUserId;
  final String classLabel;
  final String academicYear;
  final AdmissionStage stage;
  final String notes;
  final String familyId;
  final String lostReason;
  final DateTime? followUpAt;
  final String followUpNote;
  final DateTime? stageEnteredAt;
  final int revision;
  final String operationId;
  final String createdBy;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory AdmissionEnquiry.fromJson(Map<String, Object?> raw) => AdmissionEnquiry(
        id: _text(raw['id']),
        reference: _text(raw['reference']),
        childName: _text(raw['childName']),
        childNameUrdu: _text(raw['childNameUrdu']),
        previousSchool: _text(raw['previousSchool']),
        guardianName: _text(raw['guardianName']),
        guardianPhone: _text(raw['guardianPhone']),
        source: AdmissionSource.fromWire(_text(raw['source'])),
        ownerUserId: _text(raw['ownerUserId']),
        classLabel: _text(raw['classLabel']),
        academicYear: _text(raw['academicYear']),
        stage: AdmissionStage.fromWire(_text(raw['stage'])),
        notes: _text(raw['notes']),
        familyId: _text(raw['familyId']),
        lostReason: _text(raw['lostReason']),
        followUpAt: _dateOrNull(raw['followUpAt']),
        followUpNote: _text(raw['followUpNote']),
        stageEnteredAt: _dateOrNull(raw['stageEnteredAt']),
        revision: _int(raw['revision'], 1),
        operationId: _text(raw['operationId']),
        createdBy: _text(raw['createdBy']),
        createdAt: _date(raw['createdAt']),
        updatedAt: _date(raw['updatedAt']),
      );
}

class AdmissionEnquiryDraft {
  const AdmissionEnquiryDraft({
    required this.childName,
    this.childNameUrdu = '',
    this.previousSchool = '',
    required this.guardianName,
    required this.guardianPhone,
    this.guardianCnic = '',
    required this.source,
    required this.classLabel,
    this.academicYear = '',
    this.notes = '',
    this.familyId = '',
    this.ownerUserId = '',
    this.operationId = '',
  });

  final String childName;
  final String childNameUrdu;
  final String previousSchool;
  final String guardianName;
  final String guardianPhone;
  final String guardianCnic;
  final AdmissionSource source;
  final String classLabel;
  final String academicYear;
  final String notes;
  final String familyId;
  final String ownerUserId;
  final String operationId;

  AdmissionEnquiryDraft copyWith({String? familyId, String? operationId}) =>
      AdmissionEnquiryDraft(
        childName: childName,
        childNameUrdu: childNameUrdu,
        previousSchool: previousSchool,
        guardianName: guardianName,
        guardianPhone: guardianPhone,
        guardianCnic: guardianCnic,
        source: source,
        classLabel: classLabel,
        academicYear: academicYear,
        notes: notes,
        familyId: familyId ?? this.familyId,
        ownerUserId: ownerUserId,
        operationId: operationId ?? this.operationId,
      );

  Map<String, Object?> toJson() => {
        'childName': childName.trim(),
        if (childNameUrdu.trim().isNotEmpty) 'childNameUrdu': childNameUrdu.trim(),
        if (previousSchool.trim().isNotEmpty) 'previousSchool': previousSchool.trim(),
        'guardianName': guardianName.trim(),
        'guardianPhone': guardianPhone.trim(),
        if (guardianCnic.trim().isNotEmpty) 'guardianCnic': guardianCnic.trim(),
        'source': source.wire,
        'classLabel': classLabel.trim(),
        if (academicYear.trim().isNotEmpty) 'academicYear': academicYear.trim(),
        if (notes.trim().isNotEmpty) 'notes': notes.trim(),
        if (familyId.trim().isNotEmpty) 'familyId': familyId.trim(),
        if (ownerUserId.trim().isNotEmpty) 'ownerUserId': ownerUserId.trim(),
        if (operationId.trim().isNotEmpty) 'operationId': operationId.trim(),
      };

  factory AdmissionEnquiryDraft.fromJson(Map<String, Object?> raw) => AdmissionEnquiryDraft(
        childName: _text(raw['childName']),
        childNameUrdu: _text(raw['childNameUrdu']),
        previousSchool: _text(raw['previousSchool']),
        guardianName: _text(raw['guardianName']),
        guardianPhone: _text(raw['guardianPhone']),
        guardianCnic: _text(raw['guardianCnic']),
        source: AdmissionSource.fromWire(_text(raw['source'])),
        classLabel: _text(raw['classLabel']),
        academicYear: _text(raw['academicYear']),
        notes: _text(raw['notes']),
        familyId: _text(raw['familyId']),
        ownerUserId: _text(raw['ownerUserId']),
        operationId: _text(raw['operationId']),
      );
}

class AdmissionStageEvent {
  const AdmissionStageEvent({
    required this.id,
    required this.enquiryId,
    required this.fromStage,
    required this.toStage,
    required this.reason,
    required this.actorUserId,
    required this.occurredAt,
  });

  final String id;
  final String enquiryId;
  final String fromStage;
  final String toStage;
  final String reason;
  final String actorUserId;
  final DateTime occurredAt;

  factory AdmissionStageEvent.fromJson(Map<String, Object?> raw) => AdmissionStageEvent(
        id: _text(raw['id']),
        enquiryId: _text(raw['enquiryId']),
        fromStage: _text(raw['fromStage']),
        toStage: _text(raw['toStage']),
        reason: _text(raw['reason']),
        actorUserId: _text(raw['actorUserId']),
        occurredAt: _date(raw['occurredAt']),
      );
}

class AdmissionScoreEntry {
  const AdmissionScoreEntry({
    required this.id,
    required this.enquiryId,
    required this.kind,
    required this.scoreX100,
    this.deviceId = '',
    required this.enteredBy,
    this.operationId = '',
    required this.enteredAt,
  });

  final String id;
  final String enquiryId;
  final String kind;
  final int scoreX100;
  final String deviceId;
  final String enteredBy;
  final String operationId;
  final DateTime enteredAt;

  factory AdmissionScoreEntry.fromJson(Map<String, Object?> raw) => AdmissionScoreEntry(
        id: _text(raw['id']),
        enquiryId: _text(raw['enquiryId']),
        kind: _text(raw['kind']),
        scoreX100: _int(raw['scoreX100'], 0),
        deviceId: _text(raw['deviceId']),
        enteredBy: _text(raw['enteredBy']),
        operationId: _text(raw['operationId']),
        enteredAt: _date(raw['enteredAt']),
      );
}

class AdmissionMeritRow {
  const AdmissionMeritRow({
    required this.enquiryId,
    required this.reference,
    required this.childName,
    required this.classLabel,
    required this.testAvgX100,
    required this.interviewAvgX100,
    required this.totalX100,
    required this.entries,
    this.blind = false,
  });

  final String enquiryId;
  final String reference;
  final String childName;
  final String classLabel;
  final int testAvgX100;
  final int interviewAvgX100;
  final int totalX100;
  final int entries;
  final bool blind;

  factory AdmissionMeritRow.fromJson(Map<String, Object?> raw) => AdmissionMeritRow(
        enquiryId: _text(raw['enquiryId']),
        reference: _text(raw['reference']),
        childName: _text(raw['childName']),
        classLabel: _text(raw['classLabel']),
        testAvgX100: _int(raw['testAvgX100'], 0),
        interviewAvgX100: _int(raw['interviewAvgX100'], 0),
        totalX100: _int(raw['totalX100'], 0),
        entries: _int(raw['entries'], 0),
        blind: raw['blind'] == true,
      );
}

/// FAM-02 (A-06): checklist item and accepted document metadata.
class AdmissionChecklistItem {
  const AdmissionChecklistItem({required this.kind, required this.present});
  final String kind;
  final bool present;

  factory AdmissionChecklistItem.fromJson(Map<String, Object?> raw) =>
      AdmissionChecklistItem(kind: _text(raw['kind']), present: raw['present'] == true);
}

class AdmissionOcrField {
  const AdmissionOcrField({required this.field, required this.value, this.confidence = 0, this.confirmed = false});
  final String field;
  final String value;
  final int confidence;
  final bool confirmed;

  factory AdmissionOcrField.fromJson(Map<String, Object?> raw) => AdmissionOcrField(
        field: _text(raw['field']),
        value: _text(raw['value']),
        confidence: _int(raw['confidence'], 0),
        confirmed: raw['confirmed'] == true,
      );

  Map<String, Object?> toJson() => {
        'field': field,
        'value': value,
        'confidence': confidence,
        'confirmed': confirmed,
      };
}

class AdmissionDocumentRecord {
  const AdmissionDocumentRecord({
    required this.id,
    required this.enquiryId,
    required this.kind,
    required this.fileName,
    required this.fileHash,
    this.ocrFields = const [],
    this.checked = false,
    this.confirmedBy = '',
    this.confirmedAt,
  });
  final String id;
  final String enquiryId;
  final String kind;
  final String fileName;
  final String fileHash;
  final List<AdmissionOcrField> ocrFields;
  final bool checked;
  final String confirmedBy;
  final DateTime? confirmedAt;

  factory AdmissionDocumentRecord.fromJson(Map<String, Object?> raw) => AdmissionDocumentRecord(
        id: _text(raw['id']),
        enquiryId: _text(raw['enquiryId']),
        kind: _text(raw['kind']),
        fileName: _text(raw['fileName']),
        fileHash: _text(raw['fileHash']),
        ocrFields: [
          if (raw['ocrFields'] is List)
            for (final item in raw['ocrFields'] as List)
              if (item is Map) AdmissionOcrField.fromJson(Map<String, Object?>.from(item)),
        ],
        checked: raw['checked'] == true,
        confirmedBy: _text(raw['confirmedBy']),
        confirmedAt: _dateOrNull(raw['confirmedAt']),
      );
}

class AdmissionDocumentChecklist {
  const AdmissionDocumentChecklist({
    required this.enquiryId,
    this.items = const [],
    this.documents = const [],
    this.complete = false,
  });
  final String enquiryId;
  final List<AdmissionChecklistItem> items;
  final List<AdmissionDocumentRecord> documents;
  final bool complete;

  factory AdmissionDocumentChecklist.fromJson(Map<String, Object?> raw) => AdmissionDocumentChecklist(
        enquiryId: _text(raw['enquiryId']),
        items: [
          if (raw['items'] is List)
            for (final item in raw['items'] as List)
              if (item is Map) AdmissionChecklistItem.fromJson(Map<String, Object?>.from(item)),
        ],
        documents: [
          if (raw['documents'] is List)
            for (final item in raw['documents'] as List)
              if (item is Map) AdmissionDocumentRecord.fromJson(Map<String, Object?>.from(item)),
        ],
        complete: raw['complete'] == true,
      );
}

/// FAM-02 (A-07): editable merit rule and published snapshot.
class AdmissionMeritRule {
  const AdmissionMeritRule({
    this.testWeight = 50,
    this.interviewWeight = 50,
    this.tieBreak = 'name_reference',
    this.blindMarking = false,
    this.revision = 1,
    this.updatedBy = '',
    this.updatedAt,
    this.publishedAt,
    this.publishedBy = '',
  });
  final int testWeight;
  final int interviewWeight;
  final String tieBreak;
  final bool blindMarking;
  final int revision;
  final String updatedBy;
  final DateTime? updatedAt;
  final DateTime? publishedAt;
  final String publishedBy;

  bool get published => publishedAt != null;

  Map<String, Object?> toJson() => {
        'testWeight': testWeight,
        'interviewWeight': interviewWeight,
        'tieBreak': tieBreak,
        'blindMarking': blindMarking,
      };

  factory AdmissionMeritRule.fromJson(Map<String, Object?> raw) => AdmissionMeritRule(
        testWeight: _int(raw['testWeight'], 50),
        interviewWeight: _int(raw['interviewWeight'], 50),
        tieBreak: _text(raw['tieBreak']).isEmpty ? 'name_reference' : _text(raw['tieBreak']),
        blindMarking: raw['blindMarking'] == true,
        revision: _int(raw['revision'], 1),
        updatedBy: _text(raw['updatedBy']),
        updatedAt: _dateOrNull(raw['updatedAt']),
        publishedAt: _dateOrNull(raw['publishedAt']),
        publishedBy: _text(raw['publishedBy']),
      );
}

class AdmissionPublishedMerit {
  const AdmissionPublishedMerit({
    required this.version,
    required this.publishedBy,
    required this.publishedAt,
    required this.rule,
    this.rows = const [],
  });
  final int version;
  final String publishedBy;
  final DateTime publishedAt;
  final AdmissionMeritRule rule;
  final List<AdmissionMeritRow> rows;

  factory AdmissionPublishedMerit.fromJson(Map<String, Object?> raw) => AdmissionPublishedMerit(
        version: _int(raw['version'], 0),
        publishedBy: _text(raw['publishedBy']),
        publishedAt: _date(raw['publishedAt']),
        rule: raw['rule'] is Map
            ? AdmissionMeritRule.fromJson(Map<String, Object?>.from(raw['rule'] as Map))
            : const AdmissionMeritRule(),
        rows: [
          if (raw['rows'] is List)
            for (final item in raw['rows'] as List)
              if (item is Map) AdmissionMeritRow.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

/// FAM-02 (A-08): seat counter and timed waitlist offers.
class AdmissionWaitlistEntry {
  const AdmissionWaitlistEntry({
    required this.id,
    required this.enquiryId,
    required this.reference,
    required this.childName,
    required this.classLabel,
    required this.status,
    this.offeredAt,
    this.expiresAt,
    this.acceptedAt,
  });
  final String id;
  final String enquiryId;
  final String reference;
  final String childName;
  final String classLabel;
  final String status;
  final DateTime? offeredAt;
  final DateTime? expiresAt;
  final DateTime? acceptedAt;

  bool get activeOffer => status == 'offered';

  factory AdmissionWaitlistEntry.fromJson(Map<String, Object?> raw) => AdmissionWaitlistEntry(
        id: _text(raw['id']),
        enquiryId: _text(raw['enquiryId']),
        reference: _text(raw['reference']),
        childName: _text(raw['childName']),
        classLabel: _text(raw['classLabel']),
        status: _text(raw['status']),
        offeredAt: _dateOrNull(raw['offeredAt']),
        expiresAt: _dateOrNull(raw['expiresAt']),
        acceptedAt: _dateOrNull(raw['acceptedAt']),
      );
}

class AdmissionSeatSummary {
  const AdmissionSeatSummary({
    required this.classLabel,
    required this.capacity,
    required this.occupied,
    required this.available,
    this.waitlist = const [],
  });
  final String classLabel;
  final int capacity;
  final int occupied;
  final int available;
  final List<AdmissionWaitlistEntry> waitlist;

  factory AdmissionSeatSummary.fromJson(Map<String, Object?> raw) => AdmissionSeatSummary(
        classLabel: _text(raw['classLabel']),
        capacity: _int(raw['capacity'], 0),
        occupied: _int(raw['occupied'], 0),
        available: _int(raw['available'], 0),
        waitlist: [
          if (raw['waitlist'] is List)
            for (final item in raw['waitlist'] as List)
              if (item is Map) AdmissionWaitlistEntry.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

/// FAM-02 (A-11): advisory screening result.
class AdmissionScreeningFlag {
  const AdmissionScreeningFlag({
    required this.code,
    required this.severity,
    required this.message,
    this.score = 0,
    this.evidence = '',
    this.matchedEnquiryIds = const [],
  });
  final String code;
  final String severity;
  final String message;
  final int score;
  final String evidence;
  final List<String> matchedEnquiryIds;

  factory AdmissionScreeningFlag.fromJson(Map<String, Object?> raw) => AdmissionScreeningFlag(
        code: _text(raw['code']),
        severity: _text(raw['severity']),
        message: _text(raw['message']),
        score: _int(raw['score'], 0),
        evidence: _text(raw['evidence']),
        matchedEnquiryIds: [
          if (raw['matchedEnquiryIds'] is List)
            for (final item in raw['matchedEnquiryIds'] as List) '$item',
        ],
      );
}

class AdmissionScreeningResult {
  const AdmissionScreeningResult({
    required this.id,
    this.enquiryId = '',
    required this.childName,
    this.childDob = '',
    this.guardianPhone = '',
    this.flags = const [],
    this.riskScore = 0,
    this.checkedBy = '',
    this.checkedAt,
  });
  final String id;
  final String enquiryId;
  final String childName;
  final String childDob;
  final String guardianPhone;
  final List<AdmissionScreeningFlag> flags;
  final int riskScore;
  final String checkedBy;
  final DateTime? checkedAt;

  factory AdmissionScreeningResult.fromJson(Map<String, Object?> raw) => AdmissionScreeningResult(
        id: _text(raw['id']),
        enquiryId: _text(raw['enquiryId']),
        childName: _text(raw['childName']),
        childDob: _text(raw['childDob']),
        guardianPhone: _text(raw['guardianPhone']),
        flags: [
          if (raw['flags'] is List)
            for (final item in raw['flags'] as List)
              if (item is Map) AdmissionScreeningFlag.fromJson(Map<String, Object?>.from(item)),
        ],
        riskScore: _int(raw['riskScore'], 0),
        checkedBy: _text(raw['checkedBy']),
        checkedAt: _dateOrNull(raw['checkedAt']),
      );
}

class AdmissionFamilyGuardian {
  const AdmissionFamilyGuardian({
    required this.displayName,
    this.phoneE164 = '',
    this.cnicHash = '',
    this.relationship = '',
  });

  final String displayName;
  final String phoneE164;
  final String cnicHash;
  final String relationship;

  factory AdmissionFamilyGuardian.fromJson(Map<String, Object?> raw) => AdmissionFamilyGuardian(
        displayName: _text(raw['displayName']),
        phoneE164: _text(raw['phoneE164']),
        cnicHash: _text(raw['cnicHash']),
        relationship: _text(raw['relationship']),
      );
}

class AdmissionFamily {
  const AdmissionFamily({
    required this.id,
    required this.name,
    required this.phoneE164,
    this.cnicHash = '',
    this.address = '',
    this.guardians = const <AdmissionFamilyGuardian>[],
  });

  final String id;
  final String name;
  final String phoneE164;
  final String cnicHash;
  final String address;
  final List<AdmissionFamilyGuardian> guardians;

  factory AdmissionFamily.fromJson(Map<String, Object?> raw) {
    final rawGuardians = raw['guardians'];
    return AdmissionFamily(
      id: _text(raw['id']),
      name: _text(raw['name']),
      phoneE164: _text(raw['phoneE164']),
      cnicHash: _text(raw['cnicHash']),
      address: _text(raw['address']),
      guardians: [
        if (rawGuardians is List)
          for (final item in rawGuardians)
            if (item is Map)
              AdmissionFamilyGuardian.fromJson(Map<String, Object?>.from(item)),
      ],
    );
  }
}

class AdmissionFamilyMatch {
  const AdmissionFamilyMatch({required this.family, required this.reasons, required this.score});

  final AdmissionFamily family;
  final List<String> reasons;
  final int score;

  factory AdmissionFamilyMatch.fromJson(Map<String, Object?> raw) {
    final reasons = raw['reasons'];
    return AdmissionFamilyMatch(
      family: AdmissionFamily.fromJson(
        raw['family'] is Map ? Map<String, Object?>.from(raw['family'] as Map) : const {},
      ),
      reasons: [
        if (reasons is List)
          for (final item in reasons) '$item',
      ],
      score: _int(raw['score'], 0),
    );
  }
}

class AdmissionQuoteLine {
  const AdmissionQuoteLine({
    required this.name,
    required this.frequency,
    required this.amountMinor,
  });

  final String name;
  final String frequency;
  final int amountMinor;

  factory AdmissionQuoteLine.fromJson(Map<String, Object?> raw) => AdmissionQuoteLine(
        name: _text(raw['name']),
        frequency: _text(raw['frequency']),
        amountMinor: _int(raw['amountMinor'], 0),
      );
}

class AdmissionQuote {
  const AdmissionQuote({
    required this.classLabel,
    required this.currency,
    required this.lines,
    required this.monthlyMinor,
    required this.oneTimeMinor,
    required this.discountPercent,
    required this.discountMinor,
    required this.payableMonthlyMinor,
    required this.payableOneTimeMinor,
    required this.whatsAppText,
    required this.generatedAt,
  });

  final String classLabel;
  final String currency;
  final List<AdmissionQuoteLine> lines;
  final int monthlyMinor;
  final int oneTimeMinor;
  final int discountPercent;
  final int discountMinor;
  final int payableMonthlyMinor;
  final int payableOneTimeMinor;
  final String whatsAppText;
  final DateTime generatedAt;

  factory AdmissionQuote.fromJson(Map<String, Object?> raw) {
    final rawLines = raw['lines'];
    return AdmissionQuote(
      classLabel: _text(raw['classLabel']),
      currency: _text(raw['currency']).isEmpty ? 'PKR' : _text(raw['currency']),
      lines: [
        if (rawLines is List)
          for (final item in rawLines)
            if (item is Map) AdmissionQuoteLine.fromJson(Map<String, Object?>.from(item)),
      ],
      monthlyMinor: _int(raw['monthlyMinor'], 0),
      oneTimeMinor: _int(raw['oneTimeMinor'], 0),
      discountPercent: _int(raw['discountPercent'], 0),
      discountMinor: _int(raw['discountMinor'], 0),
      payableMonthlyMinor: _int(raw['payableMonthlyMinor'], 0),
      payableOneTimeMinor: _int(raw['payableOneTimeMinor'], 0),
      whatsAppText: _text(raw['whatsappText']),
      generatedAt: _date(raw['generatedAt']),
    );
  }

  Map<String, Object?> toCacheJson() => {
        'classLabel': classLabel,
        'currency': currency,
        'lines': [for (final l in lines) {'name': l.name, 'frequency': l.frequency, 'amountMinor': l.amountMinor}],
        'monthlyMinor': monthlyMinor,
        'oneTimeMinor': oneTimeMinor,
        'discountPercent': discountPercent,
        'discountMinor': discountMinor,
        'payableMonthlyMinor': payableMonthlyMinor,
        'payableOneTimeMinor': payableOneTimeMinor,
        'whatsappText': whatsAppText,
        'generatedAt': generatedAt.toUtc().toIso8601String(),
      };
}

class AdmissionPackItem {
  const AdmissionPackItem({required this.name, required this.quantity, this.note = ''});

  final String name;
  final int quantity;
  final String note;

  factory AdmissionPackItem.fromJson(Map<String, Object?> raw) => AdmissionPackItem(
        name: _text(raw['name']),
        quantity: _int(raw['quantity'], 1),
        note: _text(raw['note']),
      );

  Map<String, Object?> toJson() => {
        'name': name.trim(),
        'quantity': quantity,
        if (note.trim().isNotEmpty) 'note': note.trim(),
      };
}

class AdmissionPackConfig {
  const AdmissionPackConfig({
    required this.classLabel,
    required this.formPriceMinor,
    this.currency = 'PKR',
    this.books = const <AdmissionPackItem>[],
    this.uniforms = const <AdmissionPackItem>[],
  });

  final String classLabel;
  final int formPriceMinor;
  final String currency;
  final List<AdmissionPackItem> books;
  final List<AdmissionPackItem> uniforms;

  Map<String, Object?> toJson() => {
        'classLabel': classLabel.trim(),
        'formPriceMinor': formPriceMinor,
        'currency': currency,
        'books': [for (final b in books) b.toJson()],
        'uniforms': [for (final u in uniforms) u.toJson()],
      };

  factory AdmissionPackConfig.fromJson(Map<String, Object?> raw) {
    List<AdmissionPackItem> items(Object? value) => [
          if (value is List)
            for (final item in value)
              if (item is Map) AdmissionPackItem.fromJson(Map<String, Object?>.from(item)),
        ];
    return AdmissionPackConfig(
      classLabel: _text(raw['classLabel']),
      formPriceMinor: _int(raw['formPriceMinor'], 0),
      currency: _text(raw['currency']).isEmpty ? 'PKR' : _text(raw['currency']),
      books: items(raw['books']),
      uniforms: items(raw['uniforms']),
    );
  }
}

class AdmissionPack {
  const AdmissionPack({
    this.enquiryId = '',
    this.reference = '',
    this.childName = '',
    this.childNameUrdu = '',
    this.previousSchool = '',
    this.guardianName = '',
    required this.classLabel,
    this.academicYear = '',
    required this.formPriceMinor,
    required this.currency,
    required this.books,
    required this.uniforms,
    required this.documentsChecklist,
    required this.declaration,
    required this.orderText,
    this.returnToken = '',
    this.trackingPayload = '',
  });

  final String enquiryId;
  final String reference;
  final String childName;
  final String childNameUrdu;
  final String previousSchool;
  final String guardianName;
  final String classLabel;
  final String academicYear;
  final int formPriceMinor;
  final String currency;
  final List<AdmissionPackItem> books;
  final List<AdmissionPackItem> uniforms;
  final List<String> documentsChecklist;
  final String declaration;
  final String orderText;
  final String returnToken;
  final String trackingPayload;

  factory AdmissionPack.fromJson(Map<String, Object?> raw) {
    List<AdmissionPackItem> items(Object? value) => [
          if (value is List)
            for (final item in value)
              if (item is Map) AdmissionPackItem.fromJson(Map<String, Object?>.from(item)),
        ];
    final checklist = raw['documentsChecklist'];
    return AdmissionPack(
      enquiryId: _text(raw['enquiryId']),
      reference: _text(raw['reference']),
      childName: _text(raw['childName']),
      childNameUrdu: _text(raw['childNameUrdu']),
      previousSchool: _text(raw['previousSchool']),
      guardianName: _text(raw['guardianName']),
      classLabel: _text(raw['classLabel']),
      academicYear: _text(raw['academicYear']),
      formPriceMinor: _int(raw['formPriceMinor'], 0),
      currency: _text(raw['currency']).isEmpty ? 'PKR' : _text(raw['currency']),
      books: items(raw['books']),
      uniforms: items(raw['uniforms']),
      documentsChecklist: [
        if (checklist is List)
          for (final item in checklist) '$item',
      ],
      declaration: _text(raw['declaration']),
      orderText: _text(raw['orderText']),
      returnToken: _text(raw['returnToken']),
      trackingPayload: _text(raw['trackingPayload']),
    );
  }
}

String formatAdmissionMinor(int minor, {String currency = 'PKR'}) {
  final sign = minor < 0 ? '-' : '';
  final abs = minor.abs();
  final major = abs ~/ 100;
  final cents = (abs % 100).toString().padLeft(2, '0');
  final grouped = major.toString().replaceAllMapped(
        RegExp(r'(\d)(?=(\d{3})+$)'),
        (m) => '${m[1]},',
      );
  return '$currency $sign$grouped.$cents';
}

/// One stage-SLA or follow-up reminder from the server.
class AdmissionReminder {
  const AdmissionReminder({
    required this.enquiryId,
    required this.reference,
    required this.childName,
    required this.classLabel,
    required this.stage,
    required this.dueAt,
    required this.overdue,
    required this.reason,
    required this.message,
    this.overdueMinutes = 0,
    this.followUpAt,
    this.followUpNote = '',
  });

  final String enquiryId;
  final String reference;
  final String childName;
  final String classLabel;
  final AdmissionStage stage;
  final DateTime dueAt;
  final bool overdue;
  final int overdueMinutes;
  final String reason;
  final String message;
  final DateTime? followUpAt;
  final String followUpNote;

  factory AdmissionReminder.fromJson(Map<String, Object?> raw) => AdmissionReminder(
        enquiryId: _text(raw['enquiryId']),
        reference: _text(raw['reference']),
        childName: _text(raw['childName']),
        classLabel: _text(raw['classLabel']),
        stage: AdmissionStage.fromWire(_text(raw['stage'])),
        dueAt: _date(raw['dueAt']),
        overdue: raw['overdue'] == true,
        overdueMinutes: _int(raw['overdueMinutes'], 0),
        reason: _text(raw['reason']),
        message: _text(raw['message']),
        followUpAt: _dateOrNull(raw['followUpAt']),
        followUpNote: _text(raw['followUpNote']),
      );
}

DateTime? _dateOrNull(Object? value) {
  final text = _text(value).trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toUtc();
}

String _text(Object? value) => value == null ? '' : '$value';

int _int(Object? value, int fallback) => value is num ? value.toInt() : fallback;

DateTime _date(Object? value) {
  final text = _text(value).trim();
  if (text.isEmpty) return DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  return DateTime.tryParse(text)?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}
