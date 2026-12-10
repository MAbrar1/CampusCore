export const CR80 = Object.freeze({ widthMm: 85.60, heightMm: 53.98 });

/** Validate physical print geometry before any renderer or printer adapter is invoked.
 * Orientation aware: a portrait card is CR80 rotated. Does not render or verify credentials. */
export function validatePrintGeometry({ widthMm, heightMm, bleedMm, safeMarginMm, dpi = 300, qrSizeMm }) {
  const errors = [], warnings = [];
  const values = { widthMm, heightMm, bleedMm, safeMarginMm, dpi, qrSizeMm };
  for (const [key, value] of Object.entries(values)) {
    if (typeof value !== 'number' || !Number.isFinite(value)) errors.push(`${key} must be a finite number`);
  }
  if (errors.length) return { valid: false, errors, warnings };
  if (widthMm <= 0 || heightMm <= 0) errors.push('Card dimensions must be greater than zero');
  if (bleedMm < 0 || bleedMm > 5) errors.push('Bleed must be between 0 and 5 mm');
  if (safeMarginMm < 2 || safeMarginMm > 10) errors.push('Safe margin must be between 2 and 10 mm');
  if (dpi !== 300) errors.push('Print export DPI must be exactly 300');
  if (qrSizeMm < 18) errors.push('QR code must be at least 18 mm');
  if (2 * (bleedMm + safeMarginMm) >= Math.min(widthMm, heightMm)) errors.push('Bleed and safe zones consume the card face');
  const [a, b] = [Math.max(widthMm, heightMm), Math.min(widthMm, heightMm)];
  if (Math.abs(a - CR80.widthMm) > 0.2 || Math.abs(b - CR80.heightMm) > 0.2) warnings.push('Dimensions differ from CR80; confirm stock and printer profile');
  return { valid: errors.length === 0, errors, warnings,
    pixelWidth: Math.round((widthMm / 25.4) * dpi), pixelHeight: Math.round((heightMm / 25.4) * dpi), standard: 'CR80' };
}
