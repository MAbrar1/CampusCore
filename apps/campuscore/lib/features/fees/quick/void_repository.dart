import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../fees_models.dart';
import '../fees_repository.dart';
import 'void_models.dart';

/// Request, list and decide receipt voids (C-35).
abstract interface class FeeVoidRepository {
  Future<VoidTrail> loadTrail();

  Future<VoidRequestModel> requestVoid({
    required Receipt receipt,
    required String reason,
  });

  Future<VoidRequestModel> decideVoid({
    required String requestId,
    required bool approve,
    required String reason,
    required String approverId,
  });
}

/// Keeps the request/decision trail on the device and posts the mirrored entry
/// through the append-only fee ledger on approval. The receipt is never edited.
class LocalFeeVoidRepository implements FeeVoidRepository {
  LocalFeeVoidRepository({
    required FeeCounterRepository ledger,
    this.requesterId = 'cashier-1',
    this.policy = const VoidPolicy(),
    DateTime Function()? clock,
  })  : _ledger = ledger,
        _clock = clock ?? DateTime.now;

  final FeeCounterRepository _ledger;
  final String requesterId;
  final VoidPolicy policy;
  final DateTime Function() _clock;
  final Map<String, VoidRequestModel> _items = <String, VoidRequestModel>{};
  final Map<String, Receipt> _receipts = <String, Receipt>{};

  @override
  Future<VoidTrail> loadTrail() async =>
      VoidTrail(items: await listVoids(), policy: policy);

  Future<List<VoidRequestModel>> listVoids() async {
    final items = _items.values.toList()
      ..sort((a, b) => b.requestedAt.compareTo(a.requestedAt));
    return items;
  }

  @override
  Future<VoidRequestModel> requestVoid({
    required Receipt receipt,
    required String reason,
  }) async {
    final text = reason.trim();
    if (text.isEmpty) {
      throw const FeeCollectException('reason_required', 'a void needs a reason');
    }
    final key = receipt.idempotencyKey.trim();
    if (key.isEmpty) {
      throw const FeeCollectException('idempotency_key', 'the receipt has no key');
    }
    final id = 'void/$key';
    final existing = _items[id];
    if (existing != null) return existing;
    final request = VoidRequestModel(
      id: id,
      receiptKey: key,
      receiptReference: receipt.reference,
      studentId: receipt.studentId,
      amountMinor: receipt.amountMinor,
      currency: receipt.currency,
      reason: text,
      requestedBy: requesterId,
      requestedAt: _clock().toUtc(),
    );
    _items[id] = request;
    _receipts[id] = receipt;
    return request;
  }

  @override
  Future<VoidRequestModel> decideVoid({
    required String requestId,
    required bool approve,
    required String reason,
    required String approverId,
  }) async {
    final current = _items[requestId];
    if (current == null) {
      throw const FeeCollectException('void_not_found', 'the void request does not exist');
    }
    if (!current.isPending) {
      throw const FeeCollectException('already_decided', 'the void request already has a decision');
    }
    final approver = approverId.trim();
    if (approver.isEmpty || approver == current.requestedBy) {
      throw const FeeCollectException(
        'approver_is_requester',
        'the approver cannot be the person who requested the void',
      );
    }
    final decisionReason = reason.trim();
    if (!approve && decisionReason.isEmpty) {
      throw const FeeCollectException('reason_required', 'a rejection needs a short reason');
    }
    final now = _clock().toUtc();
    if (approve) {
      final receipt = _receipts[requestId];
      if (receipt == null) {
        throw const FeeCollectException('void_not_found', 'the original receipt is missing');
      }
      final reversal = await _ledger.reverse(ReverseRequest(
        receipt: receipt,
        reason: current.reason,
        approvedBy: approver,
      ));
      final updated = current.copyWith(
        state: voidApproved,
        decidedBy: approver,
        decisionReason: decisionReason,
        decidedAt: now,
        reversalReference: reversal.reference,
      );
      _items[requestId] = updated;
      return updated;
    }
    final updated = current.copyWith(
      state: voidRejected,
      decidedBy: approver,
      decisionReason: decisionReason,
      decidedAt: now,
    );
    _items[requestId] = updated;
    return updated;
  }
}

