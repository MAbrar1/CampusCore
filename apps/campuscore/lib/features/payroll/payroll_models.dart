/// Models for payroll core (FAM-09: K-01 to K-04).
library;

String _text(Object? value) => value == null ? '' : '$value';
List<Map<String, Object?>> _maps(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];
int _int(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

class PayComponent {
  const PayComponent({required this.name, required this.amountPaisa});

  factory PayComponent.fromJson(Map<String, Object?> json) => PayComponent(
        name: _text(json['name']),
        amountPaisa: _int(json['amountPaisa']),
      );

  final String name;
  final int amountPaisa;

  Map<String, Object?> toJson() => <String, Object?>{'name': name, 'amountPaisa': amountPaisa};
}

class SalaryProfile {
  const SalaryProfile({
    required this.id,
    required this.staffId,
    required this.effectiveFrom,
    required this.basicPaisa,
    this.allowances = const <PayComponent>[],
    this.deductions = const <PayComponent>[],
    this.advancePaisa = 0,
    this.arrearsPaisa = 0,
    this.vacationPayPaisa = 0,
    this.paidDays = 30,
    this.workingDays = 30,
    this.createdBy = '',
  });

  factory SalaryProfile.fromJson(Map<String, Object?> json) => SalaryProfile(
        id: _text(json['id']),
        staffId: _text(json['staffId']),
        effectiveFrom: _text(json['effectiveFrom']),
        basicPaisa: _int(json['basicPaisa']),
        allowances: [for (final item in _maps(json['allowances'])) PayComponent.fromJson(item)],
        deductions: [for (final item in _maps(json['deductions'])) PayComponent.fromJson(item)],
        advancePaisa: _int(json['advancePaisa']),
        arrearsPaisa: _int(json['arrearsPaisa']),
        vacationPayPaisa: _int(json['vacationPayPaisa']),
        paidDays: _int(json['paidDays']),
        workingDays: _int(json['workingDays']),
        createdBy: _text(json['createdBy']),
      );

  final String id;
  final String staffId;
  final String effectiveFrom;
  final int basicPaisa;
  final List<PayComponent> allowances;
  final List<PayComponent> deductions;
  final int advancePaisa;
  final int arrearsPaisa;
  final int vacationPayPaisa;
  final int paidDays;
  final int workingDays;
  final String createdBy;
}

class TaxSlab {
  const TaxSlab({required this.fromPaisa, this.toPaisa = 0, required this.rateBps});

  factory TaxSlab.fromJson(Map<String, Object?> json) => TaxSlab(
        fromPaisa: _int(json['fromPaisa']),
        toPaisa: _int(json['toPaisa']),
        rateBps: _int(json['rateBps']),
      );

  final int fromPaisa;
  final int toPaisa;
  final int rateBps;

  Map<String, Object?> toJson() => <String, Object?>{
        'fromPaisa': fromPaisa,
        'toPaisa': toPaisa,
        'rateBps': rateBps,
      };
}

class StatutoryRules {
  const StatutoryRules({
    required this.version,
    required this.effectiveFrom,
    this.eobiEmployeePaisa = 0,
    this.eobiEmployerPaisa = 0,
    this.sessiEmployeePaisa = 0,
    this.sessiEmployerPaisa = 0,
    this.taxSlabs = const <TaxSlab>[],
    this.createdBy = '',
  });

  factory StatutoryRules.fromJson(Map<String, Object?> json) => StatutoryRules(
        version: _text(json['version']),
        effectiveFrom: _text(json['effectiveFrom']),
        eobiEmployeePaisa: _int(json['eobiEmployeePaisa']),
        eobiEmployerPaisa: _int(json['eobiEmployerPaisa']),
        sessiEmployeePaisa: _int(json['sessiEmployeePaisa']),
        sessiEmployerPaisa: _int(json['sessiEmployerPaisa']),
        taxSlabs: [for (final item in _maps(json['taxSlabs'])) TaxSlab.fromJson(item)],
        createdBy: _text(json['createdBy']),
      );

  final String version;
  final String effectiveFrom;
  final int eobiEmployeePaisa;
  final int eobiEmployerPaisa;
  final int sessiEmployeePaisa;
  final int sessiEmployerPaisa;
  final List<TaxSlab> taxSlabs;
  final String createdBy;
}

class TaxLine {
  const TaxLine({
    this.fromPaisa = 0,
    this.toPaisa = 0,
    this.rateBps = 0,
    this.taxablePaisa = 0,
    this.taxPaisa = 0,
    this.explanation = '',
  });

  factory TaxLine.fromJson(Map<String, Object?> json) => TaxLine(
        fromPaisa: _int(json['fromPaisa']),
        toPaisa: _int(json['toPaisa']),
        rateBps: _int(json['rateBps']),
        taxablePaisa: _int(json['taxablePaisa']),
        taxPaisa: _int(json['taxPaisa']),
        explanation: _text(json['explanation']),
      );

  final int fromPaisa;
  final int toPaisa;
  final int rateBps;
  final int taxablePaisa;
  final int taxPaisa;
  final String explanation;
}

class Payslip {
  const Payslip({
    required this.staffId,
    required this.period,
    this.basicPaisa = 0,
    this.paidDays = 0,
    this.workingDays = 0,
    this.advancePaisa = 0,
    this.arrearsPaisa = 0,
    this.vacationPayPaisa = 0,
    this.eobiEmployeePaisa = 0,
    this.sessiEmployeePaisa = 0,
    this.taxPaisa = 0,
    this.grossPaisa = 0,
    this.totalDeductionsPaisa = 0,
    this.netPaisa = 0,
    this.employerEobiPaisa = 0,
    this.employerSessiPaisa = 0,
    this.status = 'pending',
    this.confirmed = false,
    this.confirmedBy = '',
    this.taxLines = const <TaxLine>[],
  });

  factory Payslip.fromJson(Map<String, Object?> json) => Payslip(
        staffId: _text(json['staffId']),
        period: _text(json['period']),
        basicPaisa: _int(json['basicPaisa']),
        paidDays: _int(json['paidDays']),
        workingDays: _int(json['workingDays']),
        advancePaisa: _int(json['advancePaisa']),
        arrearsPaisa: _int(json['arrearsPaisa']),
        vacationPayPaisa: _int(json['vacationPayPaisa']),
        eobiEmployeePaisa: _int(json['eobiEmployeePaisa']),
        sessiEmployeePaisa: _int(json['sessiEmployeePaisa']),
        taxPaisa: _int(json['taxPaisa']),
        grossPaisa: _int(json['grossPaisa']),
        totalDeductionsPaisa: _int(json['totalDeductionsPaisa']),
        netPaisa: _int(json['netPaisa']),
        employerEobiPaisa: _int(json['employerEobiPaisa']),
        employerSessiPaisa: _int(json['employerSessiPaisa']),
        status: _text(json['status']),
        confirmed: json['confirmed'] == true,
        confirmedBy: _text(json['confirmedBy']),
        taxLines: [for (final item in _maps(json['taxLines'])) TaxLine.fromJson(item)],
      );

  final String staffId;
  final String period;
  final int basicPaisa;
  final int paidDays;
  final int workingDays;
  final int advancePaisa;
  final int arrearsPaisa;
  final int vacationPayPaisa;
  final int eobiEmployeePaisa;
  final int sessiEmployeePaisa;
  final int taxPaisa;
  final int grossPaisa;
  final int totalDeductionsPaisa;
  final int netPaisa;
  final int employerEobiPaisa;
  final int employerSessiPaisa;
  final String status;
  final bool confirmed;
  final String confirmedBy;
  final List<TaxLine> taxLines;
}

class PayrollRun {
  const PayrollRun({
    this.id = '',
    this.period = '',
    this.status = '',
    this.note = '',
    this.preparedBy = '',
    this.approvedBy = '',
    this.releasedBy = '',
    this.cashPayout = false,
    this.payoutAcknowledged = false,
    this.ruleVersion = '',
    this.lines = const <Payslip>[],
    this.grossTotal = 0,
    this.deductionsTotal = 0,
    this.netTotal = 0,
    this.employerCostTotal = 0,
  });

  factory PayrollRun.fromJson(Map<String, Object?> json) => PayrollRun(
        id: _text(json['id']),
        period: _text(json['period']),
        status: _text(json['status']),
        note: _text(json['note']),
        preparedBy: _text(json['preparedBy']),
        approvedBy: _text(json['approvedBy']),
        releasedBy: _text(json['releasedBy']),
        cashPayout: json['cashPayout'] == true,
        payoutAcknowledged: json['payoutAcknowledged'] == true,
        ruleVersion: _text(json['ruleVersion']),
        lines: [for (final item in _maps(json['lines'])) Payslip.fromJson(item)],
        grossTotal: _int(json['grossTotal']),
        deductionsTotal: _int(json['deductionsTotal']),
        netTotal: _int(json['netTotal']),
        employerCostTotal: _int(json['employerCostTotal']),
      );

  final String id;
  final String period;
  final String status;
  final String note;
  final String preparedBy;
  final String approvedBy;
  final String releasedBy;
  final bool cashPayout;
  final bool payoutAcknowledged;
  final String ruleVersion;
  final List<Payslip> lines;
  final int grossTotal;
  final int deductionsTotal;
  final int netTotal;
  final int employerCostTotal;
}

class PayslipAccess {
  const PayslipAccess({
    required this.id,
    required this.runId,
    required this.staffId,
    required this.period,
    required this.viewedBy,
    required this.watermark,
  });

  factory PayslipAccess.fromJson(Map<String, Object?> json) => PayslipAccess(
        id: _text(json['id']),
        runId: _text(json['runId']),
        staffId: _text(json['staffId']),
        period: _text(json['period']),
        viewedBy: _text(json['viewedBy']),
        watermark: _text(json['watermark']),
      );

  final String id;
  final String runId;
  final String staffId;
  final String period;
  final String viewedBy;
  final String watermark;
}

class PayslipEvent {
  const PayslipEvent({
    required this.id,
    required this.runId,
    required this.staffId,
    required this.action,
    this.status = '',
    this.actor = '',
    this.reason = '',
  });

  factory PayslipEvent.fromJson(Map<String, Object?> json) => PayslipEvent(
        id: _text(json['id']),
        runId: _text(json['runId']),
        staffId: _text(json['staffId']),
        action: _text(json['action']),
        status: _text(json['status']),
        actor: _text(json['actor']),
        reason: _text(json['reason']),
      );

  final String id;
  final String runId;
  final String staffId;
  final String action;
  final String status;
  final String actor;
  final String reason;
}

class PayslipLine {
  const PayslipLine({
    required this.labelEn,
    required this.labelUr,
    required this.amountPaisa,
    required this.kind,
  });

  factory PayslipLine.fromJson(Map<String, Object?> json) => PayslipLine(
        labelEn: _text(json['labelEn']),
        labelUr: _text(json['labelUr']),
        amountPaisa: _int(json['amountPaisa']),
        kind: _text(json['kind']),
      );

  final String labelEn;
  final String labelUr;
  final int amountPaisa;
  final String kind;
}

class PayslipDocument {
  const PayslipDocument({
    required this.payslip,
    required this.language,
    required this.watermark,
    required this.accessId,
    this.lines = const <PayslipLine>[],
  });

  factory PayslipDocument.fromJson(Map<String, Object?> json) => PayslipDocument(
        payslip: Payslip.fromJson(
          json['payslip'] is Map ? Map<String, Object?>.from(json['payslip'] as Map) : const <String, Object?>{},
        ),
        language: _text(json['language']),
        watermark: _text(json['watermark']),
        accessId: _text(json['accessId']),
        lines: [for (final item in _maps(json['lines'])) PayslipLine.fromJson(item)],
      );

  final Payslip payslip;
  final String language;
  final String watermark;
  final String accessId;
  final List<PayslipLine> lines;
}

class PayrollOverview {
  const PayrollOverview({
    this.profiles = const <SalaryProfile>[],
    this.rules = const <StatutoryRules>[],
    this.runs = const <PayrollRun>[],
    this.accesses = const <PayslipAccess>[],
    this.events = const <PayslipEvent>[],
    this.lockedPeriods = const <String>[],
    this.auditCount = 0,
  });

  factory PayrollOverview.fromJson(Map<String, Object?> json) => PayrollOverview(
        profiles: [for (final item in _maps(json['profiles'])) SalaryProfile.fromJson(item)],
        rules: [for (final item in _maps(json['rules'])) StatutoryRules.fromJson(item)],
        runs: [for (final item in _maps(json['runs'])) PayrollRun.fromJson(item)],
        accesses: [for (final item in _maps(json['accesses'])) PayslipAccess.fromJson(item)],
        events: [for (final item in _maps(json['events'])) PayslipEvent.fromJson(item)],
        lockedPeriods: [for (final item in (json['lockedPeriods'] as List? ?? const <Object?>[])) '$item'],
        auditCount: _int(json['auditCount']),
      );

  final List<SalaryProfile> profiles;
  final List<StatutoryRules> rules;
  final List<PayrollRun> runs;
  final List<PayslipAccess> accesses;
  final List<PayslipEvent> events;
  final List<String> lockedPeriods;
  final int auditCount;
}

class PayrollAdvisory {
  const PayrollAdvisory({
    this.period = '',
    this.ruleVersion = '',
    this.effectiveFrom = '',
    this.eobiEmployeePaisa = 0,
    this.sessiEmployeePaisa = 0,
    this.taxablePaisa = 0,
    this.taxPaisa = 0,
    this.taxLines = const <TaxLine>[],
    this.explanation = '',
  });

  factory PayrollAdvisory.fromJson(Map<String, Object?> json) => PayrollAdvisory(
        period: _text(json['period']),
        ruleVersion: _text(json['ruleVersion']),
        effectiveFrom: _text(json['effectiveFrom']),
        eobiEmployeePaisa: _int(json['eobiEmployeePaisa']),
        sessiEmployeePaisa: _int(json['sessiEmployeePaisa']),
        taxablePaisa: _int(json['taxablePaisa']),
        taxPaisa: _int(json['taxPaisa']),
        taxLines: [for (final item in _maps(json['taxLines'])) TaxLine.fromJson(item)],
        explanation: _text(json['explanation']),
      );

  final String period;
  final String ruleVersion;
  final String effectiveFrom;
  final int eobiEmployeePaisa;
  final int sessiEmployeePaisa;
  final int taxablePaisa;
  final int taxPaisa;
  final List<TaxLine> taxLines;
  final String explanation;
}
