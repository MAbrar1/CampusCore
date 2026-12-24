import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'admissions_models.dart';

/// Thrown for any admission route failure. [code] is `offline` for transport
/// failures, `duplicate_phone` when the server refused a second record, and
/// the server error code otherwise.
class AdmissionsRepositoryException implements Exception {
  const AdmissionsRepositoryException(this.code, this.message, {this.existingReferences = const []});

  final String code;
  final String message;
  final List<String> existingReferences;

  bool get isOffline => code == 'offline';
  bool get isDuplicatePhone => code == 'duplicate_phone';

  @override
  String toString() => message;
}

abstract interface class AdmissionsRepository {
  Future<List<AdmissionEnquiry>> listEnquiries({String query = ''});
  Future<AdmissionEnquiry> createEnquiry(AdmissionEnquiryDraft draft);
  Future<AdmissionEnquiry> changeStage(String enquiryId, {required AdmissionStage toStage, required String reason});
  Future<AdmissionEnquiry> setFollowUp(String enquiryId, {DateTime? followUpAt, String note = ''});
  Future<AdmissionEnquiry> convertToAdmission(String enquiryId, {String reason = ''});
  Future<List<AdmissionReminder>> reminders();
  Future<List<AdmissionStageEvent>> stageHistory(String enquiryId);
  Future<List<AdmissionScoreEntry>> listScores(String enquiryId);
  Future<AdmissionScoreEntry> addScore(String enquiryId, {required String kind, required int scoreX100, String deviceId = '', String operationId = ''});
  Future<List<AdmissionMeritRow>> merit();
  Future<List<AdmissionFamilyMatch>> familyMatches({String phone = '', String cnic = '', String address = ''});
  Future<AdmissionFamily?> getFamily(String familyId);
  Future<AdmissionQuote> quote({required String classLabel, required bool sibling, required int scholarshipPercent});
  Future<AdmissionPack> admissionPack({String classLabel = '', String enquiryId = ''});
  Future<AdmissionPackConfig> savePackConfig(AdmissionPackConfig config);
}

/// FAM-02 rules and screening endpoints. Kept as a separate interface so the
/// FAM-01 repository fakes and offline queue stay unchanged.
abstract interface class AdmissionsRulesRepository {
  Future<AdmissionDocumentChecklist> documentChecklist(String enquiryId);
  Future<AdmissionDocumentRecord> confirmDocument(String enquiryId, {required String kind, required String fileName, required String fileHash, required List<AdmissionOcrField> ocrFields, required bool checked, String operationId = ''});
  Future<AdmissionMeritRule> meritRule();
  Future<List<AdmissionMeritRow>> merit();
  Future<AdmissionMeritRule> saveMeritRule(AdmissionMeritRule rule);
  Future<AdmissionPublishedMerit> publishMerit();
  Future<AdmissionPublishedMerit?> publishedMerit();
  Future<List<AdmissionSeatSummary>> seats();
  Future<AdmissionSeatSummary> setSeatCapacity(String classLabel, int seats);
  Future<AdmissionWaitlistEntry> addToWaitlist(String enquiryId, {String operationId = ''});
  Future<AdmissionWaitlistEntry> acceptOffer(String entryId);
  Future<AdmissionWaitlistEntry> declineOffer(String entryId);
  Future<AdmissionScreeningResult> screen({String enquiryId = '', String childName = '', String childDob = '', String guardianPhone = '', String familyId = '', String address = '', List<String> documentHashes = const [], String operationId = ''});
  Future<List<AdmissionScreeningResult>> listScreenings();
  Future<void> addSchoolNote({required String childName, String childDob = '', String guardianPhone = '', required String kind, required String detail});
}

class UnavailableAdmissionsRepository implements AdmissionsRepository {
  const UnavailableAdmissionsRepository();

  Never _unavailable() => throw const AdmissionsRepositoryException(
        'unavailable',
        'Admissions are not connected. Check the session and server address.',
      );

