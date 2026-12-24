import 'idstudio_models.dart';

/// Result of the local template schema and print/preflight checks.
class IdStudioPreflightResult {
  const IdStudioPreflightResult({
    required this.schemaErrors,
    required this.printErrors,
    required this.warnings,
    this.pixelWidth,
    this.pixelHeight,
    this.standard = 'unknown',
  });

  final List<String> schemaErrors;
  final List<String> printErrors;
  final List<String> warnings;
  final int? pixelWidth;
  final int? pixelHeight;
  final String standard;

  List<String> get errors => <String>[...schemaErrors, ...printErrors];
  bool get valid => errors.isEmpty;
  bool get schemaValid => schemaErrors.isEmpty;
}

const Set<String> _topLevelKeys = <String>{
  r'$schema',
  'schemaVersion',
  'templateId',
  'version',
  'subjectType',
  'tenantIdentityRequired',
  'brandBindings',
  'page',
  'card',
  'fonts',
  'canvas',
  'fields',
  'qr',
  'print',
  'approval',
};

const Set<String> _fieldKeys = <String>{
  'key',
  'side',
  'xMm',
  'yMm',
  'widthMm',
  'heightMm',
  'fontSizePt',
  'alignment',
  'binding',
  'tenantScoped',
};

const Set<String> _standardKeys = <String>{
  'school_logo',
  'school_name',
  'photo',
  'full_name',
  'admission_number',
  'employee_number',
  'class',
  'section',
  'role',
  'valid_until',
  'qr',
  'credential_reference',
  'verification_instructions',
  'issue_date',
  'signature_label',
};

final RegExp _customKeyPattern = RegExp(r'^custom_([a-z0-9_]{1,24})$');
final RegExp _customBindingPattern = RegExp(r'^custom\.([a-z0-9_]{1,24})$');
final RegExp _bindingPattern = RegExp(
  r'^(tenant\.identity\.(name|logo)|subject\.[a-z_]+|credential\.opaque|custom\.[a-z0-9_]{1,24})$',
);

bool _isNumber(Object? value) => value is num && value.isFinite;

bool _isInteger(Object? value) =>
    value is int || (value is num && value.isFinite && value == value.roundToDouble());

