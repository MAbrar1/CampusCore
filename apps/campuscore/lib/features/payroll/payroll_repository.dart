import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'payroll_models.dart';

Map<String, Object?> _optional(String key, String value) =>
    value.trim().isEmpty ? const <String, Object?>{} : <String, Object?>{key: value.trim()};

const Set<String> _payrollRuleCodes = <String>{
  'operation_conflict',
  'period_locked',
  'rules_version_exists',
  'run_status',
  'approver_is_preparer',
  'releaser_is_preparer',
  'run_not_approved',
  'payout_ack_required',
  'run_not_released',
  'reason_required',
  'no_salaries',
  'unknown_staff',
  'staff_exists',
  'run_rejected',
};

class PayrollRepositoryException implements Exception {
  const PayrollRepositoryException(this.code, this.message);

  final String code;
  final String message;

  bool get isOffline => code == 'offline' || code == 'unavailable';
  bool get isPermissionDenied =>
      code == 'permission_denied' || code == 'tenant_scope' || code == 'branch_scope';
  bool get isRuleConflict => _payrollRuleCodes.contains(code);

  @override
  String toString() => message;
}

abstract interface class PayrollDataSource {
  Future<PayrollOverview> loadOverview();
  Future<PayrollAdvisory> advisory(String period, int taxablePaisa);
  Future<SalaryProfile> setSalary(SalaryDraft draft);
  Future<StatutoryRules> setRules(RulesDraft draft);
  Future<PayrollRun> runPayroll(RunDraft draft);
  Future<PayrollRun> approveRun(String runId, ApprovalDraft draft);
  Future<PayrollRun> releaseRun(String runId, ReleaseDraft draft);
  Future<Payslip> setPayslipStatus(String runId, String staffId, PayslipStatusDraft draft);
  Future<Payslip> confirmPayslip(String runId, String staffId, PayslipConfirmDraft draft);
  Future<PayslipDocument> openPayslip(String runId, String staffId, PayslipOpenDraft draft);
}

class UnavailablePayrollDataSource implements PayrollDataSource {
  const UnavailablePayrollDataSource();

  Never _unavailable() => throw const PayrollRepositoryException(
        'unavailable',
        'Payroll records are not connected. Check the server address and try again.',
      );

  @override
  Future<PayrollOverview> loadOverview() async => _unavailable();
  @override
  Future<PayrollAdvisory> advisory(String period, int taxablePaisa) async => _unavailable();
  @override
  Future<SalaryProfile> setSalary(SalaryDraft draft) async => _unavailable();
  @override
  Future<StatutoryRules> setRules(RulesDraft draft) async => _unavailable();
  @override
  Future<PayrollRun> runPayroll(RunDraft draft) async => _unavailable();
  @override
  Future<PayrollRun> approveRun(String runId, ApprovalDraft draft) async => _unavailable();
  @override
  Future<PayrollRun> releaseRun(String runId, ReleaseDraft draft) async => _unavailable();
  @override
  Future<Payslip> setPayslipStatus(String runId, String staffId, PayslipStatusDraft draft) async => _unavailable();
  @override
  Future<Payslip> confirmPayslip(String runId, String staffId, PayslipConfirmDraft draft) async => _unavailable();
  @override
  Future<PayslipDocument> openPayslip(String runId, String staffId, PayslipOpenDraft draft) async => _unavailable();
}

class HttpPayrollDataSource implements PayrollDataSource {
  HttpPayrollDataSource({
    required this.baseUrl,
    required this.branchId,
    required String Function() token,
    HttpClient? client,
    this.timeout = const Duration(seconds: 15),
  })  : _token = token,
        _client = client ?? HttpClient();

  final Uri baseUrl;
  final String branchId;
  final Duration timeout;
  final String Function() _token;
  final HttpClient _client;

  @override
  Future<PayrollOverview> loadOverview() async {
    final body = await _send(
      'GET',
      '/v1/payroll?branchId=${Uri.encodeQueryComponent(branchId)}',
      null,
    );
    return PayrollOverview.fromJson(body);
  }

  @override
  Future<PayrollAdvisory> advisory(String period, int taxablePaisa) async {
    final body = await _send(
      'GET',
      '/v1/payroll/advisory?branchId=${Uri.encodeQueryComponent(branchId)}'
      '&period=${Uri.encodeQueryComponent(period.trim())}&taxablePaisa=$taxablePaisa',
      null,
    );
    return PayrollAdvisory.fromJson(body);
  }