  @override
  Future<List<AdmissionEnquiry>> listEnquiries({String query = ''}) async => _unavailable();
  @override
  Future<AdmissionEnquiry> createEnquiry(AdmissionEnquiryDraft draft) async => _unavailable();
  @override
  Future<AdmissionEnquiry> changeStage(String enquiryId, {required AdmissionStage toStage, required String reason}) async => _unavailable();
  @override
  Future<AdmissionEnquiry> setFollowUp(String enquiryId, {DateTime? followUpAt, String note = ''}) async => _unavailable();
  @override
  Future<AdmissionEnquiry> convertToAdmission(String enquiryId, {String reason = ''}) async => _unavailable();
  @override
  Future<List<AdmissionReminder>> reminders() async => _unavailable();
  @override
  Future<List<AdmissionStageEvent>> stageHistory(String enquiryId) async => _unavailable();
  @override
  Future<List<AdmissionScoreEntry>> listScores(String enquiryId) async => _unavailable();
  @override
  Future<AdmissionScoreEntry> addScore(String enquiryId, {required String kind, required int scoreX100, String deviceId = '', String operationId = ''}) async => _unavailable();
  @override
  Future<List<AdmissionMeritRow>> merit() async => _unavailable();
  @override
  Future<List<AdmissionFamilyMatch>> familyMatches({String phone = '', String cnic = '', String address = ''}) async => _unavailable();
  @override
  Future<AdmissionFamily?> getFamily(String familyId) async => _unavailable();
  @override
  Future<AdmissionQuote> quote({required String classLabel, required bool sibling, required int scholarshipPercent}) async => _unavailable();
  @override
  Future<AdmissionPack> admissionPack({String classLabel = '', String enquiryId = ''}) async => _unavailable();
  @override
  Future<AdmissionPackConfig> savePackConfig(AdmissionPackConfig config) async => _unavailable();
}

class HttpAdmissionsRepository implements AdmissionsRepository, AdmissionsRulesRepository {
  HttpAdmissionsRepository({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  })  : _token = token,
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<List<AdmissionEnquiry>> listEnquiries({String query = ''}) async {
    final json = await _request('GET', '/v1/admissions/enquiries', <String, String>{
      'branchId': branchId,
      if (query.trim().isNotEmpty) 'query': query.trim(),
    });
    return _list(json['items'], AdmissionEnquiry.fromJson);
  }

  @override
  Future<AdmissionEnquiry> createEnquiry(AdmissionEnquiryDraft draft) async {
    final body = <String, Object?>{'branchId': branchId, ...draft.toJson()};
    final json = await _request('POST', '/v1/admissions/enquiries', const {}, body);
    return AdmissionEnquiry.fromJson(json);
  }

  @override
  Future<AdmissionEnquiry> changeStage(String enquiryId, {required AdmissionStage toStage, required String reason}) async {
    final json = await _request('POST', '/v1/admissions/enquiries/$enquiryId/stage', const {}, {
      'branchId': branchId,
      'toStage': toStage.wire,
      'reason': reason,
    });
    return AdmissionEnquiry.fromJson(json);
  }

  @override
  Future<AdmissionEnquiry> setFollowUp(String enquiryId, {DateTime? followUpAt, String note = ''}) async {
    final json = await _request('POST', '/v1/admissions/enquiries/$enquiryId/follow-up', const {}, {
      'branchId': branchId,
      'followUpAt': followUpAt?.toUtc().toIso8601String(),
      'note': note,
    });
    return AdmissionEnquiry.fromJson(json);
  }

  @override
  Future<AdmissionEnquiry> convertToAdmission(String enquiryId, {String reason = ''}) async {
    final json = await _request('POST', '/v1/admissions/enquiries/$enquiryId/convert', const {}, {
      'branchId': branchId,
      'reason': reason,
    });
    return AdmissionEnquiry.fromJson(json);
  }

  @override
  Future<List<AdmissionReminder>> reminders() async {
    final json = await _request('GET', '/v1/admissions/reminders', {'branchId': branchId});
    return _list(json['items'], AdmissionReminder.fromJson);
  }

  @override
  Future<List<AdmissionStageEvent>> stageHistory(String enquiryId) async {
    final json = await _request('GET', '/v1/admissions/enquiries/$enquiryId/history', {'branchId': branchId});
    return _list(json['items'], AdmissionStageEvent.fromJson);
  }

  @override
  Future<List<AdmissionScoreEntry>> listScores(String enquiryId) async {
    final json = await _request('GET', '/v1/admissions/enquiries/$enquiryId/scores', {'branchId': branchId});
    return _list(json['items'], AdmissionScoreEntry.fromJson);
  }

  @override
  Future<AdmissionScoreEntry> addScore(String enquiryId, {required String kind, required int scoreX100, String deviceId = '', String operationId = ''}) async {
    final json = await _request('POST', '/v1/admissions/enquiries/$enquiryId/scores', const {}, {
      'branchId': branchId,
      'kind': kind,
      'scoreX100': scoreX100,
      if (deviceId.isNotEmpty) 'deviceId': deviceId,
      if (operationId.isNotEmpty) 'operationId': operationId,
    });
    return AdmissionScoreEntry.fromJson(json);
  }

