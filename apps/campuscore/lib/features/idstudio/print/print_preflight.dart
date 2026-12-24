import '../idstudio_models.dart';
import '../idstudio_preflight.dart';
import 'duplex.dart';
import 'imposition.dart';

/// Input for a batch ID card print preflight.
class IdStudioPrintJob {
  const IdStudioPrintJob({
    required this.template,
    required this.count,
    this.paper = 'A4',
    this.marginMm = idCardDefaultMarginMm,
    this.gutterMm = idCardDefaultGutterMm,
    this.duplex = true,
    this.duplexFlip = DuplexFlip.longEdge,
    this.includeCropMarks = true,
  });

  final IdStudioTemplate template;
  final int count;
  final String paper;
  final double marginMm;
  final double gutterMm;
  final bool duplex;
  final DuplexFlip duplexFlip;
  final bool includeCropMarks;
}

/// Result of the print preflight. Printing must stop when [valid] is false.
class IdStudioPrintPreflightReport {
  const IdStudioPrintPreflightReport({
    required this.valid,
    required this.errors,
    required this.warnings,
    required this.templatePreflight,
    required this.layout,
    required this.duplexLayout,
    required this.cropMarkCount,
    required this.duplexAlignmentOk,
  });

  final bool valid;
  final List<String> errors;
  final List<String> warnings;
  final IdStudioPreflightResult templatePreflight;
  final ImpositionLayout? layout;
  final DuplexLayout? duplexLayout;
  final int cropMarkCount;
  final bool duplexAlignmentOk;

  bool get canPrint => valid;
  int get sheetCount => layout?.sheetCount ?? 0;
  int get perSheet => layout?.perSheet ?? 0;
  int get remainingOnLastSheet =>
      layout == null || layout!.sheets.isEmpty ? 0 : layout!.sheets.last.cards.length;
}

/// Runs template, imposition and duplex checks before a batch print.
IdStudioPrintPreflightReport buildIdStudioPrintPreflight(IdStudioPrintJob job) {
  final errors = <String>[];
  final warnings = <String>[];
  final templatePreflight = preflightIdStudioTemplate(job.template);
  for (final error in templatePreflight.errors) {
    errors.add('Template: $error');
  }
  for (final warning in templatePreflight.warnings) {
    warnings.add('Template: $warning');
  }
  if (job.count <= 0) {
    errors.add('Print count must be greater than zero');
  }
  final pvc = job.paper == 'PVC';
  if (!pvc && (job.marginMm < 0 || !job.marginMm.isFinite)) {
    errors.add('Print margin must be a finite non-negative number');
  }
  if (!pvc && (job.gutterMm < 0 || !job.gutterMm.isFinite)) {
    errors.add('Print gutter must be a finite non-negative number');
  }
  final effectiveMarginMm = pvc ? 0.0 : job.marginMm;

  ImpositionLayout? layout;
  try {
    layout = pvc
        ? imposePvc(
            cardWidthMm: job.template.widthMm,
            cardHeightMm: job.template.heightMm,
            bleedMm: job.template.bleedMm,
            count: job.count < 0 ? 0 : job.count,
          )
        : impose(
            paper: job.paper,
            cardWidthMm: job.template.widthMm,
            cardHeightMm: job.template.heightMm,
            bleedMm: job.template.bleedMm,
            marginMm: job.marginMm,
            gutterMm: job.gutterMm,
            count: job.count < 0 ? 0 : job.count,
            includeCropMarks: job.includeCropMarks,
          );
  } on RangeError catch (error) {
    errors.add(error.message.toString());
  }

  DuplexLayout? duplexLayout;
  var duplexAlignmentOk = true;
  var cropMarkCount = 0;

  if (layout != null) {
    cropMarkCount = layout.sheets.fold<int>(
      0,
      (total, sheet) => total + sheet.cropMarks.length,
    );
    _checkSheetGeometry(
      layout: layout,
      sheets: layout.sheets,
      marginMm: effectiveMarginMm,
      label: 'front',
      errors: errors,
    );
    if (job.duplex) {
      duplexLayout = imposeDuplex(layout, job.duplexFlip);
      for (final sheet in duplexLayout.sheets) {
        _checkBackGeometry(
          layout: layout,
          sheet: sheet,
          marginMm: effectiveMarginMm,
          errors: errors,
        );
        if (!_backAlignsWithFront(layout, sheet, job.duplexFlip)) {
          duplexAlignmentOk = false;
          errors.add('Back side does not align with front on sheet ${sheet.index + 1}');
        }
        for (final mark in sheet.back.cropMarks) {
          if (!mark.isInsideSheet(layout.paperWidthMm, layout.paperHeightMm)) {
            errors.add('Back crop mark leaves sheet ${sheet.index + 1}');
            break;
          }
        }
      }
      if (job.template.fieldsOn('back').isEmpty) {
        warnings.add('Template has no back-side fields; duplex prints a blank back');
      }
    }
  }

  final valid = errors.isEmpty;
  return IdStudioPrintPreflightReport(
    valid: valid,
    errors: List<String>.unmodifiable(errors),
    warnings: List<String>.unmodifiable(warnings),
    templatePreflight: templatePreflight,
    layout: layout,
    duplexLayout: duplexLayout,
    cropMarkCount: cropMarkCount,
    duplexAlignmentOk: duplexAlignmentOk,
  );
}

