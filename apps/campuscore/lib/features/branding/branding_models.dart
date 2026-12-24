/// Tenant brand version and contrast report models (BRD-01).
///
/// Tenant identity lives in a versioned record. Platform chrome colours are
/// never part of this model.
class BrandVersion {
  const BrandVersion({
    required this.version,
    required this.tenantId,
    required this.nameLatin,
    required this.nameUrdu,
    required this.logoUrl,
    required this.primaryColor,
    this.receiptFooter = '',
    this.idFooter = '',
    this.publishedAt,
    this.publishedBy = '',
    this.active = false,
  });

  final int version;
  final String tenantId;
  final String nameLatin;
  final String nameUrdu;
  final String logoUrl;
  final String primaryColor;
  final String receiptFooter;
  final String idFooter;
  final DateTime? publishedAt;
  final String publishedBy;
  final bool active;

  factory BrandVersion.fromJson(Map<String, Object?> raw) {
    return BrandVersion(
      version: _int(raw['version']),
      tenantId: _text(raw['tenantId']),
      nameLatin: _text(raw['nameLatin']),
      nameUrdu: _text(raw['nameUrdu']),
      logoUrl: _text(raw['logoUrl']),
      primaryColor: _text(raw['primaryColor']),
      receiptFooter: _text(raw['receiptFooter']),
      idFooter: _text(raw['idFooter']),
      publishedAt: DateTime.tryParse(_text(raw['publishedAt']))?.toUtc(),
      publishedBy: _text(raw['publishedBy']),
      active: raw['active'] == true,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'version': version,
        'tenantId': tenantId,
        'nameLatin': nameLatin,
        'nameUrdu': nameUrdu,
        'logoUrl': logoUrl,
        'primaryColor': primaryColor,
        'receiptFooter': receiptFooter,
        'idFooter': idFooter,
        if (publishedAt != null) 'publishedAt': publishedAt!.toIso8601String(),
        'publishedBy': publishedBy,
        'active': active,
      };

  BrandDraft toDraft() => BrandDraft(
        nameLatin: nameLatin,
        nameUrdu: nameUrdu,
        logoUrl: logoUrl,
        primaryColor: primaryColor,
        receiptFooter: receiptFooter,
        idFooter: idFooter,
      );
}

/// Draft school identity sent when publishing a new brand version.
class BrandDraft {
  const BrandDraft({
    required this.nameLatin,
    required this.nameUrdu,
    required this.logoUrl,
    required this.primaryColor,
    this.receiptFooter = '',
    this.idFooter = '',
  });

  final String nameLatin;
  final String nameUrdu;
  final String logoUrl;
  final String primaryColor;
  final String receiptFooter;
  final String idFooter;

  Map<String, Object?> toJson() => <String, Object?>{
        'nameLatin': nameLatin,
        'nameUrdu': nameUrdu,
        'logoUrl': logoUrl,
        'primaryColor': primaryColor,
        'receiptFooter': receiptFooter,
        'idFooter': idFooter,
      };
}

/// One contrast check with the ratio and threshold.
class BrandContrastCheck {
  const BrandContrastCheck({
    required this.name,
    required this.foreground,
    required this.background,
    required this.ratio,
    required this.required,
    required this.passed,
  });

  final String name;
  final String foreground;
  final String background;
  final double ratio;
  final double required;
  final bool passed;

  String get ratioText => '${ratio.toStringAsFixed(2)}:1';

  factory BrandContrastCheck.fromJson(Map<String, Object?> raw) {
    return BrandContrastCheck(
      name: _text(raw['name']),
      foreground: _text(raw['foreground']),
      background: _text(raw['background']),
      ratio: _double(raw['ratio']),
      required: _double(raw['required']),
      passed: raw['passed'] == true,
    );
  }
}

/// Result of checking a tenant primary colour before publish.
class BrandContrastReport {
  const BrandContrastReport({required this.checks, required this.passed});

  final List<BrandContrastCheck> checks;
  final bool passed;

  factory BrandContrastReport.fromJson(Map<String, Object?> raw) {
    final checks = <BrandContrastCheck>[];
    final rawChecks = raw['checks'];
    if (rawChecks is List) {
      for (final item in rawChecks) {
        if (item is Map) {
          checks.add(BrandContrastCheck.fromJson(Map<String, Object?>.from(item)));
        }
      }
    }
    return BrandContrastReport(
      checks: List<BrandContrastCheck>.unmodifiable(checks),
      passed: raw['passed'] == true,
    );
  }

  BrandContrastCheck? get firstFailing {
    for (final check in checks) {
      if (!check.passed) return check;
    }
    return null;
  }

  /// Preview note for the studio. Server still runs the authoritative gate.
  String noteFor(String color) {
    if (checks.isEmpty) return 'Enter a brand colour to check contrast.';
    if (passed) {
      final surface = checks.first;
      return 'Contrast checked: ${surface.ratioText} on white, passes AA.';
    }
    final failed = firstFailing!;
    return 'Brand colour $color fails contrast: ${failed.name.toLowerCase()} '
        'ratio ${failed.ratioText} is below ${failed.required.toStringAsFixed(1)}:1 '
        '(${failed.foreground} on ${failed.background}).';
  }
}

String _text(Object? value) => value == null ? '' : '$value';

int _int(Object? value) => value is num ? value.toInt() : 0;

double _double(Object? value) => value is num ? value.toDouble() : 0;
