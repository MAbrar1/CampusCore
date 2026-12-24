/// Pure print-geometry imposition for ID card sheets.
///
/// Mirrors `packages/id_card_engine/src/imposition.js`. All units are mm.
const Map<String, List<double>> idCardPaperSizesMm = <String, List<double>>{
  'A4': <double>[210, 297],
  'Letter': <double>[215.9, 279.4],
};

const double idCardDefaultBleedMm = 3;
const double idCardDefaultMarginMm = 8;
const double idCardDefaultGutterMm = 0;
const double idCardDefaultCropMarkLengthMm = 3;
const double idCardDefaultCropMarkGapMm = 0.5;

double roundMm(double value) {
  final rounded = (value * 100).roundToDouble() / 100;
  return rounded == 0 ? 0 : rounded;
}

class RectMm {
  const RectMm({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get bottom => top + height;
  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  bool isInside({
    required double boundsLeft,
    required double boundsTop,
    required double boundsRight,
    required double boundsBottom,
    double epsilon = 0.01,
  }) =>
      left >= boundsLeft - epsilon &&
      top >= boundsTop - epsilon &&
      right <= boundsRight + epsilon &&
      bottom <= boundsBottom + epsilon;

  bool overlaps(RectMm other, {double epsilon = 0.01}) =>
      left < other.right - epsilon &&
      other.left < right - epsilon &&
      top < other.bottom - epsilon &&
      other.top < bottom - epsilon;

  @override
  bool operator ==(Object other) =>
      other is RectMm &&
      other.left == left &&
      other.top == top &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'RectMm($left, $top, $width, $height)';
}

class CropMark {
  const CropMark({
    required this.x1Mm,
    required this.y1Mm,
    required this.x2Mm,
    required this.y2Mm,
    this.kind = 'trim',
  });

  final double x1Mm;
  final double y1Mm;
  final double x2Mm;
  final double y2Mm;
  final String kind;

  double get minX => x1Mm < x2Mm ? x1Mm : x2Mm;
  double get maxX => x1Mm > x2Mm ? x1Mm : x2Mm;
  double get minY => y1Mm < y2Mm ? y1Mm : y2Mm;
  double get maxY => y1Mm > y2Mm ? y1Mm : y2Mm;

  bool isInsideSheet(double widthMm, double heightMm, {double epsilon = 0.01}) =>
      minX >= -epsilon &&
      minY >= -epsilon &&
      maxX <= widthMm + epsilon &&
      maxY <= heightMm + epsilon;

  @override
  bool operator ==(Object other) =>
      other is CropMark &&
      other.x1Mm == x1Mm &&
      other.y1Mm == y1Mm &&
      other.x2Mm == x2Mm &&
      other.y2Mm == y2Mm &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(x1Mm, y1Mm, x2Mm, y2Mm, kind);
}

class ImposedCard {
  const ImposedCard({
    required this.index,
    required this.col,
    required this.row,
    required this.bleedXMm,
    required this.bleedYMm,
    required this.trimXMm,
    required this.trimYMm,
    required this.trimWidthMm,
    required this.trimHeightMm,
    required this.bleedWidthMm,
    required this.bleedHeightMm,
  });

  final int index;
  final int col;
  final int row;
  final double bleedXMm;
  final double bleedYMm;
  final double trimXMm;
  final double trimYMm;
  final double trimWidthMm;
  final double trimHeightMm;
  final double bleedWidthMm;
  final double bleedHeightMm;

  RectMm get bleedRect => RectMm(
        left: bleedXMm,
        top: bleedYMm,
        width: bleedWidthMm,
        height: bleedHeightMm,
      );

  RectMm get trimRect => RectMm(
        left: trimXMm,
        top: trimYMm,
        width: trimWidthMm,
        height: trimHeightMm,
      );

  @override
  bool operator ==(Object other) =>
      other is ImposedCard &&
      other.index == index &&
      other.col == col &&
      other.row == row &&
      other.bleedXMm == bleedXMm &&
      other.bleedYMm == bleedYMm &&
      other.trimXMm == trimXMm &&
      other.trimYMm == trimYMm &&
      other.trimWidthMm == trimWidthMm &&
      other.trimHeightMm == trimHeightMm &&
      other.bleedWidthMm == bleedWidthMm &&
      other.bleedHeightMm == bleedHeightMm;

  @override
  int get hashCode => Object.hash(index, col, row, bleedXMm, bleedYMm, trimXMm,
      trimYMm, trimWidthMm, trimHeightMm, bleedWidthMm, bleedHeightMm);
}

class ImpositionSheet {
  const ImpositionSheet({
    required this.index,
    required this.cards,
    required this.cropMarks,
  });

  final int index;
  final List<ImposedCard> cards;
  final List<CropMark> cropMarks;
}

class ImpositionLayout {
  const ImpositionLayout({
    required this.paper,
    required this.paperWidthMm,
    required this.paperHeightMm,
    required this.perSheet,
    required this.cols,
    required this.rows,
    required this.sheetCount,
    required this.sheets,
    required this.trimWidthMm,
    required this.trimHeightMm,
    required this.bleedMm,
    required this.marginMm,
    required this.gutterMm,
    required this.includeCropMarks,
    required this.cropMarkLengthMm,
    required this.cropMarkGapMm,
  });

  final String paper;
  final double paperWidthMm;
  final double paperHeightMm;
  final int perSheet;
  final int cols;
  final int rows;
  final int sheetCount;
  final List<ImpositionSheet> sheets;
  final double trimWidthMm;
  final double trimHeightMm;
  final double bleedMm;
  final double marginMm;
  final double gutterMm;
  final bool includeCropMarks;
  final double cropMarkLengthMm;
  final double cropMarkGapMm;

  double get printableLeftMm => marginMm;
  double get printableTopMm => marginMm;
  double get printableRightMm => paperWidthMm - marginMm;
  double get printableBottomMm => paperHeightMm - marginMm;
}

/// Computes an imposition layout for A4 or Letter sheets.
///
/// Throws [RangeError] for an unknown paper, non-finite/negative geometry,
/// a negative count, or a card that does not fit the printable area.
ImpositionLayout impose({
  String paper = 'A4',
  required double cardWidthMm,
  required double cardHeightMm,
  double bleedMm = idCardDefaultBleedMm,
  double marginMm = idCardDefaultMarginMm,
  double gutterMm = idCardDefaultGutterMm,
  required int count,
  bool includeCropMarks = true,
  double cropMarkLengthMm = idCardDefaultCropMarkLengthMm,
  double cropMarkGapMm = idCardDefaultCropMarkGapMm,
}) {
  final dims = idCardPaperSizesMm[paper];
  if (dims == null) {
    throw RangeError('Unknown paper size: $paper');
  }
  for (final entry in <String, double>{
    'cardWidthMm': cardWidthMm,
    'cardHeightMm': cardHeightMm,
    'bleedMm': bleedMm,
    'marginMm': marginMm,
    'gutterMm': gutterMm,
    'cropMarkLengthMm': cropMarkLengthMm,
    'cropMarkGapMm': cropMarkGapMm,
  }.entries) {
    if (!entry.value.isFinite || entry.value < 0) {
      throw RangeError('${entry.key} must be a finite non-negative number');
    }
  }
  if (cardWidthMm <= 0 || cardHeightMm <= 0) {
    throw RangeError('cardWidthMm and cardHeightMm must be greater than 0');
  }
  if (count < 0) {
    throw RangeError('count must be a non-negative integer');
  }

  final paperWidthMm = dims[0];
  final paperHeightMm = dims[1];
  final usableWidthMm = paperWidthMm - 2 * marginMm;
  final usableHeightMm = paperHeightMm - 2 * marginMm;
  if (usableWidthMm <= 0 || usableHeightMm <= 0) {
    throw RangeError('marginMm leaves no printable area on the sheet');
  }

  final bleedBoxWidthMm = cardWidthMm + 2 * bleedMm;
  final bleedBoxHeightMm = cardHeightMm + 2 * bleedMm;
  final stepXMm = bleedBoxWidthMm + gutterMm;
  final stepYMm = bleedBoxHeightMm + gutterMm;
  if (stepXMm <= 0 || stepYMm <= 0) {
    throw RangeError('Card and gutter dimensions must produce positive grid steps');
  }

  final cols = ((usableWidthMm + gutterMm) / stepXMm).floor();
  final rows = ((usableHeightMm + gutterMm) / stepYMm).floor();
  if (cols < 1 || rows < 1) {
    throw RangeError('Card does not fit within the printable area of the sheet');
  }

  final perSheet = cols * rows;
  final gridWidthMm = cols * bleedBoxWidthMm + (cols - 1) * gutterMm;
  final gridHeightMm = rows * bleedBoxHeightMm + (rows - 1) * gutterMm;
  final originXMm = (paperWidthMm - gridWidthMm) / 2;
  final originYMm = (paperHeightMm - gridHeightMm) / 2;

  final sheetCount = (count / perSheet).ceil();
  final sheets = <ImpositionSheet>[];
  for (var sheetIndex = 0; sheetIndex < sheetCount; sheetIndex++) {
    final cards = <ImposedCard>[];
    for (var slot = 0; slot < perSheet; slot++) {
      final cardIndex = sheetIndex * perSheet + slot;
      if (cardIndex >= count) break;
      final col = slot % cols;
      final row = slot ~/ cols;
      final bleedX = originXMm + col * stepXMm;
      final bleedY = originYMm + row * stepYMm;
      cards.add(ImposedCard(
        index: cardIndex,
        col: col,
        row: row,
        bleedXMm: roundMm(bleedX),
        bleedYMm: roundMm(bleedY),
        trimXMm: roundMm(bleedX + bleedMm),
        trimYMm: roundMm(bleedY + bleedMm),
        trimWidthMm: roundMm(cardWidthMm),
        trimHeightMm: roundMm(cardHeightMm),
        bleedWidthMm: roundMm(bleedBoxWidthMm),
        bleedHeightMm: roundMm(bleedBoxHeightMm),
      ));
    }
    sheets.add(ImpositionSheet(
      index: sheetIndex,
      cards: cards,
      cropMarks: includeCropMarks
          ? _cropMarksForCards(
              cards,
              lengthMm: cropMarkLengthMm,
              gapMm: cropMarkGapMm,
            )
          : const <CropMark>[],
    ));
  }

  return ImpositionLayout(
    paper: paper,
    paperWidthMm: paperWidthMm,
    paperHeightMm: paperHeightMm,
    perSheet: perSheet,
    cols: cols,
    rows: rows,
    sheetCount: sheetCount,
    sheets: sheets,
    trimWidthMm: roundMm(cardWidthMm),
    trimHeightMm: roundMm(cardHeightMm),
    bleedMm: roundMm(bleedMm),
    marginMm: roundMm(marginMm),
    gutterMm: roundMm(gutterMm),
    includeCropMarks: includeCropMarks,
    cropMarkLengthMm: roundMm(cropMarkLengthMm),
    cropMarkGapMm: roundMm(cropMarkGapMm),
  );
}

/// Single-card PVC printer layout: one card per page with bleed only, no sheet
/// crop marks.
ImpositionLayout imposePvc({
  required double cardWidthMm,
  required double cardHeightMm,
  required int count,
  double bleedMm = idCardDefaultBleedMm,
}) {
  for (final entry in <String, double>{
    'cardWidthMm': cardWidthMm,
    'cardHeightMm': cardHeightMm,
    'bleedMm': bleedMm,
  }.entries) {
    if (!entry.value.isFinite || entry.value < 0) {
      throw RangeError('${entry.key} must be a finite non-negative number');
    }
  }
  if (cardWidthMm <= 0 || cardHeightMm <= 0) {
    throw RangeError('cardWidthMm and cardHeightMm must be greater than 0');
  }
  if (count < 0) {
    throw RangeError('count must be a non-negative integer');
  }
  final bleedWidthMm = roundMm(cardWidthMm + 2 * bleedMm);
  final bleedHeightMm = roundMm(cardHeightMm + 2 * bleedMm);
  final sheets = <ImpositionSheet>[];
  for (var i = 0; i < count; i++) {
    sheets.add(ImpositionSheet(
      index: i,
      cards: <ImposedCard>[
        ImposedCard(
          index: i,
          col: 0,
          row: 0,
          bleedXMm: 0,
          bleedYMm: 0,
          trimXMm: roundMm(bleedMm),
          trimYMm: roundMm(bleedMm),
          trimWidthMm: roundMm(cardWidthMm),
          trimHeightMm: roundMm(cardHeightMm),
          bleedWidthMm: bleedWidthMm,
          bleedHeightMm: bleedHeightMm,
        ),
      ],
      cropMarks: const <CropMark>[],
    ));
  }
  return ImpositionLayout(
    paper: 'PVC',
    paperWidthMm: bleedWidthMm,
    paperHeightMm: bleedHeightMm,
    perSheet: 1,
    cols: 1,
    rows: 1,
    sheetCount: count,
    sheets: sheets,
    trimWidthMm: roundMm(cardWidthMm),
    trimHeightMm: roundMm(cardHeightMm),
    bleedMm: roundMm(bleedMm),
    marginMm: 0,
    gutterMm: 0,
    includeCropMarks: false,
    cropMarkLengthMm: 0,
    cropMarkGapMm: 0,
  );
}

List<CropMark> _cropMarksForCards(
  List<ImposedCard> cards, {
  required double lengthMm,
  required double gapMm,
}) {
  final marks = <CropMark>[];
  for (final card in cards) {
    final outerLeft = card.bleedXMm;
    final outerTop = card.bleedYMm;
    final outerRight = card.bleedXMm + card.bleedWidthMm;
    final outerBottom = card.bleedYMm + card.bleedHeightMm;
    final trimLeft = card.trimXMm;
    final trimRight = card.trimXMm + card.trimWidthMm;
    final trimTop = card.trimYMm;
    final trimBottom = card.trimYMm + card.trimHeightMm;

    // Horizontal trim marks on the left and right, outside the bleed box.
    for (final y in <double>[trimTop, trimBottom]) {
      marks.add(CropMark(
        x1Mm: roundMm(outerLeft - gapMm - lengthMm),
        y1Mm: roundMm(y),
        x2Mm: roundMm(outerLeft - gapMm),
        y2Mm: roundMm(y),
      ));
      marks.add(CropMark(
        x1Mm: roundMm(outerRight + gapMm),
        y1Mm: roundMm(y),
        x2Mm: roundMm(outerRight + gapMm + lengthMm),
        y2Mm: roundMm(y),
      ));
    }

    // Vertical trim marks on the top and bottom, outside the bleed box.
    for (final x in <double>[trimLeft, trimRight]) {
      marks.add(CropMark(
        x1Mm: roundMm(x),
        y1Mm: roundMm(outerTop - gapMm - lengthMm),
        x2Mm: roundMm(x),
        y2Mm: roundMm(outerTop - gapMm),
      ));
      marks.add(CropMark(
        x1Mm: roundMm(x),
        y1Mm: roundMm(outerBottom + gapMm),
        x2Mm: roundMm(x),
        y2Mm: roundMm(outerBottom + gapMm + lengthMm),
      ));
    }
  }
  return marks;
}