  @override
  Future<SalaryProfile> setSalary(SalaryDraft draft) async {
    final body = await _send('POST', '/v1/payroll/salaries', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return SalaryProfile.fromJson(body);
  }

  @override
  Future<StatutoryRules> setRules(RulesDraft draft) async {
    final body = await _send('POST', '/v1/payroll/rules', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return StatutoryRules.fromJson(body);
  }

  @override
  Future<PayrollRun> runPayroll(RunDraft draft) async {
    final body = await _send('POST', '/v1/payroll/runs', <String, Object?>{'branchId': branchId, ...draft.toJson()});
    return PayrollRun.fromJson(body);
  }

  @override
  Future<PayrollRun> approveRun(String runId, ApprovalDraft draft) async {
    final body = await _send(
      'POST',
      '/v1/payroll/runs/${Uri.encodeComponent(runId)}/approve',
      <String, Object?>{'branchId': branchId, ...draft.toJson()},
    );
    return PayrollRun.fromJson(body);
  }

  @override
  Future<PayrollRun> releaseRun(String runId, ReleaseDraft draft) async {
    final body = await _send(
      'POST',
      '/v1/payroll/runs/${Uri.encodeComponent(runId)}/release',
      <String, Object?>{'branchId': branchId, ...draft.toJson()},
    );
    return PayrollRun.fromJson(body);
  }

  @override
  Future<Payslip> setPayslipStatus(String runId, String staffId, PayslipStatusDraft draft) async {
    final body = await _send(
      'POST',
      '/v1/payroll/runs/${Uri.encodeComponent(runId)}/payslips/${Uri.encodeComponent(staffId)}/status',
      <String, Object?>{'branchId': branchId, ...draft.toJson()},
    );
    return Payslip.fromJson(body);
  }

  @override
  Future<Payslip> confirmPayslip(String runId, String staffId, PayslipConfirmDraft draft) async {
    final body = await _send(
      'POST',
      '/v1/payroll/runs/${Uri.encodeComponent(runId)}/payslips/${Uri.encodeComponent(staffId)}/confirm',
      <String, Object?>{'branchId': branchId, ...draft.toJson()},
    );
    return Payslip.fromJson(body);
  }

  @override
  Future<PayslipDocument> openPayslip(String runId, String staffId, PayslipOpenDraft draft) async {
    final body = await _send(
      'POST',
      '/v1/payroll/runs/${Uri.encodeComponent(runId)}/payslips/${Uri.encodeComponent(staffId)}/open',
      <String, Object?>{'branchId': branchId, ...draft.toJson()},
    );
    return PayslipDocument.fromJson(body);
  }

  Future<Map<String, Object?>> _send(String method, String path, Map<String, Object?>? payload) async {
    try {
      final request = await _client.openUrl(method, baseUrl.resolve(path));
      request.headers.contentType = ContentType.json;
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (payload != null) request.write(jsonEncode(payload));
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      final decoded = text.trim().isEmpty ? null : jsonDecode(text);
      if (response.statusCode >= 400) {
        final map = decoded is Map ? Map<String, Object?>.from(decoded) : const <String, Object?>{};
        final code = '${map['code'] ?? ''}'.trim();
        final detail = '${map['detail'] ?? ''}'.trim();
        throw PayrollRepositoryException(
          code.isEmpty ? (response.statusCode == HttpStatus.forbidden ? 'permission_denied' : 'request_failed') : code,
          detail.isEmpty ? 'The server refused the payroll request.' : detail,
        );
      }
      if (decoded is! Map) {
        throw const PayrollRepositoryException('bad_response', 'The server sent no payroll record.');
      }
      return Map<String, Object?>.from(decoded);
    } on PayrollRepositoryException {
      rethrow;
    } on TimeoutException {
      throw const PayrollRepositoryException('offline', 'The server did not answer in time.');
    } on SocketException {
      throw const PayrollRepositoryException('offline', 'This device cannot reach the server.');
    } on HttpException {
      throw const PayrollRepositoryException('offline', 'The connection failed.');
    } on FormatException {
      throw const PayrollRepositoryException('bad_response', 'The server sent a reply this app cannot read.');
    }
  }
}

class PayComponentDraft {
  const PayComponentDraft({required this.name, required this.amountPaisa});

  final String name;
  final int amountPaisa;

  Map<String, Object?> toJson() => <String, Object?>{'name': name.trim(), 'amountPaisa': amountPaisa};

  factory PayComponentDraft.fromJson(Map<String, Object?> json) => PayComponentDraft(
        name: '${json['name'] ?? ''}',
        amountPaisa: _asInt(json['amountPaisa']),
      );
}

int _asInt(Object? value) => value is num ? value.toInt() : int.tryParse('$value') ?? 0;
List<Map<String, Object?>> _mapList(Object? value) => <Map<String, Object?>>[
      if (value is List)
        for (final item in value)
          if (item is Map) Map<String, Object?>.from(item),
    ];

class SalaryDraft {
  const SalaryDraft({
    required this.operationId,
    required this.staffId,
    required this.effectiveFrom,
    required this.basicPaisa,
    this.allowances = const <PayComponentDraft>[],
    this.deductions = const <PayComponentDraft>[],
    this.advancePaisa = 0,
    this.arrearsPaisa = 0,
    this.vacationPayPaisa = 0,
    this.paidDays = 30,
    this.workingDays = 30,
  });

  final String operationId;
  final String staffId;
  final String effectiveFrom;
  final int basicPaisa;
  final List<PayComponentDraft> allowances;
  final List<PayComponentDraft> deductions;
  final int advancePaisa;
  final int arrearsPaisa;
  final int vacationPayPaisa;
  final int paidDays;
  final int workingDays;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'staffId': staffId.trim(),
        'effectiveFrom': effectiveFrom.trim(),
        'basicPaisa': basicPaisa,
        if (allowances.isNotEmpty) 'allowances': [for (final item in allowances) item.toJson()],
        if (deductions.isNotEmpty) 'deductions': [for (final item in deductions) item.toJson()],
        if (advancePaisa != 0) 'advancePaisa': advancePaisa,
        if (arrearsPaisa != 0) 'arrearsPaisa': arrearsPaisa,
        if (vacationPayPaisa != 0) 'vacationPayPaisa': vacationPayPaisa,
        'paidDays': paidDays,
        'workingDays': workingDays,
      };

  factory SalaryDraft.fromJson(Map<String, Object?> json) => SalaryDraft(
        operationId: '${json['operationId'] ?? ''}',
        staffId: '${json['staffId'] ?? ''}',
        effectiveFrom: '${json['effectiveFrom'] ?? ''}',
        basicPaisa: _asInt(json['basicPaisa']),
        allowances: [for (final item in _mapList(json['allowances'])) PayComponentDraft.fromJson(item)],
        deductions: [for (final item in _mapList(json['deductions'])) PayComponentDraft.fromJson(item)],
        advancePaisa: _asInt(json['advancePaisa']),
        arrearsPaisa: _asInt(json['arrearsPaisa']),
        vacationPayPaisa: _asInt(json['vacationPayPaisa']),
        paidDays: _asInt(json['paidDays']),
        workingDays: _asInt(json['workingDays']),
      );
}

class RulesDraft {
  const RulesDraft({
    required this.operationId,
    required this.version,
    required this.effectiveFrom,
    this.eobiEmployeePaisa = 0,
    this.eobiEmployerPaisa = 0,
    this.sessiEmployeePaisa = 0,
    this.sessiEmployerPaisa = 0,
    this.taxSlabs = const <TaxSlab>[],
  });

