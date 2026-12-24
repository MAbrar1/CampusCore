import 'dart:convert';

import 'cash_models.dart';
import 'cash_repository.dart';

/// An expense that could not reach the server. The photo bytes stay in the
/// entry until the server takes them, and the photo and the expense share one
/// idempotency key, so a retry after a lost reply never stores either twice.
class QueuedExpense {
  QueuedExpense({
    required this.idempotencyKey,
    required this.cashDayId,
    required this.categoryId,
    required this.amountMinor,
    this.note = '',
    this.photoBytesBase64 = '',
    this.photoContentType = '',
    this.photoFileId = '',
    this.attempts = 0,
    this.lastError = '',
  });

  final String idempotencyKey;
  final String cashDayId;
  final String categoryId;
  final int amountMinor;
  final String note;

  /// The photo taken offline, kept as base64 so it survives an app restart.
  /// The flush clears it once the server holds the photo.
  String photoBytesBase64;
  final String photoContentType;

  /// Set once the photo upload succeeded, so a retry sends only the expense.
  String photoFileId;
  int attempts;
  String lastError;

  bool get hasPhotoBytes => photoBytesBase64.isNotEmpty;

  /// The bytes the photo takes, from its base64 length. The queue uses it to
  /// keep the one workspace row bounded. The padding is removed, so a photo of
  /// exactly the limit is not refused for its base64 tail.
  int get photoByteLength {
    final text = photoBytesBase64;
    if (text.isEmpty) return 0;
    final padding = text.endsWith('==') ? 2 : text.endsWith('=') ? 1 : 0;
    return (text.length ~/ 4) * 3 - padding;
  }

  Map<String, Object?> toJson() => {
        'idempotencyKey': idempotencyKey,
        'cashDayId': cashDayId,
        'categoryId': categoryId,
        'amountMinor': amountMinor,
        'note': note,
        'photoBytesBase64': photoBytesBase64,
        'photoContentType': photoContentType,
        'photoFileId': photoFileId,
        'attempts': attempts,
        'lastError': lastError,
      };

  factory QueuedExpense.fromJson(Map<String, Object?> json) => QueuedExpense(
        idempotencyKey: '${json['idempotencyKey'] ?? ''}',
        cashDayId: '${json['cashDayId'] ?? ''}',
        categoryId: '${json['categoryId'] ?? ''}',
        amountMinor: _int(json['amountMinor']),
        note: '${json['note'] ?? ''}',
        photoBytesBase64: '${json['photoBytesBase64'] ?? ''}',
        photoContentType: '${json['photoContentType'] ?? ''}',
        photoFileId: '${json['photoFileId'] ?? ''}',
        attempts: _int(json['attempts']),
        lastError: '${json['lastError'] ?? ''}',
      );
}

/// Where the expense queue lives between app starts.
abstract interface class CashExpenseQueueStore {
  Future<List<QueuedExpense>> load();
  Future<void> save(List<QueuedExpense> queued);
}

class MemoryCashExpenseQueueStore implements CashExpenseQueueStore {
  String? _json;

  @override
  Future<List<QueuedExpense>> load() async => decodeQueuedExpenses(_json ?? '');

  @override
  Future<void> save(List<QueuedExpense> queued) async {
    _json = encodeQueuedExpenses(queued);
  }
}

String encodeQueuedExpenses(List<QueuedExpense> queued) =>
    jsonEncode([for (final item in queued) item.toJson()]);

List<QueuedExpense> decodeQueuedExpenses(String text) {
  if (text.trim().isEmpty) return <QueuedExpense>[];
  try {
    final decoded = jsonDecode(text);
    if (decoded is! List) return <QueuedExpense>[];
    return [
      for (final item in decoded)
        if (item is Map) QueuedExpense.fromJson(Map<String, Object?>.from(item)),
    ];
  } on FormatException {
    return <QueuedExpense>[];
  }
}

