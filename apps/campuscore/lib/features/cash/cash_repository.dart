import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cash_models.dart';

/// A refused or failed cash command. `offline` means the request never reached
/// the server, so the close queue may keep it and try again.
class CashException implements Exception {
  const CashException(this.code, this.message, {this.offline = false});

  final String code;
  final String message;
  final bool offline;

  @override
  String toString() => 'CashException($code): $message';
}

/// Reads and writes the cash-day routes (MON-06).
abstract interface class CashRepository {
  Future<CashDay> openDay({
    required String counterCode,
    required DateTime businessDate,
    required String currency,
    required int openingFloatMinor,
  });

  Future<CashDay> day(String cashDayId);

  /// Expenses are never sent with a close: the server reads them from the
  /// expense table, so one client number cannot hide a drawer cost.
  Future<HandoverSlip> closeDay({
    required String counterCode,
    required DateTime businessDate,
    required String currency,
    required int openingFloatMinor,
    required String idempotencyKey,
  });

  Future<List<HandoverSlip>> pendingHandovers();

  /// The receiver also sends the printed code: it proves the paper is in hand.
  Future<HandoverReceipt> receive({
    required String handoverId,
    required int countedMinor,
    required String outcome,
    required String varianceReason,
    required String verificationCode,
    required String idempotencyKey,
  });

  /// Returns a closed or disputed day to open with a reason.
  Future<CashDay> reopenDay({
    required String cashDayId,
    required String reason,
    required String idempotencyKey,
    String? approvedBy,
  });

  /// Checks a printed slip code against the stored hash. The code is not returned.
  Future<bool> verifyCode({required String slipNo, required String code});

  Future<List<ExpenseCategory>> expenseCategories();

  Future<List<ExpenseEntry>> expenses(String cashDayId);

  /// Every above-cap expense of the branch that waits for a decision.
  Future<List<ExpenseEntry>> pendingExpenses();

  /// Stores one evidence photo and returns the file id the expense names. The
  /// idempotency key is shared with the expense, so a retry after a lost reply
  /// returns the stored photo instead of a second row.
  Future<String> uploadExpensePhoto({
    required Uint8List bytes,
    required String contentType,
    required String idempotencyKey,
  });

  /// Reads the stored evidence photo so an approver or auditor can see it.
  Future<Uint8List> expensePhoto(String photoFileId);

  /// Active staff of this branch who can be the second person on a reopen.
  Future<List<CashApprover>> cashApprovers();

  Future<ExpenseEntry> addExpense({
    required String cashDayId,
    required String categoryId,
    required int amountMinor,
    required String note,
    required String idempotencyKey,
    String? photoFileId,
  });

  /// Closed and disputed days with their variances and receipt approvers.
  Future<List<CashDayHistory>> cashDayHistory();

  Future<ExpenseEntry> decideExpense({
    required String expenseId,
    required String decision,
    required String reason,
  });
}

/// Used when the app has no server session or branch. It fails honestly, so the
/// screen shows its error state instead of invented money.
class UnavailableCashRepository implements CashRepository {
  const UnavailableCashRepository();

  static const _closed = CashException(
    'cash_not_configured',
    'The cash routes are not configured for this device.',
  );

  @override
  Future<CashDay> openDay({
    required String counterCode,
    required DateTime businessDate,
    required String currency,
    required int openingFloatMinor,
  }) async =>
      throw _closed;

  @override
  Future<CashDay> day(String cashDayId) async => throw _closed;

  @override
  Future<HandoverSlip> closeDay({
    required String counterCode,
    required DateTime businessDate,
    required String currency,
    required int openingFloatMinor,
    required String idempotencyKey,
  }) async =>
      throw _closed;

  @override
  Future<List<HandoverSlip>> pendingHandovers() async => throw _closed;

  @override
  Future<HandoverReceipt> receive({
    required String handoverId,
    required int countedMinor,
    required String outcome,
    required String varianceReason,
    required String verificationCode,
    required String idempotencyKey,
  }) async =>
      throw _closed;

  @override
  Future<CashDay> reopenDay({
    required String cashDayId,
    required String reason,
    required String idempotencyKey,
    String? approvedBy,
  }) async =>
      throw _closed;

  @override
  Future<bool> verifyCode({required String slipNo, required String code}) async =>
      throw _closed;

  @override
  Future<List<ExpenseCategory>> expenseCategories() async => throw _closed;

  @override
  Future<List<ExpenseEntry>> expenses(String cashDayId) async => throw _closed;

  @override
  Future<List<ExpenseEntry>> pendingExpenses() async => throw _closed;

  @override
  Future<String> uploadExpensePhoto({
    required Uint8List bytes,
    required String contentType,
    required String idempotencyKey,
  }) async =>
      throw _closed;

  @override
  Future<Uint8List> expensePhoto(String photoFileId) async => throw _closed;

