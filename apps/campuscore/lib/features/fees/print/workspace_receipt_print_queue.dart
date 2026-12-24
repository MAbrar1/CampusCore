import 'dart:math';
import 'dart:typed_data';

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

import 'receipt_document.dart';
import 'receipt_print_queue.dart';

/// The print queue kept in the workspace database (`receipt_print_job`).
///
/// The captured PNG is stored as a BLOB next to the paper and language, so a
/// queued receipt prints after a restart and never re-renders a different page.
/// Writes are single statements on the already-open encrypted workspace; no
/// outbox operation is written because a print job is device-local.
class WorkspaceReceiptPrintQueue implements ReceiptPrintQueue {
  WorkspaceReceiptPrintQueue({
    required OutboxExecute execute,
    required OutboxSelect select,
    DateTime Function()? clock,
    String Function()? newJobId,
  })  : _execute = execute,
        _select = select,
        _clock = clock ?? DateTime.now,
        _newJobId = newJobId ?? _randomId;

  final OutboxExecute _execute;
  final OutboxSelect _select;
  final DateTime Function() _clock;
  final String Function() _newJobId;

  @override
  Future<List<ReceiptPrintJob>> list() async {
    final rows = _select(
      'SELECT job_id, receipt_reference, paper, language, page_png, pixel_width, '
      'pixel_height, state, attempts, last_error, created_at, updated_at '
      'FROM receipt_print_job ORDER BY created_at ASC, job_id ASC',
    );
    return rows.map(_fromRow).toList(growable: false);
  }

  @override
  Future<ReceiptPrintJob> add({
    required String receiptReference,
    required ReceiptPaper paper,
    required ReceiptLanguage language,
    required Uint8List pagePng,
    required int pixelWidth,
    required int pixelHeight,
  }) async {
    validateJobInput(
      receiptReference: receiptReference,
      pagePng: pagePng,
      pixelWidth: pixelWidth,
      pixelHeight: pixelHeight,
    );
    final now = _clock().toUtc().toIso8601String();
    final job = ReceiptPrintJob(
      id: _newJobId(),
      receiptReference: receiptReference.trim(),
      paper: paper,
      language: language,
      pagePng: pagePng,
      pixelWidth: pixelWidth,
      pixelHeight: pixelHeight,
      state: ReceiptPrintJobState.queued,
      attempts: 0,
      createdAt: DateTime.parse(now),
      updatedAt: DateTime.parse(now),
    );
    _execute(
      'INSERT INTO receipt_print_job (job_id, receipt_reference, paper, language, '
      'page_png, pixel_width, pixel_height, state, attempts, last_error, '
      'created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)',
      <Object?>[
        job.id,
        job.receiptReference,
        receiptPaperId(paper),
        receiptLanguageId(language),
        job.pagePng,
        pixelWidth,
        pixelHeight,
        'queued',
        0,
        null,
        now,
        now,
      ],
    );
    return job;
  }

  @override
  Future<void> markPrinted(String jobId) async {
    _execute(
      "UPDATE receipt_print_job SET state = 'printed', attempts = attempts + 1, "
      'last_error = NULL, updated_at = ? WHERE job_id = ?',
      <Object?>[_stamp(), jobId],
    );
  }

  @override
  Future<void> markFailed(String jobId, String error) async {
    _execute(
      "UPDATE receipt_print_job SET state = 'failed', attempts = attempts + 1, "
      'last_error = ?, updated_at = ? WHERE job_id = ?',
      <Object?>[error, _stamp(), jobId],
    );
  }

  @override
  Future<void> remove(String jobId) async {
    _execute(
      'DELETE FROM receipt_print_job WHERE job_id = ?',
      <Object?>[jobId],
    );
  }

  @override
  Future<void> prune({Duration keep = const Duration(days: 30)}) async {
    final cutoff = _clock().toUtc().subtract(keep).toIso8601String();
    _execute(
      "DELETE FROM receipt_print_job WHERE state = 'printed' AND updated_at < ?",
      <Object?>[cutoff],
    );
  }

  String _stamp() => _clock().toUtc().toIso8601String();

  static ReceiptPrintJob _fromRow(Map<String, Object?> row) {
    final createdAt = DateTime.tryParse('${row['created_at']}')?.toUtc() ?? _epoch;
    final updatedAt = DateTime.tryParse('${row['updated_at']}')?.toUtc() ?? createdAt;
    final error = row['last_error'] == null ? null : '${row['last_error']}';
    return ReceiptPrintJob(
      id: '${row['job_id']}',
      receiptReference: '${row['receipt_reference']}',
      paper: _paper('${row['paper']}'),
      language: _language('${row['language']}'),
      pagePng: _bytes(row['page_png']),
      pixelWidth: (row['pixel_width'] as num).toInt(),
      pixelHeight: (row['pixel_height'] as num).toInt(),
      state: _state('${row['state']}'),
      attempts: (row['attempts'] as num?)?.toInt() ?? 0,
      createdAt: createdAt,
      updatedAt: updatedAt,
      lastError: error,
    );
  }

  static final DateTime _epoch = DateTime.utc(1970);

  static ReceiptPaper _paper(String value) => ReceiptPaper.values.firstWhere(
        (paper) => paper.name == value,
        orElse: () => throw StateError('unknown paper "$value" on a print job'),
      );

  static ReceiptLanguage _language(String value) => ReceiptLanguage.values.firstWhere(
        (language) => language.name == value,
        orElse: () => throw StateError('unknown language "$value" on a print job'),
      );

  static ReceiptPrintJobState _state(String value) => ReceiptPrintJobState.values.firstWhere(
        (state) => state.name == value,
        orElse: () => throw StateError('unknown state "$value" on a print job'),
      );

  static Uint8List _bytes(Object? value) {
    if (value is Uint8List) return value;
    if (value is List<int>) return Uint8List.fromList(value);
    if (value is List) return Uint8List.fromList(value.cast<int>());
    throw StateError('the queued receipt page is not stored as bytes');
  }

  static String _randomId() {
    final random = Random.secure();
    final hex = List<String>.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return 'print-$hex';
  }
}