/// The void routes over HTTPS. The bearer token supplies the requester and the
/// approver to the server; the client identity is only for the UI guard.
class HttpFeeVoidRepository implements FeeVoidRepository {
  HttpFeeVoidRepository({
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
  Future<VoidTrail> loadTrail() async {
    final body = await _send(
      'GET',
      '/v1/fees/voids?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    final rawItems = body['items'];
    final items = <VoidRequestModel>[
      if (rawItems is List)
        for (final item in rawItems)
          if (item is Map) _parseRequest(Map<String, Object?>.from(item)),
    ];
    return VoidTrail(items: items, policy: _parsePolicy(body['report']));
  }

  @override
  Future<VoidRequestModel> requestVoid({
    required Receipt receipt,
    required String reason,
  }) async {
    final key = receipt.idempotencyKey.trim();
    if (key.isEmpty) {
      throw const FeeCollectException('idempotency_key', 'the receipt has no key');
    }
    final text = reason.trim();
    if (text.isEmpty) {
      throw const FeeCollectException('reason_required', 'a void needs a reason');
    }
    final body = await _send('POST', '/v1/fees/voids/requests', {
      'branchId': branchId,
      'receiptKey': key,
      'reason': text,
    });
    return _parseRequest(body);
  }

  @override
  Future<VoidRequestModel> decideVoid({
    required String requestId,
    required bool approve,
    required String reason,
    required String approverId,
  }) async {
    final body = await _send('POST', '/v1/fees/voids/decisions', {
      'branchId': branchId,
      'requestId': requestId,
      'decision': approve ? 'approve' : 'reject',
      'reason': reason.trim(),
    });
    return _parseRequest(body);
  }

  VoidPolicy _parsePolicy(Object? raw) {
    if (raw is! Map) return const VoidPolicy();
    final report = Map<String, Object?>.from(raw);
    return VoidPolicy(
      ownerApprovalOnly: report['ownerApprovalOnly'] == true,
      flagThreshold: _int(report['flagThreshold'], 3),
      windowDays: _int(report['windowDays'], 30),
    );
  }

  VoidRequestModel _parseRequest(Map<String, Object?> raw) {
    final reversalKey = _text(raw['reversalKey']);
    final receiptKey = _text(raw['receiptKey']);
    final reference = _text(raw['receiptReference']);
    final state = _text(raw['state']);
    return VoidRequestModel(
      id: _text(raw['id']),
      receiptKey: receiptKey,
      receiptReference: reference.isEmpty ? receiptKey : reference,
      studentId: _text(raw['studentId']),
      amountMinor: _int(raw['amountMinor'], 0),
      currency: _text(raw['currency']),
      reason: _text(raw['reason']),
      requestedBy: _text(raw['requestedBy']),
      requestedAt: _date(raw['requestedAt']) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      state: state.isEmpty ? voidPending : state,
      decidedBy: _text(raw['decidedBy']),
      decisionReason: _text(raw['decisionReason']),
      decidedAt: _date(raw['decidedAt']),
      reversalReference:
          reversalKey.isNotEmpty ? reversalKey : _text(raw['reversalId']),
    );
  }

  Future<Map<String, Object?>> _send(
    String method,
    String path,
    Map<String, Object?>? body,
  ) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        throw FeeCollectException(
          '${map['code'] ?? map['type'] ?? 'request_failed'}',
          '${map['detail'] ?? map['title'] ?? 'The server refused the request.'}',
        );
      }
      if (decoded is! Map) {
        throw const FeeCollectException('bad_response', 'The server sent no void record.');
      }
      return Map<String, Object?>.from(decoded);
    } on FeeCollectException {
      rethrow;
    } on TimeoutException {
      throw const FeeCollectException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const FeeCollectException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const FeeCollectException('offline', 'The connection failed.');
    } on FormatException {
      throw const FeeCollectException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

String _text(Object? value) => value == null ? '' : '$value';

int _int(Object? value, int fallback) => value is num ? value.toInt() : fallback;

DateTime? _date(Object? value) {
  final text = _text(value).trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toUtc();
}
