const MM_PER_INCH = 25.4;
const CR80_TOLERANCE_MM = 0.2;

export const CR80 = Object.freeze({
  widthMm: 85.6,
  heightMm: 53.98,
});

/**
 * Validates physical print geometry before any renderer or printer adapter is invoked.
 * Orientation-aware: a portrait card is CR80 rotated. Does not render or verify credentials.
 *
 * @param {object} options
 * @param {number} options.widthMm
 * @param {number} options.heightMm
 * @param {number} options.bleedMm
 * @param {number} options.safeMarginMm
 * @param {number} [options.dpi=300]
 * @param {number} options.qrSizeMm
 */
export function validatePrintGeometry(options) {
  const errors = [];
  const warnings = [];

  if (!options || typeof options !== 'object') {
    return {
      valid: false,
      errors: ['Print geometry options must be a non-null object'],
      warnings,
      standard: 'unknown',
      orientation: 'unknown',
    };
  }

  const {
    widthMm,
    heightMm,
    bleedMm,
    safeMarginMm,
    dpi = 300,
    qrSizeMm,
  } = options;

  const numericFields = {
    widthMm,
    heightMm,
    bleedMm,
    safeMarginMm,
    dpi,
    qrSizeMm,
  };

  for (const [key, value] of Object.entries(numericFields)) {
    if (typeof value !== 'number' || !Number.isFinite(value)) {
      errors.push(`${key} must be a finite number`);
    }
  }

  if (errors.length > 0) {
    return {
      valid: false,
      errors,
      warnings,
      standard: 'unknown',
      orientation: 'unknown',
    };
  }

  const orientation = widthMm >= heightMm ? 'landscape' : 'portrait';
  const longSide = Math.max(widthMm, heightMm);
  const shortSide = Math.min(widthMm, heightMm);
  const isCr80 =
    Math.abs(longSide - CR80.widthMm) <= CR80_TOLERANCE_MM &&
    Math.abs(shortSide - CR80.heightMm) <= CR80_TOLERANCE_MM;
  const standard = isCr80 ? 'CR80' : 'custom';

  if (widthMm <= 0 || heightMm <= 0) {
    errors.push('Card dimensions must be greater than zero');
  }
  if (bleedMm < 0 || bleedMm > 5) {
    errors.push('Bleed must be between 0 and 5 mm');
  }
  if (safeMarginMm < 2 || safeMarginMm > 10) {
    errors.push('Safe margin must be between 2 and 10 mm');
  }
  if (dpi !== 300) {
    errors.push('Print export DPI must be exactly 300');
  }
  if (qrSizeMm < 18) {
    errors.push('QR code must be at least 18 mm');
  }

  if (widthMm > 0 && heightMm > 0 && safeMarginMm >= 0) {
    if (2 * (bleedMm + safeMarginMm) >= shortSide) {
      errors.push('Bleed and safe zones consume the card face');
    }

    const maxSafeSpanMm = shortSide - 2 * safeMarginMm;
    if (maxSafeSpanMm > 0 && qrSizeMm > maxSafeSpanMm) {
      errors.push('QR code exceeds safe printable area');
    }
  }

  if (!isCr80) {
    warnings.push(
      'Dimensions differ from CR80; confirm stock and printer profile',
    );
  }

  const valid = errors.length === 0;
  if (!valid) {
    return {
      valid: false,
      errors,
      warnings,
      standard,
      orientation,
    };
  }

  return {
    valid: true,
    errors: [],
    warnings,
    standard,
    orientation,
    pixelWidth: Math.round((widthMm / MM_PER_INCH) * dpi),
    pixelHeight: Math.round((heightMm / MM_PER_INCH) * dpi),
  };
}
