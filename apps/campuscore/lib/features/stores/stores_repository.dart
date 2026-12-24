import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'stores_models.dart';

class StoresRepositoryException implements Exception {
  const StoresRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isTransient =>
      isOffline ||
      code == 'request_failed' ||
      code == 'bad_response' ||
      code == 'internal_error' ||
      code == 'stores_not_configured';
  bool get isPermissionDenied => code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict => _storesRuleCodes.contains(code);

  @override
  String toString() => message;
}

const Set<String> _storesRuleCodes = <String>{
  'duplicate_barcode', 'unknown_supplier', 'unknown_item', 'insufficient_stock',
  'override_not_allowed', 'item_inactive', 'not_preorder_item', 'not_canteen_item',
  'unknown_menu_entry', 'duplicate_menu_entry', 'allergy_blocked', 'order_already_resolved',
  'insufficient_wallet', 'wallet_limit_exceeded', 'no_wallet_balance', 'reorder_resolved',
  'operation_conflict', 'state_conflict',
};

abstract interface class StoresDataSource {
  Future<StoresOverview> loadOverview();

  /// Runs one stores command. The HTTP source maps [kind] to its API path.
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload);
}

const Map<String, String> storesCommandPaths = <String, String>{
  'supplier_add': '/v1/stores/suppliers',
  'item_add': '/v1/stores/items',
  'movement_record': '/v1/stores/stock-movements',
  'sale_record': '/v1/stores/sales',
  'preorder_create': '/v1/stores/pre-orders',
  'canteen_order_create': '/v1/stores/canteen-orders',
  'order_collect': '/v1/stores/orders/{id}/collect',
  'menu_add': '/v1/stores/menu',
  'allergy_declare': '/v1/stores/allergies',
  'wallet_topup': '/v1/stores/wallet/topups',
  'wallet_spend': '/v1/stores/wallet/spends',
  'wallet_refund': '/v1/stores/wallet/refunds',
  'wallet_limit': '/v1/stores/wallet/limits',
  'reorder_resolve': '/v1/stores/reorders/{id}/resolve',
};

class UnavailableStoresDataSource implements StoresDataSource {
  const UnavailableStoresDataSource();

  Never _unavailable() => throw const StoresRepositoryException(
        'unavailable',
        'Stores records are not connected. Check the server address and try again.',
      );

  @override
  Future<StoresOverview> loadOverview() async => _unavailable();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => _unavailable();
}