  final String operationId;
  final String version;
  final String effectiveFrom;
  final int eobiEmployeePaisa;
  final int eobiEmployerPaisa;
  final int sessiEmployeePaisa;
  final int sessiEmployerPaisa;
  final List<TaxSlab> taxSlabs;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'version': version.trim(),
        'effectiveFrom': effectiveFrom.trim(),
        'eobiEmployeePaisa': eobiEmployeePaisa,
        'eobiEmployerPaisa': eobiEmployerPaisa,
        'sessiEmployeePaisa': sessiEmployeePaisa,
        'sessiEmployerPaisa': sessiEmployerPaisa,
        'taxSlabs': [for (final slab in taxSlabs) slab.toJson()],
      };

  factory RulesDraft.fromJson(Map<String, Object?> json) => RulesDraft(
        operationId: '${json['operationId'] ?? ''}',
        version: '${json['version'] ?? ''}',
        effectiveFrom: '${json['effectiveFrom'] ?? ''}',
        eobiEmployeePaisa: _asInt(json['eobiEmployeePaisa']),
        eobiEmployerPaisa: _asInt(json['eobiEmployerPaisa']),
        sessiEmployeePaisa: _asInt(json['sessiEmployeePaisa']),
        sessiEmployerPaisa: _asInt(json['sessiEmployerPaisa']),
        taxSlabs: [for (final item in _mapList(json['taxSlabs'])) TaxSlab.fromJson(item)],
      );
}

