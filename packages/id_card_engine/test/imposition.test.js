import test from 'node:test';
import assert from 'node:assert/strict';
import { impose } from '../src/imposition.js';
const card = { cardWidthMm: 85.6, cardHeightMm: 53.98 };
test('A4 fits 2 x 4 CR80 cards with 3 mm bleed', () => {
  const r = impose({ ...card, count: 10 });
  assert.equal(r.cols, 2); assert.equal(r.rows, 4);
  assert.equal(r.perSheet, 8);
});
test('splits into sheets and keeps cards inside the printable area', () => {
  const r = impose({ ...card, count: 17 });
  assert.equal(r.sheetCount, 3);
  for (const s of r.sheets) for (const c of s.cards) {
    assert.ok(c.trimXMm - 3 >= 8 - 0.01 && c.trimXMm + 85.6 + 3 <= 202 + 0.01);
    assert.ok(c.trimYMm - 3 >= 8 - 0.01 && c.trimYMm + 53.98 + 3 <= 289 + 0.01);
  }
});
test('zero cards gives zero sheets and bad input throws', () => {
  assert.equal(impose({ ...card, count: 0 }).sheetCount, 0);
  assert.throws(() => impose({ ...card, count: -1 }), RangeError);
  assert.throws(() => impose({ ...card, paper: 'A0', count: 1 }), RangeError);
  assert.throws(() => impose({ cardWidthMm: 400, cardHeightMm: 53.98, count: 1 }), RangeError);
});
test('cards never overlap', () => {
  const r = impose({ ...card, count: 8, gutterMm: 1 }), cs = r.sheets[0].cards;
  for (let i = 0; i < cs.length; i++) for (let j = i + 1; j < cs.length; j++) {
    const a = cs[i], b = cs[j];
    const ox = a.trimXMm < b.trimXMm + 85.6 && b.trimXMm < a.trimXMm + 85.6, oy = a.trimYMm < b.trimYMm + 53.98 && b.trimYMm < a.trimYMm + 53.98;
    assert.ok(!(ox && oy));
  }
});
