/// Guided setup readiness meter models (T-19).
const List<String> setupStepKinds = <String>[
  'campus',
  'classes',
  'subjects',
  'teachers',
  'fee_plans',
  'students',
  'id_cards',
  'attendance',
  'communication',
];

const List<String> setupNumberingKinds = <String>[
  'admission',
  'receipt',
  'voucher',
];

class SetupStep {
  const SetupStep({
    this.kind = '',
    this.status = 'todo',
    this.note = '',
    this.updatedBy = '',
    this.updatedAt = '',
    this.dependsOn = const <String>[],
    this.unlocks = const <String>[],
  });

  final String kind;
  final String status;
  final String note;
  final String updatedBy;
  final String updatedAt;
  final List<String> dependsOn;
  final List<String> unlocks;

  bool get isDone => status == 'done';
  bool get isSkipped => status == 'skipped';
  bool get isResolved => isDone || isSkipped;

  factory SetupStep.fromJson(Map<String, Object?> json) => SetupStep(
    kind: '${json['kind'] ?? ''}',
    status: '${json['status'] ?? 'todo'}',
    note: '${json['note'] ?? ''}',
    updatedBy: '${json['updatedBy'] ?? ''}',
    updatedAt: '${json['updatedAt'] ?? ''}',
    dependsOn: <String>[for (final item in _list(json['dependsOn'])) '$item'],
    unlocks: <String>[for (final item in _list(json['unlocks'])) '$item'],
  );
}

/// One document numbering format with its next number and live example.
class SetupNumberingFormat {
  const SetupNumberingFormat({
    this.kind = '',
    this.pattern = '',
    this.nextNumber = 1,
    this.example = '',
  });

  final String kind;
  final String pattern;
  final int nextNumber;
  final String example;

  Map<String, Object?> toInputJson() => <String, Object?>{
    'kind': kind,
    'pattern': pattern.trim(),
    'nextNumber': nextNumber,
  };

  factory SetupNumberingFormat.fromJson(Map<String, Object?> json) =>
      SetupNumberingFormat(
        kind: '${json['kind'] ?? ''}',
        pattern: '${json['pattern'] ?? ''}',
        nextNumber: _int(json['nextNumber'], fallback: 1),
        example: '${json['example'] ?? ''}',
      );
}

const List<SetupNumberingFormat> defaultSetupNumbering =
    <SetupNumberingFormat>[
      SetupNumberingFormat(
        kind: 'admission',
        pattern: 'ADM-{year}-{seq}',
        nextNumber: 1,
      ),
      SetupNumberingFormat(
        kind: 'receipt',
        pattern: 'RCP-{year}-{seq}',
        nextNumber: 1,
      ),
      SetupNumberingFormat(
        kind: 'voucher',
        pattern: 'VCH-{year}-{seq}',
        nextNumber: 1,
      ),
    ];

/// Builds the live example from a pattern, the next number and the year.
/// {seq} is padded to four digits. An invalid pattern gives an empty string.
String setupNumberingExample(
  String pattern,
  int nextNumber, {
  int? year,
}) {
  final trimmed = pattern.trim();
  if (trimmed.isEmpty ||
      '{seq}'.allMatches(trimmed).length != 1 ||
      '{year}'.allMatches(trimmed).length > 1 ||
      nextNumber < 1) {
    return '';
  }
  final rest = trimmed.replaceAll('{seq}', '').replaceAll('{year}', '');
  if (rest.contains('{') || rest.contains('}')) return '';
  final y = (year ?? DateTime.now().year).toString().padLeft(4, '0');
  final seq = nextNumber.toString().padLeft(4, '0');
  return trimmed.replaceAll('{year}', y).replaceAll('{seq}', seq);
}

/// True when an admission pattern with the largest allowed sequence still fits
/// the 40-character admission number limit.
bool setupAdmissionPatternFits(String pattern) {
  final longest = pattern
      .trim()
      .replaceAll('{year}', '0000')
      .replaceAll('{seq}', '999999999');
  return longest.length <= 40;
}

class SetupLateFeeRule {
  const SetupLateFeeRule({
    this.enabled = false,
    this.graceDays = 0,
    this.amountMinor = 0,
    this.frequency = 'one_time',
  });

