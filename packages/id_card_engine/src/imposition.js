/**
 * Lays out cards on a sheet for batch printing. Pure geometry; no rendering.
 * Cards are placed on a grid with gutter and bleed/trim coordinates. All units in mm.
 */
const PAPER = Object.freeze({
  A4: Object.freeze([210, 297]),
  Letter: Object.freeze([215.9, 279.4]),
});

const roundMm = (value) => Math.round(value * 100) / 100 + 0;

/**
 * Computes imposition sheet layouts for fixed-size cards with bleed and margins.
 *
 * @param {object} options
 * @param {string} [options.paper='A4'] - Paper preset name ('A4' or 'Letter').
 * @param {number} options.cardWidthMm - Card trim width in mm (must be > 0).
 * @param {number} options.cardHeightMm - Card trim height in mm (must be > 0).
 * @param {number} [options.bleedMm=3] - Bleed margin around each card in mm (>= 0).
 * @param {number} [options.marginMm=8] - Outer sheet margin in mm (>= 0).
 * @param {number} [options.gutterMm=0] - Spacing between adjacent bleed boxes in mm (>= 0).
 * @param {number} options.count - Total number of cards to impose (integer >= 0).
 */
export function impose(options) {
  if (!options || typeof options !== 'object') {
    throw new TypeError('impose options must be a non-null object');
  }

  const {
    paper = 'A4',
    cardWidthMm,
    cardHeightMm,
    bleedMm = 3,
    marginMm = 8,
    gutterMm = 0,
    count,
  } = options;

  const dims = PAPER[paper];
  if (!dims) {
    throw new RangeError(`Unknown paper size: ${String(paper)}`);
  }

  for (const [name, val] of Object.entries({
    cardWidthMm,
    cardHeightMm,
    bleedMm,
    marginMm,
    gutterMm,
  })) {
    if (typeof val !== 'number' || !Number.isFinite(val) || val < 0) {
      throw new RangeError(`${name} must be a finite non-negative number`);
    }
  }

  if (cardWidthMm <= 0 || cardHeightMm <= 0) {
    throw new RangeError('cardWidthMm and cardHeightMm must be greater than 0');
  }

  if (!Number.isInteger(count) || count < 0) {
    throw new RangeError('count must be a non-negative integer');
  }

  const [paperWidthMm, paperHeightMm] = dims;
  const usableWidthMm = paperWidthMm - 2 * marginMm;
  const usableHeightMm = paperHeightMm - 2 * marginMm;

  if (usableWidthMm <= 0 || usableHeightMm <= 0) {
    throw new RangeError('marginMm leaves no printable area on the sheet');
  }

  const bleedBoxWidthMm = cardWidthMm + 2 * bleedMm;
  const bleedBoxHeightMm = cardHeightMm + 2 * bleedMm;
  const stepXMm = bleedBoxWidthMm + gutterMm;
  const stepYMm = bleedBoxHeightMm + gutterMm;

  if (stepXMm <= 0 || stepYMm <= 0) {
    throw new RangeError('Card and gutter dimensions must produce positive grid steps');
  }

  const cols = Math.floor((usableWidthMm + gutterMm) / stepXMm);
  const rows = Math.floor((usableHeightMm + gutterMm) / stepYMm);

  if (cols < 1 || rows < 1) {
    throw new RangeError('Card does not fit within the printable area of the sheet');
  }

  const perSheet = cols * rows;
  const gridWidthMm = cols * bleedBoxWidthMm + (cols - 1) * gutterMm;
  const gridHeightMm = rows * bleedBoxHeightMm + (rows - 1) * gutterMm;

  const originXMm = (paperWidthMm - gridWidthMm) / 2;
  const originYMm = (paperHeightMm - gridHeightMm) / 2;

  const sheetCount = Math.ceil(count / perSheet);
  const sheets = Array.from({ length: sheetCount }, (_, sheetIndex) => ({
    index: sheetIndex,
    cards: [],
  }));

  for (let i = 0; i < count; i++) {
    const sheetIndex = Math.floor(i / perSheet);
    const slotIndex = i % perSheet;
    const col = slotIndex % cols;
    const row = Math.floor(slotIndex / cols);

    const bleedXMm = originXMm + col * stepXMm;
    const bleedYMm = originYMm + row * stepYMm;

    sheets[sheetIndex].cards.push({
      index: i,
      col,
      row,
      bleedXMm: roundMm(bleedXMm),
      bleedYMm: roundMm(bleedYMm),
      trimXMm: roundMm(bleedXMm + bleedMm),
      trimYMm: roundMm(bleedYMm + bleedMm),
    });
  }

  return {
    paper,
    paperWidthMm,
    paperHeightMm,
    perSheet,
    cols,
    rows,
    sheetCount,
    sheets,
    trimWidthMm: roundMm(cardWidthMm),
    trimHeightMm: roundMm(cardHeightMm),
    bleedMm: roundMm(bleedMm),
    marginMm: roundMm(marginMm),
    gutterMm: roundMm(gutterMm),
  };
}
