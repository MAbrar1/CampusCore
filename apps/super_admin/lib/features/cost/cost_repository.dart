/// The cost center needs a live connection (CU-01, CU-02 and CU-05 are T3).
class CostOfflineException implements Exception {
  const CostOfflineException([this.message = '']);

  final String message;

  @override
  String toString() => 'CostOfflineException: $message';
}

/// The caller lacks platform cost permission.
class CostAccessDeniedException implements Exception {
  const CostAccessDeniedException([this.message = '']);

  final String message;

  @override
  String toString() => 'CostAccessDeniedException: $message';
}

/// A concurrent budget change or stale version.
class CostConflictException implements Exception {
  const CostConflictException([this.message = '']);

  final String message;

  @override
  String toString() => 'CostConflictException: $message';
}

/// Any other server problem, including validation failures.
class CostRequestException implements Exception {
  const CostRequestException(this.message, {this.code = ''});

  final String message;
  final String code;

  @override
  String toString() => 'CostRequestException($code): $message';
}

List<Map<String, dynamic>> _mapList(Object? value) => <Map<String, dynamic>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, dynamic>.from(item),
    ];

int _intOf(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;

int? _nullableIntOf(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toInt();
  return int.tryParse('$value');
}

double _doubleOf(Object? value) => value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

String _strOf(Object? value) => value == null ? '' : '$value';

List<String> _stringList(Object? value) => <String>[
      if (value is List)
        for (final item in value) '$item',
    ];

class CostBranchTarget {
  const CostBranchTarget({required this.id, required this.code, required this.name});

  final String id;
  final String code;
  final String name;

  factory CostBranchTarget.fromJson(Map<String, dynamic> json) => CostBranchTarget(
        id: _strOf(json['id']),
        code: _strOf(json['code']),
        name: _strOf(json['name']),
      );
}

class CostTenantTarget {
  const CostTenantTarget({required this.id, required this.code, required this.branches});

  final String id;
  final String code;
  final List<CostBranchTarget> branches;

  factory CostTenantTarget.fromJson(Map<String, dynamic> json) => CostTenantTarget(
        id: _strOf(json['id']),
        code: _strOf(json['code']),
        branches: _mapList(json['branches']).map(CostBranchTarget.fromJson).toList(),
      );
}

class CostStatementLine {
  const CostStatementLine({
    required this.id,
    required this.source,
    required this.tenantId,
    required this.branchId,
    required this.category,
    required this.provider,
    required this.metricKey,
    required this.description,
    required this.quantity,
    required this.unit,
    required this.unitRateMinor,
    required this.currency,
    required this.nativeCurrency,
    required this.exchangeRate,
    required this.fxCapturedAt,
    required this.amountMinor,
    required this.classification,
    required this.allocationMethod,
    required this.invoiceRef,
    required this.reconciliationStatus,
    required this.occurredAt,
    required this.basisMetricKey,
  });

  final String id;
  final String source;
  final String tenantId;
  final String branchId;
  final String category;
  final String provider;
  final String metricKey;
  final String description;
  final double quantity;
  final String unit;
  final int unitRateMinor;
  final String currency;
  final String nativeCurrency;
  final double exchangeRate;
  final String fxCapturedAt;
  final int amountMinor;
  final String classification;
  final String allocationMethod;
  final String invoiceRef;
  final String reconciliationStatus;
  final String occurredAt;
  final String basisMetricKey;

  factory CostStatementLine.fromJson(Map<String, dynamic> json) => CostStatementLine(
        id: _strOf(json['id']),
        source: _strOf(json['source']),
        tenantId: _strOf(json['tenantId']),
        branchId: _strOf(json['branchId']),
        category: _strOf(json['category']),
        provider: _strOf(json['provider']),
        metricKey: _strOf(json['metricKey']),
        description: _strOf(json['description']),
        quantity: _doubleOf(json['quantity']),
        unit: _strOf(json['unit']),
        unitRateMinor: _intOf(json['unitRateMinor']),
        currency: _strOf(json['currency']),
        nativeCurrency: _strOf(json['nativeCurrency']),
        exchangeRate: _doubleOf(json['exchangeRate']),
        fxCapturedAt: _strOf(json['fxCapturedAt']),
        amountMinor: _intOf(json['amountMinor']),
        classification: _strOf(json['classification']),
        allocationMethod: _strOf(json['allocationMethod']),
        invoiceRef: _strOf(json['invoiceRef']),
        reconciliationStatus: _strOf(json['reconciliationStatus']),
        occurredAt: _strOf(json['occurredAt']),
        basisMetricKey: _strOf(json['basisMetricKey']),
      );
}

class CostStatement {
  const CostStatement({
    required this.month,
    required this.tenantId,
    required this.branchId,
    required this.currency,
    required this.lines,
    required this.totalMinor,
    required this.actualMinor,
    required this.estimatedMinor,
    required this.unallocatedMinor,
    required this.meteredEventCount,
    required this.activeStudents,
    required this.costPerActiveStudentMinor,
    required this.generatedAt,
  });

  final String month;
  final String tenantId;
  final String branchId;
  final String currency;
  final List<CostStatementLine> lines;
  final int totalMinor;
  final int actualMinor;
  final int estimatedMinor;
  final int unallocatedMinor;
  final int meteredEventCount;
  final int activeStudents;
  final int? costPerActiveStudentMinor;
  final String generatedAt;

  factory CostStatement.fromJson(Map<String, dynamic> json) => CostStatement(
        month: _strOf(json['month']),
        tenantId: _strOf(json['tenantId']),
        branchId: _strOf(json['branchId']),
        currency: _strOf(json['currency']).isEmpty ? 'PKR' : _strOf(json['currency']),
        lines: _mapList(json['lines']).map(CostStatementLine.fromJson).toList(),
        totalMinor: _intOf(json['totalMinor']),
        actualMinor: _intOf(json['actualMinor']),
        estimatedMinor: _intOf(json['estimatedMinor']),
        unallocatedMinor: _intOf(json['unallocatedMinor']),
        meteredEventCount: _intOf(json['meteredEventCount']),
        activeStudents: _intOf(json['activeStudents']),
        costPerActiveStudentMinor: _nullableIntOf(json['costPerActiveStudentMinor']),
        generatedAt: _strOf(json['generatedAt']),
      );
}

class CostAlert {
  const CostAlert({
    required this.id,
    required this.budgetId,
    required this.level,
    required this.spentMinor,
    required this.createdAt,
  });

  final String id;
  final String budgetId;
  final String level;
  final int spentMinor;
  final String createdAt;

  factory CostAlert.fromJson(Map<String, dynamic> json) => CostAlert(
        id: _strOf(json['id']),
        budgetId: _strOf(json['budgetId']),
        level: _strOf(json['level']),
        spentMinor: _intOf(json['spentMinor']),
        createdAt: _strOf(json['createdAt']),
      );
}

class CostBudgetView {
  const CostBudgetView({
    required this.id,
    required this.tenantId,
    required this.branchId,
    required this.softWarningMinor,
    required this.hardCapMinor,
    required this.autoThrottle,
    required this.throttleChannels,
    required this.currency,
    required this.enabled,
    required this.version,
    required this.updatedBy,
    required this.updatedAt,
    required this.month,
    required this.spentMinor,
    required this.level,
    required this.throttleActive,
    required this.throttledChannels,
    required this.alerts,
  });

  final String id;
  final String tenantId;
  final String branchId;
  final int softWarningMinor;
  final int hardCapMinor;
  final bool autoThrottle;
  final List<String> throttleChannels;
  final String currency;
  final bool enabled;
  final int version;
  final String updatedBy;
  final String updatedAt;
  final String month;
  final int spentMinor;
  final String level;
  final bool throttleActive;
  final List<String> throttledChannels;
  final List<CostAlert> alerts;

  factory CostBudgetView.fromJson(Map<String, dynamic> json) => CostBudgetView(
        id: _strOf(json['id']),
        tenantId: _strOf(json['tenantId']),
        branchId: _strOf(json['branchId']),
        softWarningMinor: _intOf(json['softWarningMinor']),
        hardCapMinor: _intOf(json['hardCapMinor']),
        autoThrottle: json['autoThrottle'] == true,
        throttleChannels: _stringList(json['throttleChannels']),
        currency: _strOf(json['currency']).isEmpty ? 'PKR' : _strOf(json['currency']),
        enabled: json['enabled'] != false,
        version: _intOf(json['version']),
        updatedBy: _strOf(json['updatedBy']),
        updatedAt: _strOf(json['updatedAt']),
        month: _strOf(json['month']),
        spentMinor: _intOf(json['spentMinor']),
        level: _strOf(json['level']),
        throttleActive: json['throttleActive'] == true,
        throttledChannels: _stringList(json['throttledChannels']),
        alerts: _mapList(json['alerts']).map(CostAlert.fromJson).toList(),
      );
}

class CostMeterInput {
  const CostMeterInput({
    required this.operationId,
    required this.tenantId,
    required this.branchId,
    required this.month,
    required this.category,
    required this.provider,
    required this.metricKey,
    required this.quantity,
    required this.unit,
    required this.unitRateMinor,
    required this.currency,
    required this.classification,
    required this.allocationMethod,
    required this.invoiceRef,
  });

  final String operationId;
  final String tenantId;
  final String branchId;
  final String month;
  final String category;
  final String provider;
  final String metricKey;
  final double quantity;
  final String unit;
  final int unitRateMinor;
  final String currency;
  final String classification;
  final String allocationMethod;
  final String invoiceRef;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'tenantId': tenantId,
        'branchId': branchId,
        'month': month,
        'category': category,
        'provider': provider,
        'metricKey': metricKey,
        'quantity': quantity,
        'unit': unit,
        'unitRateMinor': unitRateMinor,
        'currency': currency,
        'nativeCurrency': currency,
        'exchangeRate': 1,
        'classification': classification,
        'allocationMethod': allocationMethod,
        'invoiceRef': invoiceRef,
        'occurredAt': '$month-01T00:00:00Z',
      };
}

