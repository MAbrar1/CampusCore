import test from 'node:test';
import assert from 'node:assert/strict';
import { validatePrintGeometry } from '../src/preflight.js';

test('accepts a CR80 300 dpi geometry with safe bleed and QR size', () => {
  const result = validatePrintGeometry({ widthMm: 85.6, heightMm: 53.98, bleedMm: 3, safeMarginMm: 3, dpi: 300, qrSizeMm: 18 });
  assert.equal(result.valid, true);
  assert.equal(result.pixelWidth, 1011);
  assert.equal(result.pixelHeight, 638);
});

test('rejects QR below 18mm and non-300 DPI export', () => {
  const result = validatePrintGeometry({ widthMm: 85.6, heightMm: 53.98, bleedMm: 3, safeMarginMm: 3, dpi: 150, qrSizeMm: 12 });
  assert.equal(result.valid, false);
  assert.ok(result.errors.some((x) => x.includes('18 mm')));
  assert.ok(result.errors.some((x) => x.includes('300')));
});

test('rejects bleed/safe zone collision', () => {
  const result = validatePrintGeometry({ widthMm: 30, heightMm: 25, bleedMm: 5, safeMarginMm: 10, dpi: 300, qrSizeMm: 18 });
  assert.equal(result.valid, false);
});
