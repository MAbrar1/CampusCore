import { validatePrintGeometry } from './preflight.js';

const CREDENTIAL_PROFILE = 'CC8-sealed-aead-ed25519-v1';
const CUSTOM_KEY_PATTERN = /^custom_([a-z0-9_]{1,24})$/;
const CUSTOM_BINDING_PATTERN = /^custom\.([a-z0-9_]{1,24})$/;
const MAX_CUSTOM_FIELDS = 6;
const MIN_QR_MM = 18;
const MIN_FIELD_SAFE_MM = 3;
const TARGET_PRINT_DPI = 300;

function isFiniteNumber(val) {
  return typeof val === 'number' && Number.isFinite(val);
}

/**
 * Checks tenant identity binding, QR privacy profile, field geometry and custom fields.
 * Never issues, signs or verifies a credential and never renders a production PDF.
 *
 * @param {object} template
 */
export function validateCardTemplate(template) {
  const errors = [];
  const warnings = [];

  if (!template || typeof template !== 'object' || Array.isArray(template)) {
    return {
      valid: false,
      errors: ['Template must be a non-null object'],
      warnings,
    };
  }

  if (template.schemaVersion !== 2) {
    errors.push('schemaVersion must be 2');
  }

  const templateId =
    typeof template.templateId === 'string' ? template.templateId.trim() : '';
  if (!templateId || !Number.isInteger(template.version) || template.version < 1) {
    errors.push('Template identity/version is missing');
  }

  if (!['student', 'staff'].includes(template.subjectType)) {
    errors.push('Subject type must be student or staff');
  }

  if (template.tenantIdentityRequired !== true) {
    errors.push('Template must require tenant-provided school identity');
  }

  if (
    template.brandBindings?.logo !== 'tenant.identity.logo' ||
    template.brandBindings?.schoolName !== 'tenant.identity.name'
  ) {
    errors.push('School logo and name must be bound to the active tenant identity');
  }

  const page =
    template.page && typeof template.page === 'object' ? template.page : {};
  const card =
    template.card && typeof template.card === 'object' ? template.card : {};
  const qrConfig =
    template.qr && typeof template.qr === 'object' ? template.qr : {};
  const printConfig =
    template.print && typeof template.print === 'object' ? template.print : {};

  if (!['landscape', 'portrait'].includes(card.orientation)) {
    errors.push('Orientation must be landscape or portrait');
  } else if (
    isFiniteNumber(card.widthMm) &&
    isFiniteNumber(card.heightMm) &&
    card.widthMm !== card.heightMm &&
    (card.orientation === 'landscape') !== (card.widthMm > card.heightMm)
  ) {
    errors.push('Orientation does not match card width and height');
  }

  const geom = validatePrintGeometry({
    widthMm: card.widthMm,
    heightMm: card.heightMm,
    bleedMm: page.bleedMm,
    safeMarginMm: page.safeMarginMm,
    dpi: page.dpi,
    qrSizeMm: qrConfig.minimumSizeMm,
  });

  if (Array.isArray(geom.errors)) {
    errors.push(...geom.errors);
  }
  if (Array.isArray(geom.warnings)) {
    warnings.push(...geom.warnings);
  }

  if (page.dpi !== TARGET_PRINT_DPI || printConfig.targetDpi !== TARGET_PRINT_DPI) {
    errors.push(`Both page and print target DPI must equal ${TARGET_PRINT_DPI}`);
  }

  if (qrConfig.credentialProfile !== CREDENTIAL_PROFILE) {
    errors.push('Unsupported or unsafe QR credential profile');
  }

  if (qrConfig.plaintextPii !== false) {
    errors.push('QR payload must not contain plaintext PII');
  }

  if (template.fields !== undefined && !Array.isArray(template.fields)) {
    errors.push('Template fields must be an array');
  }

  const safeInsetMm = isFiniteNumber(page.safeMarginMm)
    ? Math.max(MIN_FIELD_SAFE_MM, page.safeMarginMm)
    : MIN_FIELD_SAFE_MM;

  const seenKeys = new Set();
  let qrField = null;
  let hasFrontSchoolName = false;
  let customCount = 0;

  const fields = Array.isArray(template.fields) ? template.fields : [];
  for (let i = 0; i < fields.length; i++) {
    const field = fields[i];
    if (!field || typeof field !== 'object' || Array.isArray(field)) {
      errors.push(`fields[${i}]: field entry must be a non-null object`);
      continue;
    }

    const side = typeof field.side === 'string' ? field.side.trim() : '';
    const key = typeof field.key === 'string' ? field.key.trim() : '';
    const fieldId = `${side || '<missing-side>'}:${key || `<index-${i}>`}`;

    if (key === '') {
      errors.push(`${fieldId}: field key is required`);
    }

    if (seenKeys.has(fieldId)) {
      errors.push(`Duplicate field ${fieldId}`);
    }
    seenKeys.add(fieldId);

    if (!['front', 'back'].includes(side)) {
      errors.push(`${fieldId}: side must be front or back`);
    }

    if (key.startsWith('custom_')) {
      customCount++;
      const keyMatch = CUSTOM_KEY_PATTERN.exec(key);
      const binding =
        typeof field.binding === 'string' ? field.binding.trim() : '';
      const bindingMatch = CUSTOM_BINDING_PATTERN.exec(binding);

      if (!keyMatch) {
        errors.push(`${fieldId}: custom key must match custom_[a-z0-9_]{1,24}`);
      }
      if (!bindingMatch) {
        errors.push(`${fieldId}: custom binding must match custom.<name>`);
      }
      if (keyMatch && bindingMatch && keyMatch[1] !== bindingMatch[1]) {
        errors.push(
          `${fieldId}: custom binding "${binding}" must match key "${key}"`,
        );
      }
    }

    if (key === 'school_name' && side === 'front') {
      hasFrontSchoolName = true;
      if (field.binding !== 'tenant.identity.name') {
        errors.push('Front school name must bind to tenant.identity.name');
      }
    }

    if (key === 'school_logo' && field.binding !== 'tenant.identity.logo') {
      errors.push('Logo must bind to tenant.identity.logo');
    }

    if (key === 'qr') {
      qrField = field;
    }

    let numericOk = true;
    for (const metric of ['xMm', 'yMm', 'widthMm', 'heightMm', 'fontSizePt']) {
      if (!isFiniteNumber(field[metric])) {
        errors.push(`${fieldId}: ${metric} must be numeric`);
        numericOk = false;
      }
    }

    if (field.tenantScoped !== true) {
      errors.push(`${fieldId}: field must be tenant-scoped`);
    }

    if (
      numericOk &&
      isFiniteNumber(card.widthMm) &&
      isFiniteNumber(card.heightMm)
    ) {
      if (field.widthMm <= 0 || field.heightMm <= 0 || field.fontSizePt <= 0) {
        errors.push(`${fieldId}: dimensions and fontSizePt must be positive`);
      }
      if (
        field.xMm < safeInsetMm ||
        field.yMm < safeInsetMm ||
        field.xMm + field.widthMm > card.widthMm - safeInsetMm ||
        field.yMm + field.heightMm > card.heightMm - safeInsetMm
      ) {
        errors.push(
          `${fieldId}: field exceeds the ${safeInsetMm} mm safe area`,
        );
      }
    }
  }

  if (customCount > MAX_CUSTOM_FIELDS) {
    errors.push(`At most ${MAX_CUSTOM_FIELDS} custom fields are allowed`);
  }

  if (!hasFrontSchoolName) {
    errors.push('Front school identity field is required');
  }

  if (
    !qrField ||
    !isFiniteNumber(qrField.widthMm) ||
    !isFiniteNumber(qrField.heightMm) ||
    qrField.widthMm < MIN_QR_MM ||
    qrField.heightMm < MIN_QR_MM ||
    qrField.binding !== 'credential.opaque'
  ) {
    errors.push(
      `QR field must be at least ${MIN_QR_MM} x ${MIN_QR_MM} mm and bound to the opaque credential`,
    );
  } else if (Math.abs(qrField.widthMm - qrField.heightMm) > 0.01) {
    errors.push('QR field must be square');
  } else if (
    isFiniteNumber(qrConfig.minimumSizeMm) &&
    (qrField.widthMm < qrConfig.minimumSizeMm ||
      qrField.heightMm < qrConfig.minimumSizeMm)
  ) {
    errors.push('QR field is smaller than qr.minimumSizeMm');
  }

  return {
    valid: errors.length === 0,
    errors,
    warnings,
    pixelWidth: geom.pixelWidth,
    pixelHeight: geom.pixelHeight,
    standard: geom.standard,
  };
}