  @override
  Future<List<AdmissionMeritRow>> merit() async {
    final json = await _request('GET', '/v1/admissions/merit', {'branchId': branchId});
    return _list(json['items'], AdmissionMeritRow.fromJson);
  }

  @override
  Future<List<AdmissionFamilyMatch>> familyMatches({String phone = '', String cnic = '', String address = ''}) async {
    final json = await _request('GET', '/v1/admissions/family-matches', {
      'branchId': branchId,
      if (phone.trim().isNotEmpty) 'phone': phone.trim(),
      if (cnic.trim().isNotEmpty) 'cnic': cnic.trim(),
      if (address.trim().isNotEmpty) 'address': address.trim(),
    });
    return _list(json['items'], AdmissionFamilyMatch.fromJson);
  }

  @override
  Future<AdmissionFamily?> getFamily(String familyId) async {
    try {
      final json = await _request('GET', '/v1/admissions/families/$familyId', {'branchId': branchId});
      return AdmissionFamily.fromJson(json);
    } on AdmissionsRepositoryException catch (error) {
      if (error.code == 'not_found') return null;
      rethrow;
    }
  }

  @override
  Future<AdmissionQuote> quote({required String classLabel, required bool sibling, required int scholarshipPercent}) async {
    final json = await _request('POST', '/v1/admissions/quote', const {}, {
      'branchId': branchId,
      'classLabel': classLabel.trim(),
      'sibling': sibling,
      'scholarshipPercent': scholarshipPercent,
    });
    return AdmissionQuote.fromJson(json);
  }

  @override
  Future<AdmissionPack> admissionPack({String classLabel = '', String enquiryId = ''}) async {
    final json = await _request('GET', '/v1/admissions/pack', {
      'branchId': branchId,
      if (classLabel.trim().isNotEmpty) 'classLabel': classLabel.trim(),
      if (enquiryId.trim().isNotEmpty) 'enquiryId': enquiryId.trim(),
    });
    return AdmissionPack.fromJson(json);
  }

  @override
  Future<AdmissionPackConfig> savePackConfig(AdmissionPackConfig config) async {
    final json = await _request('PUT', '/v1/admissions/pack-config', const {}, {
      'branchId': branchId,
      ...config.toJson(),
    });
    return AdmissionPackConfig.fromJson(json);
  }

  @override
  Future<AdmissionDocumentChecklist> documentChecklist(String enquiryId) async {
    final json = await _request('GET', '/v1/admissions/enquiries/$enquiryId/documents', {'branchId': branchId});
    return AdmissionDocumentChecklist.fromJson(json);
  }

  @override
  Future<AdmissionDocumentRecord> confirmDocument(
    String enquiryId, {
    required String kind,
    required String fileName,
    required String fileHash,
    required List<AdmissionOcrField> ocrFields,
    required bool checked,
    String operationId = '',
  }) async {
    final json = await _request('POST', '/v1/admissions/enquiries/$enquiryId/documents', const {}, {
      'branchId': branchId,
      'kind': kind,
      'fileName': fileName,
      'fileHash': fileHash,
      'ocrFields': [
        for (final f in ocrFields) {'field': f.field, 'value': f.value, 'confidence': f.confidence, 'confirmed': f.confirmed},
      ],
      'checked': checked,
      'operationId': operationId,
    });
    return AdmissionDocumentRecord.fromJson(json);
  }

  @override
  Future<AdmissionMeritRule> meritRule() async {
    final json = await _request('GET', '/v1/admissions/merit-rule', {'branchId': branchId});
    return AdmissionMeritRule.fromJson(json);
  }

  @override
  Future<AdmissionMeritRule> saveMeritRule(AdmissionMeritRule rule) async {
    final json = await _request('PUT', '/v1/admissions/merit-rule', const {}, {'branchId': branchId, ...rule.toJson()});
    return AdmissionMeritRule.fromJson(json);
  }

  @override
  Future<AdmissionPublishedMerit> publishMerit() async {
    final json = await _request('POST', '/v1/admissions/merit/publish', const {}, {'branchId': branchId});
    return AdmissionPublishedMerit.fromJson(json);
  }

