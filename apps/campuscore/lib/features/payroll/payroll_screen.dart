import 'package:material_ui/material_ui.dart';

import 'payroll_models.dart';
import 'payroll_repository.dart';

/// Payroll core screen (FAM-09: K-01 to K-04).
///
/// Covers salary register and payslips, the payroll engine with dry-run and
/// what-if previews, two-person approval and release, statutory rules and the
/// tax advisory. It handles loading, empty, error/retry, offline pending,
/// conflict, read-only and Urdu/RTL states.
class PayrollScreen extends StatefulWidget {
  const PayrollScreen({
    super.key,
    required this.repository,
    this.canWrite = true,
    this.canApprove = true,
    this.forceUrdu,
  });

  final PayrollRepository repository;
  final bool canWrite;
  final bool canApprove;
  final bool? forceUrdu;

  @override
  State<PayrollScreen> createState() => _PayrollScreenState();
}

class _PayrollScreenState extends State<PayrollScreen> {
  bool _loading = true;
  bool _busy = false;
  bool _permissionDenied = false;
  bool _conflict = false;
  bool _cashPayout = false;
  String? _error;
  String? _notice;
  String? _actionError;
  int _pendingCount = 0;
  String? _selectedRunId;
  PayrollOverview _overview = const PayrollOverview();
  PayrollRun? _preview;
  PayrollAdvisory? _advisory;
  PayslipDocument? _payslipDoc;

  final Map<String, String> _ops = <String, String>{};
  late final Map<String, TextEditingController> _f;

  static const List<String> _fieldNames = <String>[
    'runPeriod', 'whatIfStaff', 'whatIfDelta', 'whatIfHire', 'whatIfHireBasic',
    'secondFactor', 'decisionReason', 'payoutAck', 'releaseReason', 'statusReason',
    'salStaff', 'salEffective', 'salBasic', 'salPaid', 'salWorking',
    'salAllowance', 'salDeduction', 'salAdvance', 'salArrears', 'salVacation',
    'rulesVersion', 'rulesEffective', 'rulesEobiEmp', 'rulesEobiEr',
    'rulesSessiEmp', 'rulesSessiEr', 'rulesSlabs',
    'advPeriod', 'advTaxable',
  ];

  static const Map<String, String> _defaults = <String, String>{
    'salPaid': '30', 'salWorking': '30',
    'rulesSlabs': '0:0:0',
  };

  @override
  void initState() {
    super.initState();
    _f = <String, TextEditingController>{
      for (final name in _fieldNames) name: TextEditingController(text: _defaults[name] ?? ''),
    };
    _pendingCount = widget.repository.pending().pendingCount;
    _load();
  }

