import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'library_models.dart';

class LibraryRepositoryException implements Exception {
  const LibraryRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isTransient =>
      isOffline || code == 'request_failed' || code == 'bad_response' || code == 'internal_error' || code == 'library_not_configured';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict => _ruleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _ruleCodes = <String>{
  'duplicate_qr_code', 'unknown_book', 'book_unavailable', 'unknown_loan',
  'loan_already_returned', 'unknown_visit', 'visit_already_checked_in',
  'visit_not_checked_in', 'visit_already_checked_out', 'visitor_blocked',
  'guardian_authorization_required', 'id_check_required', 'invalid_pass_code',
  'operation_conflict', 'state_conflict',
};

abstract interface class LibraryDataSource {
  Future<LibraryOverview> loadOverview();

  /// Runs one library command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload);
}

const Map<String, String> libraryCommandPaths = <String, String>{
  'book_add': '/v1/library/books',
  'policy_set': '/v1/library/policy',
  'book_issue': '/v1/library/issues',
  'loan_return': '/v1/library/loans/{id}/return',
  'overdue_run': '/v1/library/overdue-check',
  'visitor_preregister': '/v1/library/visitors',
  'visitor_checkin': '/v1/library/visitors/{id}/checkin',
  'visitor_checkout': '/v1/library/visitors/{id}/checkout',
  'blocklist_add': '/v1/library/blocklist',
};

class UnavailableLibraryDataSource implements LibraryDataSource {
  const UnavailableLibraryDataSource();

  Never _unavailable() => throw const LibraryRepositoryException(
        'unavailable',
        'Library records are not connected. Check the server address and try again.',
      );

  @override
  Future<LibraryOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => _unavailable();
}

class HttpLibraryDataSource implements LibraryDataSource {
  HttpLibraryDataSource({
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
  Future<LibraryOverview> loadOverview() async {
    final body = await _send('GET', '/v1/library?branchId=${Uri.encodeQueryComponent(branchId)}');
    return LibraryOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) {
    var path = libraryCommandPaths[kind];
    if (path == null) {
      throw LibraryRepositoryException('bad_outbox', 'The queued library change type ($kind) is unknown.');
    }
    var body = <String, Object?>{'branchId': branchId, ...payload};
    switch (kind) {
      case 'loan_return':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['loanId'] ?? ''}'.trim()));
        body = <String, Object?>{'branchId': branchId, 'operationId': payload['operationId'] ?? ''};
      case 'overdue_run':
        body = <String, Object?>{'branchId': branchId, 'operationId': payload['operationId'] ?? ''};
      case 'visitor_checkin':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['visitId'] ?? ''}'.trim()));
        body = <String, Object?>{
          'branchId': branchId,
          'operationId': payload['operationId'] ?? '',
          'passCode': payload['passCode'] ?? '',
          'idChecked': payload['idChecked'] == true,
        };
      case 'visitor_checkout':
        path = path.replaceFirst('{id}', Uri.encodeComponent('${payload['visitId'] ?? ''}'.trim()));
        body = <String, Object?>{'branchId': branchId, 'operationId': payload['operationId'] ?? ''};
    }
    return _send('POST', path, body);
  }

  Future<Map<String, Object?>> _send(String method, String path, [Map<String, Object?>? payload]) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw LibraryRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the library request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const LibraryRepositoryException('bad_response', 'The server sent no library record.');
      }
      return Map<String, Object?>.from(decoded);
    } on LibraryRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const LibraryRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const LibraryRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const LibraryRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const LibraryRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

abstract interface class LibraryOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryLibraryOutboxStore implements LibraryOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class LibraryQueuedOperation {
  const LibraryQueuedOperation({required this.operationId, required this.kind, required this.payloadHash, required this.payload});

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{'operationId': operationId, 'kind': kind, 'payloadHash': payloadHash, 'payload': payload};