class WhatIfIncrementDraft {
  const WhatIfIncrementDraft({required this.staffId, required this.deltaBasicPaisa});

  final String staffId;
  final int deltaBasicPaisa;

  Map<String, Object?> toJson() => <String, Object?>{'staffId': staffId.trim(), 'deltaBasicPaisa': deltaBasicPaisa};
}

class WhatIfHireDraft {
  const WhatIfHireDraft({
    required this.staffId,
    required this.basicPaisa,
    required this.paidDays,
    required this.workingDays,
  });

  final String staffId;
  final int basicPaisa;
  final int paidDays;
  final int workingDays;

  Map<String, Object?> toJson() => <String, Object?>{
        'staffId': staffId.trim(),
        'basicPaisa': basicPaisa,
        'paidDays': paidDays,
        'workingDays': workingDays,
      };
}

class WhatIfDraft {
  const WhatIfDraft({this.increments = const <WhatIfIncrementDraft>[], this.hires = const <WhatIfHireDraft>[]});

  final List<WhatIfIncrementDraft> increments;
  final List<WhatIfHireDraft> hires;

  bool get isEmpty => increments.isEmpty && hires.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
        if (increments.isNotEmpty) 'increments': [for (final item in increments) item.toJson()],
        if (hires.isNotEmpty) 'hires': [for (final item in hires) item.toJson()],
      };
}

class RunDraft {
  const RunDraft({
    required this.operationId,
    required this.period,
    this.dryRun = false,
    this.note = '',
    this.whatIf,
  });

  final String operationId;
  final String period;
  final bool dryRun;
  final String note;
  final WhatIfDraft? whatIf;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'period': period.trim(),
        if (dryRun) 'dryRun': true,
        ..._optional('note', note),
        if (whatIf != null && !whatIf!.isEmpty) 'whatIf': whatIf!.toJson(),
      };

  factory RunDraft.fromJson(Map<String, Object?> json) => RunDraft(
        operationId: '${json['operationId'] ?? ''}',
        period: '${json['period'] ?? ''}',
        dryRun: json['dryRun'] == true,
        note: '${json['note'] ?? ''}',
      );
}

class ApprovalDraft {
  const ApprovalDraft({required this.operationId, required this.decision, required this.secondFactor, this.reason = ''});

