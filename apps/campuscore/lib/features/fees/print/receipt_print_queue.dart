/// A durable list of receipt pages waiting for a printer (MON-04, S-06).
///
/// The page is captured as a PNG when the job is queued, so the queue can print
/// later without the receipt screen being open. A job keeps its paper and
/// language choice: what the queue prints is what the preview showed.
library;

import 'dart:typed_data';

import 'receipt_document.dart';

enum ReceiptPrintJobState { queued, printed, failed }

/// One captured receipt page.
class ReceiptPrintJob {
  const ReceiptPrintJob({
    required this.id,
    required this.receiptReference,
    required this.paper,
    required this.language,
    required this.pagePng,
    required this.pixelWidth,
    required this.pixelHeight,
    required this.state,
    required this.attempts,
    required this.createdAt,
    required this.updatedAt,
    this.lastError,
  });

  final String id;

  /// The receipt reference the cashier can match against the paper.
  final String receiptReference;
  final ReceiptPaper paper;
  final ReceiptLanguage language;

  /// PNG bytes of the captured page.
  final Uint8List pagePng;
  final int pixelWidth;
  final int pixelHeight;
  final ReceiptPrintJobState state;

  /// Print attempts made, successful or not.
  final int attempts;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// The last printer error, kept so a failed job says why.
  final String? lastError;

  ReceiptPrintJob copyWith({
    ReceiptPrintJobState? state,
    int? attempts,
    DateTime? updatedAt,
    String? lastError,
    bool clearError = false,
  }) =>
      ReceiptPrintJob(
        id: id,
        receiptReference: receiptReference,
        paper: paper,
        language: language,
        pagePng: pagePng,
        pixelWidth: pixelWidth,
        pixelHeight: pixelHeight,
        state: state ?? this.state,
        attempts: attempts ?? this.attempts,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        lastError: clearError ? null : (lastError ?? this.lastError),
      );
}

/// The receipt print queue the counter and the queue screen share.
abstract interface class ReceiptPrintQueue {
  Future<List<ReceiptPrintJob>> list();

  Future<ReceiptPrintJob> add({
    required String receiptReference,
    required ReceiptPaper paper,
    required ReceiptLanguage language,
    required Uint8List pagePng,
    required int pixelWidth,
    required int pixelHeight,
  });

  /// Records that the job reached the printer.
  Future<void> markPrinted(String jobId);

  /// Records a printer failure with its message. The job stays in the queue so
  /// the cashier can retry it.
  Future<void> markFailed(String jobId, String error);

  Future<void> remove(String jobId);

  /// Drops printed jobs older than [keep]. A printed page is a record of work
  /// done, but its captured image is large, so it does not stay forever.
  Future<void> prune({Duration keep = const Duration(days: 30)});
}

/// Queue kept in memory. It proves the screen without a database.
class InMemoryReceiptPrintQueue implements ReceiptPrintQueue {
  InMemoryReceiptPrintQueue({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Map<String, ReceiptPrintJob> _jobs = <String, ReceiptPrintJob>{};
  int _next = 1;

  @override
  Future<List<ReceiptPrintJob>> list() async {
    final jobs = _jobs.values.toList()
      ..sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      });
    return List<ReceiptPrintJob>.unmodifiable(jobs);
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
    final now = _clock().toUtc();
    final job = ReceiptPrintJob(
      id: 'job-${_next++}',
      receiptReference: receiptReference.trim(),
      paper: paper,
      language: language,
      pagePng: pagePng,
      pixelWidth: pixelWidth,
      pixelHeight: pixelHeight,
      state: ReceiptPrintJobState.queued,
      attempts: 0,
      createdAt: now,
      updatedAt: now,
    );
    _jobs[job.id] = job;
    return job;
  }

  @override
  Future<void> markPrinted(String jobId) async {
    final job = _job(jobId);
    _jobs[jobId] = job.copyWith(
      state: ReceiptPrintJobState.printed,
      attempts: job.attempts + 1,
      updatedAt: _clock().toUtc(),
      clearError: true,
    );
  }

  @override
  Future<void> markFailed(String jobId, String error) async {
    final job = _job(jobId);
    _jobs[jobId] = job.copyWith(
      state: ReceiptPrintJobState.failed,
      attempts: job.attempts + 1,
      lastError: error,
      updatedAt: _clock().toUtc(),
    );
  }

  @override
  Future<void> remove(String jobId) async {
    _jobs.remove(jobId);
  }

  @override
  Future<void> prune({Duration keep = const Duration(days: 30)}) async {
    final cutoff = _clock().toUtc().subtract(keep);
    _jobs.removeWhere(
      (_, job) => job.state == ReceiptPrintJobState.printed && job.updatedAt.isBefore(cutoff),
    );
  }

  ReceiptPrintJob _job(String jobId) {
    final job = _jobs[jobId];
    if (job == null) {
      throw StateError('print job $jobId is not in the queue');
    }
    return job;
  }
}

/// Rejects a job that could not be printed later.
void validateJobInput({
  required String receiptReference,
  required Uint8List pagePng,
  required int pixelWidth,
  required int pixelHeight,
}) {
  if (receiptReference.trim().isEmpty) {
    throw ArgumentError('a print job needs a receipt reference');
  }
  if (pagePng.isEmpty) {
    throw ArgumentError('a print job needs the captured page');
  }
  if (pixelWidth <= 0 || pixelHeight <= 0) {
    throw ArgumentError('the captured page needs a positive pixel size');
  }
}

/// The queue state as a person reads it.
String printJobStateLabel(ReceiptPrintJobState state) => switch (state) {
      ReceiptPrintJobState.queued => 'Waiting',
      ReceiptPrintJobState.printed => 'Printed',
      ReceiptPrintJobState.failed => 'Failed',
    };

/// Stored name of a paper size, used by the workspace queue.
String receiptPaperId(ReceiptPaper paper) => paper.name;

/// Stored name of a print language.
String receiptLanguageId(ReceiptLanguage language) => language.name;