class HttpStoresDataSource implements StoresDataSource {
  HttpStoresDataSource({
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
  Future<StoresOverview> loadOverview() async {
    final body = await _send('GET', '/v1/stores?branchId=${Uri.encodeQueryComponent(branchId)}');
    return StoresOverview.fromJson(body);
  }

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) {
    var path = storesCommandPaths[kind];
    if (path == null) {
      throw StoresRepositoryException('bad_outbox', 'The queued stores change type ($kind) is unknown.');
    }
    var body = <String, Object?>{'branchId': branchId, ...payload};
    if (kind == 'order_collect') {
      final id = '${payload['orderId'] ?? ''}'.trim();
      path = path.replaceFirst('{id}', Uri.encodeComponent(id));
      body = <String, Object?>{'branchId': branchId, 'operationId': payload['operationId'] ?? ''};
    } else if (kind == 'reorder_resolve') {
      final id = '${payload['suggestionId'] ?? ''}'.trim();
      path = path.replaceFirst('{id}', Uri.encodeComponent(id));
      body = <String, Object?>{
        'branchId': branchId,
        'operationId': payload['operationId'] ?? '',
        'status': payload['status'] ?? '',
      };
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
        throw StoresRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the stores request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const StoresRepositoryException('bad_response', 'The server sent no stores record.');
      }
      return Map<String, Object?>.from(decoded);
    } on StoresRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const StoresRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const StoresRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const StoresRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const StoresRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

abstract interface class StoresOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryStoresOutboxStore implements StoresOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class StoresQueuedOperation {
  const StoresQueuedOperation({
    required this.operationId,
    required this.kind,
    required this.payloadHash,
    required this.payload,
  });

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'kind': kind,
        'payloadHash': payloadHash,
        'payload': payload,
      };

  factory StoresQueuedOperation.fromJson(Map<String, Object?> json) => StoresQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class StoresOperationQueue {
  StoresOperationQueue({List<StoresQueuedOperation>? items}) : items = items ?? <StoresQueuedOperation>[];

  final List<StoresQueuedOperation> items;
  int get pendingCount => items.length;

  void enqueue(StoresQueuedOperation item) {
    final index = items.indexWhere((existing) => existing.operationId == item.operationId);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{'items': [for (final item in items) item.toJson()]};

  factory StoresOperationQueue.fromJson(Map<String, Object?> json) => StoresOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) StoresQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class StoresFlushResult {
  const StoresFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null && _storesRuleCodes.contains(lastErrorCode);
}

/// Stores repository: T1 stock, sales, pre-orders, canteen and wallet changes
/// queue offline under a stable operation id and replay on retry.
class StoresRepository {
  StoresRepository({required this.source, StoresOutboxStore? outbox})
      : outbox = outbox ?? MemoryStoresOutboxStore();

  final StoresDataSource source;
  final StoresOutboxStore outbox;

  Future<StoresOverview> loadOverview() => source.loadOverview();

  StoresOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return StoresOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return StoresOperationQueue();
  }

  void _save(StoresOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(StoresQueuedOperation item) {
    final queue = pending();
    queue.enqueue(item);
    _save(queue);
  }

  Future<StoresFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <StoresQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await source.execute(item.kind, item.payload);
        sent++;
      } on StoresRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isTransient) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The stores change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = StoresOperationQueue(items: remaining);
    _save(left);
    return StoresFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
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
      throw const StoresRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await source.execute(kind, payload);
      if (existing.isNotEmpty) {
        _save(StoresOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on StoresRepositoryException catch (error) {
      if (error.isOffline) {
        _enqueue(StoresQueuedOperation(operationId: operationId, kind: kind, payloadHash: hash, payload: payload));
      }
      rethrow;
    }
  }

  Future<StoreSupplier> addSupplier({
    required String operationId,
    required String name,
    String contact = '',
  }) async {
    final body = await _run(operationId, 'supplier_add', <String, Object?>{
      'operationId': operationId,
      'name': name.trim(),
      'contact': contact.trim(),
    });
    return StoreSupplier.fromJson(body);
  }

  Future<StoreItem> addItem({
    required String operationId,
    required String barcode,
    required String name,
    required String category,
    required int unitPricePaisa,
    int costPaisa = 0,
    int reorderLevel = 0,
    String supplierId = '',
  }) async {
    final body = await _run(operationId, 'item_add', <String, Object?>{
      'operationId': operationId,
      'barcode': barcode.trim(),
      'name': name.trim(),
      'category': category,
      'unitPricePaisa': unitPricePaisa,
      'costPaisa': costPaisa,
      'reorderLevel': reorderLevel,
      if (supplierId.trim().isNotEmpty) 'supplierId': supplierId.trim(),
    });
    return StoreItem.fromJson(body);
  }

  Future<Map<String, Object?>> recordMovement({
    required String operationId,
    required String kind,
    required int qty,
    String itemId = '',
    String barcode = '',
    String reason = '',
  }) =>
      _run(operationId, 'movement_record', <String, Object?>{
        'operationId': operationId,
        if (itemId.trim().isNotEmpty) 'itemId': itemId.trim(),
        if (barcode.trim().isNotEmpty) 'barcode': barcode.trim(),
        'kind': kind,
        'qty': qty,
        if (reason.trim().isNotEmpty) 'reason': reason.trim(),
      });

  Future<StoreSale> recordSale({
    required String operationId,
    required int qty,
    required String counterCode,
    bool override = false,
    String overrideReason = '',
    String itemId = '',
    String barcode = '',
  }) async {
    final body = await _run(operationId, 'sale_record', <String, Object?>{
      'operationId': operationId,
      if (itemId.trim().isNotEmpty) 'itemId': itemId.trim(),
      if (barcode.trim().isNotEmpty) 'barcode': barcode.trim(),
      'qty': qty,
      'counterCode': counterCode.trim(),
      'override': override,
      if (override && overrideReason.trim().isNotEmpty) 'overrideReason': overrideReason.trim(),
    });
    return StoreSale.fromJson(body);
  }

  Future<StoreOrder> createPreOrder({
    required String operationId,
    required String studentId,
    required String guardianId,
    required String itemId,
    required String size,
    required String slot,
    required int qty,
  }) async {
    final body = await _run(operationId, 'preorder_create', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'guardianId': guardianId.trim(),
      'itemId': itemId.trim(),
      'size': size.trim(),
      'slot': slot.trim(),
      'qty': qty,
    });
    return StoreOrder.fromJson(body);
  }

  Future<StoreOrder> createCanteenOrder({
    required String operationId,
    required String studentId,
    required String guardianId,
    required String itemId,
    required String menuEntryId,
    required String slot,
    required int qty,
  }) async {
    final body = await _run(operationId, 'canteen_order_create', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'guardianId': guardianId.trim(),
      'itemId': itemId.trim(),
      'menuEntryId': menuEntryId.trim(),
      'slot': slot.trim(),
      'qty': qty,
    });
    return StoreOrder.fromJson(body);
  }

