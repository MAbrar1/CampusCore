/**
 * Deterministic text fitting for ID card fields (IC-09).
 *
 * Fit order: shrink a single line to a floor, then wrap at the floor, then warn.
 * The input text is never truncated or replaced with an ellipsis.
 */

const PT_TO_MM = 25.4 / 72;

export const DEFAULT_MIN_FONT_SIZE_PT = 5;
export const LATIN_LINE_HEIGHT = 1.2;
export const URDU_LINE_HEIGHT = 2.0;

const RTL_CHAR = /[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]/;
const ARABIC_DIACRITIC = /[\u064B-\u065F\u0670]/;
const LTR_CHAR = /[A-Za-z\u00C0-\u02AF]/;
const STRONG_CHAR = new RegExp(`${RTL_CHAR.source}|${LTR_CHAR.source}`);
const NARROW_LATIN = /[ilI.,:;'!|]/;
const WIDE_LATIN = /[mwMW@%]/;
const DIGIT = /[0-9]/;
const WHITESPACE = /\s/;
const EPSILON = 1e-9;

function isFinitePositive(value) {
  return typeof value === 'number' && Number.isFinite(value) && value > 0;
}

function round2(value) {
  return Math.round(value * 100) / 100 + 0;
}

/**
 * Reports whether text is left-to-right, right-to-left, or mixed script.
 *
 * @param {string} text
 * @returns {'ltr'|'rtl'|'mixed'}
 */
export function detectTextDirection(text) {
  const value = typeof text === 'string' ? text : '';
  const hasRtl = RTL_CHAR.test(value);
  const hasLtr = LTR_CHAR.test(value);
  if (hasRtl && hasLtr) return 'mixed';
  return hasRtl ? 'rtl' : 'ltr';
}

function baseDirection(text) {
  const match = STRONG_CHAR.exec(text);
  if (match && RTL_CHAR.test(match[0])) return 'rtl';
  return 'ltr';
}

function charWidthFactor(char) {
  if (WHITESPACE.test(char)) return 0.28;
  if (ARABIC_DIACRITIC.test(char)) return 0;
  if (RTL_CHAR.test(char)) return 0.55;
  if (DIGIT.test(char)) return 0.56;
  if (NARROW_LATIN.test(char)) return 0.28;
  if (WIDE_LATIN.test(char)) return 0.88;
  if (/[A-Z]/.test(char)) return 0.66;
  if (/[a-z]/.test(char)) return 0.52;
  return 0.6;
}

/**
 * Estimates rendered width in millimetres with a deterministic width table.
 * It is stateless and does not use browser or OS font metrics.
 *
 * @param {string} text
 * @param {number} fontSizePt
 * @returns {number} width in mm
 */
export function estimateTextWidthMm(text, fontSizePt) {
  if (typeof text !== 'string') {
    throw new TypeError('text must be a string');
  }
  if (!isFinitePositive(fontSizePt)) {
    throw new RangeError('fontSizePt must be a finite positive number');
  }
  let widthEm = 0;
  for (const char of Array.from(text)) {
    widthEm += charWidthFactor(char);
  }
  return widthEm * fontSizePt * PT_TO_MM;
}

function wrapWords(words, maxWidthMm, fontSizePt, breakLongWords) {
  const lines = [];
  let current = '';
  let unbreakableWord = false;

  for (const word of words) {
    const candidate = current ? `${current} ${word}` : word;
    if (estimateTextWidthMm(candidate, fontSizePt) <= maxWidthMm + EPSILON) {
      current = candidate;
      continue;
    }
    if (current) {
      lines.push(current);
      current = '';
    }
    if (estimateTextWidthMm(word, fontSizePt) <= maxWidthMm + EPSILON) {
      current = word;
    } else if (breakLongWords) {
      let chunk = '';
      for (const char of Array.from(word)) {
        const next = chunk + char;
        if (chunk && estimateTextWidthMm(next, fontSizePt) > maxWidthMm + EPSILON) {
          lines.push(chunk);
          chunk = char;
        } else {
          chunk = next;
        }
      }
      current = chunk;
    } else {
      unbreakableWord = true;
      current = word;
    }
  }
  if (current) lines.push(current);
  return { lines, unbreakableWord };
}

/**
 * Fits text into a field box. Shrinks a single line to the floor first, then
 * wraps at the floor font size, then returns warnings when it still does not
 * fit. Every input word is preserved in the returned lines.
 *
 * @param {object} options
 * @param {string} options.text
 * @param {number} options.widthMm - field width in mm
 * @param {number} options.heightMm - field height in mm
 * @param {number} options.fontSizePt - starting font size in points
 * @param {number} [options.minFontSizePt=5] - shrink floor in points
 * @param {number} [options.lineHeight] - line height multiplier; default 2.0 for Urdu, 1.2 otherwise
 * @param {number} [options.shrinkStepPt=0.25] - shrink step in points
 * @param {number} [options.maxLines] - optional line-count ceiling
 * @param {boolean} [options.breakLongWords=true] - split an over-wide word by characters instead of overflowing
 */
export function fitText(options) {
  if (!options || typeof options !== 'object' || Array.isArray(options)) {
    throw new TypeError('fitText options must be a non-null object');
  }

  const {
    text,
    widthMm,
    heightMm,
    fontSizePt,
    minFontSizePt = DEFAULT_MIN_FONT_SIZE_PT,
    shrinkStepPt = 0.25,
    breakLongWords = true,
    maxLines,
  } = options;

  if (typeof text !== 'string') {
    throw new TypeError('text must be a string');
  }
  if (!isFinitePositive(widthMm) || !isFinitePositive(heightMm)) {
    throw new RangeError('widthMm and heightMm must be finite positive numbers');
  }
  if (!isFinitePositive(fontSizePt)) {
    throw new RangeError('fontSizePt must be a finite positive number');
  }
  if (!isFinitePositive(minFontSizePt) || minFontSizePt > fontSizePt) {
    throw new RangeError('minFontSizePt must be positive and not greater than fontSizePt');
  }
  if (!isFinitePositive(shrinkStepPt)) {
    throw new RangeError('shrinkStepPt must be a finite positive number');
  }
  if (maxLines !== undefined && (!Number.isInteger(maxLines) || maxLines < 1)) {
    throw new RangeError('maxLines must be a positive integer');
  }

  const direction = detectTextDirection(text);
  const hasRtl = direction === 'rtl' || direction === 'mixed';
  const lineHeight =
    options.lineHeight === undefined
      ? hasRtl
        ? URDU_LINE_HEIGHT
        : LATIN_LINE_HEIGHT
      : options.lineHeight;
  if (!isFinitePositive(lineHeight)) {
    throw new RangeError('lineHeight must be a finite positive number');
  }

  const base = {
    text,
    direction,
    baseDirection: baseDirection(text),
    lineHeight,
    minFontSizePt: round2(minFontSizePt),
    truncated: false,
  };

  if (text.trim() === '') {
    return {
      ...base,
      fontSizePt: round2(fontSizePt),
      lines: [],
      lineCount: 0,
      wrapped: false,
      fits: true,
      requiredWidthMm: 0,
      requiredHeightMm: 0,
      warnings: [],
    };
  }

  const maxLinesByHeight = (height) =>
    Math.floor((height + EPSILON) / (lineHeight * minFontSizePt * PT_TO_MM));

  // Step 1: shrink a single line toward the floor.
  const steps = Math.floor((fontSizePt - minFontSizePt) / shrinkStepPt + 1e-9);
  for (let i = 0; i <= steps; i++) {
    const size = round2(Math.max(minFontSizePt, fontSizePt - i * shrinkStepPt));
    const width = estimateTextWidthMm(text, size);
    const height = lineHeight * size * PT_TO_MM;
    if (width <= widthMm + EPSILON && height <= heightMm + EPSILON) {
      return {
        ...base,
        fontSizePt: size,
        lines: [text],
        lineCount: 1,
        wrapped: false,
        fits: true,
        requiredWidthMm: round2(width),
        requiredHeightMm: round2(height),
        warnings: [],
      };
    }
    if (size <= minFontSizePt + EPSILON) break;
  }

  // Step 2: wrap at the floor font size. Never drop or replace text.
  const floorSize = round2(minFontSizePt);
  const words = text.trim().split(/\s+/);
  const { lines, unbreakableWord } = wrapWords(
    words,
    widthMm,
    floorSize,
    breakLongWords,
  );
  const lineWidths = lines.map((line) => estimateTextWidthMm(line, floorSize));
  const requiredWidthMm = lineWidths.reduce((max, value) => Math.max(max, value), 0);
  const requiredHeightMm = lines.length * lineHeight * floorSize * PT_TO_MM;
  const limitByHeight = maxLinesByHeight(heightMm);
  const limit = maxLines === undefined ? limitByHeight : Math.min(maxLines, limitByHeight);

  let fits = true;
  const warnings = [];
  if (unbreakableWord || lineWidths.some((value) => value > widthMm + EPSILON)) {
    fits = false;
    warnings.push(
      `Text overflow: a word is wider than the ${widthMm} mm field at ${floorSize} pt`,
    );
  }
  if (lines.length > limit) {
    fits = false;
    warnings.push(
      `Text overflow: ${lines.length} lines at ${floorSize} pt need ${round2(requiredHeightMm)} mm; the field holds ${limit} line(s)`,
    );
  }

  return {
    ...base,
    fontSizePt: floorSize,
    lines,
    lineCount: lines.length,
    wrapped: lines.length > 1,
    fits,
    requiredWidthMm: round2(requiredWidthMm),
    requiredHeightMm: round2(requiredHeightMm),
    warnings,
  };
}