void _checkSheetGeometry({
  required ImpositionLayout layout,
  required List<ImpositionSheet> sheets,
  required double marginMm,
  required String label,
  required List<String> errors,
}) {
  for (final sheet in sheets) {
    final cards = sheet.cards;
    for (final card in cards) {
      if (!card.bleedRect.isInside(
        boundsLeft: marginMm,
        boundsTop: marginMm,
        boundsRight: layout.paperWidthMm - marginMm,
        boundsBottom: layout.paperHeightMm - marginMm,
      )) {
        errors.add(
          '${_cap(label)} card ${card.index + 1} leaves the printable area on sheet ${sheet.index + 1}',
        );
      }
      if (!card.trimRect.isInside(
        boundsLeft: card.bleedXMm,
        boundsTop: card.bleedYMm,
        boundsRight: card.bleedXMm + card.bleedWidthMm,
        boundsBottom: card.bleedYMm + card.bleedHeightMm,
      )) {
        errors.add(
          '${_cap(label)} card ${card.index + 1} trim leaves its bleed box on sheet ${sheet.index + 1}',
        );
      }
      if (!card.trimRect.isInside(
        boundsLeft: 0,
        boundsTop: 0,
        boundsRight: layout.paperWidthMm,
        boundsBottom: layout.paperHeightMm,
      )) {
        errors.add(
          '${_cap(label)} card ${card.index + 1} trim leaves the sheet on sheet ${sheet.index + 1}',
        );
      }
    }
    for (var i = 0; i < cards.length; i++) {
      for (var j = i + 1; j < cards.length; j++) {
        if (cards[i].trimRect.overlaps(cards[j].trimRect) ||
            cards[i].bleedRect.overlaps(cards[j].bleedRect)) {
          errors.add(
            '${_cap(label)} cards ${cards[i].index + 1} and ${cards[j].index + 1} overlap on sheet ${sheet.index + 1}',
          );
        }
      }
    }
    if (layout.includeCropMarks) {
      for (final mark in sheet.cropMarks) {
        if (!mark.isInsideSheet(layout.paperWidthMm, layout.paperHeightMm)) {
          errors.add('${_cap(label)} crop mark leaves sheet ${sheet.index + 1}');
          break;
        }
      }
    }
  }
}

void _checkBackGeometry({
  required ImpositionLayout layout,
  required DuplexSheet sheet,
  required double marginMm,
  required List<String> errors,
}) {
  _checkSheetGeometry(
    layout: layout,
    sheets: <ImpositionSheet>[sheet.back],
    marginMm: marginMm,
    label: 'back',
    errors: errors,
  );
}

bool _backAlignsWithFront(
  ImpositionLayout layout,
  DuplexSheet sheet,
  DuplexFlip flip,
) {
  final fronts = <int, RectMm>{
    for (final card in sheet.front.cards) card.index: card.trimRect,
  };
  final backs = <int, RectMm>{
    for (final card in sheet.back.cards) card.index: card.trimRect,
  };
  if (fronts.length != backs.length) return false;
  const epsilon = 0.01;
  for (final entry in fronts.entries) {
    final back = backs[entry.key];
    if (back == null) return false;
    final mirrored = mirrorForFlip(
      entry.value,
      paperWidthMm: layout.paperWidthMm,
      paperHeightMm: layout.paperHeightMm,
      flip: flip,
    );
    if ((mirrored.left - back.left).abs() > epsilon ||
        (mirrored.top - back.top).abs() > epsilon ||
        (mirrored.width - back.width).abs() > epsilon ||
        (mirrored.height - back.height).abs() > epsilon) {
      return false;
    }
  }
  return true;
}

String _cap(String value) => value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';