  factory LibraryQueuedOperation.fromJson(Map<String, Object?> json) => LibraryQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class LibraryOperationQueue {
  LibraryOperationQueue({List<LibraryQueuedOperation>? items}) : items = items ?? <LibraryQueuedOperation>[];

  final List<LibraryQueuedOperation> items;
  int get pendingCount => items.length;

  void enqueue(LibraryQueuedOperation item) {
    final index = items.indexWhere((existing) => existing.operationId == item.operationId);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{'items': [for (final item in items) item.toJson()]};

  factory LibraryOperationQueue.fromJson(Map<String, Object?> json) => LibraryOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) LibraryQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class LibraryFlushResult {
  const LibraryFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null && _ruleCodes.contains(lastErrorCode);
}

/// Library repository: T1 circulation, visitor and policy changes queue offline
/// under a stable operation id and replay on retry.
class LibraryRepository {
  LibraryRepository({required this.source, LibraryOutboxStore? outbox}) : outbox = outbox ?? MemoryLibraryOutboxStore();

  final LibraryDataSource source;
  final LibraryOutboxStore outbox;

  Future<LibraryOverview> loadOverview() => source.loadOverview();

  LibraryOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return LibraryOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return LibraryOperationQueue();
  }

  void _save(LibraryOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(LibraryQueuedOperation item) {
    final queue = pending();
    queue.enqueue(item);
    _save(queue);
  }

  Future<LibraryFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <LibraryQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await source.execute(item.kind, item.payload);
        sent++;
      } on LibraryRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isTransient) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The library change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = LibraryOperationQueue(items: remaining);
    _save(left);
    return LibraryFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
  }

  String _hash(Object? value) {
    final text = jsonEncode(value);
    var hash = 2166136261;
    for (final code in text.codeUnits) {
      hash ^= code;
      hash = (hash * 16777619) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  Future<Map<String, Object?>> _run(String operationId, String kind, Map<String, Object?> payload) async {
    final hash = _hash(payload);
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const LibraryRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await source.execute(kind, payload);
      if (existing.isNotEmpty) {
        _save(LibraryOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on LibraryRepositoryException catch (error) {
      if (error.isOffline) {
        _enqueue(LibraryQueuedOperation(operationId: operationId, kind: kind, payloadHash: hash, payload: payload));
      }
      rethrow;
    }
  }

  Future<LibraryBook> addBook({
    required String operationId,
    required String title,
    required String qrCode,
    required int totalCopies,
    String author = '',
  }) async {
    final body = await _run(operationId, 'book_add', <String, Object?>{
      'operationId': operationId,
      'title': title.trim(),
      'author': author.trim(),
      'qrCode': qrCode.trim(),
      'totalCopies': totalCopies,
    });
    return LibraryBook.fromJson(body);
  }

  Future<LibraryPolicy> setPolicy({
    required String operationId,
    required int loanDays,
    required int graceDays,
    required int finePerDayPaisa,
    required int maxFinePaisa,
  }) async {
    final body = await _run(operationId, 'policy_set', <String, Object?>{
      'operationId': operationId,
      'loanDays': loanDays,
      'graceDays': graceDays,
      'finePerDayPaisa': finePerDayPaisa,
      'maxFinePaisa': maxFinePaisa,
    });
    return LibraryPolicy.fromJson(body);
  }

  Future<LibraryLoan> issueBook({
    required String operationId,
    required String qrCode,
    required String studentId,
    required String guardianId,
  }) async {
    final body = await _run(operationId, 'book_issue', <String, Object?>{
      'operationId': operationId,
      'qrCode': qrCode.trim(),
      'studentId': studentId.trim(),
      'guardianId': guardianId.trim(),
    });
    return LibraryLoan.fromJson(body);
  }

  Future<LibraryLoan> returnLoan(String loanId, String operationId) async {
    final body = await _run(operationId, 'loan_return', <String, Object?>{'operationId': operationId, 'loanId': loanId.trim()});
    return LibraryLoan.fromJson(body);
  }

  Future<Map<String, Object?>> runOverdue(String operationId) =>
      _run(operationId, 'overdue_run', <String, Object?>{'operationId': operationId});

  Future<LibraryVisit> preRegisterVisitor({
    required String operationId,
    required String visitorName,
    required String hostName,
    required String purpose,
    String visitorContact = '',
    String studentId = '',
    String guardianId = '',
    bool guardianAuthorized = false,
  }) async {
    final body = await _run(operationId, 'visitor_preregister', <String, Object?>{
      'operationId': operationId,
      'visitorName': visitorName.trim(),
      'visitorContact': visitorContact.trim(),
      'hostName': hostName.trim(),
      'purpose': purpose.trim(),
      if (studentId.trim().isNotEmpty) 'studentId': studentId.trim(),
      if (guardianId.trim().isNotEmpty) 'guardianId': guardianId.trim(),
      'guardianAuthorized': guardianAuthorized,
    });
    return LibraryVisit.fromJson(body);
  }

  Future<LibraryVisit> checkInVisitor({
    required String visitId,
    required String operationId,
    required String passCode,
    required bool idChecked,
  }) async {
    final body = await _run(operationId, 'visitor_checkin', <String, Object?>{
      'operationId': operationId,
      'visitId': visitId.trim(),
      'passCode': passCode.trim(),
      'idChecked': idChecked,
    });
    return LibraryVisit.fromJson(body);
  }

  Future<LibraryVisit> checkOutVisitor(String visitId, String operationId) async {
    final body = await _run(operationId, 'visitor_checkout', <String, Object?>{
      'operationId': operationId,
      'visitId': visitId.trim(),
    });
    return LibraryVisit.fromJson(body);
  }

  Future<LibraryBlocklistEntry> addBlocklistEntry({
    required String operationId,
    required String name,
    required String reason,
    String contact = '',
  }) async {
    final body = await _run(operationId, 'blocklist_add', <String, Object?>{
      'operationId': operationId,
      'name': name.trim(),
      if (contact.trim().isNotEmpty) 'contact': contact.trim(),
      'reason': reason.trim(),
    });
    return LibraryBlocklistEntry.fromJson(body);
  }
}
