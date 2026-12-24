import test from 'node:test';
import assert from 'node:assert/strict';
import {
  DEFAULT_MIN_FONT_SIZE_PT,
  URDU_LINE_HEIGHT,
  detectTextDirection,
  estimateTextWidthMm,
  fitText,
} from '../src/fit.js';

test('short Latin name fits on one line at the starting size', () => {
  const result = fitText({
    text: 'Ayesha Khan',
    widthMm: 40,
    heightMm: 6,
    fontSizePt: 11,
  });
  assert.equal(result.fits, true);
  assert.equal(result.wrapped, false);
  assert.equal(result.fontSizePt, 11);
  assert.deepEqual(result.lines, ['Ayesha Khan']);
  assert.equal(result.truncated, false);
  assert.deepEqual(result.warnings, []);
  assert.equal(result.direction, 'ltr');
  assert.equal(result.lineHeight, 1.2);
});

test('long name shrinks then wraps at the floor without losing words', () => {
  const text = 'Muhammad Abdul Rahman Siddiqui Qureshi';
  const result = fitText({
    text,
    widthMm: 20,
    heightMm: 16,
    fontSizePt: 11,
    minFontSizePt: 7,
  });
  assert.equal(result.fits, true);
  assert.equal(result.wrapped, true);
  assert.equal(result.fontSizePt, 7);
  assert.ok(result.lines.length > 1);
  assert.deepEqual(result.lines.join(' ').split(/\s+/), text.split(/\s+/));
  assert.equal(result.truncated, false);
  assert.ok(!result.lines.join(' ').includes('…'));
  assert.deepEqual(result.warnings, []);
});

test('overflowing name warns and still keeps every character', () => {
  const text = 'Muhammad Abdul Rahman Siddiqui Qureshi Khan Baloch';
  const result = fitText({
    text,
    widthMm: 12,
    heightMm: 2.5,
    fontSizePt: 11,
  });
  assert.equal(result.fits, false);
  assert.equal(result.truncated, false);
  assert.ok(result.warnings.some((warning) => warning.toLowerCase().includes('overflow')));
  assert.equal(result.lines.join('').replace(/\s+/g, ''), text.replace(/\s+/g, ''));
});

test('an over-wide single word splits by characters instead of truncating', () => {
  const text = 'AbdurRahmanSiddiqui';
  const result = fitText({
    text,
    widthMm: 4,
    heightMm: 20,
    fontSizePt: 8,
  });
  assert.equal(result.fits, true);
  assert.equal(result.wrapped, true);
  assert.equal(result.lines.join(''), text);
  assert.equal(result.truncated, false);
});

test('maxLines and breakLongWords=false report overflow warnings', () => {
  const capped = fitText({
    text: 'Muhammad Abdul Rahman',
    widthMm: 14,
    heightMm: 30,
    fontSizePt: 10,
    maxLines: 1,
  });
  assert.equal(capped.fits, false);
  assert.ok(capped.warnings.some((warning) => warning.includes('1 line')));

  const unbreakable = fitText({
    text: 'Supercalifragilistic',
    widthMm: 2,
    heightMm: 100,
    fontSizePt: 6,
    breakLongWords: false,
  });
  assert.equal(unbreakable.fits, false);
  assert.deepEqual(unbreakable.lines, ['Supercalifragilistic']);
  assert.ok(unbreakable.warnings.some((warning) => warning.includes('wider than')));
});

test('Urdu text uses Nastaliq line height and right-to-left base direction', () => {
  const result = fitText({
    text: 'محمد عبدالرحمن',
    widthMm: 20,
    heightMm: 12,
    fontSizePt: 11,
  });
  assert.equal(result.direction, 'rtl');
  assert.equal(result.baseDirection, 'rtl');
  assert.equal(result.lineHeight, URDU_LINE_HEIGHT);
  assert.equal(result.fits, true);
  assert.equal(result.truncated, false);
});

test('mixed Urdu and Latin text is flagged with first-strong base direction', () => {
  assert.equal(detectTextDirection('Ali محمد'), 'mixed');
  assert.equal(detectTextDirection('محمد Ali'), 'mixed');
  assert.equal(detectTextDirection('Ali Khan'), 'ltr');
  const mixed = fitText({
    text: 'Ali محمد',
    widthMm: 25,
    heightMm: 10,
    fontSizePt: 10,
  });
  assert.equal(mixed.direction, 'mixed');
  assert.equal(mixed.baseDirection, 'ltr');
  assert.equal(mixed.lines.join(' '), 'Ali محمد');
  assert.equal(mixed.truncated, false);
});

test('empty text fits with no lines and default floor is five points', () => {
  const result = fitText({
    text: '   ',
    widthMm: 10,
    heightMm: 5,
    fontSizePt: 9,
  });
  assert.equal(result.fits, true);
  assert.deepEqual(result.lines, []);
  assert.equal(result.fontSizePt, 9);
  assert.equal(DEFAULT_MIN_FONT_SIZE_PT, 5);
});

test('width estimate scales with font size and rejects bad input', () => {
  const width = estimateTextWidthMm('Khan', 10);
  assert.ok(width > 0);
  assert.ok(Math.abs(estimateTextWidthMm('Khan', 20) - width * 2) < 1e-9);
  assert.throws(() => estimateTextWidthMm(42, 10), TypeError);
  assert.throws(() => fitText({ text: 'x', widthMm: 0, heightMm: 5, fontSizePt: 8 }), RangeError);
  assert.throws(() => fitText({ text: 'x', widthMm: 5, heightMm: 5, fontSizePt: 8, minFontSizePt: 9 }), RangeError);
  assert.throws(() => fitText({ text: 'x', widthMm: 5, heightMm: 5, fontSizePt: 8, maxLines: 0 }), RangeError);
});