class CostPoolInput {
  const CostPoolInput({
    required this.operationId,
    required this.tenantId,
    required this.branchId,
    required this.month,
    required this.category,
    required this.provider,
    required this.description,
    required this.totalMinor,
    required this.currency,
    required this.classification,
    required this.basisMetricKey,
    required this.invoiceRef,
  });

  final String operationId;
  final String tenantId;
  final String branchId;
  final String month;
  final String category;
  final String provider;
  final String description;
  final int totalMinor;
  final String currency;
  final String classification;
  final String basisMetricKey;
  final String invoiceRef;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'tenantId': tenantId,
        'branchId': branchId,
        'month': month,
        'category': category,
        'provider': provider,
        'description': description,
        'totalMinor': totalMinor,
        'currency': currency,
        'classification': classification,
        'basisMetricKey': basisMetricKey,
        'invoiceRef': invoiceRef,
      };
}

class CostBudgetInput {
  const CostBudgetInput({
    required this.operationId,
    required this.tenantId,
    required this.branchId,
    required this.month,
    required this.reason,
    required this.expectedVersion,
    required this.softWarningMinor,
    required this.hardCapMinor,
    required this.autoThrottle,
    required this.throttleChannels,
    required this.currency,
  });

  final String operationId;
  final String tenantId;
  final String branchId;
  final String month;
  final String reason;
  final int expectedVersion;
  final int softWarningMinor;
  final int hardCapMinor;
  final bool autoThrottle;
  final List<String> throttleChannels;
  final String currency;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'tenantId': tenantId,
        'branchId': branchId,
        'month': month,
        'reason': reason,
        'expectedVersion': expectedVersion,
        'softWarningMinor': softWarningMinor,
        'hardCapMinor': hardCapMinor,
        'autoThrottle': autoThrottle,
        'throttleChannels': throttleChannels,
        'currency': currency,
      };
}

class CostActiveStudentsInput {
  const CostActiveStudentsInput({
    required this.operationId,
    required this.tenantId,
    required this.branchId,
    required this.month,
    required this.reason,
    required this.activeStudents,
  });

  final String operationId;
  final String tenantId;
  final String branchId;
  final String month;
  final String reason;
  final int activeStudents;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'tenantId': tenantId,
        'branchId': branchId,
        'month': month,
        'reason': reason,
        'activeStudents': activeStudents,
      };
}

abstract interface class CostRepository {
  Future<List<CostTenantTarget>> fetchTargets();

  Future<CostStatement> fetchStatement({
    required String tenantId,
    String branchId,
    required String month,
  });

  Future<List<CostBudgetView>> fetchBudgets({
    required String tenantId,
    String branchId,
    required String month,
  });

  Future<void> recordMeter(CostMeterInput input);

  Future<void> createPool(CostPoolInput input);

  Future<void> saveBudget(CostBudgetInput input);

  Future<void> saveActiveStudents(CostActiveStudentsInput input);
}
