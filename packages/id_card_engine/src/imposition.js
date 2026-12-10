/** Lays out cards on a sheet for batch printing. Pure geometry; no rendering.
 * Cards are placed on a grid with gutter and crop marks. Returns positions in mm. */
const PAPER = Object.freeze({ A4: [210, 297], Letter: [215.9, 279.4] });

export function impose({ paper = 'A4', cardWidthMm, cardHeightMm, bleedMm = 3, marginMm = 8, gutterMm = 0, count }) {
  const dims = PAPER[paper];
  if (!dims) throw new RangeError(`Unknown paper ${paper}`);
  for (const [k, v] of Object.entries({ cardWidthMm, cardHeightMm, bleedMm, marginMm, gutterMm }))
    if (typeof v !== 'number' || !Number.isFinite(v) || v < 0) throw new RangeError(`${k} must be a non-negative number`);
  if (!Number.isInteger(count) || count < 0) throw new RangeError('count must be a non-negative integer');
  const [pw, ph] = dims;
  const cw = cardWidthMm + 2 * bleedMm, ch = cardHeightMm + 2 * bleedMm;
  const cols = Math.floor((pw - 2 * marginMm + gutterMm) / (cw + gutterMm));
  const rows = Math.floor((ph - 2 * marginMm + gutterMm) / (ch + gutterMm));
  if (cols < 1 || rows < 1) throw new RangeError('Card does not fit on the paper');
  const perSheet = cols * rows;
  const gridW = cols * cw + (cols - 1) * gutterMm, gridH = rows * ch + (rows - 1) * gutterMm;
  const x0 = (pw - gridW) / 2, y0 = (ph - gridH) / 2;
  const sheets = [];
  for (let i = 0; i < count; i++) {
    const s = Math.floor(i / perSheet), n = i % perSheet;
    (sheets[s] ??= { index: s, cards: [] }).cards.push({
      index: i, trimXMm: round(x0 + (n % cols) * (cw + gutterMm) + bleedMm), trimYMm: round(y0 + Math.floor(n / cols) * (ch + gutterMm) + bleedMm) });
  }
  return { paper, perSheet, cols, rows, sheetCount: sheets.length, sheets, trimWidthMm: cardWidthMm, trimHeightMm: cardHeightMm };
}
const round = (v) => Math.round(v * 100) / 100;