  @override
  Future<AdmissionPublishedMerit?> publishedMerit() async {
    final json = await _request('GET', '/v1/admissions/merit/published', {'branchId': branchId});
    if (json['published'] == false || json['version'] == null) return null;
    return AdmissionPublishedMerit.fromJson(json);
  }

  @override
  Future<List<AdmissionSeatSummary>> seats() async {
    final json = await _request('GET', '/v1/admissions/seats', {'branchId': branchId});
    return _list(json['items'], AdmissionSeatSummary.fromJson);
  }

  @override
  Future<AdmissionSeatSummary> setSeatCapacity(String classLabel, int seats) async {
    final json = await _request('PUT', '/v1/admissions/seats', const {}, {
      'branchId': branchId,
      'classLabel': classLabel,
      'seats': seats,
    });
    return AdmissionSeatSummary.fromJson(json);
  }

  @override
  Future<AdmissionWaitlistEntry> addToWaitlist(String enquiryId, {String operationId = ''}) async {
    final json = await _request('POST', '/v1/admissions/waitlist', const {}, {
      'branchId': branchId,
      'enquiryId': enquiryId,
      'operationId': operationId,
    });
    return AdmissionWaitlistEntry.fromJson(json);
  }

  @override
  Future<AdmissionWaitlistEntry> acceptOffer(String entryId) async {
    final json = await _request('POST', '/v1/admissions/waitlist/$entryId/accept', {'branchId': branchId}, const {});
    return AdmissionWaitlistEntry.fromJson(json);
  }

  @override
  Future<AdmissionWaitlistEntry> declineOffer(String entryId) async {
    final json = await _request('POST', '/v1/admissions/waitlist/$entryId/decline', {'branchId': branchId}, const {});
    return AdmissionWaitlistEntry.fromJson(json);
  }

  @override
  Future<AdmissionScreeningResult> screen({
    String enquiryId = '',
    String childName = '',
    String childDob = '',
    String guardianPhone = '',
    String familyId = '',
    String address = '',
    List<String> documentHashes = const [],
    String operationId = '',
  }) async {
    final json = await _request('POST', '/v1/admissions/screening', const {}, {
      'branchId': branchId,
      'enquiryId': enquiryId,
      'childName': childName,
      'childDob': childDob,
      'guardianPhone': guardianPhone,
      'familyId': familyId,
      'address': address,
      'documentHashes': documentHashes,
      'operationId': operationId,
    });
    return AdmissionScreeningResult.fromJson(json);
  }

  @override
  Future<List<AdmissionScreeningResult>> listScreenings() async {
    final json = await _request('GET', '/v1/admissions/screening', {'branchId': branchId});
    return _list(json['items'], AdmissionScreeningResult.fromJson);
  }

  @override
  Future<void> addSchoolNote({
    required String childName,
    String childDob = '',
    String guardianPhone = '',
    required String kind,
    required String detail,
  }) async {
    await _request('POST', '/v1/admissions/school-notes', const {}, {
      'branchId': branchId,
      'childName': childName,
      'childDob': childDob,
      'guardianPhone': guardianPhone,
      'kind': kind,
      'detail': detail,
    });
  }

  Future<Map<String, Object?>> _request(
    String method,
    String path,
    Map<String, String> query, [
    Map<String, Object?>? body,
  ]) async {
    final uri = baseUrl.resolve(path).replace(queryParameters: query.isEmpty ? null : query);
    try {
      final request = await _client.openUrl(method, uri).timeout(timeout);
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join().timeout(timeout);
      Map<String, Object?> decoded = const {};
      if (text.trim().isNotEmpty) {
        final raw = jsonDecode(text);
        if (raw is Map) decoded = Map<String, Object?>.from(raw);
      }
      if (response.statusCode >= 200 && response.statusCode < 300) return decoded;
      throw _error(response.statusCode, decoded);
    } on AdmissionsRepositoryException {
      rethrow;
    } on SocketException {
      throw const AdmissionsRepositoryException('offline', 'No connection. Saved work waits and sends when the server is reachable.');
    } on TimeoutException {
      throw const AdmissionsRepositoryException('offline', 'The server did not answer in time.');
    } on HttpException {
      throw const AdmissionsRepositoryException('offline', 'No connection. Saved work waits and sends when the server is reachable.');
    } on FormatException {
      throw const AdmissionsRepositoryException('bad_response', 'The server sent a reply that could not be read.');
    }
  }

