import { validatePrintGeometry } from './preflight.js';
const PROFILE = 'CC8-sealed-aead-ed25519-v1';
const CUSTOM_KEY = /^custom_[a-z0-9_]{1,24}$/;
const MAX_CUSTOM = 6;

/** Checks tenant identity binding, QR privacy profile, field geometry and custom fields.
 * Never issues, signs or verifies a credential and never renders a production PDF. */
export function validateCardTemplate(t) {
  const errors = [], warnings = [];
  if (!t || typeof t !== 'object') return { valid: false, errors: ['Template must be an object'], warnings };
  if (t.schemaVersion !== 2) errors.push('schemaVersion must be 2');
  if (!t.templateId || !Number.isInteger(t.version) || t.version < 1) errors.push('Template identity/version is missing');
  if (!['student', 'staff'].includes(t.subjectType)) errors.push('Subject type must be student or staff');
  if (t.tenantIdentityRequired !== true) errors.push('Template must require tenant-provided school identity');
  if (t.brandBindings?.logo !== 'tenant.identity.logo' || t.brandBindings?.schoolName !== 'tenant.identity.name')
    errors.push('School logo and name must be bound to the active tenant identity');
  const page = t.page ?? {}, card = t.card ?? {};
  if (!['landscape', 'portrait'].includes(card.orientation)) errors.push('Orientation must be landscape or portrait');
  else if ((card.orientation === 'landscape') !== (card.widthMm > card.heightMm)) errors.push('Orientation does not match card width and height');
  const geom = validatePrintGeometry({ widthMm: card.widthMm, heightMm: card.heightMm, bleedMm: page.bleedMm, safeMarginMm: page.safeMarginMm, dpi: page.dpi, qrSizeMm: t.qr?.minimumSizeMm });
  errors.push(...geom.errors); warnings.push(...geom.warnings);
  if (page.dpi !== 300 || t.print?.targetDpi !== 300) errors.push('Both page and print target DPI must equal 300');
  if (t.qr?.credentialProfile !== PROFILE) errors.push('Unsupported or unsafe QR credential profile');
  if (t.qr?.plaintextPii !== false) errors.push('QR payload must not contain plaintext PII');
  const seen = new Set(); let qr = null, school = false, custom = 0;
  for (const f of Array.isArray(t.fields) ? t.fields : []) {
    const id = `${f.side}:${f.key}`;
    if (seen.has(id)) errors.push(`Duplicate field ${id}`); seen.add(id);
    if (!['front', 'back'].includes(f.side)) errors.push(`${id}: side must be front or back`);
    if (f.key?.startsWith('custom_')) {
      custom++;
      if (!CUSTOM_KEY.test(f.key)) errors.push(`${id}: custom key must match custom_[a-z0-9_]`);
      if (!/^custom\.[a-z0-9_]{1,24}$/.test(f.binding ?? '')) errors.push(`${id}: custom binding must be custom.<name>`);
    }
    if (f.key === 'school_name' && f.side === 'front') { school = true; if (f.binding !== 'tenant.identity.name') errors.push('Front school name must bind to tenant.identity.name'); }
    if (f.key === 'school_logo' && f.binding !== 'tenant.identity.logo') errors.push('Logo must bind to tenant.identity.logo');
    if (f.key === 'qr') qr = f;
    for (const k of ['xMm', 'yMm', 'widthMm', 'heightMm', 'fontSizePt'])
      if (typeof f[k] !== 'number' || !Number.isFinite(f[k])) errors.push(`${id}: ${k} must be numeric`);
    if (f.tenantScoped !== true) errors.push(`${id}: field must be tenant-scoped`);
    if (f.xMm < 3 || f.yMm < 3 || f.xMm + f.widthMm > card.widthMm - 3 || f.yMm + f.heightMm > card.heightMm - 3) errors.push(`${id}: field exceeds the 3 mm safe area`);
  }
  if (custom > MAX_CUSTOM) errors.push(`At most ${MAX_CUSTOM} custom fields are allowed`);
  if (!school) errors.push('Front school identity field is required');
  if (!qr || qr.widthMm < 18 || qr.heightMm < 18 || qr.binding !== 'credential.opaque') errors.push('QR field must be at least 18 x 18 mm and bound to the opaque credential');
  return { valid: errors.length === 0, errors, warnings, pixelWidth: geom.pixelWidth, pixelHeight: geom.pixelHeight, standard: geom.standard };
}
