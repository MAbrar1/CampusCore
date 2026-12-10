import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile, readdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { dirname, resolve } from 'node:path';
import { validateCardTemplate } from '../src/template-preflight.js';
const dir = resolve(dirname(fileURLToPath(import.meta.url)), '../templates');
const load = async (n) => JSON.parse(await readFile(resolve(dir, n), 'utf8'));
for (const name of await readdir(dir)) {
  test(`${name} passes physical preflight`, async () => {
    const t = await load(name), r = validateCardTemplate(t);
    assert.deepEqual(r.errors, []);
    assert.equal(r.valid, true);
    const land = t.card.orientation === 'landscape';
    assert.equal(r.pixelWidth, land ? 1011 : 638);
    assert.equal(r.pixelHeight, land ? 638 : 1011);
  });
}
test('rejects missing tenant identity and legacy QR profile', async () => {
  const t = await load('student-classic-landscape.json');
  t.tenantIdentityRequired = false; t.qr.credentialProfile = 'signed-plaintext-v1'; t.qr.plaintextPii = true;
  const r = validateCardTemplate(t);
  assert.equal(r.valid, false);
  for (const s of ['tenant-provided school identity', 'unsafe QR', 'plaintext PII']) assert.ok(r.errors.some(x => x.includes(s)), s);
});
test('rejects fields outside the safe area', async () => {
  const t = await load('student-classic-landscape.json');
  t.fields.find(x => x.key === 'full_name' && x.side === 'front').xMm = 80;
  assert.ok(validateCardTemplate(t).errors.some(x => x.includes('3 mm safe area')));
});
test('accepts custom fields with the right shape and rejects bad ones', async () => {
  const t = await load('student-classic-landscape.json');
  t.fields.push({ key: 'custom_house', side: 'front', xMm: 30, yMm: 42, widthMm: 30, heightMm: 4, fontSizePt: 6.5, alignment: 'left', binding: 'custom.house', tenantScoped: true });
  assert.equal(validateCardTemplate(t).valid, true);
  t.fields.at(-1).binding = 'subject.house';
  assert.ok(validateCardTemplate(t).errors.some(x => x.includes('custom binding')));
});
test('rejects more than six custom fields and mismatched orientation', async () => {
  const t = await load('student-classic-landscape.json');
  for (let i = 0; i < 7; i++) t.fields.push({ key: `custom_f${i}`, side: 'back', xMm: 4, yMm: 40, widthMm: 5, heightMm: 3, fontSizePt: 6, alignment: 'left', binding: `custom.f${i}`, tenantScoped: true });
  assert.ok(validateCardTemplate(t).errors.some(x => x.includes('At most 6')));
  const u = await load('student-classic-landscape.json'); u.card.orientation = 'portrait';
  assert.ok(validateCardTemplate(u).errors.some(x => x.includes('Orientation does not match')));
});
test('requires the QR to be on a face and tenant bound', async () => {
  const t = await load('student-classic-portrait.json');
  t.fields = t.fields.filter(f => f.key !== 'qr');
  assert.ok(validateCardTemplate(t).errors.some(x => x.includes('QR field')));
});