  AdmissionsRepositoryException _error(int status, Map<String, Object?> body) {
    final code = '${body['code'] ?? (status == 403 ? 'denied' : 'error')}';
    final detail = '${body['detail'] ?? ''}'.trim();
    final message = detail.isNotEmpty
        ? detail
        : '${body['message'] ?? (status == 403 ? 'You do not have access to this action.' : 'The request failed (HTTP $status).')}';
    if (code == 'duplicate_phone') {
      final refs = <String>[];
      final existing = body['existingEnquiries'];
      if (existing is List) {
        for (final item in existing) {
          if (item is Map && item['reference'] != null) refs.add('${item['reference']}');
        }
      }
      return AdmissionsRepositoryException(code, message, existingReferences: refs);
    }
    return AdmissionsRepositoryException(code, message);
  }

  List<T> _list<T>(Object? raw, T Function(Map<String, Object?>) parse) => [
        if (raw is List)
          for (final item in raw)
            if (item is Map) parse(Map<String, Object?>.from(item)),
      ];
}

/// Storage for enquiries captured while offline. [WorkspaceAdmissionsQueueStore]
/// keeps them in `workspace_meta` so a restart does not lose them.
abstract interface class AdmissionsQueueStore {
  List<AdmissionEnquiryDraft> read();
  void write(List<AdmissionEnquiryDraft> drafts);
}

class MemoryAdmissionsQueueStore implements AdmissionsQueueStore {
  List<AdmissionEnquiryDraft> _drafts = const [];

  @override
  List<AdmissionEnquiryDraft> read() => List.unmodifiable(_drafts);

  @override
  void write(List<AdmissionEnquiryDraft> drafts) => _drafts = List.unmodifiable(drafts);
}

/// Storage for FAM-02 rule actions captured while offline. [WorkspaceAdmissionsRuleOutboxStore]
/// keeps them in `workspace_meta` so a restart keeps each operation id.
abstract interface class AdmissionsRuleOutboxStore {
  List<AdmissionQueuedRuleAction> read();
  void write(List<AdmissionQueuedRuleAction> actions);
}

class MemoryAdmissionsRuleOutboxStore implements AdmissionsRuleOutboxStore {
  List<AdmissionQueuedRuleAction> _actions = const [];

  @override
  List<AdmissionQueuedRuleAction> read() => List.unmodifiable(_actions);

  @override
  void write(List<AdmissionQueuedRuleAction> actions) => _actions = List.unmodifiable(actions);
}

enum AdmissionQueuedActionKind {
  confirmDocument('confirm_document'),
  waitlistAdd('waitlist_add'),
  waitlistAccept('waitlist_accept'),
  waitlistDecline('waitlist_decline'),
  screen('screen');

  const AdmissionQueuedActionKind(this.wire);
  final String wire;

  static AdmissionQueuedActionKind? fromWire(String value) {
    for (final kind in values) {
      if (kind.wire == value) return kind;
    }
    return null;
  }
}

/// One FAM-02 rule action waiting for the server. It keeps the operation id it
/// was first sent with, so replay cannot create a duplicate record.
class AdmissionQueuedRuleAction {
  const AdmissionQueuedRuleAction({
    required this.kind,
    required this.operationId,
    this.enquiryId = '',
    this.documentKind = '',
    this.fileName = '',
    this.fileHash = '',
    this.ocrFields = const [],
    this.checked = false,
    this.entryId = '',
    this.childName = '',
    this.childDob = '',
    this.guardianPhone = '',
    this.familyId = '',
    this.address = '',
    this.documentHashes = const [],
  });

  final AdmissionQueuedActionKind kind;
  final String operationId;
  final String enquiryId;
  final String documentKind;
  final String fileName;
  final String fileHash;
  final List<AdmissionOcrField> ocrFields;
  final bool checked;
  final String entryId;
  final String childName;
  final String childDob;
  final String guardianPhone;
  final String familyId;
  final String address;
  final List<String> documentHashes;

  Map<String, Object?> toJson() => {
        'kind': kind.wire,
        'operationId': operationId,
        if (enquiryId.isNotEmpty) 'enquiryId': enquiryId,
        if (documentKind.isNotEmpty) 'documentKind': documentKind,
        if (fileName.isNotEmpty) 'fileName': fileName,
        if (fileHash.isNotEmpty) 'fileHash': fileHash,
        if (ocrFields.isNotEmpty) 'ocrFields': [for (final field in ocrFields) field.toJson()],
        if (checked) 'checked': true,
        if (entryId.isNotEmpty) 'entryId': entryId,
        if (childName.isNotEmpty) 'childName': childName,
        if (childDob.isNotEmpty) 'childDob': childDob,
        if (guardianPhone.isNotEmpty) 'guardianPhone': guardianPhone,
        if (familyId.isNotEmpty) 'familyId': familyId,
        if (address.isNotEmpty) 'address': address,
        if (documentHashes.isNotEmpty) 'documentHashes': documentHashes,
      };

