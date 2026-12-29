/// The printable form of a fee receipt (MON-04, S-06, T-02).
///
/// The tenant is supplied at runtime: this file holds no school name, logo or
/// phone number. A document is immutable, so the preview and the saved print
/// show exactly the same numbers.
library;

import 'dart:typed_data';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';

import '../fees_models.dart';
import 'receipt_number.dart';

/// Paper a receipt can print on.
enum ReceiptPaper { a4, a5, thermal80 }

/// Language of the printed labels. Numbers stay in Latin digits.
enum ReceiptLanguage { english, urdu }

extension ReceiptPaperLabel on ReceiptPaper {
  /// Short name for a choice chip or a queue row.
  String get label => switch (this) {
        ReceiptPaper.a4 => 'A4',
        ReceiptPaper.a5 => 'A5',
        ReceiptPaper.thermal80 => '80 mm',
      };
}

extension ReceiptLanguageLabel on ReceiptLanguage {
  String get label => switch (this) {
        ReceiptLanguage.english => 'English',
        ReceiptLanguage.urdu => 'Urdu',
      };
}

extension ReceiptPaperMetrics on ReceiptPaper {
  /// Page width in logical pixels at 96 dpi.
  double get width => switch (this) {
        ReceiptPaper.a4 => 794,
        ReceiptPaper.a5 => 559,
        ReceiptPaper.thermal80 => 302,
      };

  double get padding => switch (this) {
        ReceiptPaper.a4 => 56,
        ReceiptPaper.a5 => 36,
        ReceiptPaper.thermal80 => 14,
      };

  /// Page height in logical pixels at 96 dpi. Thermal paper has no fixed height.
  double? get height => switch (this) {
        ReceiptPaper.a4 => 1123,
        ReceiptPaper.a5 => 794,
        ReceiptPaper.thermal80 => null,
      };
}

/// School identity as the tenant supplied it.
class TenantIdentity {
  const TenantIdentity({
    required this.name,
    this.nameUr,
    this.branchName,
    this.addressLines = const <String>[],
    this.phone,
    this.logoPng,
  });

  final String name;
  final String? nameUr;
  final String? branchName;
  final List<String> addressLines;
  final String? phone;

  /// PNG bytes of the tenant logo. Null means the receipt prints without a logo.
  final Uint8List? logoPng;

  String displayName(ReceiptLanguage language) =>
      language == ReceiptLanguage.urdu && (nameUr?.trim().isNotEmpty ?? false)
          ? nameUr!.trim()
          : name.trim();
}

/// Saved T-19 receipt header shown on printed receipts when the branch has one.
class ReceiptHeaderOverride {
  const ReceiptHeaderOverride({
    this.nameLatin = '',
    this.nameUrdu = '',
    this.address = '',
    this.footer = '',
  });

  final String nameLatin;
  final String nameUrdu;
  final String address;
  final String footer;

  bool get isEmpty =>
      nameLatin.trim().isEmpty &&
      nameUrdu.trim().isEmpty &&
      address.trim().isEmpty &&
      footer.trim().isEmpty;

  String displayName(ReceiptLanguage language) =>
      language == ReceiptLanguage.urdu && nameUrdu.trim().isNotEmpty
          ? nameUrdu.trim()
          : nameLatin.trim();

  /// Address lines split on newlines so a saved multi-line address prints well.
  List<String> get addressLines => <String>[
    for (final line in address.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];
}

/// A receipt number issuer that also carries the saved receipt header.
abstract interface class ReceiptHeaderSource {
  ReceiptHeaderOverride? get receiptHeaderOverride;
}

/// One amount line on the printed receipt.
class ReceiptPrintLine {
  const ReceiptPrintLine({required this.label, required this.amountMinor});

  final String label;
  final int amountMinor;
}

class ReceiptDocument {
  ReceiptDocument({
    required this.tenant,
    required this.number,
    required this.issuedAt,
    required this.currency,
    required this.amountMinor,
    required this.methodLabel,
    required this.lines,
    this.studentName,
    this.className,
    this.advanceMinor = 0,
    this.brand,
    this.numberPattern = '',
    this.receiptHeader,
  }) {
    if (tenant.name.trim().isEmpty) {
      throw ArgumentError('the tenant name is required');
    }
    if (number < 1) {
      throw ArgumentError('the receipt number must be positive');
    }
    if (amountMinor <= 0) {
      throw ArgumentError('the receipt amount must be positive');
    }
    if (lines.isEmpty) {
      throw ArgumentError('a receipt needs at least one line');
    }
    if (advanceMinor < 0) {
      throw ArgumentError('the advance cannot be negative');
    }
  }

