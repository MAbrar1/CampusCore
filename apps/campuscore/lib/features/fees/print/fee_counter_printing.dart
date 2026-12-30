import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';

import '../fees_models.dart';
import 'print_audit.dart';
import 'receipt_document.dart';
import 'receipt_number.dart';
import 'receipt_print_queue.dart';
import 'receipt_printer.dart';

/// Everything the fee counter needs to preview, print or queue a receipt.
///
/// The bundle is optional: without a tenant identity, a printer service and a
/// receipt number block the counter takes payments but offers no print action,
/// rather than printing a page it cannot number or name.
class FeeCounterPrinting {
  const FeeCounterPrinting({
    required this.tenant,
    required this.service,
    required this.queue,
    required this.numbers,
    this.audit,
    this.brandProvider,
  });

  final TenantIdentity tenant;
  final ReceiptPrintService service;
  final ReceiptPrintQueue queue;
  final ReceiptNumberIssuer numbers;

  /// Reads the active cached brand at print time, so a publish or rollback is
  /// picked up without rebuilding the counter.
  final TenantBrandVersion? Function()? brandProvider;

  /// Read-only records of spent numbers and print attempts. Null hides the audit
  /// action rather than opening a screen that cannot answer.
  final PrintAuditRepository? audit;

  /// Builds the printable page for one saved receipt.
  ReceiptDocument documentFor({
    required Receipt receipt,
    required StudentFees student,
    required int number,
  }) {
    final issuer = numbers;
    final pattern = issuer is ReceiptNumberPatternSource
        ? (issuer as ReceiptNumberPatternSource).receiptNumberPattern
        : '';
    final header = issuer is ReceiptHeaderSource
        ? (issuer as ReceiptHeaderSource).receiptHeaderOverride
        : null;
    return ReceiptDocument.fromReceipt(
        receipt: receipt,
        tenant: tenant,
        brand: brandProvider?.call(),
        number: number,
        numberPattern: pattern,
        receiptHeader: header,
        studentName: student.name,
        className: student.className,
        voucherLabels: <String, String>{
          for (final voucher in student.vouchers) voucher.id: voucher.label,
        },
      );
  }
}