  factory AdmissionQueuedRuleAction.fromJson(Map<String, Object?> raw) {
    final kind = AdmissionQueuedActionKind.fromWire('${raw['kind'] ?? ''}');
    if (kind == null) {
      throw const FormatException('Unknown queued admission action');
    }
    return AdmissionQueuedRuleAction(
      kind: kind,
      operationId: '${raw['operationId'] ?? ''}',
      enquiryId: '${raw['enquiryId'] ?? ''}',
      documentKind: '${raw['documentKind'] ?? ''}',
      fileName: '${raw['fileName'] ?? ''}',
      fileHash: '${raw['fileHash'] ?? ''}',
      ocrFields: [
        if (raw['ocrFields'] is List)
          for (final item in raw['ocrFields'] as List)
            if (item is Map) AdmissionOcrField.fromJson(Map<String, Object?>.from(item)),
      ],
      checked: raw['checked'] == true,
      entryId: '${raw['entryId'] ?? ''}',
      childName: '${raw['childName'] ?? ''}',
      childDob: '${raw['childDob'] ?? ''}',
      guardianPhone: '${raw['guardianPhone'] ?? ''}',
      familyId: '${raw['familyId'] ?? ''}',
      address: '${raw['address'] ?? ''}',
      documentHashes: [
        if (raw['documentHashes'] is List)
          for (final item in raw['documentHashes'] as List) '$item',
      ],
    );
  }

  AdmissionQueuedRuleAction copyWith({String? operationId}) => AdmissionQueuedRuleAction(
        kind: kind,
        operationId: operationId ?? this.operationId,
        enquiryId: enquiryId,
        documentKind: documentKind,
        fileName: fileName,
        fileHash: fileHash,
        ocrFields: ocrFields,
        checked: checked,
        entryId: entryId,
        childName: childName,
        childDob: childDob,
        guardianPhone: guardianPhone,
        familyId: familyId,
        address: address,
        documentHashes: documentHashes,
      );
}

class AdmissionsQueue {
  AdmissionsQueue({
    required AdmissionsRepository repository,
    required this.store,
    AdmissionsRulesRepository? rulesRepository,
    AdmissionsRuleOutboxStore? rulesStore,
    String Function()? idGenerator,
  })  : repository = repository,
        rulesRepository = rulesRepository ??
            (repository is AdmissionsRulesRepository ? repository as AdmissionsRulesRepository : null),
        ruleStore = rulesStore ?? MemoryAdmissionsRuleOutboxStore(),
        _idGenerator = idGenerator ?? _defaultOperationId;

  final AdmissionsRepository repository;
  final AdmissionsQueueStore store;
  final AdmissionsRulesRepository? rulesRepository;
  final AdmissionsRuleOutboxStore ruleStore;
  final String Function() _idGenerator;
  static final Random _random = Random();

  List<AdmissionEnquiryDraft> get pending => store.read();
  List<AdmissionQueuedRuleAction> get pendingRules => ruleStore.read();
  int get pendingCount => store.read().length + ruleStore.read().length;

  Future<AdmissionsSubmitResult> submit(AdmissionEnquiryDraft draft) async {
    final operationId = draft.operationId.trim().isEmpty ? _idGenerator() : draft.operationId;
    final prepared = draft.copyWith(operationId: operationId);
    try {
      final enquiry = await repository.createEnquiry(prepared);
      return AdmissionsSubmitResult(enquiry: enquiry, queued: false);
    } on AdmissionsRepositoryException catch (error) {
      if (!error.isOffline) rethrow;
      final next = [...store.read(), prepared];
      store.write(next);
      return const AdmissionsSubmitResult(queued: true);
    }
  }