/// The outcome of one flush: the expenses the server recorded and the entries
/// that still wait. A refused expense stays queued with the server's sentence.
class CashExpenseQueueFlush {
  const CashExpenseQueueFlush({required this.sent, required this.remaining});

  final List<ExpenseEntry> sent;
  final List<QueuedExpense> remaining;
}

/// Offline expense queue. The photo goes first with the shared key, then the
/// expense names the stored photo. Both steps use the same key.
class CashExpenseQueue {
  CashExpenseQueue({required CashRepository repository, required CashExpenseQueueStore store})
      : _repository = repository,
        _store = store;

  /// The most one photo may take in the offline queue. The server accepts 5 MB,
  /// but the queue keeps base64 text in one workspace row, so it holds less.
  static const maxPhotoBytes = 1 << 20;

  /// The most all queued photos may take together, so the row stays bounded.
  static const maxTotalPhotoBytes = 8 << 20;

  final CashRepository _repository;
  final CashExpenseQueueStore _store;
  final List<QueuedExpense> _items = <QueuedExpense>[];

  List<QueuedExpense> get pending => List.unmodifiable(_items);

  Future<void> reload() async {
    _items
      ..clear()
      ..addAll(await _store.load());
  }

  Future<void> add(QueuedExpense expense) async {
    final key = expense.idempotencyKey.trim();
    if (key.isEmpty) {
      throw const CashException('idempotency_key', 'A queued expense needs a key.');
    }
    final photoBytes = expense.photoByteLength;
    if (photoBytes > maxPhotoBytes) {
      throw const CashException(
        'photo_too_large',
        'The photo is too large to keep on this device.',
      );
    }
    var queuedBytes = 0;
    for (final item in _items) {
      if (item.idempotencyKey != key) queuedBytes += item.photoByteLength;
    }
    if (queuedBytes + photoBytes > maxTotalPhotoBytes) {
      throw const CashException('queue_full', 'The offline expense queue is full.');
    }
    _items.removeWhere((item) => item.idempotencyKey == key);
    _items.add(expense);
    await _store.save(_items);
  }

  Future<CashExpenseQueueFlush> flush() async {
    final sent = <ExpenseEntry>[];
    final remaining = <QueuedExpense>[];
    var stop = false;
    for (final item in List<QueuedExpense>.from(_items)) {
      if (stop) {
        remaining.add(item);
        continue;
      }
      try {
        var photoId = item.photoFileId;
        if (photoId.isEmpty && item.hasPhotoBytes) {
          photoId = await _repository.uploadExpensePhoto(
            bytes: base64Decode(item.photoBytesBase64),
            contentType: item.photoContentType.isEmpty
                ? 'image/jpeg'
                : item.photoContentType,
            idempotencyKey: item.idempotencyKey,
          );
          // Keep the stored id before the expense call, so a later retry does
          // not upload the same photo again. The bytes are no longer needed, so
          // the queue frees their space.
          item.photoFileId = photoId;
          item.photoBytesBase64 = '';
          await _store.save(_items);
        }
        final entry = await _repository.addExpense(
          cashDayId: item.cashDayId,
          categoryId: item.categoryId,
          amountMinor: item.amountMinor,
          note: item.note,
          idempotencyKey: item.idempotencyKey,
          photoFileId: photoId.isEmpty ? null : photoId,
        );
        sent.add(entry);
      } on CashException catch (error) {
        item.attempts += 1;
        item.lastError = error.message;
        remaining.add(item);
        // Still offline: keep the rest untouched for the next attempt.
        if (error.offline) stop = true;
      } catch (_) {
        // A damaged entry must not stop the queue or escape to the screen.
        item.attempts += 1;
        item.lastError = 'The expense could not be sent.';
        remaining.add(item);
      }
    }
    _items
      ..clear()
      ..addAll(remaining);
    await _store.save(_items);
    return CashExpenseQueueFlush(sent: sent, remaining: List.unmodifiable(_items));
  }
}

int _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? 0;
  return 0;
}