  @override
  Future<List<CashApprover>> cashApprovers() async => throw _closed;

  @override
  Future<List<CashDayHistory>> cashDayHistory() async => throw _closed;

  @override
  Future<ExpenseEntry> addExpense({
    required String cashDayId,
    required String categoryId,
    required int amountMinor,
    required String note,
    required String idempotencyKey,
    String? photoFileId,
  }) async =>
      throw _closed;

  @override
  Future<ExpenseEntry> decideExpense({
    required String expenseId,
    required String decision,
    required String reason,
  }) async =>
      throw _closed;
}

/// The cash routes over HTTPS. The bearer token and branch come from the signed
/// device session; the screen never passes them itself.
class HttpCashRepository implements CashRepository {
  HttpCashRepository({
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
  Future<CashDay> openDay({
    required String counterCode,
    required DateTime businessDate,
    required String currency,
    required int openingFloatMinor,
  }) async {
    final body = await _send('POST', '/v1/cash/days', {
      'branchId': branchId,
      'counterCode': counterCode,
      'businessDate': cashDateOnly(businessDate),
      'currency': currency,
      'openingFloatMinor': openingFloatMinor,
    });
    return CashDay.fromJson(body);
  }

  @override
  Future<CashDay> day(String cashDayId) async {
    final body = await _send(
      'GET',
      '/v1/cash/days/${Uri.encodeComponent(cashDayId)}?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    return CashDay.fromJson(body);
  }

  @override
  Future<HandoverSlip> closeDay({
    required String counterCode,
    required DateTime businessDate,
    required String currency,
    required int openingFloatMinor,
    required String idempotencyKey,
  }) async {
    final body = await _send('POST', '/v1/cash/handovers', {
      'branchId': branchId,
      'counterCode': counterCode,
      'businessDate': cashDateOnly(businessDate),
      'currency': currency,
      'openingFloatMinor': openingFloatMinor,
      'idempotencyKey': idempotencyKey,
    });
    return HandoverSlip.fromJson(body);
  }

  @override
  Future<CashDay> reopenDay({
    required String cashDayId,
    required String reason,
    required String idempotencyKey,
    String? approvedBy,
  }) async {
    final body = await _send(
      'POST',
      '/v1/cash/days/${Uri.encodeComponent(cashDayId)}/reopen',
      {
        'branchId': branchId,
        'reason': reason,
        'idempotencyKey': idempotencyKey,
        if (approvedBy != null && approvedBy.isNotEmpty) 'approvedBy': approvedBy,
      },
    );
    return CashDay.fromJson(body);
  }

  @override
  Future<bool> verifyCode({required String slipNo, required String code}) async {
    final body = await _send('POST', '/v1/cash/handovers/verify-code', {
      'branchId': branchId,
      'slipNo': slipNo,
      'code': code,
    });
    return body['valid'] == true;
  }

  @override
  Future<List<ExpenseCategory>> expenseCategories() async {
    final body = await _send(
      'GET',
      '/v1/cash/expense-categories?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    final items = body['items'];
    if (items is! List) return const <ExpenseCategory>[];
    return [
      for (final item in items)
        if (item is Map) ExpenseCategory.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<List<ExpenseEntry>> expenses(String cashDayId) async {
    final body = await _send(
      'GET',
      '/v1/cash/days/${Uri.encodeComponent(cashDayId)}/expenses?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    final items = body['items'];
    if (items is! List) return const <ExpenseEntry>[];
    return [
      for (final item in items)
        if (item is Map) ExpenseEntry.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<List<ExpenseEntry>> pendingExpenses() async {
    final body = await _send(
      'GET',
      '/v1/cash/expenses/pending?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    final items = body['items'];
    if (items is! List) return const <ExpenseEntry>[];
    return [
      for (final item in items)
        if (item is Map) ExpenseEntry.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<String> uploadExpensePhoto({
    required Uint8List bytes,
    required String contentType,
    required String idempotencyKey,
  }) async {
    final body = await _send(
      'POST',
      '/v1/cash/expense-photos?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
      rawBody: bytes,
      rawType: ContentType.parse(contentType),
      headers: {if (idempotencyKey.isNotEmpty) 'Idempotency-Key': idempotencyKey},
    );
    final id = '${body['fileId'] ?? ''}';
    if (id.isEmpty) {
      throw const CashException('photo_invalid', 'The server stored no photo.');
    }
    return id;
  }

  @override
  Future<Uint8List> expensePhoto(String photoFileId) async {
    final path =
        '/v1/cash/expense-photos/${Uri.encodeComponent(photoFileId)}?branchId=${Uri.encodeQueryComponent(branchId)}';
    return _sendBytes(path);
  }

  @override
  Future<List<CashApprover>> cashApprovers() async {
    final body = await _send(
      'GET',
      '/v1/cash/approvers?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    final items = body['items'];
    if (items is! List) return const <CashApprover>[];
    return [
      for (final item in items)
        if (item is Map) CashApprover.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<List<CashDayHistory>> cashDayHistory() async {
    final body = await _send(
      'GET',
      '/v1/cash/days?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    final items = body['items'];
    if (items is! List) return const <CashDayHistory>[];
    return [
      for (final item in items)
        if (item is Map) CashDayHistory.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<ExpenseEntry> addExpense({
    required String cashDayId,
    required String categoryId,
    required int amountMinor,
    required String note,
    required String idempotencyKey,
    String? photoFileId,
  }) async {
    final body = await _send(
      'POST',
      '/v1/cash/days/${Uri.encodeComponent(cashDayId)}/expenses',
      {
        'branchId': branchId,
        'idempotencyKey': idempotencyKey,
        'categoryId': categoryId,
        'amountMinor': amountMinor,
        'note': note,
        if (photoFileId != null && photoFileId.isNotEmpty) 'photoFileId': photoFileId,
      },
    );
    return ExpenseEntry.fromJson(body);
  }

  @override
  Future<ExpenseEntry> decideExpense({
    required String expenseId,
    required String decision,
    required String reason,
  }) async {
    final body = await _send(
      'POST',
      '/v1/cash/expenses/${Uri.encodeComponent(expenseId)}/decision',
      {'branchId': branchId, 'decision': decision, 'reason': reason},
    );
    return ExpenseEntry.fromJson(body);
  }

  @override
  Future<List<HandoverSlip>> pendingHandovers() async {
    final body = await _send(
      'GET',
      '/v1/cash/handovers?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    final items = body['items'];
    if (items is! List) return const <HandoverSlip>[];
    return [
      for (final item in items)
        if (item is Map) HandoverSlip.fromJson(Map<String, Object?>.from(item)),
    ];
  }

  @override
  Future<HandoverReceipt> receive({
    required String handoverId,
    required int countedMinor,
    required String outcome,
    required String varianceReason,
    required String verificationCode,
    required String idempotencyKey,
  }) async {
    final body = await _send(
      'POST',
      '/v1/cash/handovers/${Uri.encodeComponent(handoverId)}/receive',
      {
        'branchId': branchId,
        'idempotencyKey': idempotencyKey,
        'countedMinor': countedMinor,
        'outcome': outcome,
        'varianceReason': varianceReason,
        'verificationCode': verificationCode,
      },
    );
    return HandoverReceipt.fromJson(body);
  }

  /// Sends one request and returns the JSON object. A refused command becomes a
  /// [CashException] with the server's code; a transport failure is marked
  /// `offline` so the caller can queue the close.
  /// Reads one binary reply with the same error mapping as [_send].
  Future<Uint8List> _sendBytes(String path) async {
    try {
      final request = await _client.openUrl('GET', baseUrl.resolve(path));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      final response = await request.close().timeout(timeout);
      final bytes = await response.fold<List<int>>(<int>[], (all, part) => all..addAll(part));
      if (response.statusCode >= 400) {
        final text = utf8.decode(bytes, allowMalformed: true);
        Map<String, Object?> map = const <String, Object?>{};
        try {
          final decoded = jsonDecode(text);
          if (decoded is Map) map = Map<String, Object?>.from(decoded);
        } on FormatException {
          map = const <String, Object?>{};
        }
        throw CashException(
          '${map['code'] ?? map['type'] ?? 'request_failed'}',
          '${map['detail'] ?? map['title'] ?? 'The server refused the request.'}',
        );
      }
      return Uint8List.fromList(bytes);
    } on CashException {
      rethrow;
    } on TimeoutException {
      throw const CashException('offline', 'The server did not answer in time.', offline: true);
    } on SocketException {
      throw const CashException('offline', 'This device cannot reach the server.', offline: true);
    } on HttpException {
      throw const CashException('offline', 'The connection failed.', offline: true);
    }
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path,
    Map<String, Object?>? body, {
    Uint8List? rawBody,
    ContentType? rawType,
    Map<String, String>? headers,
  }) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = rawType ?? ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      headers?.forEach(request.headers.set);
      if (rawBody != null) {
        request.add(rawBody);
      } else if (body != null) {
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        throw CashException(
          '${map['code'] ?? map['type'] ?? 'request_failed'}',
          '${map['detail'] ?? map['title'] ?? 'The server refused the request.'}',
        );
      }
      if (decoded is! Map) {
        throw const CashException('bad_response', 'The server sent no cash record.');
      }
      return Map<String, Object?>.from(decoded);
    } on CashException {
      rethrow;
    } on TimeoutException {
      throw const CashException('offline', 'The server did not answer in time.', offline: true);
    } on SocketException {
      throw const CashException('offline', 'This device cannot reach the server.', offline: true);
    } on HttpException {
      throw const CashException('offline', 'The connection failed.', offline: true);
    } on FormatException {
      throw const CashException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}