  Future<AdmissionDocumentRecord?> confirmDocument(
    String enquiryId, {
    required String kind,
    required String fileName,
    required String fileHash,
    required List<AdmissionOcrField> ocrFields,
    required bool checked,
    String operationId = '',
  }) =>
      _offlineOrQueue(
        suppliedOperationId: operationId,
        prefix: 'doc',
        send: (repo, op) => repo.confirmDocument(
          enquiryId,
          kind: kind,
          fileName: fileName,
          fileHash: fileHash,
          ocrFields: ocrFields,
          checked: checked,
          operationId: op,
        ),
        queueAction: (op) => AdmissionQueuedRuleAction(
          kind: AdmissionQueuedActionKind.confirmDocument,
          operationId: op,
          enquiryId: enquiryId,
          documentKind: kind,
          fileName: fileName,
          fileHash: fileHash,
          ocrFields: ocrFields,
          checked: checked,
        ),
      );

  Future<AdmissionWaitlistEntry?> addToWaitlist(String enquiryId, {String operationId = ''}) =>
      _offlineOrQueue(
        suppliedOperationId: operationId,
        prefix: 'wl',
        send: (repo, op) => repo.addToWaitlist(enquiryId, operationId: op),
        queueAction: (op) => AdmissionQueuedRuleAction(
          kind: AdmissionQueuedActionKind.waitlistAdd,
          operationId: op,
          enquiryId: enquiryId,
        ),
      );

  Future<AdmissionWaitlistEntry?> acceptOffer(String entryId, {String operationId = ''}) =>
      _offlineOrQueue(
        suppliedOperationId: operationId,
        prefix: 'wl-accept',
        send: (repo, _) => repo.acceptOffer(entryId),
        queueAction: (op) => AdmissionQueuedRuleAction(
          kind: AdmissionQueuedActionKind.waitlistAccept,
          operationId: op,
          entryId: entryId,
        ),
      );

  Future<AdmissionWaitlistEntry?> declineOffer(String entryId, {String operationId = ''}) =>
      _offlineOrQueue(
        suppliedOperationId: operationId,
        prefix: 'wl-decline',
        send: (repo, _) => repo.declineOffer(entryId),
        queueAction: (op) => AdmissionQueuedRuleAction(
          kind: AdmissionQueuedActionKind.waitlistDecline,
          operationId: op,
          entryId: entryId,
        ),
      );

  Future<AdmissionScreeningResult?> screen({
    String enquiryId = '',
    String childName = '',
    String childDob = '',
    String guardianPhone = '',
    String familyId = '',
    String address = '',
    List<String> documentHashes = const [],
    String operationId = '',
  }) =>
      _offlineOrQueue(
        suppliedOperationId: operationId,
        prefix: 'screen',
        send: (repo, op) => repo.screen(
          enquiryId: enquiryId,
          childName: childName,
          childDob: childDob,
          guardianPhone: guardianPhone,
          familyId: familyId,
          address: address,
          documentHashes: documentHashes,
          operationId: op,
        ),
        queueAction: (op) => AdmissionQueuedRuleAction(
          kind: AdmissionQueuedActionKind.screen,
          operationId: op,
          enquiryId: enquiryId,
          childName: childName,
          childDob: childDob,
          guardianPhone: guardianPhone,
          familyId: familyId,
          address: address,
          documentHashes: documentHashes,
        ),
      );

  Future<T?> _offlineOrQueue<T>({
    required String suppliedOperationId,
    required String prefix,
    required Future<T> Function(AdmissionsRulesRepository repo, String operationId) send,
    required AdmissionQueuedRuleAction Function(String operationId) queueAction,
  }) async {
    final repo = _requireRulesRepository();
    final op = _ruleOperationId(suppliedOperationId, prefix);
    try {
      return await send(repo, op);
    } on AdmissionsRepositoryException catch (error) {
      if (!error.isOffline) rethrow;
      _enqueueRuleAction(queueAction(op));
      return null;
    }
  }

  /// Sends waiting enquiries and FAM-02 rule actions in the order they were
  /// captured. Each keeps its operation id, so a replay after a lost reply does
  /// not create a second row.
  Future<AdmissionsFlushResult> flush() async {
    var sent = 0;
    String? lastError;
    final queue = [...store.read()];
    while (queue.isNotEmpty) {
      final draft = queue.first;
      try {
        await repository.createEnquiry(draft);
        queue.removeAt(0);
        sent++;
        store.write(queue);
      } on AdmissionsRepositoryException catch (error) {
        lastError = error.message;
        break;
      } catch (error) {
        lastError = '$error';
        break;
      }
    }

    final repo = rulesRepository;
    final actions = [...ruleStore.read()];
    while (repo != null && actions.isNotEmpty) {
      final action = actions.first;
      try {
        await _sendRuleAction(repo, action);
        actions.removeAt(0);
        sent++;
        ruleStore.write(actions);
      } on AdmissionsRepositoryException catch (error) {
        lastError ??= error.message;
        break;
      } catch (error) {
        lastError ??= '$error';
        break;
      }
    }
    return AdmissionsFlushResult(
      sent: sent,
      pending: store.read().length + ruleStore.read().length,
      lastError: lastError,
    );
  }

