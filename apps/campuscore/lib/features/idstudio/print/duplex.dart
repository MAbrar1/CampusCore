import 'imposition.dart';

/// Which paper edge the duplex printer flips around.
enum DuplexFlip {
  /// Book-style flip around the long edge. Back x positions are mirrored.
  longEdge,

  /// Calendar-style flip around the short edge. Back y positions are mirrored.
  shortEdge,
}

/// Mirrors a rectangle from the front sheet into its physical back-sheet slot.
RectMm mirrorForFlip(
  RectMm front, {
  required double paperWidthMm,
  required double paperHeightMm,
  required DuplexFlip flip,
}) {
  final left = flip == DuplexFlip.longEdge
      ? paperWidthMm - (front.left + front.width)
      : front.left;
  final top = flip == DuplexFlip.shortEdge
      ? paperHeightMm - (front.top + front.height)
      : front.top;
  return RectMm(
    left: roundMm(left),
    top: roundMm(top),
    width: roundMm(front.width),
    height: roundMm(front.height),
  );
}

CropMark _mirrorMark(
  CropMark mark, {
  required double paperWidthMm,
  required double paperHeightMm,
  required DuplexFlip flip,
}) {
  double x(double value) =>
      flip == DuplexFlip.longEdge ? roundMm(paperWidthMm - value) : roundMm(value);
  double y(double value) =>
      flip == DuplexFlip.shortEdge ? roundMm(paperHeightMm - value) : roundMm(value);
  return CropMark(
    x1Mm: x(mark.x1Mm),
    y1Mm: y(mark.y1Mm),
    x2Mm: x(mark.x2Mm),
    y2Mm: y(mark.y2Mm),
    kind: mark.kind,
  );
}

ImposedCard mirrorCardForBack(
  ImposedCard front, {
  required int cols,
  required int rows,
  required double paperWidthMm,
  required double paperHeightMm,
  required DuplexFlip flip,
}) {
  final bleed = mirrorForFlip(
    front.bleedRect,
    paperWidthMm: paperWidthMm,
    paperHeightMm: paperHeightMm,
    flip: flip,
  );
  final trim = mirrorForFlip(
    front.trimRect,
    paperWidthMm: paperWidthMm,
    paperHeightMm: paperHeightMm,
    flip: flip,
  );
  return ImposedCard(
    index: front.index,
    col: flip == DuplexFlip.longEdge ? cols - 1 - front.col : front.col,
    row: flip == DuplexFlip.shortEdge ? rows - 1 - front.row : front.row,
    bleedXMm: bleed.left,
    bleedYMm: bleed.top,
    trimXMm: trim.left,
    trimYMm: trim.top,
    trimWidthMm: trim.width,
    trimHeightMm: trim.height,
    bleedWidthMm: bleed.width,
    bleedHeightMm: bleed.height,
  );
}

class DuplexSheet {
  const DuplexSheet({
    required this.index,
    required this.front,
    required this.back,
  });

  final int index;
  final ImpositionSheet front;
  final ImpositionSheet back;
}

class DuplexLayout {
  const DuplexLayout({
    required this.source,
    required this.flip,
    required this.sheets,
  });

  final ImpositionLayout source;
  final DuplexFlip flip;
  final List<DuplexSheet> sheets;
}

/// Creates front and mirrored back sheets for one imposition layout.
///
/// Each back card keeps the same `index` as its front card, so a duplex
/// misalignment can be traced to a specific card.
DuplexLayout imposeDuplex(ImpositionLayout layout, DuplexFlip flip) {
  final sheets = <DuplexSheet>[];
  for (final sheet in layout.sheets) {
    final frontCards = sheet.cards;
    final backCards = <ImposedCard>[
      for (final card in frontCards)
        mirrorCardForBack(
          card,
          cols: layout.cols,
          rows: layout.rows,
          paperWidthMm: layout.paperWidthMm,
          paperHeightMm: layout.paperHeightMm,
          flip: flip,
        ),
    ];
    final backMarks = layout.includeCropMarks
        ? <CropMark>[
            for (final mark in sheet.cropMarks)
              _mirrorMark(
                mark,
                paperWidthMm: layout.paperWidthMm,
                paperHeightMm: layout.paperHeightMm,
                flip: flip,
              ),
          ]
        : const <CropMark>[];
    sheets.add(DuplexSheet(
      index: sheet.index,
      front: sheet,
      back: ImpositionSheet(
        index: sheet.index,
        cards: backCards,
        cropMarks: backMarks,
      ),
    ));
  }
  return DuplexLayout(source: layout, flip: flip, sheets: sheets);
}