  final String operationId;
  final String decision;
  final String secondFactor;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'decision': decision.trim(),
        'secondFactor': secondFactor.trim(),
        ..._optional('reason', reason),
      };

  factory ApprovalDraft.fromJson(Map<String, Object?> json) => ApprovalDraft(
        operationId: '${json['operationId'] ?? ''}',
        decision: '${json['decision'] ?? ''}',
        secondFactor: '${json['secondFactor'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

class ReleaseDraft {
  const ReleaseDraft({required this.operationId, this.cashPayout = false, this.payoutAck = '', this.reason = ''});

  final String operationId;
  final bool cashPayout;
  final String payoutAck;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        if (cashPayout) 'cashPayout': true,
        ..._optional('payoutAck', payoutAck),
        ..._optional('reason', reason),
      };

  factory ReleaseDraft.fromJson(Map<String, Object?> json) => ReleaseDraft(
        operationId: '${json['operationId'] ?? ''}',
        cashPayout: json['cashPayout'] == true,
        payoutAck: '${json['payoutAck'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

class PayslipStatusDraft {
  const PayslipStatusDraft({required this.operationId, required this.status, this.reason = ''});

  final String operationId;
  final String status;
  final String reason;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'status': status.trim(),
        ..._optional('reason', reason),
      };

  factory PayslipStatusDraft.fromJson(Map<String, Object?> json) => PayslipStatusDraft(
        operationId: '${json['operationId'] ?? ''}',
        status: '${json['status'] ?? ''}',
        reason: '${json['reason'] ?? ''}',
      );
}

class PayslipConfirmDraft {
  const PayslipConfirmDraft({required this.operationId, this.confirmed = true});

  final String operationId;
  final bool confirmed;

  Map<String, Object?> toJson() => <String, Object?>{'operationId': operationId, 'confirmed': confirmed};

  factory PayslipConfirmDraft.fromJson(Map<String, Object?> json) => PayslipConfirmDraft(
        operationId: '${json['operationId'] ?? ''}',
        confirmed: json['confirmed'] == true,
      );
}

class PayslipOpenDraft {
  const PayslipOpenDraft({this.language = 'en'});

  final String language;

  Map<String, Object?> toJson() => <String, Object?>{'language': language.trim().isEmpty ? 'en' : language.trim()};

  factory PayslipOpenDraft.fromJson(Map<String, Object?> json) => PayslipOpenDraft(
        language: '${json['language'] ?? 'en'}',
      );
}

abstract interface class PayrollOutboxStore {
  Map<String, Object?> read();
  void write(Map<String, Object?> value);
}

class MemoryPayrollOutboxStore implements PayrollOutboxStore {
  Map<String, Object?> _value = <String, Object?>{};

  @override
  Map<String, Object?> read() => jsonDecode(jsonEncode(_value)) as Map<String, Object?>;

  @override
  void write(Map<String, Object?> value) {
    _value = jsonDecode(jsonEncode(value)) as Map<String, Object?>;
  }
}

class PayrollQueuedOperation {
  const PayrollQueuedOperation({
    required this.operationId,
    required this.kind,
    required this.payloadHash,
    required this.payload,
  });

  final String operationId;
  final String kind;
  final String payloadHash;
  final Map<String, Object?> payload;

  Map<String, Object?> toJson() => <String, Object?>{
        'operationId': operationId,
        'kind': kind,
        'payloadHash': payloadHash,
        'payload': payload,
      };

  factory PayrollQueuedOperation.fromJson(Map<String, Object?> json) => PayrollQueuedOperation(
        operationId: '${json['operationId'] ?? ''}',
        kind: '${json['kind'] ?? ''}',
        payloadHash: '${json['payloadHash'] ?? ''}',
        payload: json['payload'] is Map ? Map<String, Object?>.from(json['payload'] as Map) : const <String, Object?>{},
      );
}

class PayrollOperationQueue {
  PayrollOperationQueue({List<PayrollQueuedOperation>? items}) : items = items ?? <PayrollQueuedOperation>[];

  final List<PayrollQueuedOperation> items;

  int get pendingCount => items.length;

  void enqueue(PayrollQueuedOperation item) {
    final index = items.indexWhere((existing) => existing.operationId == item.operationId);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'items': [for (final item in items) item.toJson()],
      };

  factory PayrollOperationQueue.fromJson(Map<String, Object?> json) => PayrollOperationQueue(
        items: [
          for (final item in (json['items'] as List? ?? const <Object?>[]))
            if (item is Map) PayrollQueuedOperation.fromJson(Map<String, Object?>.from(item)),
        ],
      );
}

class PayrollFlushResult {
  const PayrollFlushResult({required this.sent, required this.pending, this.lastError, this.lastErrorCode});

  final int sent;
  final int pending;
  final String? lastError;
  final String? lastErrorCode;

  bool get hasConflict => lastErrorCode != null && _payrollRuleCodes.contains(lastErrorCode);
}

/// Payroll repository: salary, rules and run changes made offline queue under a
/// stable operation id and replay on retry. Approval, release and payslip actions
/// need the server, because a second person and the server clock decide them.
class PayrollRepository {
  PayrollRepository({required this.source, PayrollOutboxStore? outbox})
      : outbox = outbox ?? MemoryPayrollOutboxStore();

  final PayrollDataSource source;
  final PayrollOutboxStore outbox;

  Future<PayrollOverview> loadOverview() => source.loadOverview();

  Future<PayrollAdvisory> advisory(String period, int taxablePaisa) => source.advisory(period, taxablePaisa);

  PayrollOperationQueue pending() {
    final raw = outbox.read();
    final queue = raw['queue'];
    if (queue is Map) return PayrollOperationQueue.fromJson(Map<String, Object?>.from(queue));
    return PayrollOperationQueue();
  }

  void _save(PayrollOperationQueue queue) {
    final raw = outbox.read();
    raw['queue'] = queue.toJson();
    outbox.write(raw);
  }

  void _enqueue(String operationId, String kind, Map<String, Object?> payload, String payloadHash) {
    final queue = pending();
    queue.enqueue(PayrollQueuedOperation(
      operationId: operationId,
      kind: kind,
      payloadHash: payloadHash,
      payload: payload,
    ));
    _save(queue);
  }

  Future<PayrollFlushResult> flush() async {
    var sent = 0;
    String? firstError;
    String? firstErrorCode;
    final remaining = <PayrollQueuedOperation>[];
    var stopped = false;
    for (final item in pending().items) {
      if (stopped) {
        remaining.add(item);
        continue;
      }
      try {
        await _sendQueued(item);
        sent++;
      } on PayrollRepositoryException catch (error) {
        firstError ??= error.message;
        firstErrorCode ??= error.code;
        if (error.isOffline) {
          remaining.add(item);
          stopped = true;
        }
      } catch (_) {
        firstError ??= 'The payroll change did not sync. It will retry.';
        firstErrorCode ??= 'offline';
        remaining.add(item);
        stopped = true;
      }
    }
    final left = PayrollOperationQueue(items: remaining);
    _save(left);
    return PayrollFlushResult(sent: sent, pending: left.pendingCount, lastError: firstError, lastErrorCode: firstErrorCode);
  }

  Future<Object?> _sendQueued(PayrollQueuedOperation item) async {
    final payload = item.payload;
    switch (item.kind) {
      case 'salary_set':
        return source.setSalary(SalaryDraft.fromJson(payload));
      case 'rules_set':
        return source.setRules(RulesDraft.fromJson(payload));
      case 'run_create':
        return source.runPayroll(RunDraft.fromJson(payload));
      default:
        throw PayrollRepositoryException('bad_outbox', 'The queued payroll change type (${item.kind}) is unknown.');
    }
  }

  String _hash(Object? value) {
    final text = jsonEncode(value);
    var hash = 2166136261;
    for (final code in text.codeUnits) {
      hash ^= code;
      hash = (hash * 16777619) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  Future<T> _run<T>(
    String operationId,
    String kind,
    Map<String, Object?> payload,
    Future<T> Function() send, {
    bool queueOffline = true,
  }) async {
    final hash = _hash(payload);
    final queue = pending();
    final existing = queue.items.where((item) => item.operationId == operationId).toList();
    if (existing.isNotEmpty && (existing.first.kind != kind || existing.first.payloadHash != hash)) {
      throw const PayrollRepositoryException(
        'operation_conflict',
        'This operation id was used for a different change. Review it before retrying.',
      );
    }
    try {
      final result = await send();
      if (existing.isNotEmpty) {
        _save(PayrollOperationQueue(items: queue.items.where((item) => item.operationId != operationId).toList()));
      }
      return result;
    } on PayrollRepositoryException catch (error) {
      if (queueOffline && error.isOffline) {
        _enqueue(operationId, kind, payload, hash);
      }
      rethrow;
    }
  }

  Future<SalaryProfile> setSalary(SalaryDraft draft) =>
      _run(draft.operationId, 'salary_set', draft.toJson(), () => source.setSalary(draft));

  Future<StatutoryRules> setRules(RulesDraft draft) =>
      _run(draft.operationId, 'rules_set', draft.toJson(), () => source.setRules(draft));

  /// A dry run is a live what-if preview, so it never queues offline. A stored
  /// run queues offline like other T1 setup changes.
  Future<PayrollRun> runPayroll(RunDraft draft) => draft.dryRun
      ? source.runPayroll(draft)
      : _run(draft.operationId, 'run_create', draft.toJson(), () => source.runPayroll(draft));

  Future<PayrollRun> approveRun(String runId, ApprovalDraft draft) => _run(
        draft.operationId,
        'run_approve',
        <String, Object?>{'id': runId, ...draft.toJson()},
        () => source.approveRun(runId, draft),
        queueOffline: false,
      );

  Future<PayrollRun> releaseRun(String runId, ReleaseDraft draft) => _run(
        draft.operationId,
        'run_release',
        <String, Object?>{'id': runId, ...draft.toJson()},
        () => source.releaseRun(runId, draft),
        queueOffline: false,
      );

  Future<Payslip> setPayslipStatus(String runId, String staffId, PayslipStatusDraft draft) => _run(
        draft.operationId,
        'payslip_status',
        <String, Object?>{'runId': runId, 'staffId': staffId, ...draft.toJson()},
        () => source.setPayslipStatus(runId, staffId, draft),
        queueOffline: false,
      );

  Future<Payslip> confirmPayslip(String runId, String staffId, PayslipConfirmDraft draft) => _run(
        draft.operationId,
        'payslip_confirm',
        <String, Object?>{'runId': runId, 'staffId': staffId, ...draft.toJson()},
        () => source.confirmPayslip(runId, staffId, draft),
        queueOffline: false,
      );

  Future<PayslipDocument> openPayslip(String runId, String staffId, PayslipOpenDraft draft) =>
      source.openPayslip(runId, staffId, draft);
}