  Future<void> _sendRuleAction(AdmissionsRulesRepository repo, AdmissionQueuedRuleAction action) async {
    switch (action.kind) {
      case AdmissionQueuedActionKind.confirmDocument:
        await repo.confirmDocument(
          action.enquiryId,
          kind: action.documentKind,
          fileName: action.fileName,
          fileHash: action.fileHash,
          ocrFields: action.ocrFields,
          checked: action.checked,
          operationId: action.operationId,
        );
      case AdmissionQueuedActionKind.waitlistAdd:
        await repo.addToWaitlist(action.enquiryId, operationId: action.operationId);
      case AdmissionQueuedActionKind.waitlistAccept:
        await repo.acceptOffer(action.entryId);
      case AdmissionQueuedActionKind.waitlistDecline:
        await repo.declineOffer(action.entryId);
      case AdmissionQueuedActionKind.screen:
        await repo.screen(
          enquiryId: action.enquiryId,
          childName: action.childName,
          childDob: action.childDob,
          guardianPhone: action.guardianPhone,
          familyId: action.familyId,
          address: action.address,
          documentHashes: action.documentHashes,
          operationId: action.operationId,
        );
    }
  }

  AdmissionsRulesRepository _requireRulesRepository() {
    final repo = rulesRepository;
    if (repo == null) {
      throw const AdmissionsRepositoryException('unavailable', 'Admissions rules are not connected.');
    }
    return repo;
  }

  void _enqueueRuleAction(AdmissionQueuedRuleAction action) {
    final next = [...ruleStore.read()];
    final key = _actionKey(action);
    final index = next.indexWhere((item) => _actionKey(item) == key);
    if (index >= 0) {
      // Repeated taps update the same queued action and keep its operation id.
      next[index] = action.copyWith(operationId: next[index].operationId);
    } else {
      next.add(action);
    }
    ruleStore.write(next);
  }

  String _actionKey(AdmissionQueuedRuleAction action) => switch (action.kind) {
        AdmissionQueuedActionKind.confirmDocument =>
          '${action.kind.wire}:${action.enquiryId}:${action.documentKind}:${action.fileHash}',
        AdmissionQueuedActionKind.waitlistAdd => '${action.kind.wire}:${action.enquiryId}',
        AdmissionQueuedActionKind.waitlistAccept || AdmissionQueuedActionKind.waitlistDecline =>
          '${action.kind.wire}:${action.entryId}',
        AdmissionQueuedActionKind.screen =>
          '${action.kind.wire}:${action.enquiryId}:${action.childName}:${action.childDob}:'
              '${action.guardianPhone}:${action.familyId}:${action.address}:${action.documentHashes.join(',')}',
      };

  String _ruleOperationId(String supplied, String prefix) {
    final trimmed = supplied.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final now = DateTime.now().toUtc().microsecondsSinceEpoch;
    return '$prefix-rule-$now-${_random.nextInt(1 << 30)}';
  }

  static String _defaultOperationId() {
    final now = DateTime.now().toUtc().microsecondsSinceEpoch;
    return 'enquiry-$now-${_random.nextInt(1 << 30)}';
  }
}

class AdmissionsSubmitResult {
  const AdmissionsSubmitResult({this.enquiry, this.queued = false});
  final AdmissionEnquiry? enquiry;
  final bool queued;
}

class AdmissionsFlushResult {
  const AdmissionsFlushResult({required this.sent, required this.pending, this.lastError});
  final int sent;
  final int pending;
  final String? lastError;
}

/// Caches the last quote for each class so an offline desk can still read and
/// copy it. Only a successful quote from the server is stored.
class AdmissionsQuoteCache {
  final Map<String, String> _encoded = {};

  AdmissionQuote? read(String classLabel) {
    final raw = _encoded[classLabel.trim().toLowerCase()];
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return AdmissionQuote.fromJson(Map<String, Object?>.from(decoded));
    } catch (_) {
      return null;
    }
    return null;
  }

  void write(AdmissionQuote quote) {
    _encoded[quote.classLabel.trim().toLowerCase()] = jsonEncode(quote.toCacheJson());
  }
}