class DuplexTestSlot {
  const DuplexTestSlot({
    required this.index,
    required this.row,
    required this.col,
    required this.frontTrim,
    required this.backTrim,
    required this.frontLabel,
    required this.backLabel,
  });

  final int index;
  final int row;
  final int col;
  final RectMm frontTrim;
  final RectMm backTrim;
  final String frontLabel;
  final String backLabel;

  bool alignedFor({
    required double paperWidthMm,
    required double paperHeightMm,
    required DuplexFlip flip,
  }) {
    final mirrored = mirrorForFlip(
      frontTrim,
      paperWidthMm: paperWidthMm,
      paperHeightMm: paperHeightMm,
      flip: flip,
    );
    const epsilon = 0.01;
    return (mirrored.left - backTrim.left).abs() <= epsilon &&
        (mirrored.top - backTrim.top).abs() <= epsilon &&
        (mirrored.width - backTrim.width).abs() <= epsilon &&
        (mirrored.height - backTrim.height).abs() <= epsilon;
  }
}

/// Duplex alignment test sheet: every printable slot has a front mark and a
/// matching mirrored back mark with the same slot number.
class DuplexAlignmentPage {
  const DuplexAlignmentPage({
    required this.paper,
    required this.paperWidthMm,
    required this.paperHeightMm,
    required this.flip,
    required this.layout,
    required this.duplex,
    required this.slots,
  });

  final String paper;
  final double paperWidthMm;
  final double paperHeightMm;
  final DuplexFlip flip;
  final ImpositionLayout layout;
  final DuplexLayout duplex;
  final List<DuplexTestSlot> slots;

  bool get allSlotsAlign => slots.every(
        (slot) => slot.alignedFor(
          paperWidthMm: paperWidthMm,
          paperHeightMm: paperHeightMm,
          flip: flip,
        ),
      );
}

/// Builds a full-sheet duplex alignment test page for the selected paper.
///
/// Front slots are labelled F1, F2, ... and the mirrored back slots are
/// labelled B1, B2, ... with the same number.
DuplexAlignmentPage buildDuplexAlignmentTestPage({
  String paper = 'A4',
  DuplexFlip flip = DuplexFlip.longEdge,
  double cardWidthMm = 85.6,
  double cardHeightMm = 53.98,
  double bleedMm = idCardDefaultBleedMm,
  double marginMm = idCardDefaultMarginMm,
  double gutterMm = idCardDefaultGutterMm,
}) {
  final probe = impose(
    paper: paper,
    cardWidthMm: cardWidthMm,
    cardHeightMm: cardHeightMm,
    bleedMm: bleedMm,
    marginMm: marginMm,
    gutterMm: gutterMm,
    count: 1,
  );
  final layout = impose(
    paper: paper,
    cardWidthMm: cardWidthMm,
    cardHeightMm: cardHeightMm,
    bleedMm: bleedMm,
    marginMm: marginMm,
    gutterMm: gutterMm,
    count: probe.perSheet,
  );
  final duplex = imposeDuplex(layout, flip);
  final sheet = duplex.sheets.first;
  final slots = <DuplexTestSlot>[];
  for (var i = 0; i < sheet.front.cards.length; i++) {
    final front = sheet.front.cards[i];
    final back = sheet.back.cards.firstWhere(
      (card) => card.index == front.index,
      orElse: () => sheet.back.cards[i],
    );
    slots.add(DuplexTestSlot(
      index: front.index,
      row: front.row,
      col: front.col,
      frontTrim: front.trimRect,
      backTrim: back.trimRect,
      frontLabel: 'F${front.index + 1}',
      backLabel: 'B${front.index + 1}',
    ));
  }
  return DuplexAlignmentPage(
    paper: paper,
    paperWidthMm: layout.paperWidthMm,
    paperHeightMm: layout.paperHeightMm,
    flip: flip,
    layout: layout,
    duplex: duplex,
    slots: slots,
  );
}