  /// Builds the printable document from a saved receipt. [studentName] and
  /// [className] come from the local student projection, not from the receipt.
  factory ReceiptDocument.fromReceipt({
    required Receipt receipt,
    required TenantIdentity tenant,
    required int number,
    String? studentName,
    String? className,
    TenantBrandVersion? brand,
    Map<String, String> voucherLabels = const <String, String>{},
    String numberPattern = '',
    ReceiptHeaderOverride? receiptHeader,
  }) =>
      ReceiptDocument(
        tenant: tenant,
        brand: brand,
        number: number,
        numberPattern: numberPattern,
        receiptHeader: receiptHeader,
        issuedAt: receipt.collectedAt,
        currency: receipt.currency,
        amountMinor: receipt.amountMinor,
        methodLabel: receipt.method.label,
        lines: <ReceiptPrintLine>[
          for (final line in receipt.lines)
            ReceiptPrintLine(
              label: voucherLabels[line.voucherId] ?? 'Voucher ${line.voucherId}',
              amountMinor: line.amountMinor,
            ),
        ],
        studentName: studentName,
        className: className,
        advanceMinor: receipt.advanceMinor,
      );

  final TenantIdentity tenant;

  /// Active brand version read from the same source as the theme and ID
  /// templates. Null falls back to the tenant letterhead saved at setup.
  final TenantBrandVersion? brand;
  final int number;

  /// Saved T-19 pattern, for example RCP-{year}-{seq}. Empty prints the plain
  /// block number used before saved numbering was available.
  final String numberPattern;

  /// Saved T-19 receipt header. Null keeps the tenant letterhead.
  final ReceiptHeaderOverride? receiptHeader;
  final DateTime issuedAt;
  final String currency;
  final int amountMinor;
  final String methodLabel;
  final List<ReceiptPrintLine> lines;
  final String? studentName;
  final String? className;
  final int advanceMinor;

  String get formattedDate {
    final utc = issuedAt.toUtc();
    final month = utc.month.toString().padLeft(2, '0');
    final day = utc.day.toString().padLeft(2, '0');
    return '${utc.year}-$month-$day';
  }

  /// The number printed on the paper: the saved pattern when one arrived with
  /// the device block, otherwise the plain block number.
  String get numberText => formatReceiptNumber(
        number,
        pattern: numberPattern,
        year: issuedAt.toUtc().year,
      );

  /// Active brand name when a brand version exists, else the saved receipt
  /// header, else the setup letterhead.
  String displayTenantName(ReceiptLanguage language) {
    final active = brand;
    if (active != null && active.nameLatin.trim().isNotEmpty) {
      return active.displayName(urdu: language == ReceiptLanguage.urdu);
    }
    final configured = receiptHeader?.displayName(language).trim() ?? '';
    if (configured.isNotEmpty) return configured;
    return tenant.displayName(language);
  }

  /// Address lines from the saved receipt header when set, else the letterhead.
  List<String> get addressLines {
    final configured = receiptHeader?.addressLines ?? const <String>[];
    return configured.isNotEmpty ? configured : tenant.addressLines;
  }

  String get brandFooter {
    final active = brand?.receiptFooter.trim() ?? '';
    if (active.isNotEmpty) return active;
    return receiptHeader?.footer.trim() ?? '';
  }

  String? get brandPrimaryHex {
    final raw = brand?.primaryColor.trim() ?? '';
    return raw.isEmpty ? null : raw;
  }
}

/// Labels for one print language. Urdu is written by hand for money text.
class ReceiptLabels {
  const ReceiptLabels({
    required this.title,
    required this.number,
    required this.date,
    required this.student,
    required this.studentClass,
    required this.amountReceived,
    required this.method,
    required this.advance,
    required this.total,
    required this.description,
    required this.poweredBy,
    required this.thanks,
  });

  final String title;
  final String number;
  final String date;
  final String student;
  final String studentClass;
  final String amountReceived;
  final String method;
  final String advance;
  final String total;
  final String description;
  final String poweredBy;
  final String thanks;

  static ReceiptLabels of(ReceiptLanguage language) => switch (language) {
        ReceiptLanguage.english => const ReceiptLabels(
            title: 'FEE RECEIPT',
            number: 'Receipt no.',
            date: 'Date',
            student: 'Student',
            studentClass: 'Class',
            amountReceived: 'Amount received',
            method: 'Method',
            advance: 'Advance kept',
            total: 'Total',
            description: 'Description',
            poweredBy: 'Powered by CampusCore',
            thanks: 'Thank you.',
          ),
        ReceiptLanguage.urdu => const ReceiptLabels(
            title: 'فیس رسید',
            number: 'رسید نمبر',
            date: 'تاریخ',
            student: 'طالب علم',
            studentClass: 'کلاس',
            amountReceived: 'موصول رقم',
            method: 'ادائیگی کا طریقہ',
            advance: 'پیشگی',
            total: 'کل',
            description: 'تفصیل',
            poweredBy: 'CampusCore سے چلایا گیا',
            thanks: 'شکریہ۔',
          ),
      };
}