  @override
  void dispose() {
    for (final controller in _f.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctl(String name) => _f[name]!;

  bool _urdu(BuildContext context) => widget.forceUrdu ?? (Localizations.maybeLocaleOf(context)?.languageCode == 'ur');

  String _t(BuildContext context, String en, String ur) => _urdu(context) ? ur : en;

  String _opId(String kind) => _ops.putIfAbsent(kind, () => '$kind-${DateTime.now().microsecondsSinceEpoch}');

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
        _permissionDenied = false;
        _actionError = null;
        _conflict = false;
      });
    }
    try {
      final overview = await widget.repository.loadOverview();
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _pendingCount = widget.repository.pending().pendingCount;
        _loading = false;
        _error = null;
        _permissionDenied = false;
      });
    } on PayrollRepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _permissionDenied = error.isPermissionDenied;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = error.isOffline
            ? _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔')
            : error.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _pendingCount = widget.repository.pending().pendingCount;
        _error = _t(context, 'Payroll records did not load. Check the connection and try again.', 'پے رول کا ریکارڈ لوڈ نہیں ہوا۔ دوبارہ کوشش کریں۔');
      });
    }
  }

  Future<void> _sync() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    PayrollFlushResult result;
    try {
      result = await widget.repository.flush();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setError(error);
      return;
    }
    if (result.sent > 0) await _load(silent: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pendingCount = result.pending;
      _conflict = result.hasConflict;
      _actionError = result.lastErrorCode == 'offline'
          ? _t(context, 'Queued changes did not sync. Check the connection and retry.', 'قطار میں موجود تبدیلیاں مطابقت پذیر نہیں ہوئیں۔ دوبارہ کوشش کریں۔')
          : result.lastError;
      if (result.lastError == null && result.sent > 0) {
        _notice = _t(context, 'Queued payroll changes synced.', 'قطار میں موجود تبدیلیاں مطابقت پذیر ہو گئیں۔');
      } else if (result.lastError != null && result.sent > 0) {
        _notice = _t(context, '${result.sent} queued change(s) synced. Some changes need review.', '${result.sent} تبدیلیاں مطابقت پذیر ہوئیں۔ کچھ کا جائزہ ضروری ہے۔');
      }
    });
  }

  void _setNotice(String message) => setState(() {
        _notice = message;
        _actionError = null;
        _conflict = false;
      });

  void _setError(Object error) {
    final payrollError = error is PayrollRepositoryException ? error : null;
    setState(() {
      if (payrollError?.isOffline ?? false) {
        _actionError = _t(context, 'This device is offline. Reconnect and try again.', 'یہ ڈیوائس آف لائن ہے۔ دوبارہ کوشش کریں۔');
      } else {
        _actionError = payrollError?.message ?? _t(context, 'The payroll action failed. Try again.', 'کارروائی ناکام ہو گئی۔ دوبارہ کوشش کریں۔');
      }
      _conflict = payrollError?.isRuleConflict ?? false;
      _pendingCount = widget.repository.pending().pendingCount;
    });
  }

  Future<void> _run(Future<void> Function() action, String successEn, String successUr, {bool approve = false}) async {
    final allowed = approve ? widget.canApprove : widget.canWrite;
    if (!allowed || _busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _payslipDoc = null;
        _pendingCount = widget.repository.pending().pendingCount;
      });
      _setNotice(_t(context, successEn, successUr));
      await _load(silent: true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  int _number(String name, {int fallback = 0}) {
    final raw = _ctl(name).text.trim().replaceAll(',', '');
    if (raw.isEmpty) return fallback;
    final value = int.tryParse(raw);
    if (value == null || value < 0) {
      throw const PayrollRepositoryException('invalid_request', 'Enter whole non-negative numbers for amounts and days.');
    }
    return value;
  }

  List<TaxSlab> _slabs() {
    final raw = _ctl('rulesSlabs').text.trim();
    if (raw.isEmpty) return const <TaxSlab>[];
    final out = <TaxSlab>[];
    for (final line in raw.split(RegExp(r'[\n;]+'))) {
      final text = line.trim();
      if (text.isEmpty) continue;
      final parts = text.split(':');
      if (parts.length != 3) {
        throw const PayrollRepositoryException('invalid_request', 'Tax slabs use one "from:to:bps" entry per line (to 0 means no limit).');
      }
      final from = int.tryParse(parts[0].trim());
      final to = int.tryParse(parts[1].trim());
      final rate = int.tryParse(parts[2].trim());
      if (from == null || to == null || rate == null || from < 0 || to < 0 || rate < 0 || rate > 10000) {
        throw const PayrollRepositoryException('invalid_request', 'Tax slabs need non-negative amounts and a rate from 0 to 10000 bps.');
      }
      out.add(TaxSlab(fromPaisa: from, toPaisa: to, rateBps: rate));
    }
    return out;
  }

  WhatIfDraft? _whatIf() {
    final staff = _ctl('whatIfStaff').text.trim();
    final delta = _number('whatIfDelta');
    final hire = _ctl('whatIfHire').text.trim();
    final hireBasic = _number('whatIfHireBasic');
    final increments = <WhatIfIncrementDraft>[];
    final hires = <WhatIfHireDraft>[];
    if (staff.isNotEmpty && delta > 0) {
      increments.add(WhatIfIncrementDraft(staffId: staff, deltaBasicPaisa: delta));
    }
    if (hire.isNotEmpty) {
      hires.add(WhatIfHireDraft(
        staffId: hire,
        basicPaisa: hireBasic,
        paidDays: _number('salPaid', fallback: 30),
        workingDays: _number('salWorking', fallback: 30),
      ));
    }
    if (increments.isEmpty && hires.isEmpty) return null;
    return WhatIfDraft(increments: increments, hires: hires);
  }

  Future<void> _runPreview() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final run = await widget.repository.runPayroll(RunDraft(
        operationId: _opId('payroll-preview'),
        period: _ctl('runPeriod').text.trim(),
        dryRun: true,
        whatIf: _whatIf(),
      ));
      if (!mounted) return;
      setState(() {
        _busy = false;
        _preview = run;
      });
      _setNotice(_t(context, 'Dry run ready. Nothing was saved.', 'ڈرائی رن تیار ہے۔ کچھ محفوظ نہیں ہوا۔'));
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  Future<void> _openPayslip(PayrollRun run, Payslip slip) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
      _conflict = false;
      _notice = null;
    });
    try {
      final doc = await widget.repository.openPayslip(
        run.id,
        slip.staffId,
        PayslipOpenDraft(language: _urdu(context) ? 'ur' : 'en'),
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _payslipDoc = doc;
      });
      _setNotice(_t(context, 'Watermarked payslip opened and access logged.', 'واٹر مارک والی پے سلپ کھل گئی اور رسائی درج ہو گئی۔'));
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      _setError(error);
    }
  }

  void _setSelection(PayrollRun run) => setState(() {
        _selectedRunId = run.id;
        _payslipDoc = null;
      });

  List<PayComponentDraft> _components(String name, String label) {
    final amount = _number(name);
    if (amount <= 0) return const <PayComponentDraft>[];
    return <PayComponentDraft>[PayComponentDraft(name: label, amountPaisa: amount)];
  }

  Widget _field(String key, String controllerName, String label, {int maxLines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          key: Key(key),
          controller: _ctl(controllerName),
          maxLines: maxLines,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
        ),
      );

  Widget _section(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  Widget _banner(String key, String text, {bool error = false}) => Container(
        key: Key(key),
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: error ? Theme.of(context).colorScheme.errorContainer : Theme.of(context).colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text),
      );

  String _statusLabel(BuildContext context, String status) {
    switch (status) {
      case 'draft':
        return _t(context, 'Draft', 'مسودہ');
      case 'approved':
        return _t(context, 'Approved', 'منظور شدہ');
      case 'rejected':
        return _t(context, 'Rejected', 'مسترد');
      case 'released':
        return _t(context, 'Released', 'جاری');
      case 'preview':
        return _t(context, 'Preview', 'پیش نظارہ');
      case 'paid':
        return _t(context, 'Paid', 'ادا شدہ');
      case 'held':
        return _t(context, 'Held', 'روکا گیا');
      case 'disputed':
        return _t(context, 'Disputed', 'متنازع');
      default:
        return _t(context, 'Pending', 'زیر التوا');
    }
  }

  String _money(int paisa) {
    final sign = paisa < 0 ? '-' : '';
    final abs = paisa.abs();
    final whole = (abs ~/ 100).toString();
    final fraction = (abs % 100).toString().padLeft(2, '0');
    final buffer = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) buffer.write(',');
      buffer.write(whole[i]);
    }
    return '${sign}PKR $buffer.$fraction';
  }

  String _runLine(BuildContext context, PayrollRun run) =>
      '${_t(context, 'Gross', 'کل')} ${_money(run.grossTotal)} · ${_t(context, 'Deductions', 'کٹوتی')} ${_money(run.deductionsTotal)} · '
      '${_t(context, 'Net', 'خالص')} ${_money(run.netTotal)} · ${_t(context, 'Employer cost', 'آجر لاگت')} ${_money(run.employerCostTotal)}';

  Widget _runSection(BuildContext context) {
    final urdu = _urdu(context);
    final selected = _selectedRun(_overview);
    return _section(_t(context, 'Payroll runs, approval and payslips', 'پے رول رنز، منظوری اور پے سلپس'), <Widget>[
      if (widget.canWrite) ...<Widget>[
        _field('payroll-run-period', 'runPeriod', _t(context, 'Payroll month (YYYY-MM)', 'پے رول کا مہینہ (YYYY-MM)')),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-whatif-staff', 'whatIfStaff', _t(context, 'What-if increment staff id', 'واٹ اِف اضافہ عملہ آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-whatif-delta', 'whatIfDelta', _t(context, 'Increment (paisa)', 'اضافہ (پیسے)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-whatif-hire', 'whatIfHire', _t(context, 'What-if hire staff id', 'واٹ اِف نئی بھرتی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-whatif-hire-basic', 'whatIfHireBasic', _t(context, 'Hire basic (paisa)', 'بنیادی تنخواہ (پیسے)'))),
        ]),
        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          OutlinedButton(
            key: const Key('payroll-preview'),
            onPressed: _busy ? null : _runPreview,
            child: Text(_t(context, 'Dry run / what-if', 'ڈرائی رن / واٹ اِف')),
          ),
          FilledButton(
            key: const Key('payroll-run'),
            onPressed: _busy
                ? null
                : () => _run(
                      () async {
                        final op = _opId('payroll-run');
                        await widget.repository.runPayroll(RunDraft(operationId: op, period: _ctl('runPeriod').text.trim()));
                        _ops.remove('payroll-run');
                      },
                      'Payroll run saved as draft.',
                      'پے رول رن مسودے کے طور پر محفوظ ہو گیا۔',
                    ),
            child: Text(_t(context, 'Run payroll', 'پے رول چلائیں')),
          ),
        ]),
        const SizedBox(height: 8),
      ],
      if (_preview != null)
        Container(
          key: const Key('payroll-preview-result'),
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(8)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('${_t(context, 'Preview', 'پیش نظارہ')} · ${_preview!.period} · ${_statusLabel(context, _preview!.status)}'),
              Text(_runLine(context, _preview!)),
              for (final line in _preview!.lines) Text('${line.staffId}: ${_money(line.netPaisa)}'),
            ],
          ),
        ),
      if (_overview.runs.isEmpty) Text(_t(context, 'No payroll runs yet.', 'ابھی کوئی پے رول رن نہیں۔')),
      for (final run in _overview.runs)
        SizedBox(
          width: double.infinity,
          child: Card(
            key: Key('payroll-run-card-${run.id}'),
            color: selected?.id == run.id ? Theme.of(context).colorScheme.secondaryContainer : null,
            child: InkWell(
              onTap: () => _setSelection(run),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('${run.period} · ${_statusLabel(context, run.status)}'),
                    Text(_runLine(context, run)),
                    if (run.preparedBy.isNotEmpty) Text('${_t(context, 'Prepared by', 'تیار کردہ')}: ${run.preparedBy}'),
                    if (run.approvedBy.isNotEmpty) Text('${_t(context, 'Approved by', 'منظور کردہ')}: ${run.approvedBy}'),
                    if (run.releasedBy.isNotEmpty) Text('${_t(context, 'Released by', 'جاری کردہ')}: ${run.releasedBy}${run.cashPayout ? ' · ${_t(context, 'cash payout acknowledged', 'نقد ادائیگی کی تصدیق')}' : ''}'),
                    if (widget.canApprove && selected?.id == run.id && run.status == 'draft') ...<Widget>[
                      _field('payroll-second-factor', 'secondFactor', _t(context, 'Second factor for approval', 'منظوری کا دوسرا عامل')),
                      _field('payroll-decision-reason', 'decisionReason', _t(context, 'Approval or rejection note', 'منظوری یا رد کی وجہ')),
                      Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                        FilledButton(
                          key: Key('payroll-approve-${run.id}'),
                          onPressed: _busy
                              ? null
                              : () => _run(
                                    () async {
                                      final op = _opId('payroll-approve-${run.id}');
                                      await widget.repository.approveRun(
                                        run.id,
                                        ApprovalDraft(
                                          operationId: op,
                                          decision: 'approve',
                                          secondFactor: _ctl('secondFactor').text.trim(),
                                          reason: _ctl('decisionReason').text.trim(),
                                        ),
                                      );
                                      _ops.remove('payroll-approve-${run.id}');
                                    },
                                    'Payroll run approved.',
                                    'پے رول رن منظور ہو گیا۔',
                                    approve: true,
                                  ),
                          child: Text(_t(context, 'Approve', 'منظور کریں')),
                        ),
                        OutlinedButton(
                          key: Key('payroll-reject-${run.id}'),
                          onPressed: _busy
                              ? null
                              : () => _run(
                                    () async {
                                      final op = _opId('payroll-reject-${run.id}');
                                      await widget.repository.approveRun(
                                        run.id,
                                        ApprovalDraft(
                                          operationId: op,
                                          decision: 'reject',
                                          secondFactor: _ctl('secondFactor').text.trim(),
                                          reason: _ctl('decisionReason').text.trim(),
                                        ),
                                      );
                                      _ops.remove('payroll-reject-${run.id}');
                                    },
                                    'Payroll run rejected.',
                                    'پے رول رن مسترد ہو گیا۔',
                                    approve: true,
                                  ),
                          child: Text(_t(context, 'Reject', 'مسترد کریں')),
                        ),
                      ]),
                    ],
                    if (widget.canApprove && selected?.id == run.id && run.status == 'approved') ...<Widget>[
                      CheckboxListTile(
                        key: Key('payroll-cash-${run.id}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        value: _cashPayout,
                        onChanged: (value) => setState(() => _cashPayout = value ?? false),
                        title: Text(_t(context, 'Payout in cash', 'نقد ادائیگی')),
                      ),
                      if (_cashPayout) _field('payroll-payout-ack', 'payoutAck', _t(context, 'OTP or signature acknowledgement', 'او ٹی پی یا دستخط کی تصدیق')),
                      _field('payroll-release-reason', 'releaseReason', _t(context, 'Release note', 'اجرا کی وجہ')),
                      FilledButton(
                        key: Key('payroll-release-${run.id}'),
                        onPressed: _busy
                            ? null
                            : () => _run(
                                  () async {
                                    final op = _opId('payroll-release-${run.id}');
                                    await widget.repository.releaseRun(
                                      run.id,
                                      ReleaseDraft(
                                        operationId: op,
                                        cashPayout: _cashPayout,
                                        payoutAck: _ctl('payoutAck').text.trim(),
                                        reason: _ctl('releaseReason').text.trim(),
                                      ),
                                    );
                                    _ops.remove('payroll-release-${run.id}');
                                  },
                                  'Payroll run released and the month is locked.',
                                  'پے رول رن جاری ہو گیا اور مہینہ مقفل ہو گیا۔',
                                  approve: true,
                                ),
                        child: Text(_t(context, 'Release', 'جاری کریں')),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      if (selected != null) ...<Widget>[
        const SizedBox(height: 8),
        Text('${_t(context, 'Payslips', 'پے سلپس')} · ${selected.period}', style: Theme.of(context).textTheme.titleSmall),
        if (widget.canWrite)
          _field('payroll-status-reason', 'statusReason', _t(context, 'Reason for held or disputed', 'روکنے یا تنازع کی وجہ')),
        if (selected.lines.isEmpty) Text(_t(context, 'No payslips in this run.', 'اس رن میں کوئی پے سلپ نہیں۔')),
        for (final slip in selected.lines)
          SizedBox(
            width: double.infinity,
            child: Card(
              key: Key('payroll-payslip-${slip.staffId}'),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('${slip.staffId} · ${_t(context, 'Net', 'خالص')} ${_money(slip.netPaisa)} · ${_statusLabel(context, slip.status)}'),
                    Text('${_t(context, 'Gross', 'کل')} ${_money(slip.grossPaisa)} · ${_t(context, 'Deductions', 'کٹوتی')} ${_money(slip.totalDeductionsPaisa)} · ${slip.paidDays}/${slip.workingDays} ${_t(context, 'days', 'دن')}'),
                    if (slip.confirmed) Text(_t(context, 'Confirmed by employee', 'ملازم نے تصدیق کی')),
                    Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                      OutlinedButton(
                        key: Key('payroll-open-${slip.staffId}'),
                        onPressed: _busy ? null : () => _openPayslip(selected, slip),
                        child: Text(_t(context, 'Open payslip', 'پے سلپ کھولیں')),
                      ),
                      if (widget.canWrite) ...<Widget>[
                        if (!slip.confirmed)
                          OutlinedButton(
                            key: Key('payroll-confirm-${slip.staffId}'),
                            onPressed: _busy
                                ? null
                                : () => _run(
                                      () async {
                                        final op = _opId('payroll-confirm-${slip.staffId}');
                                        await widget.repository.confirmPayslip(
                                          selected.id,
                                          slip.staffId,
                                          PayslipConfirmDraft(operationId: op),
                                        );
                                        _ops.remove('payroll-confirm-${slip.staffId}');
                                      },
                                      'Payslip confirmed by the employee.',
                                      'ملازم نے پے سلپ کی تصدیق کر دی۔',
                                    ),
                            child: Text(_t(context, 'Confirm', 'تصدیق کریں')),
                          ),
                        if (selected.status == 'released') ...<Widget>[
                          OutlinedButton(
                            key: Key('payroll-paid-${slip.staffId}'),
                            onPressed: _busy ? null : () => _setStatus(selected, slip, 'paid'),
                            child: Text(_t(context, 'Mark paid', 'ادا شدہ نشان زد کریں')),
                          ),
                          OutlinedButton(
                            key: Key('payroll-held-${slip.staffId}'),
                            onPressed: _busy ? null : () => _setStatus(selected, slip, 'held'),
                            child: Text(_t(context, 'Hold', 'روکیں')),
                          ),
                          OutlinedButton(
                            key: Key('payroll-disputed-${slip.staffId}'),
                            onPressed: _busy ? null : () => _setStatus(selected, slip, 'disputed'),
                            child: Text(_t(context, 'Dispute', 'تنازع')),
                          ),
                        ],
                      ],
                    ]),
                  ],
                ),
              ),
            ),
          ),
        if (_payslipDoc != null)
          SizedBox(
            width: double.infinity,
            child: Card(
              key: const Key('payroll-payslip-doc'),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(_payslipDoc!.watermark, style: Theme.of(context).textTheme.labelSmall),
                    for (final line in _payslipDoc!.lines)
                      Text('${urdu ? line.labelUr : line.labelEn}: ${_money(line.amountPaisa)}'),
                    if (_payslipDoc!.language == 'ur')
                      Text(_t(context, 'Urdu payslip', 'اردو پے سلپ')),
                  ],
                ),
              ),
            ),
          ),
      ],
    ]);
  }

  Future<void> _setStatus(PayrollRun run, Payslip slip, String status) async {
    await _run(
      () async {
        final key = 'payroll-status-${slip.staffId}';
        final op = _opId(key);
        await widget.repository.setPayslipStatus(
          run.id,
          slip.staffId,
          PayslipStatusDraft(operationId: op, status: status, reason: _ctl('statusReason').text.trim()),
        );
        _ops.remove(key);
      },
      'Payslip status updated.',
      'پے سلپ کی حالت بدل گئی۔',
    );
  }

  PayrollRun? _selectedRun(PayrollOverview overview) {
    if (overview.runs.isEmpty) return null;
    final id = _selectedRunId;
    if (id != null) {
      for (final run in overview.runs) {
        if (run.id == id) return run;
      }
    }
    return overview.runs.last;
  }

  Widget _salarySection(BuildContext context) {
    return _section(_t(context, 'Salary register', 'تنخواہ رجسٹر'), <Widget>[
      if (_overview.profiles.isEmpty) Text(_t(context, 'No salary profiles yet.', 'ابھی کوئی تنخواہ پروفائل نہیں۔')),
      for (final profile in _overview.profiles)
        Text(
          '${profile.staffId} · ${profile.effectiveFrom} · ${_money(profile.basicPaisa)} · ${profile.paidDays}/${profile.workingDays} ${_t(context, 'days', 'دن')}',
          key: Key('payroll-profile-${profile.staffId}-${profile.effectiveFrom}'),
        ),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-sal-staff', 'salStaff', _t(context, 'Staff id', 'عملے کی آئی ڈی'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-sal-effective', 'salEffective', _t(context, 'Effective from (YYYY-MM)', 'نافذ از (YYYY-MM)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-sal-basic', 'salBasic', _t(context, 'Basic (paisa)', 'بنیادی (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-sal-paid', 'salPaid', _t(context, 'Paid days', 'حاضری دن'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-sal-working', 'salWorking', _t(context, 'Working days', 'کاری دن'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-sal-allowance', 'salAllowance', _t(context, 'Allowance (paisa)', 'الاؤنس (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-sal-deduction', 'salDeduction', _t(context, 'Deduction (paisa)', 'کٹوتی (پیسے)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-sal-advance', 'salAdvance', _t(context, 'Advance recovery (paisa)', 'ایڈوانس واپسی (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-sal-arrears', 'salArrears', _t(context, 'Arrears (paisa)', 'بقایا (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-sal-vacation', 'salVacation', _t(context, 'Vacation pay (paisa)', 'چھٹی کی تنخواہ (پیسے)'))),
        ]),
        FilledButton(
          key: const Key('payroll-sal-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('payroll-sal-save');
                      await widget.repository.setSalary(SalaryDraft(
                        operationId: op,
                        staffId: _ctl('salStaff').text.trim(),
                        effectiveFrom: _ctl('salEffective').text.trim(),
                        basicPaisa: _number('salBasic'),
                        allowances: _components('salAllowance', 'Allowance'),
                        deductions: _components('salDeduction', 'Deduction'),
                        advancePaisa: _number('salAdvance'),
                        arrearsPaisa: _number('salArrears'),
                        vacationPayPaisa: _number('salVacation'),
                        paidDays: _number('salPaid', fallback: 30),
                        workingDays: _number('salWorking', fallback: 30),
                      ));
                      _ops.remove('payroll-sal-save');
                    },
                    'Salary profile saved.',
                    'تنخواہ پروفائل محفوظ ہو گیا۔',
                  ),
          child: Text(_t(context, 'Save salary profile', 'تنخواہ پروفائل محفوظ کریں')),
        ),
      ],
    ]);
  }

  Widget _rulesSection(BuildContext context) {
    return _section(_t(context, 'Statutory rules and tax helper', 'قانونی اصول اور ٹیکس معاون'), <Widget>[
      if (_overview.rules.isEmpty) Text(_t(context, 'No statutory rules yet.', 'ابھی کوئی قانونی اصول نہیں۔')),
      for (final rules in _overview.rules)
        Text(
          '${rules.version} · ${rules.effectiveFrom} · EOBI ${_money(rules.eobiEmployeePaisa)} · SESSI ${_money(rules.sessiEmployeePaisa)}',
          key: Key('payroll-rules-${rules.version}'),
        ),
      if (widget.canWrite) ...<Widget>[
        const Divider(),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-rules-version', 'rulesVersion', _t(context, 'Rules version', 'اصول ورژن'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-rules-effective', 'rulesEffective', _t(context, 'Effective from (YYYY-MM)', 'نافذ از (YYYY-MM)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-rules-eobi-emp', 'rulesEobiEmp', _t(context, 'EOBI employee (paisa)', 'ای او بی آئی ملازم (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-rules-eobi-er', 'rulesEobiEr', _t(context, 'EOBI employer (paisa)', 'ای او بی آئی آجر (پیسے)'))),
        ]),
        Row(children: <Widget>[
          Expanded(child: _field('payroll-rules-sessi-emp', 'rulesSessiEmp', _t(context, 'SESSI employee (paisa)', 'سیسّی ملازم (پیسے)'))),
          const SizedBox(width: 8),
          Expanded(child: _field('payroll-rules-sessi-er', 'rulesSessiEr', _t(context, 'SESSI employer (paisa)', 'سیسّی آجر (پیسے)'))),
        ]),
        _field(
          'payroll-rules-slabs',
          'rulesSlabs',
          _t(context, 'Tax slabs: from:to:bps per line (to 0 = no limit)', 'ٹیکس سلیب: ہر سطر میں from:to:bps (to 0 = بے حد)'),
          maxLines: 2,
        ),
        FilledButton(
          key: const Key('payroll-rules-save'),
          onPressed: _busy
              ? null
              : () => _run(
                    () async {
                      final op = _opId('payroll-rules-save');
                      await widget.repository.setRules(RulesDraft(
                        operationId: op,
                        version: _ctl('rulesVersion').text.trim(),
                        effectiveFrom: _ctl('rulesEffective').text.trim(),
                        eobiEmployeePaisa: _number('rulesEobiEmp'),
                        eobiEmployerPaisa: _number('rulesEobiEr'),
                        sessiEmployeePaisa: _number('rulesSessiEmp'),
                        sessiEmployerPaisa: _number('rulesSessiEr'),
                        taxSlabs: _slabs(),
                      ));
                      _ops.remove('payroll-rules-save');
                    },
                    'Statutory rules saved.',
                    'قانونی اصول محفوظ ہو گئے۔',
                  ),
          child: Text(_t(context, 'Save rules version', 'اصول کا ورژن محفوظ کریں')),
        ),
      ],
      const Divider(),
      Row(children: <Widget>[
        Expanded(child: _field('payroll-adv-period', 'advPeriod', _t(context, 'Advisory month (YYYY-MM)', 'مشاورت کا مہینہ (YYYY-MM)'))),
        const SizedBox(width: 8),
        Expanded(child: _field('payroll-adv-taxable', 'advTaxable', _t(context, 'Taxable amount (paisa)', 'قابل ٹیکس رقم (پیسے)'))),
      ]),
      OutlinedButton(
        key: const Key('payroll-adv-run'),
        onPressed: _busy
            ? null
            : () async {
                setState(() {
                  _busy = true;
                  _actionError = null;
                  _notice = null;
                });
                try {
                  final result = await widget.repository.advisory(
                    _ctl('advPeriod').text.trim(),
                    _number('advTaxable'),
                  );
                  if (!mounted) return;
                  setState(() {
                    _busy = false;
                    _advisory = result;
                  });
                } catch (error) {
                  if (!mounted) return;
                  setState(() => _busy = false);
                  _setError(error);
                }
              },
        child: Text(_t(context, 'Explain tax', 'ٹیکس کی وضاحت')),
      ),
      if (_advisory != null)
        Container(
          key: const Key('payroll-advisory'),
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(border: Border.all(color: Theme.of(context).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(8)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(_advisory!.explanation),
              for (final line in _advisory!.taxLines) Text(line.explanation),
            ],
          ),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final urdu = _urdu(context);
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : _permissionDenied
            ? Center(
                child: Text(
                  _t(context, 'You do not have access to payroll records.', 'آپ کو پے رول کے ریکارڈ تک رسائی نہیں۔'),
                  key: const Key('payroll-denied'),
                ),
              )
            : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(_error!, key: const Key('payroll-error')),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          key: const Key('payroll-retry'),
                          onPressed: () => _load(),
                          child: Text(_t(context, 'Try again', 'دوبارہ کوشش کریں')),
                        ),
                      ],
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _runSection(context),
                        _salarySection(context),
                        _rulesSection(context),
                      ],
                    ),
                  );
    return Material(
      type: MaterialType.transparency,
      child: Directionality(
        textDirection: urdu ? TextDirection.rtl : TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _t(context, 'Payroll, salary register and statutory rules', 'پے رول، تنخواہ رجسٹر اور قانونی اصول'),
                      key: const Key('payroll-title'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  OutlinedButton(
                    key: const Key('payroll-sync'),
                    onPressed: _busy || _pendingCount == 0 ? null : _sync,
                    child: Text(_t(context, 'Sync ($_pendingCount)', 'ہم وقت ($_pendingCount)')),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (!widget.canWrite)
                _banner('payroll-read-only', _t(context, 'Read-only: your role can view payroll but not change it.', 'صرف پڑھنے کے لیے: آپ کا کردار پے رول دیکھ سکتا ہے، بدل نہیں سکتا۔')),
              if (_pendingCount > 0)
                _banner('payroll-pending-banner', _t(context, '$_pendingCount payroll change(s) queued offline. Retry uses the same operation id.', '$_pendingCount پے رول کی تبدیلیاں آف لائن قطار میں ہیں۔ دوبارہ کوشش وہی آپریشن آئی ڈی استعمال کرے گی۔')),
              if (_notice != null) _banner('payroll-notice', _notice!),
              if (_actionError != null) _banner('payroll-action-error', _actionError!, error: true),
              if (_conflict) _banner('payroll-conflict', _t(context, 'A rule or conflict stopped that change. Review the record and try again.', 'کسی اصول یا تضاد نے تبدیلی روک دی۔ ریکارڈ دیکھ کر دوبارہ کوشش کریں۔'), error: true),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }
}