/// Validates a template JSON map against `contracts/id-card-template.schema.json`.
List<String> validateIdCardTemplateSchema(Map<String, Object?> json) {
  final errors = <String>[];

  for (final key in json.keys) {
    if (!_topLevelKeys.contains(key)) {
      errors.add('Unexpected top-level property: $key');
    }
  }
  for (final required in <String>[
    'schemaVersion',
    'templateId',
    'version',
    'subjectType',
    'tenantIdentityRequired',
    'brandBindings',
    'page',
    'card',
    'fields',
    'qr',
    'print',
  ]) {
    if (!json.containsKey(required)) {
      errors.add('Missing required property: $required');
    }
  }

  if (json['schemaVersion'] != 2) errors.add('schemaVersion must be 2');
  if (json['templateId'] is! String || (json['templateId'] as String).isEmpty) {
    errors.add('templateId must be a non-empty string');
  }
  if (!_isInteger(json['version']) || (json['version'] as num) < 1) {
    errors.add('version must be an integer of at least 1');
  }
  if (!<String>{'student', 'staff'}.contains(json['subjectType'])) {
    errors.add('subjectType must be student or staff');
  }
  if (json['tenantIdentityRequired'] != true) {
    errors.add('tenantIdentityRequired must be true');
  }

  final brand = json['brandBindings'];
  if (brand is! Map) {
    errors.add('brandBindings must be an object');
  } else {
    const requiredBrand = <String>{'primary', 'accent', 'logo', 'schoolName'};
    for (final key in brand.keys) {
      if (!requiredBrand.contains(key)) {
        errors.add('Unexpected brandBindings property: $key');
      }
    }
    for (final key in requiredBrand) {
      final value = brand[key];
      if (value is! String || value.isEmpty) {
        errors.add('brandBindings.$key must be a non-empty string');
      }
    }
  }

  final page = json['page'];
  if (page is! Map) {
    errors.add('page must be an object');
  } else {
    const requiredPage = <String>{'size', 'dpi', 'bleedMm', 'safeMarginMm'};
    for (final key in page.keys) {
      if (!requiredPage.contains(key)) errors.add('Unexpected page property: $key');
    }
    for (final key in requiredPage) {
      if (!page.containsKey(key)) errors.add('Missing page property: $key');
    }
    if (!<String>{'A4', 'Letter', 'custom'}.contains(page['size'])) {
      errors.add('page.size must be A4, Letter or custom');
    }
    if (page['dpi'] != idCardTargetDpi.toInt()) errors.add('page.dpi must be 300');
    if (!_isNumber(page['bleedMm']) ||
        (page['bleedMm'] as num) < 0 ||
        (page['bleedMm'] as num) > 5) {
      errors.add('page.bleedMm must be between 0 and 5');
    }
    if (!_isNumber(page['safeMarginMm']) ||
        (page['safeMarginMm'] as num) < 2 ||
        (page['safeMarginMm'] as num) > 10) {
      errors.add('page.safeMarginMm must be between 2 and 10');
    }
  }

  final card = json['card'];
  if (card is! Map) {
    errors.add('card must be an object');
  } else {
    const requiredCard = <String>{
      'widthMm',
      'heightMm',
      'orientation',
      'safeMarginMm',
      'bleedMm',
    };
    for (final key in card.keys) {
      if (!requiredCard.contains(key)) errors.add('Unexpected card property: $key');
    }
    for (final key in requiredCard) {
      if (!card.containsKey(key)) errors.add('Missing card property: $key');
    }
    if (!<num>[85.6, 53.98].contains(card['widthMm'])) {
      errors.add('card.widthMm must be 85.6 or 53.98');
    }
    if (!<num>[85.6, 53.98].contains(card['heightMm'])) {
      errors.add('card.heightMm must be 85.6 or 53.98');
    }
    if (!<String>{'landscape', 'portrait'}.contains(card['orientation'])) {
      errors.add('card.orientation must be landscape or portrait');
    }
    if (card['safeMarginMm'] != 3) errors.add('card.safeMarginMm must be 3');
    if (card['bleedMm'] != 3) errors.add('card.bleedMm must be 3');
  }

  if (json.containsKey('fonts') && json['fonts'] is! Map) {
    errors.add('fonts must be an object');
  }
  if (json.containsKey('canvas') && json['canvas'] is! Map) {
    errors.add('canvas must be an object');
  }
  if (json.containsKey('approval') && json['approval'] is! Map) {
    errors.add('approval must be an object');
  }

  final fields = json['fields'];
  if (fields is! List) {
    errors.add('fields must be an array');
  } else {
    if (fields.isEmpty) errors.add('fields must have at least one item');
    for (var i = 0; i < fields.length; i++) {
      final raw = fields[i];
      if (raw is! Map) {
        errors.add('fields[$i] must be an object');
        continue;
      }
      for (final key in raw.keys) {
        if (!_fieldKeys.contains(key)) {
          errors.add('fields[$i]: unexpected property $key');
        }
      }
      for (final key in _fieldKeys) {
        if (!raw.containsKey(key)) {
          errors.add('fields[$i]: missing property $key');
        }
      }
      final key = raw['key'];
      if (key is! String ||
          (!_standardKeys.contains(key) && !_customKeyPattern.hasMatch(key))) {
        errors.add('fields[$i]: invalid key');
      }
      if (!<String>{'front', 'back'}.contains(raw['side'])) {
        errors.add('fields[$i]: side must be front or back');
      }
      if (!_isNumber(raw['xMm']) || (raw['xMm'] as num) < 0) {
        errors.add('fields[$i]: xMm must be a non-negative number');
      }
      if (!_isNumber(raw['yMm']) || (raw['yMm'] as num) < 0) {
        errors.add('fields[$i]: yMm must be a non-negative number');
      }
      if (!_isNumber(raw['widthMm']) || (raw['widthMm'] as num) <= 0) {
        errors.add('fields[$i]: widthMm must be greater than 0');
      }
      if (!_isNumber(raw['heightMm']) || (raw['heightMm'] as num) <= 0) {
        errors.add('fields[$i]: heightMm must be greater than 0');
      }
      if (!_isNumber(raw['fontSizePt']) ||
          (raw['fontSizePt'] as num) < 5 ||
          (raw['fontSizePt'] as num) > 36) {
        errors.add('fields[$i]: fontSizePt must be between 5 and 36');
      }
      if (!<String>{'left', 'center', 'right'}.contains(raw['alignment'])) {
        errors.add('fields[$i]: alignment must be left, center or right');
      }
      final binding = raw['binding'];
      if (binding is! String || !_bindingPattern.hasMatch(binding)) {
        errors.add('fields[$i]: invalid binding');
      }
      if (raw['tenantScoped'] != true) {
        errors.add('fields[$i]: tenantScoped must be true');
      }
    }
  }

  final qr = json['qr'];
  if (qr is! Map) {
    errors.add('qr must be an object');
  } else {
    const qrKeys = <String>{'credentialProfile', 'minimumSizeMm', 'claims', 'plaintextPii'};
    for (final key in qr.keys) {
      if (!qrKeys.contains(key)) errors.add('Unexpected qr property: $key');
    }
    for (final required in <String>['credentialProfile', 'minimumSizeMm', 'plaintextPii']) {
      if (!qr.containsKey(required)) errors.add('Missing qr property: $required');
    }
    if (qr['credentialProfile'] != idCardCredentialProfile) {
      errors.add('qr.credentialProfile is not supported');
    }
    if (!_isNumber(qr['minimumSizeMm']) || (qr['minimumSizeMm'] as num) < idCardMinQrMm) {
      errors.add('qr.minimumSizeMm must be at least 18');
    }
    if (qr.containsKey('claims') && qr['claims'] is! String) {
      errors.add('qr.claims must be a string');
    }
    if (qr['plaintextPii'] != false) errors.add('qr.plaintextPii must be false');
  }

  final print = json['print'];
  if (print is! Map) {
    errors.add('print must be an object');
  } else {
    if (print['targetDpi'] != idCardTargetDpi.toInt()) {
      errors.add('print.targetDpi must be 300');
    }
    if (print['preflightRequired'] != true) {
      errors.add('print.preflightRequired must be true');
    }
    if (print.containsKey('scalePercent') && print['scalePercent'] != 100) {
      errors.add('print.scalePercent must be 100');
    }
    if (print.containsKey('embedFonts') && print['embedFonts'] is! bool) {
      errors.add('print.embedFonts must be a boolean');
    }
    if (print.containsKey('includeCropMarksOnSheets') &&
        print['includeCropMarksOnSheets'] is! bool) {
      errors.add('print.includeCropMarksOnSheets must be a boolean');
    }
  }

  return errors;
}