  final bool enabled;
  final int graceDays;
  final int amountMinor;
  final String frequency;

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'graceDays': graceDays,
    'amountMinor': amountMinor,
    'frequency': frequency,
  };

  factory SetupLateFeeRule.fromJson(Map<String, Object?> json) {
    final frequency = '${json['frequency'] ?? 'one_time'}'.trim();
    return SetupLateFeeRule(
      enabled: json['enabled'] == true,
      graceDays: _int(json['graceDays']),
      amountMinor: _int(json['amountMinor']),
      frequency: frequency.isEmpty ? 'one_time' : frequency,
    );
  }
}

class SetupReceiptHeader {
  const SetupReceiptHeader({
    this.nameLatin = '',
    this.nameUrdu = '',
    this.address = '',
    this.footer = '',
  });

  final String nameLatin;
  final String nameUrdu;
  final String address;
  final String footer;

  Map<String, Object?> toJson() => <String, Object?>{
    'nameLatin': nameLatin.trim(),
    'nameUrdu': nameUrdu.trim(),
    'address': address.trim(),
    'footer': footer.trim(),
  };

  factory SetupReceiptHeader.fromJson(Map<String, Object?> json) =>
      SetupReceiptHeader(
        nameLatin: '${json['nameLatin'] ?? ''}',
        nameUrdu: '${json['nameUrdu'] ?? ''}',
        address: '${json['address'] ?? ''}',
        footer: '${json['footer'] ?? ''}',
      );
}

class SetupMeter {
  const SetupMeter({
    this.generatedAt = '',
    this.steps = const <SetupStep>[],
    this.resolved = 0,
    this.total = 9,
    this.readinessPercent = 0,
    this.complete = false,
    this.nextStep = '',
    this.started = false,
    this.auditCount = 0,
    this.numbering = defaultSetupNumbering,
    this.lateFee = const SetupLateFeeRule(),
    this.receiptHeader = const SetupReceiptHeader(),
  });

  final String generatedAt;
  final List<SetupStep> steps;
  final int resolved;
  final int total;
  final int readinessPercent;
  final bool complete;
  final String nextStep;
  final bool started;
  final int auditCount;
  final List<SetupNumberingFormat> numbering;
  final SetupLateFeeRule lateFee;
  final SetupReceiptHeader receiptHeader;

  factory SetupMeter.fromJson(Map<String, Object?> json) {
    final numbering = <SetupNumberingFormat>[
      for (final item in _maps(json['numbering']))
        SetupNumberingFormat.fromJson(item),
    ];
    return SetupMeter(
      generatedAt: '${json['generatedAt'] ?? ''}',
      steps: <SetupStep>[
        for (final item in _maps(json['steps'])) SetupStep.fromJson(item),
      ],
      resolved: _int(json['resolved']),
      total: _int(json['total'], fallback: setupStepKinds.length),
      readinessPercent: _int(json['readinessPercent']),
      complete: json['complete'] == true,
      nextStep: '${json['nextStep'] ?? ''}',
      started: json['started'] == true,
      auditCount: _int(json['auditCount']),
      numbering: numbering.isEmpty ? defaultSetupNumbering : numbering,
      lateFee: _lateFee(json['lateFee']),
      receiptHeader: _receiptHeader(json['receiptHeader']),
    );
  }
}

SetupLateFeeRule _lateFee(Object? value) => value is Map
    ? SetupLateFeeRule.fromJson(Map<String, Object?>.from(value))
    : const SetupLateFeeRule();

SetupReceiptHeader _receiptHeader(Object? value) => value is Map
    ? SetupReceiptHeader.fromJson(Map<String, Object?>.from(value))
    : const SetupReceiptHeader();

List<Map<String, Object?>> _maps(Object? value) => <Map<String, Object?>>[
  for (final item in _list(value))
    if (item is Map) Map<String, Object?>.from(item),
];

List<Object?> _list(Object? value) => value is List ? value : const <Object?>[];

int _int(Object? value, {int fallback = 0}) =>
    value is num ? value.toInt() : fallback;