  Future<StoreOrder> collectOrder(String orderId, String operationId) async {
    final body = await _run(operationId, 'order_collect', <String, Object?>{
      'operationId': operationId,
      'orderId': orderId.trim(),
    });
    return StoreOrder.fromJson(body);
  }

  Future<StoreMenuEntry> addMenuEntry({
    required String operationId,
    required String day,
    required String itemId,
    List<String> allergens = const <String>[],
  }) async {
    final body = await _run(operationId, 'menu_add', <String, Object?>{
      'operationId': operationId,
      'day': day.trim(),
      'itemId': itemId.trim(),
      'allergens': allergens,
    });
    return StoreMenuEntry.fromJson(body);
  }

  Future<StoreAllergy> declareAllergy({
    required String operationId,
    required String studentId,
    required String guardianId,
    required String allergen,
  }) async {
    final body = await _run(operationId, 'allergy_declare', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'guardianId': guardianId.trim(),
      'allergen': allergen.trim(),
    });
    return StoreAllergy.fromJson(body);
  }

  Future<StoreWalletEntry> walletTopUp({
    required String operationId,
    required String studentId,
    required int amountPaisa,
    String reason = '',
  }) async {
    final body = await _run(operationId, 'wallet_topup', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'amountPaisa': amountPaisa,
      if (reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
    return StoreWalletEntry.fromJson(body);
  }

  Future<StoreWalletEntry> walletSpend({
    required String operationId,
    required String studentId,
    required int amountPaisa,
    String reason = '',
  }) async {
    final body = await _run(operationId, 'wallet_spend', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      'amountPaisa': amountPaisa,
      if (reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
    return StoreWalletEntry.fromJson(body);
  }

  Future<StoreWalletEntry> walletRefund({
    required String operationId,
    required String studentId,
    String reason = '',
  }) async {
    final body = await _run(operationId, 'wallet_refund', <String, Object?>{
      'operationId': operationId,
      'studentId': studentId.trim(),
      if (reason.trim().isNotEmpty) 'reason': reason.trim(),
    });
    return StoreWalletEntry.fromJson(body);
  }

  Future<Map<String, Object?>> setWalletLimit({
    required String operationId,
    required String studentId,
    required int dailyLimitPaisa,
  }) =>
      _run(operationId, 'wallet_limit', <String, Object?>{
        'operationId': operationId,
        'studentId': studentId.trim(),
        'dailyLimitPaisa': dailyLimitPaisa,
      });

  Future<StoreReorderSuggestion> resolveReorder(String suggestionId, String status, String operationId) async {
    final body = await _run(operationId, 'reorder_resolve', <String, Object?>{
      'operationId': operationId,
      'suggestionId': suggestionId.trim(),
      'status': status,
    });
    return StoreReorderSuggestion.fromJson(body);
  }
}
