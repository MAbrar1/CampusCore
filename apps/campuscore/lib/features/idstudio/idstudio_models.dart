import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/foundation.dart';

/// Canonical QR credential profile. The QR field can bind only to the opaque
/// credential reference, never to plaintext personal data.
const String idCardCredentialProfile = 'CC8-sealed-aead-ed25519-v1';
const double idCardMinQrMm = 18;
const int idCardMaxCustomFields = 6;
const double idCardMinSafeInsetMm = 3;
const double idCardTargetDpi = 300;

const Set<String> _standardFieldKeys = <String>{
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

/// One positioned field on an ID card face. Units are millimetres.
class IdStudioField {
  const IdStudioField({
    required this.key,
    required this.side,
    required this.xMm,
    required this.yMm,
    required this.widthMm,
    required this.heightMm,
    required this.fontSizePt,
    this.alignment = 'left',
    required this.binding,
    this.tenantScoped = true,
  });

  final String key;
  final String side;
  final double xMm;
  final double yMm;
  final double widthMm;
  final double heightMm;
  final double fontSizePt;
  final String alignment;
  final String binding;
  final bool tenantScoped;

  bool get isQr => key == 'qr';
  bool get isCustom => key.startsWith('custom_');
  String get identity => '$side:$key';

  factory IdStudioField.fromJson(Map<String, dynamic> json) => IdStudioField(
        key: json['key'] as String? ?? '',
        side: json['side'] as String? ?? 'front',
        xMm: (json['xMm'] as num?)?.toDouble() ?? 0,
        yMm: (json['yMm'] as num?)?.toDouble() ?? 0,
        widthMm: (json['widthMm'] as num?)?.toDouble() ?? 0,
        heightMm: (json['heightMm'] as num?)?.toDouble() ?? 0,
        fontSizePt: (json['fontSizePt'] as num?)?.toDouble() ?? 0,
        alignment: json['alignment'] as String? ?? 'left',
        binding: json['binding'] as String? ?? '',
        tenantScoped: json['tenantScoped'] as bool? ?? false,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'key': key,
        'side': side,
        'xMm': xMm,
        'yMm': yMm,
        'widthMm': widthMm,
        'heightMm': heightMm,
        'fontSizePt': fontSizePt,
        'alignment': alignment,
        'binding': binding,
        'tenantScoped': tenantScoped,
      };

  IdStudioField copyWith({
    String? key,
    String? side,
    double? xMm,
    double? yMm,
    double? widthMm,
    double? heightMm,
    double? fontSizePt,
    String? alignment,
    String? binding,
    bool? tenantScoped,
  }) =>
      IdStudioField(
        key: key ?? this.key,
        side: side ?? this.side,
        xMm: xMm ?? this.xMm,
        yMm: yMm ?? this.yMm,
        widthMm: widthMm ?? this.widthMm,
        heightMm: heightMm ?? this.heightMm,
        fontSizePt: fontSizePt ?? this.fontSizePt,
        alignment: alignment ?? this.alignment,
        binding: binding ?? this.binding,
        tenantScoped: tenantScoped ?? this.tenantScoped,
      );

  @override
  bool operator ==(Object other) =>
      other is IdStudioField &&
      other.key == key &&
      other.side == side &&
      other.xMm == xMm &&
      other.yMm == yMm &&
      other.widthMm == widthMm &&
      other.heightMm == heightMm &&
      other.fontSizePt == fontSizePt &&
      other.alignment == alignment &&
      other.binding == binding &&
      other.tenantScoped == tenantScoped;

  @override
  int get hashCode => Object.hash(key, side, xMm, yMm, widthMm, heightMm,
      fontSizePt, alignment, binding, tenantScoped);
}

/// Versioned, tenant-scoped ID card template matching schema 2.
class IdStudioTemplate {
  const IdStudioTemplate({
    required this.templateId,
    this.version = 1,
    this.subjectType = 'student',
    this.orientation = 'landscape',
    this.widthMm = 85.6,
    this.heightMm = 53.98,
    this.bleedMm = 3,
    this.safeMarginMm = 3,
    required this.fields,
  });

  final String templateId;
  final int version;
  final String subjectType;
  final String orientation;
  final double widthMm;
  final double heightMm;
  final double bleedMm;
  final double safeMarginMm;
  final List<IdStudioField> fields;

  bool get isLandscape => orientation == 'landscape';
  double get safeInsetMm =>
      safeMarginMm < idCardMinSafeInsetMm ? idCardMinSafeInsetMm : safeMarginMm;

  List<IdStudioField> fieldsOn(String side) =>
      fields.where((field) => field.side == side).toList(growable: false);

  int get customFieldCount =>
      fields.where((field) => field.key.startsWith('custom_')).length;

  factory IdStudioTemplate.fromJson(Map<String, dynamic> json) {
    final card = json['card'] is Map ? json['card'] as Map : const <String, dynamic>{};
    final page = json['page'] is Map ? json['page'] as Map : const <String, dynamic>{};
    final fieldsJson = json['fields'] is List ? json['fields'] as List : const <dynamic>[];
    return IdStudioTemplate(
      templateId: json['templateId'] as String? ?? '',
      version: (json['version'] as num?)?.toInt() ?? 1,
      subjectType: json['subjectType'] as String? ?? 'student',
      orientation: card['orientation'] as String? ?? 'landscape',
      widthMm: (card['widthMm'] as num?)?.toDouble() ?? 85.6,
      heightMm: (card['heightMm'] as num?)?.toDouble() ?? 53.98,
      bleedMm: (page['bleedMm'] as num?)?.toDouble() ??
          (card['bleedMm'] as num?)?.toDouble() ??
          3,
      safeMarginMm: (page['safeMarginMm'] as num?)?.toDouble() ??
          (card['safeMarginMm'] as num?)?.toDouble() ??
          3,
      fields: <IdStudioField>[
        for (final raw in fieldsJson)
          if (raw is Map) IdStudioField.fromJson(Map<String, dynamic>.from(raw)),
      ],
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'templateId': templateId,
        'schemaVersion': 2,
        'version': version,
        'subjectType': subjectType,
        'tenantIdentityRequired': true,
        'brandBindings': <String, Object?>{
          'primary': 'tenant.brand.primary',
          'accent': 'tenant.brand.accent',
          'logo': 'tenant.identity.logo',
          'schoolName': 'tenant.identity.name',
        },
        'page': <String, Object?>{
          'size': 'A4',
          'dpi': idCardTargetDpi.toInt(),
          'bleedMm': bleedMm,
          'safeMarginMm': safeMarginMm,
        },
        'card': <String, Object?>{
          'widthMm': widthMm,
          'heightMm': heightMm,
          'orientation': orientation,
          'safeMarginMm': safeMarginMm,
          'bleedMm': bleedMm,
        },
        'fonts': <String, Object?>{
          'latin': 'Inter',
          'urdu': 'Noto Nastaliq Urdu',
          'fallbacks': <String>[
            'Noto Naskh Arabic',
            'Noto Sans Arabic',
            'system-ui',
          ],
        },
        'canvas': <String, Object?>{
          'units': 'mm',
          'showTrim': true,
          'showBleed': true,
          'showSafeArea': true,
          'snapGridMm': 0.5,
        },
        'qr': <String, Object?>{
          'credentialProfile': idCardCredentialProfile,
          'minimumSizeMm': idCardMinQrMm,
          'claims': 'opaque-tenant-scoped-credential-reference',
          'plaintextPii': false,
        },
        'print': <String, Object?>{
          'targetDpi': idCardTargetDpi.toInt(),
          'scalePercent': 100,
          'embedFonts': true,
          'includeCropMarksOnSheets': true,
          'preflightRequired': true,
        },
        'approval': <String, Object?>{
          'draftVersioning': true,
          'publishRequiresPermission': true,
          'auditChangeReason': true,
        },
        'fields': <Object?>[for (final field in fields) field.toJson()],
      };

  IdStudioTemplate copyWith({
    String? templateId,
    int? version,
    String? subjectType,
    String? orientation,
    double? widthMm,
    double? heightMm,
    double? bleedMm,
    double? safeMarginMm,
    List<IdStudioField>? fields,
  }) =>
      IdStudioTemplate(
        templateId: templateId ?? this.templateId,
        version: version ?? this.version,
        subjectType: subjectType ?? this.subjectType,
        orientation: orientation ?? this.orientation,
        widthMm: widthMm ?? this.widthMm,
        heightMm: heightMm ?? this.heightMm,
        bleedMm: bleedMm ?? this.bleedMm,
        safeMarginMm: safeMarginMm ?? this.safeMarginMm,
        fields: fields ?? this.fields,
      );

  IdStudioTemplate withField(IdStudioField updated) => copyWith(
        fields: <IdStudioField>[
          for (final field in fields)
            if (field.identity == updated.identity) updated else field,
        ],
      );

  @override
  bool operator ==(Object other) =>
      other is IdStudioTemplate &&
      other.templateId == templateId &&
      other.version == version &&
      other.subjectType == subjectType &&
      other.orientation == orientation &&
      other.widthMm == widthMm &&
      other.heightMm == heightMm &&
      other.bleedMm == bleedMm &&
      other.safeMarginMm == safeMarginMm &&
      listEquals(other.fields, fields);

  @override
  int get hashCode => Object.hash(
        templateId,
        version,
        subjectType,
        orientation,
        widthMm,
        heightMm,
        bleedMm,
        safeMarginMm,
        Object.hashAll(fields),
      );
}

/// Resolves the template's semantic brand bindings from one active version.
extension IdStudioBrandBindings on IdStudioTemplate {
  Map<String, String> resolveBrand(TenantBrandVersion brand) =>
      resolveTenantBrandBindings(brand, accentHex: platformAccentHex);
}

/// True when a field key is allowed by the template schema.
bool isIdStudioStandardFieldKey(String key) =>
    _standardFieldKeys.contains(key) ||
    RegExp(r'^custom_[a-z0-9_]{1,24}$').hasMatch(key);

/// Builds a valid starter template for the CR80 landscape or portrait card.
IdStudioTemplate starterIdStudioTemplate({
  String subjectType = 'student',
  String orientation = 'landscape',
  int version = 1,
}) {
  final portrait = orientation == 'portrait';
  final width = portrait ? 53.98 : 85.6;
  final height = portrait ? 85.6 : 53.98;
  final templateId = 'cc8-$subjectType-classic-$orientation';

  if (portrait && subjectType == 'staff') {
    return IdStudioTemplate(
      templateId: templateId,
      version: version,
      subjectType: 'staff',
      orientation: 'portrait',
      widthMm: width,
      heightMm: height,
      fields: const <IdStudioField>[
        IdStudioField(key: 'school_logo', side: 'front', xMm: 20, yMm: 4, widthMm: 14, heightMm: 14, fontSizePt: 7, alignment: 'center', binding: 'tenant.identity.logo'),
        IdStudioField(key: 'school_name', side: 'front', xMm: 4, yMm: 19, widthMm: 46, heightMm: 6, fontSizePt: 8.5, alignment: 'center', binding: 'tenant.identity.name'),
        IdStudioField(key: 'photo', side: 'front', xMm: 12, yMm: 28, widthMm: 30, heightMm: 36, fontSizePt: 7, alignment: 'center', binding: 'subject.photo'),
        IdStudioField(key: 'full_name', side: 'front', xMm: 4, yMm: 66, widthMm: 46, heightMm: 6, fontSizePt: 11, alignment: 'center', binding: 'subject.full_name'),
        IdStudioField(key: 'employee_number', side: 'front', xMm: 4, yMm: 73, widthMm: 46, heightMm: 4, fontSizePt: 7.5, alignment: 'center', binding: 'subject.employee_number'),
        IdStudioField(key: 'role', side: 'front', xMm: 4, yMm: 78, widthMm: 46, heightMm: 4, fontSizePt: 7, alignment: 'center', binding: 'subject.role'),
        IdStudioField(key: 'school_name', side: 'back', xMm: 4, yMm: 4, widthMm: 46, heightMm: 5, fontSizePt: 8, alignment: 'center', binding: 'tenant.identity.name'),
        IdStudioField(key: 'qr', side: 'back', xMm: 18, yMm: 14, widthMm: 18, heightMm: 18, fontSizePt: 6, alignment: 'center', binding: 'credential.opaque'),
        IdStudioField(key: 'credential_reference', side: 'back', xMm: 4, yMm: 36, widthMm: 46, heightMm: 4, fontSizePt: 6, alignment: 'center', binding: 'subject.credential_reference'),
        IdStudioField(key: 'verification_instructions', side: 'back', xMm: 4, yMm: 42, widthMm: 46, heightMm: 14, fontSizePt: 6, alignment: 'center', binding: 'subject.verification_instructions'),
        IdStudioField(key: 'valid_until', side: 'back', xMm: 4, yMm: 60, widthMm: 46, heightMm: 4, fontSizePt: 6.5, alignment: 'center', binding: 'subject.valid_until'),
        IdStudioField(key: 'issue_date', side: 'back', xMm: 4, yMm: 66, widthMm: 20, heightMm: 4, fontSizePt: 6, alignment: 'left', binding: 'subject.issue_date'),
        IdStudioField(key: 'signature_label', side: 'back', xMm: 27, yMm: 66, widthMm: 23, heightMm: 4, fontSizePt: 6, alignment: 'right', binding: 'subject.signature_label'),
      ],
    );
  }

  if (portrait) {
    return IdStudioTemplate(
      templateId: templateId,
      version: version,
      subjectType: 'student',
      orientation: 'portrait',
      widthMm: width,
      heightMm: height,
      fields: const <IdStudioField>[
        IdStudioField(key: 'school_logo', side: 'front', xMm: 20, yMm: 4, widthMm: 14, heightMm: 14, fontSizePt: 7, alignment: 'center', binding: 'tenant.identity.logo'),
        IdStudioField(key: 'school_name', side: 'front', xMm: 4, yMm: 19, widthMm: 46, heightMm: 6, fontSizePt: 8.5, alignment: 'center', binding: 'tenant.identity.name'),
        IdStudioField(key: 'photo', side: 'front', xMm: 12, yMm: 28, widthMm: 30, heightMm: 36, fontSizePt: 7, alignment: 'center', binding: 'subject.photo'),
        IdStudioField(key: 'full_name', side: 'front', xMm: 4, yMm: 66, widthMm: 46, heightMm: 6, fontSizePt: 11, alignment: 'center', binding: 'subject.full_name'),
        IdStudioField(key: 'admission_number', side: 'front', xMm: 4, yMm: 73, widthMm: 46, heightMm: 4, fontSizePt: 7.5, alignment: 'center', binding: 'subject.admission_number'),
        IdStudioField(key: 'class', side: 'front', xMm: 4, yMm: 78, widthMm: 46, heightMm: 4, fontSizePt: 7, alignment: 'center', binding: 'subject.class'),
        IdStudioField(key: 'school_name', side: 'back', xMm: 4, yMm: 4, widthMm: 46, heightMm: 5, fontSizePt: 8, alignment: 'center', binding: 'tenant.identity.name'),
        IdStudioField(key: 'qr', side: 'back', xMm: 18, yMm: 14, widthMm: 18, heightMm: 18, fontSizePt: 6, alignment: 'center', binding: 'credential.opaque'),
        IdStudioField(key: 'credential_reference', side: 'back', xMm: 4, yMm: 36, widthMm: 46, heightMm: 4, fontSizePt: 6, alignment: 'center', binding: 'subject.credential_reference'),
        IdStudioField(key: 'verification_instructions', side: 'back', xMm: 4, yMm: 42, widthMm: 46, heightMm: 14, fontSizePt: 6, alignment: 'center', binding: 'subject.verification_instructions'),
        IdStudioField(key: 'valid_until', side: 'back', xMm: 4, yMm: 60, widthMm: 46, heightMm: 4, fontSizePt: 6.5, alignment: 'center', binding: 'subject.valid_until'),
      ],
    );
  }

  if (subjectType == 'staff') {
    return IdStudioTemplate(
      templateId: templateId,
      version: version,
      subjectType: 'staff',
      orientation: 'landscape',
      widthMm: width,
      heightMm: height,
      fields: const <IdStudioField>[
        IdStudioField(key: 'school_logo', side: 'front', xMm: 4, yMm: 3.5, widthMm: 9, heightMm: 9, fontSizePt: 7, alignment: 'left', binding: 'tenant.identity.logo'),
        IdStudioField(key: 'school_name', side: 'front', xMm: 15, yMm: 3.5, widthMm: 66, heightMm: 5.2, fontSizePt: 8.5, alignment: 'left', binding: 'tenant.identity.name'),
        IdStudioField(key: 'photo', side: 'front', xMm: 4, yMm: 17, widthMm: 22, heightMm: 28, fontSizePt: 7, alignment: 'left', binding: 'subject.photo'),
        IdStudioField(key: 'full_name', side: 'front', xMm: 30, yMm: 17, widthMm: 52, heightMm: 6, fontSizePt: 11, alignment: 'left', binding: 'subject.full_name'),
        IdStudioField(key: 'employee_number', side: 'front', xMm: 30, yMm: 24, widthMm: 52, heightMm: 4, fontSizePt: 7.5, alignment: 'left', binding: 'subject.employee_number'),
        IdStudioField(key: 'role', side: 'front', xMm: 30, yMm: 30, widthMm: 31, heightMm: 4, fontSizePt: 7, alignment: 'left', binding: 'subject.role'),
        IdStudioField(key: 'valid_until', side: 'front', xMm: 30, yMm: 37, widthMm: 30, heightMm: 4, fontSizePt: 6.5, alignment: 'left', binding: 'subject.valid_until'),
        IdStudioField(key: 'qr', side: 'front', xMm: 63, yMm: 32.5, widthMm: 18, heightMm: 18, fontSizePt: 6, alignment: 'center', binding: 'credential.opaque'),
        IdStudioField(key: 'school_name', side: 'back', xMm: 4, yMm: 4, widthMm: 77, heightMm: 5, fontSizePt: 8, alignment: 'left', binding: 'tenant.identity.name'),
        IdStudioField(key: 'credential_reference', side: 'back', xMm: 4, yMm: 13, widthMm: 77, heightMm: 4, fontSizePt: 6, alignment: 'left', binding: 'subject.credential_reference'),
        IdStudioField(key: 'verification_instructions', side: 'back', xMm: 4, yMm: 19, widthMm: 77, heightMm: 10, fontSizePt: 6, alignment: 'left', binding: 'subject.verification_instructions'),
        IdStudioField(key: 'issue_date', side: 'back', xMm: 4, yMm: 34, widthMm: 30, heightMm: 4, fontSizePt: 6, alignment: 'left', binding: 'subject.issue_date'),
        IdStudioField(key: 'signature_label', side: 'back', xMm: 38, yMm: 34, widthMm: 43, heightMm: 4, fontSizePt: 6, alignment: 'right', binding: 'subject.signature_label'),
      ],
    );
  }

  return IdStudioTemplate(
    templateId: templateId,
    version: version,
    subjectType: 'student',
    orientation: 'landscape',
    widthMm: width,
    heightMm: height,
    fields: const <IdStudioField>[
      IdStudioField(key: 'school_logo', side: 'front', xMm: 4, yMm: 3.5, widthMm: 9, heightMm: 9, fontSizePt: 7, alignment: 'left', binding: 'tenant.identity.logo'),
      IdStudioField(key: 'school_name', side: 'front', xMm: 15, yMm: 3.5, widthMm: 66, heightMm: 5.2, fontSizePt: 8.5, alignment: 'left', binding: 'tenant.identity.name'),
      IdStudioField(key: 'photo', side: 'front', xMm: 4, yMm: 17, widthMm: 22, heightMm: 28, fontSizePt: 7, alignment: 'left', binding: 'subject.photo'),
      IdStudioField(key: 'full_name', side: 'front', xMm: 30, yMm: 17, widthMm: 52, heightMm: 6, fontSizePt: 11, alignment: 'left', binding: 'subject.full_name'),
      IdStudioField(key: 'admission_number', side: 'front', xMm: 30, yMm: 24, widthMm: 52, heightMm: 4, fontSizePt: 7.5, alignment: 'left', binding: 'subject.admission_number'),
      IdStudioField(key: 'class', side: 'front', xMm: 30, yMm: 30, widthMm: 23, heightMm: 4, fontSizePt: 7, alignment: 'left', binding: 'subject.class'),
      IdStudioField(key: 'section', side: 'front', xMm: 55, yMm: 30, widthMm: 23, heightMm: 4, fontSizePt: 7, alignment: 'left', binding: 'subject.section'),
      IdStudioField(key: 'valid_until', side: 'front', xMm: 30, yMm: 37, widthMm: 30, heightMm: 4, fontSizePt: 6.5, alignment: 'left', binding: 'subject.valid_until'),
      IdStudioField(key: 'qr', side: 'front', xMm: 63, yMm: 32.5, widthMm: 18, heightMm: 18, fontSizePt: 6, alignment: 'center', binding: 'credential.opaque'),
      IdStudioField(key: 'school_name', side: 'back', xMm: 4, yMm: 4, widthMm: 77, heightMm: 5, fontSizePt: 8, alignment: 'left', binding: 'tenant.identity.name'),
      IdStudioField(key: 'credential_reference', side: 'back', xMm: 4, yMm: 13, widthMm: 77, heightMm: 4, fontSizePt: 6, alignment: 'left', binding: 'subject.credential_reference'),
      IdStudioField(key: 'verification_instructions', side: 'back', xMm: 4, yMm: 19, widthMm: 77, heightMm: 10, fontSizePt: 6, alignment: 'left', binding: 'subject.verification_instructions'),
      IdStudioField(key: 'issue_date', side: 'back', xMm: 4, yMm: 34, widthMm: 30, heightMm: 4, fontSizePt: 6, alignment: 'left', binding: 'subject.issue_date'),
      IdStudioField(key: 'signature_label', side: 'back', xMm: 38, yMm: 34, widthMm: 43, heightMm: 4, fontSizePt: 6, alignment: 'right', binding: 'subject.signature_label'),
    ],
  );
}