/// Validates the template model against the schema.
List<String> validateIdStudioTemplateSchema(IdStudioTemplate template) =>
    validateIdCardTemplateSchema(template.toJson());

/// Runs schema checks plus the same print-geometry and template preflight
/// rules as `packages/id_card_engine`.
IdStudioPreflightResult preflightIdStudioTemplate(IdStudioTemplate template) {
  final json = template.toJson();
  final schemaErrors = validateIdCardTemplateSchema(json);
  final printErrors = <String>[];
  final warnings = <String>[];

  if (!<String>{'student', 'staff'}.contains(template.subjectType)) {
    printErrors.add('Subject type must be student or staff');
  }
  if (!<String>{'landscape', 'portrait'}.contains(template.orientation)) {
    printErrors.add('Orientation must be landscape or portrait');
  } else if (template.widthMm != template.heightMm &&
      (template.orientation == 'landscape') != (template.widthMm > template.heightMm)) {
    printErrors.add('Orientation does not match card width and height');
  }

  const mmPerInch = 25.4;
  const tolerance = 0.2;
  final longSide = template.widthMm >= template.heightMm
      ? template.widthMm
      : template.heightMm;
  final shortSide = template.widthMm >= template.heightMm
      ? template.heightMm
      : template.widthMm;
  final isCr80 =
      (longSide - 85.6).abs() <= tolerance && (shortSide - 53.98).abs() <= tolerance;
  if (!isCr80) {
    warnings.add('Dimensions differ from CR80; confirm stock and printer profile');
  }

  if (template.widthMm <= 0 || template.heightMm <= 0) {
    printErrors.add('Card dimensions must be greater than zero');
  }
  if (template.bleedMm < 0 || template.bleedMm > 5) {
    printErrors.add('Bleed must be between 0 and 5 mm');
  }
  if (template.safeMarginMm < 2 || template.safeMarginMm > 10) {
    printErrors.add('Safe margin must be between 2 and 10 mm');
  }
  if (2 * (template.bleedMm + template.safeMarginMm) >= shortSide) {
    printErrors.add('Bleed and safe zones consume the card face');
  }
  final maxSafeSpan = shortSide - 2 * template.safeMarginMm;
  final qrMin = template.fields
      .where((field) => field.isQr)
      .map((field) => field.widthMm)
      .fold<double>(0, (a, b) => a > b ? a : b);
  if (maxSafeSpan > 0 && qrMin > maxSafeSpan) {
    printErrors.add('QR code exceeds safe printable area');
  }
  if (template.fields.any((field) => field.isQr && field.widthMm < idCardMinQrMm)) {
    printErrors.add('QR code must be at least 18 mm');
  }
  if (json['qr'] is Map && (json['qr'] as Map)['plaintextPii'] != false) {
    printErrors.add('QR payload must not contain plaintext PII');
  }

  final seenKeys = <String>{};
  var qrField = template.fields.where((field) => field.isQr).toList();
  var hasFrontSchoolName = false;
  var customCount = 0;
  final safeInset = template.safeInsetMm;

  for (var i = 0; i < template.fields.length; i++) {
    final field = template.fields[i];
    final side = field.side.trim();
    final key = field.key.trim();
    final fieldId = '${side.isEmpty ? '<missing-side>' : side}:${key.isEmpty ? '<index-$i>' : key}';

    if (key.isEmpty) printErrors.add('$fieldId: field key is required');
    if (!seenKeys.add(fieldId)) printErrors.add('Duplicate field $fieldId');
    if (!<String>{'front', 'back'}.contains(side)) {
      printErrors.add('$fieldId: side must be front or back');
    }

    if (key.startsWith('custom_')) {
      customCount++;
      final keyMatch = _customKeyPattern.firstMatch(key);
      final bindingMatch = _customBindingPattern.firstMatch(field.binding.trim());
      if (keyMatch == null) {
        printErrors.add('$fieldId: custom key must match custom_[a-z0-9_]{1,24}');
      }
      if (bindingMatch == null) {
        printErrors.add('$fieldId: custom binding must match custom.<name>');
      }
      if (keyMatch != null &&
          bindingMatch != null &&
          keyMatch.group(1) != bindingMatch.group(1)) {
        printErrors.add(
            '$fieldId: custom binding "${field.binding}" must match key "$key"');
      }
    }

    if (key == 'school_name' && side == 'front') {
      hasFrontSchoolName = true;
      if (field.binding != 'tenant.identity.name') {
        printErrors.add('Front school name must bind to tenant.identity.name');
      }
    }
    if (key == 'school_logo' && field.binding != 'tenant.identity.logo') {
      printErrors.add('Logo must bind to tenant.identity.logo');
    }

    if (field.widthMm <= 0 || field.heightMm <= 0 || field.fontSizePt <= 0) {
      printErrors.add('$fieldId: dimensions and fontSizePt must be positive');
    }
    if (field.xMm < safeInset ||
        field.yMm < safeInset ||
        field.xMm + field.widthMm > template.widthMm - safeInset ||
        field.yMm + field.heightMm > template.heightMm - safeInset) {
      printErrors.add('$fieldId: field exceeds the $safeInset mm safe area');
    }
  }

  if (customCount > idCardMaxCustomFields) {
    printErrors.add('At most $idCardMaxCustomFields custom fields are allowed');
  }
  if (!hasFrontSchoolName) {
    printErrors.add('Front school identity field is required');
  }

  final qr = qrField.isEmpty ? null : qrField.first;
  if (qr == null ||
      qr.widthMm < idCardMinQrMm ||
      qr.heightMm < idCardMinQrMm ||
      qr.binding != 'credential.opaque') {
    printErrors.add(
        'QR field must be at least 18 x 18 mm and bound to the opaque credential');
  } else if ((qr.widthMm - qr.heightMm).abs() > 0.01) {
    printErrors.add('QR field must be square');
  } else if (qr.widthMm < idCardMinQrMm || qr.heightMm < idCardMinQrMm) {
    printErrors.add('QR field is smaller than qr.minimumSizeMm');
  }

  final pixelWidth = (template.widthMm / mmPerInch * idCardTargetDpi).round();
  final pixelHeight = (template.heightMm / mmPerInch * idCardTargetDpi).round();

  return IdStudioPreflightResult(
    schemaErrors: schemaErrors,
    printErrors: printErrors,
    warnings: warnings,
    pixelWidth: pixelWidth,
    pixelHeight: pixelHeight,
    standard: isCr80 ? 'CR80' : 'custom',
  );
}
