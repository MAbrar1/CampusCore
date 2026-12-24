import 'dart:convert';

import 'cash_models.dart';
import 'cash_repository.dart';

/// A close that could not reach the server. It keeps the idempotency key it was
/// created with, so sending it twice can never raise a second slip.
class QueuedClose {
  QueuedClose({
    required this.idempotencyKey,
    required this.counterCode,
    required this.businessDate,
    required this.currency,
    required this.openingFloatMinor,
    this.attempts = 0,
    this.lastError = '',
  });

  final String idempotencyKey;
  final String counterCode;
  final String businessDate;
  final String currency;
  final int openingFloatMinor;
  int attempts;
  String lastError;

  Map<String, Object?> toJson() => {
        'idempotencyKey': idempotencyKey,
        'counterCode': counterCode,
        'businessDate': businessDate,
        'currency': currency,
        'openingFloatMinor': openingFloatMinor,
        'attempts': attempts,
        'lastError': lastError,
      };

  factory QueuedClose.fromJson(Map<String, Object?> json) => QueuedClose(
        idempotencyKey: '${json['idempotencyKey'] ?? ''}',
        counterCode: '${json['counterCode'] ?? ''}',
        businessDate: '${json['businessDate'] ?? ''}',
        currency: '${json['currency'] ?? 'PKR'}',
        openingFloatMinor: _int(json['openingFloatMinor']),
        attempts: _int(json['attempts']),
        lastError: '${json['lastError'] ?? ''}',
      );
}

/// Where the queue lives between app starts. The workspace store keeps the JSON
/// string; the tests use [MemoryCashCloseQueueStore].
abstract interface class CashCloseQueueStore {
  Future<List<QueuedClose>> load();
  Future<void> save(List<QueuedClose> queued);
}

class MemoryCashCloseQueueStore implements CashCloseQueueStore {
  String? _json;

  @override
  Future<List<QueuedClose>> load() async => decodeQueuedCloses(_json ?? '');

  @override
  Future<void> save(List<QueuedClose> queued) async {
    _json = encodeQueuedCloses(queued);
  }
}

/// Serialises the queue for a workspace row or a test store.
String encodeQueuedCloses(List<QueuedClose> queued) =>
    jsonEncode([for (final item in queued) item.toJson()]);

/// Reads a queue back. A missing or unreadable value is an empty queue, never an
/// invented close.
List<QueuedClose> decodeQueuedCloses(String text) {
  if (text.trim().isEmpty) return <QueuedClose>[];
  try {
    final decoded = jsonDecode(text);
    if (decoded is! List) return <QueuedClose>[];
    return [
      for (final item in decoded)
        if (item is Map) QueuedClose.fromJson(Map<String, Object?>.from(item)),
    ];
  } on FormatException {
    return <QueuedClose>[];
  }
}

/// The outcome of one flush: the slips the server created and the closes that
/// still wait. A refused close stays queued with the server's sentence.
class CashQueueFlush {
  const CashQueueFlush({required this.sent, required this.remaining});

  final List<HandoverSlip> sent;
  final List<QueuedClose> remaining;
}

/// Offline close queue. A close made without a connection is kept with its key
/// and sent when the connection returns; a refusal keeps the entry and its
/// reason so a person can act on it.
class CashCloseQueue {
  CashCloseQueue({required CashRepository repository, required CashCloseQueueStore store})
      : _repository = repository,
        _store = store;

  final CashRepository _repository;
  final CashCloseQueueStore _store;
  final List<QueuedClose> _items = <QueuedClose>[];

  List<QueuedClose> get pending => List.unmodifiable(_items);

  Future<void> reload() async {
    _items
      ..clear()
      ..addAll(await _store.load());
  }

  Future<void> add(QueuedClose close) async {
    final key = close.idempotencyKey.trim();
    if (key.isEmpty) {
      throw const CashException('idempotency_key', 'A queued close needs a key.');
    }
    _items.removeWhere((item) => item.idempotencyKey == key);
    _items.add(close);
    await _store.save(_items);
  }

  Future<CashQueueFlush> flush() async {
    final sent = <HandoverSlip>[];
    final remaining = <QueuedClose>[];
    for (final item in List<QueuedClose>.from(_items)) {
      try {
        final slip = await _repository.closeDay(
          counterCode: item.counterCode,
          businessDate: DateTime.parse(item.businessDate),
          currency: item.currency,
          openingFloatMinor: item.openingFloatMinor,
          idempotencyKey: item.idempotencyKey,
        );
        sent.add(slip);
      } on CashException catch (error) {
        item.attempts += 1;
        item.lastError = error.message;
        remaining.add(item);
      }
    }
    _items
      ..clear()
      ..addAll(remaining);
    await _store.save(_items);
    return CashQueueFlush(sent: sent, remaining: List.unmodifiable(_items));
  }
}

int _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
