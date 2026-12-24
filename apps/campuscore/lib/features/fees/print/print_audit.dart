/// Read-only print audit over the local receipt records (MON-04).
///
/// Two records answer "what did this device print?": `receipt_number_issue` says
/// which number was spent on which saved receipt, and `receipt_print_job` says
/// which page was queued, printed or failed, and why. Nothing here writes.
library;

import 'package:campuscore_sync_client/campuscore_sync_client.dart';

/// One line in the print audit.
enum PrintAuditKind { numberIssued, queued, printed, failed }

class PrintAuditEntry {
  const PrintAuditEntry({
    required this.kind,
    required this.reference,
    required this.at,
    this.number,
    this.paper,
    this.language,
    this.attempts = 0,
    this.detail,
  });

  final PrintAuditKind kind;

  /// The receipt reference for a number, or the page label for a print job.
  final String reference;
  final DateTime at;

  /// The receipt number, for an issued number.
  final int? number;

  /// Stored paper name, for a print job.
  final String? paper;

  /// Stored language name, for a print job.
  final String? language;
  final int attempts;

  /// The printer error for a failed job.
  final String? detail;
}

abstract interface class PrintAuditRepository {
  Future<List<PrintAuditEntry>> list();
}

/// Used when the workspace is not open. It fails instead of showing "nothing
/// printed", which would be a false statement about real work.
class UnavailablePrintAudit implements PrintAuditRepository {
  const UnavailablePrintAudit();

  @override
  Future<List<PrintAuditEntry>> list() async =>
      throw StateError('the local sync workspace is not open');
}

/// Reads the two local tables. The list is newest first.
class WorkspacePrintAudit implements PrintAuditRepository {
  WorkspacePrintAudit({required OutboxSelect select}) : _select = select;

  final OutboxSelect _select;

  @override
  Future<List<PrintAuditEntry>> list() async {
    final entries = <PrintAuditEntry>[];

    for (final row in _select(
      'SELECT receipt_reference, number, issued_at FROM receipt_number_issue '
      'ORDER BY issued_at ASC, receipt_reference ASC',
    )) {
      final at = DateTime.tryParse('${row['issued_at']}')?.toUtc();
      if (at == null) continue;
      entries.add(PrintAuditEntry(
        kind: PrintAuditKind.numberIssued,
        reference: '${row['receipt_reference']}',
        at: at,
        number: (row['number'] as num?)?.toInt(),
      ));
    }

    for (final row in _select(
      'SELECT receipt_reference, paper, language, state, attempts, last_error, '
      'updated_at FROM receipt_print_job ORDER BY updated_at ASC, job_id ASC',
    )) {
      final at = DateTime.tryParse('${row['updated_at']}')?.toUtc();
      if (at == null) continue;
      entries.add(PrintAuditEntry(
        kind: _kind('${row['state']}'),
        reference: '${row['receipt_reference']}',
        at: at,
        paper: '${row['paper']}',
        language: '${row['language']}',
        attempts: (row['attempts'] as num?)?.toInt() ?? 0,
        detail: row['last_error'] == null ? null : '${row['last_error']}',
      ));
    }

    entries.sort((a, b) {
      final byTime = b.at.compareTo(a.at);
      return byTime != 0 ? byTime : a.reference.compareTo(b.reference);
    });
    return List<PrintAuditEntry>.unmodifiable(entries);
  }

  static PrintAuditKind _kind(String value) => switch (value) {
        'printed' => PrintAuditKind.printed,
        'failed' => PrintAuditKind.failed,
        _ => PrintAuditKind.queued,
      };
}
