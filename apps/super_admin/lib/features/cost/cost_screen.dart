import 'dart:async';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';

import 'cost_repository.dart';

enum _CostStatus { loading, ready, empty, error, offline, denied }

const _categories = <String>[
  'cloud_compute_database',
  'network',
  'storage_backup',
  'sync',
  'sms',
  'whatsapp',
  'voice',
  'ai_ocr',
  'email',
  'payment_fees',
  'hardware_service',
  'other',
];

const _channels = <String>['sms', 'whatsapp', 'voice', 'ai_ocr', 'email'];

/// Super Admin console: a tenant's monthly cost statement, in-app metering,
/// shared-cost allocation, active-student cost and live budget meter.
/// T3: the screen needs a live server connection and never queues writes.
class CostScreen extends StatefulWidget {
  const CostScreen({
    super.key,
    required this.repository,
    required this.tenantId,
    this.initialMonth,
    this.now,
    this.embedded = false,
  });

  final CostRepository repository;
  final String tenantId;
  final String? initialMonth;
  final DateTime Function()? now;
  final bool embedded;

  @override
  State<CostScreen> createState() => _CostScreenState();
}

class _CostScreenState extends State<CostScreen> {
  _CostStatus _status = _CostStatus.loading;
  String? _errorMessage;
  bool _conflict = false;
  bool _busy = false;
  int _opSeq = 0;

  late final TextEditingController _month;
  List<CostBranchTarget> _branches = const [];
  String _branchId = '';
  CostStatement? _statement;
  List<CostBudgetView> _budgets = const [];

  String _meterCategory = 'sms';
  String _meterClassification = 'estimated';
  String _meterAllocation = 'direct';
  String _poolCategory = 'cloud_compute_database';
  String _poolClassification = 'estimated';
  bool _budgetAuto = false;
  final Set<String> _budgetChannels = <String>{'sms'};

  final _meterProvider = TextEditingController();
  final _meterMetric = TextEditingController();
  final _meterQuantity = TextEditingController();
  final _meterUnit = TextEditingController(text: 'sms');
  final _meterRate = TextEditingController();
  final _meterCurrency = TextEditingController(text: 'PKR');
  final _meterInvoice = TextEditingController();

  final _poolProvider = TextEditingController();
  final _poolDescription = TextEditingController();
  final _poolTotal = TextEditingController();
  final _poolCurrency = TextEditingController(text: 'PKR');
  final _poolBasis = TextEditingController();
  final _poolInvoice = TextEditingController();

  final _budgetSoft = TextEditingController();
  final _budgetHard = TextEditingController();
  final _budgetReason = TextEditingController();
  final _budgetCurrency = TextEditingController(text: 'PKR');

  final _activeCount = TextEditingController();
  final _activeReason = TextEditingController();

  AppLocalizations get _l10n => AppLocalizations.of(context);

  DateTime _now() => (widget.now ?? DateTime.now)().toUtc();

  String _monthValue(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _month = TextEditingController(text: widget.initialMonth ?? _monthValue(_now()));
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final controller in <TextEditingController>[
      _month, _meterProvider, _meterMetric, _meterQuantity, _meterUnit, _meterRate,
      _meterCurrency, _meterInvoice, _poolProvider, _poolDescription, _poolTotal,
      _poolCurrency, _poolBasis, _poolInvoice, _budgetSoft, _budgetHard, _budgetReason,
      _budgetCurrency, _activeCount, _activeReason,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _status = _CostStatus.loading;
      _errorMessage = null;
      _conflict = false;
    });
    try {
      final targets = await widget.repository.fetchTargets();
      CostTenantTarget? tenant;
      for (final target in targets) {
        if (target.id == widget.tenantId) {
          tenant = target;
          break;
        }
      }
      if (!mounted) return;
      setState(() {
        _branches = tenant?.branches ?? const [];
        if (_branchId.isNotEmpty && !_branches.any((b) => b.id == _branchId)) {
          _branchId = '';
        }
      });
      await _loadScope();
    } catch (error) {
      _handleLoadError(error);
    }
  }

  Future<void> _reloadScope({bool showLoading = false}) async {
    if (_busy) return;
    if (showLoading && mounted) {
      setState(() {
        _status = _CostStatus.loading;
        _errorMessage = null;
        _conflict = false;
      });
    }
    try {
      await _loadScope();
    } catch (error) {
      _handleLoadError(error);
    }
  }

  Future<void> _loadScope() async {
    final month = _month.text.trim();
    final statement = await widget.repository.fetchStatement(
      tenantId: widget.tenantId,
      branchId: _branchId,
      month: month,
    );
    final budgets = await widget.repository.fetchBudgets(
      tenantId: widget.tenantId,
      branchId: _branchId,
      month: month,
    );
    if (!mounted) return;
    setState(() {
      _statement = statement;
      _budgets = budgets;
      _status = statement.lines.isEmpty && budgets.isEmpty
          ? _CostStatus.empty
          : _CostStatus.ready;
      _errorMessage = null;
      _conflict = false;
    });
  }

  void _handleLoadError(Object error) {
    if (!mounted) return;
    if (error is CostAccessDeniedException) {
      setState(() {
        _status = _CostStatus.denied;
        _errorMessage = error.message.isEmpty ? null : error.message;
      });
      return;
    }
    if (error is CostOfflineException) {
      setState(() {
        _status = _CostStatus.offline;
        _errorMessage = error.message.isEmpty ? null : error.message;
      });
      return;
    }
    setState(() {
      _status = _CostStatus.error;
      _errorMessage = error is CostRequestException ? error.message : null;
    });
  }

  void _handleActionError(Object error) {
    if (!mounted) return;
    if (error is CostConflictException) {
      setState(() => _conflict = true);
      return;
    }
    if (error is CostAccessDeniedException) {
      setState(() {
        _status = _CostStatus.denied;
        _errorMessage = error.message.isEmpty ? null : error.message;
      });
      return;
    }
    if (error is CostOfflineException) {
      setState(() {
        _status = _CostStatus.offline;
        _errorMessage = error.message.isEmpty ? null : error.message;
      });
      return;
    }
    if (error is CostRequestException) {
      _showSnack(error.message);
      return;
    }
    _showSnack(_l10n.costSaveFailed);
  }

  void _showSnack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _opId(String kind) {
    _opSeq++;
    return 'console-cost-$kind-${_now().millisecondsSinceEpoch}-$_opSeq';
  }

  String _currencyOf(TextEditingController controller) {
    final value = controller.text.trim().toUpperCase();
    return value.length == 3 ? value : 'PKR';
  }

  int? _parseMoney(String raw) {
    final value = double.tryParse(raw.trim().replaceAll(',', ''));
    if (value == null || value.isNaN || value.isInfinite || value < 0 || value > 9e13) {
      return null;
    }
    return (value * 100).round();
  }

  double? _parseQuantity(String raw) {
    final value = double.tryParse(raw.trim());
    if (value == null || value.isNaN || value.isInfinite || value <= 0 || value > 1e12) {
      return null;
    }
    return value;
  }

  Future<void> _runAction(Future<void> Function() action, String successMessage) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _conflict = false;
    });
    try {
      await action();
      if (!mounted) return;
      _showSnack(successMessage);
      await _loadScope();
    } catch (error) {
      _handleActionError(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _recordMeter() async {
    final l10n = _l10n;
    final provider = _meterProvider.text.trim();
    final metric = _meterMetric.text.trim();
    final unit = _meterUnit.text.trim();
    final quantity = _parseQuantity(_meterQuantity.text);
    final rate = _parseMoney(_meterRate.text);
    if (provider.isEmpty || metric.isEmpty || unit.isEmpty) {
      _showSnack(l10n.costMissingField);
      return;
    }
    if (quantity == null) {
      _showSnack(l10n.costInvalidQuantity);
      return;
    }
    if (rate == null) {
      _showSnack(l10n.costInvalidAmount);
      return;
    }
    final input = CostMeterInput(
      operationId: _opId('meter'),
      tenantId: widget.tenantId,
      branchId: _branchId,
      month: _month.text.trim(),
      category: _meterCategory,
      provider: provider,
      metricKey: metric,
      quantity: quantity,
      unit: unit,
      unitRateMinor: rate,
      currency: _currencyOf(_meterCurrency),
      classification: _meterClassification,
      allocationMethod: _meterAllocation,
      invoiceRef: _meterInvoice.text.trim(),
    );
    await _runAction(() => widget.repository.recordMeter(input), l10n.costMeterSaved);
  }

  Future<void> _createPool() async {
    final l10n = _l10n;
    final provider = _poolProvider.text.trim();
    final description = _poolDescription.text.trim();
    final basis = _poolBasis.text.trim();
    final total = _parseMoney(_poolTotal.text);
    if (provider.isEmpty || description.isEmpty || basis.isEmpty) {
      _showSnack(l10n.costMissingField);
      return;
    }
    if (total == null || total <= 0) {
      _showSnack(l10n.costInvalidAmount);
      return;
    }
    final input = CostPoolInput(
      operationId: _opId('pool'),
      tenantId: widget.tenantId,
      branchId: _branchId,
      month: _month.text.trim(),
      category: _poolCategory,
      provider: provider,
      description: description,
      totalMinor: total,
      currency: _currencyOf(_poolCurrency),
      classification: _poolClassification,
      basisMetricKey: basis,
      invoiceRef: _poolInvoice.text.trim(),
    );
    await _runAction(() => widget.repository.createPool(input), l10n.costPoolSaved);
  }

  Future<void> _saveBudget() async {
    final l10n = _l10n;
    final soft = _parseMoney(_budgetSoft.text);
    final hard = _parseMoney(_budgetHard.text);
    final reason = _budgetReason.text.trim();
    if (soft == null || hard == null || hard <= 0 || soft > hard) {
      _showSnack(l10n.costInvalidAmount);
      return;
    }
    if (reason.length < 3) {
      _showSnack(l10n.costMissingField);
      return;
    }
    var expectedVersion = 0;
    for (final budget in _budgets) {
      if (budget.branchId == _branchId) {
        expectedVersion = budget.version;
        break;
      }
    }
    final channels = _budgetChannels.toList()..sort();
    final input = CostBudgetInput(
      operationId: _opId('budget'),
      tenantId: widget.tenantId,
      branchId: _branchId,
      month: _month.text.trim(),
      reason: reason,
      expectedVersion: expectedVersion,
      softWarningMinor: soft,
      hardCapMinor: hard,
      autoThrottle: _budgetAuto,
      throttleChannels: channels,
      currency: _currencyOf(_budgetCurrency),
    );
    await _runAction(() => widget.repository.saveBudget(input), l10n.costBudgetSaved);
  }

  Future<void> _saveActiveStudents() async {
    final l10n = _l10n;
    final count = int.tryParse(_activeCount.text.trim());
    final reason = _activeReason.text.trim();
    if (count == null || count < 0) {
      _showSnack(l10n.costInvalidQuantity);
      return;
    }
    if (reason.length < 3) {
      _showSnack(l10n.costMissingField);
      return;
    }
    final input = CostActiveStudentsInput(
      operationId: _opId('active'),
      tenantId: widget.tenantId,
      branchId: _branchId,
      month: _month.text.trim(),
      reason: reason,
      activeStudents: count,
    );
    await _runAction(() => widget.repository.saveActiveStudents(input), l10n.costActiveSaved);
  }

  // ------------------------------ labels ------------------------------

  String _ltr(String value) => '\u2066$value\u2069';

  String _money(String currency, int minor) {
    final sign = minor < 0 ? '-' : '';
    final abs = minor.abs();
    final whole = abs ~/ 100;
    final cents = (abs % 100).toString().padLeft(2, '0');
    final code = currency.isEmpty ? 'PKR' : currency;
    return '$sign$code $whole.$cents';
  }

  String _quantity(double value) {
    if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    return value.toStringAsFixed(2);
  }

  String _categoryLabel(String value) => switch (value) {
        'cloud_compute_database' => _l10n.costCategoryCloud,
        'network' => _l10n.costCategoryNetwork,
        'storage_backup' => _l10n.costCategoryStorage,
        'sync' => _l10n.costCategorySync,
        'sms' => _l10n.costCategorySms,
        'whatsapp' => _l10n.costCategoryWhatsapp,
        'voice' => _l10n.costCategoryVoice,
        'ai_ocr' => _l10n.costCategoryAiOcr,
        'email' => _l10n.costCategoryEmail,
        'payment_fees' => _l10n.costCategoryPaymentFees,
        'hardware_service' => _l10n.costCategoryHardware,
        'other' => _l10n.costCategoryOther,
        _ => value,
      };

  String _classificationLabel(String value) => switch (value) {
        'actual' => _l10n.costActual,
        'estimated' => _l10n.costEstimated,
        _ => value,
      };

  String _allocationLabel(String value) => switch (value) {
        'direct' => _l10n.costAllocationDirect,
        'usage_share' => _l10n.costAllocationUsageShare,
        'unallocated' => _l10n.costAllocationUnallocated,
        _ => value,
      };

  String _sourceLabel(String value) => switch (value) {
        'meter_event' => _l10n.costSourceMeter,
        'shared_allocation' => _l10n.costSourceShared,
        'unallocated' => _l10n.costSourceUnallocated,
        _ => value,
      };

  String _reconLabel(String value) => switch (value) {
        'pending' => _l10n.costReconPending,
        'reconciled' => _l10n.costReconReconciled,
        'variance' => _l10n.costReconVariance,
        _ => value,
      };

  String _levelLabel(String value) => switch (value) {
        'ok' => _l10n.costBudgetOkLevel,
        'soft' => _l10n.costBudgetSoftLevel,
        'hard' => _l10n.costBudgetHardLevel,
        _ => value,
      };

  String _alertLabel(String value) => switch (value) {
        'soft' => _l10n.costAlertSoft,
        'hard' => _l10n.costAlertHard,
        _ => value,
      };

  String _channelLabel(String value) => switch (value) {
        'sms' => _l10n.costChannelSms,
        'whatsapp' => _l10n.costChannelWhatsapp,
        'voice' => _l10n.costChannelVoice,
        'ai_ocr' => _l10n.costChannelAi,
        'email' => _l10n.costChannelEmail,
        _ => value,
      };

  String _branchLabel(String branchId) {
    if (branchId.isEmpty) return _l10n.costAllBranches;
    for (final branch in _branches) {
      if (branch.id == branchId) {
        return '${branch.code} · ${branch.name}';
      }
    }
    return _ltr(branchId);
  }

  String _lineExplanation(CostStatementLine line) {
    final classification = _classificationLabel(line.classification);
    switch (line.source) {
      case 'shared_allocation':
        return _l10n.costLineExplanationShared(
          line.provider,
          _categoryLabel(line.category),
          line.basisMetricKey.isEmpty ? line.metricKey : line.basisMetricKey,
          classification,
        );
      case 'unallocated':
        return _l10n.costLineExplanationUnallocated(
          line.provider,
          _categoryLabel(line.category),
          line.basisMetricKey.isEmpty ? line.metricKey : line.basisMetricKey,
          classification,
        );
      default:
        return _l10n.costLineExplanationMeter(
          line.provider,
          _quantity(line.quantity),
          line.unit.isEmpty ? _l10n.costUnit : line.unit,
          _ltr(_money(line.currency, line.unitRateMinor)),
          classification,
          _allocationLabel(line.allocationMethod),
        );
    }
  }

  // ------------------------------ build ------------------------------

  @override
  Widget build(BuildContext context) {
    final l10n = _l10n;
    final body = _buildBody(l10n);
    if (widget.embedded) return body;
    return Scaffold(appBar: AppBar(title: Text(l10n.costTitle)), body: body);
  }

  Widget _buildBody(AppLocalizations l10n) {
    switch (_status) {
      case _CostStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case _CostStatus.denied:
        return _stateView(
          icon: Icons.lock_outline,
          title: l10n.costDenied,
          message: _errorMessage,
          buttonLabel: l10n.costRecheck,
          onPressed: _load,
        );
      case _CostStatus.offline:
        return _stateView(
          icon: Icons.cloud_off_outlined,
          title: l10n.costOffline,
          message: _errorMessage,
          buttonLabel: l10n.costRetry,
          onPressed: _load,
        );
      case _CostStatus.error:
        return _stateView(
          icon: Icons.error_outline,
          title: l10n.costLoadFailed,
          message: _errorMessage,
          buttonLabel: l10n.costRetry,
          onPressed: _load,
        );
      case _CostStatus.ready:
      case _CostStatus.empty:
        return RefreshIndicator(
          onRefresh: () => _reloadScope(showLoading: true),
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(CampusCoreSpacing.x4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _scopeBar(l10n),
                if (_conflict) ...<Widget>[
                  const SizedBox(height: 8),
                  _banner(l10n.costConflict, key: const Key('cost-conflict')),
                ],
                const SizedBox(height: 12),
                _statementSection(l10n),
                const SizedBox(height: 12),
                _meterForm(l10n),
                const SizedBox(height: 12),
                _poolForm(l10n),
                const SizedBox(height: 12),
                _activeForm(l10n),
                const SizedBox(height: 12),
                _budgetForm(l10n),
                const SizedBox(height: 12),
                _budgetMeter(l10n),
              ],
            ),
          ),
        );
    }
  }

  Widget _stateView({
    required IconData icon,
    required String title,
    required String? message,
    required String buttonLabel,
    required VoidCallback onPressed,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 40),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
            if (message != null && message.isNotEmpty && message != title) ...<Widget>[
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center),
            ],
            const SizedBox(height: 16),
            FilledButton(
              key: const Key('cost-retry'),
              onPressed: onPressed,
              child: Text(buttonLabel),
            ),
          ],
        ),
      ),
    );
  }

  Widget _banner(String message, {Key? key}) {
    return Card(
      key: key,
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(message, style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer)),
      ),
    );
  }

  InputDecoration _decoration(String label) => InputDecoration(labelText: label);

  Widget _field(String keyName, TextEditingController controller, String label,
      {TextInputType? keyboard}) {
    return TextField(
      key: Key(keyName),
      controller: controller,
      keyboardType: keyboard,
      decoration: _decoration(label),
    );
  }

  Widget _scopeBar(AppLocalizations l10n) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: _field('cost-month', _month, l10n.costMonth),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('cost-load'),
                  onPressed: _busy ? null : () => unawaited(_reloadScope(showLoading: true)),
                  child: Text(l10n.costApply),
                ),
              ],
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const Key('cost-branch'),
              initialValue: _branchId,
              decoration: InputDecoration(labelText: l10n.costBranch),
              items: <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: '', child: Text(l10n.costAllBranches)),
                for (final branch in _branches)
                  DropdownMenuItem<String>(
                    value: branch.id,
                    child: Text('${branch.code} · ${branch.name}'),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (value) {
                      setState(() {
                        _branchId = value ?? '';
                        _conflict = false;
                      });
                      unawaited(_reloadScope(showLoading: true));
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _statementSection(AppLocalizations l10n) {
    final statement = _statement;
    if (statement == null) return const SizedBox.shrink();
    final perStudent = statement.costPerActiveStudentMinor;
    return Column(
      key: const Key('cost-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(l10n.costStatement, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${l10n.costTotal}: ${_ltr(_money(statement.currency, statement.totalMinor))}',
                  key: const Key('cost-total'),
                ),
                Text(
                  '${l10n.costActual}: ${_ltr(_money(statement.currency, statement.actualMinor))}',
                ),
                Text(
                  '${l10n.costEstimated}: ${_ltr(_money(statement.currency, statement.estimatedMinor))}',
                  key: const Key('cost-estimated'),
                ),
                if (statement.estimatedMinor > 0) Text(l10n.costEstimateNote),
                Text(
                  '${l10n.costUnallocated}: ${_ltr(_money(statement.currency, statement.unallocatedMinor))}',
                  key: const Key('cost-unallocated'),
                ),
                Text('${l10n.costActiveStudents}: ${_ltr('${statement.activeStudents}')}'),
                Text(
                  perStudent == null
                      ? l10n.costNoStudentCount
                      : '${l10n.costCostPerStudent}: ${_ltr(_money(statement.currency, perStudent))}',
                  key: const Key('cost-cost-per-student'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (statement.lines.isEmpty)
          Text(l10n.costEmpty, key: const Key('cost-empty'))
        else
          for (final line in statement.lines) _lineCard(l10n, line),
      ],
    );
  }

  Widget _lineCard(AppLocalizations l10n, CostStatementLine line) {
    final invoice = line.invoiceRef.isEmpty
        ? l10n.costInvoiceNone
        : '${l10n.costInvoiceRef}: ${_ltr(line.invoiceRef)}';
    return Card(
      key: Key('cost-line-${line.id}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text(
                    '${_sourceLabel(line.source)} · ${_categoryLabel(line.category)} · ${line.provider}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                const SizedBox(width: 8),
                Text(_ltr(_money(line.currency, line.amountMinor))),
              ],
            ),
            if (line.source != 'meter_event' && line.description.isNotEmpty)
              Text(line.description),
            const SizedBox(height: 4),
            Text(_lineExplanation(line)),
            const SizedBox(height: 4),
            Text(
              '${_classificationLabel(line.classification)} · ${_allocationLabel(line.allocationMethod)} · ${_reconLabel(line.reconciliationStatus)}',
            ),
            Text(invoice),
            if (line.quantity > 0 && line.unit.isNotEmpty)
              Text('${l10n.costQuantity}: ${_ltr(_quantity(line.quantity))} ${line.unit}'),
          ],
        ),
      ),
    );
  }

  Widget _meterForm(AppLocalizations l10n) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(l10n.costMeterForm, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const Key('cost-meter-category'),
              initialValue: _meterCategory,
              decoration: InputDecoration(labelText: l10n.costCategory),
              items: <DropdownMenuItem<String>>[
                for (final category in _categories)
                  DropdownMenuItem<String>(value: category, child: Text(_categoryLabel(category))),
              ],
              onChanged: _busy ? null : (value) => setState(() => _meterCategory = value ?? 'sms'),
            ),
            _field('cost-meter-provider', _meterProvider, l10n.costProvider),
            _field('cost-meter-metric', _meterMetric, l10n.costMetricKey),
            _field('cost-meter-quantity', _meterQuantity, l10n.costQuantity,
                keyboard: const TextInputType.numberWithOptions(decimal: true)),
            _field('cost-meter-unit', _meterUnit, l10n.costUnit),
            _field('cost-meter-rate', _meterRate, l10n.costUnitRate,
                keyboard: const TextInputType.numberWithOptions(decimal: true)),
            _field('cost-meter-currency', _meterCurrency, l10n.costCurrency),
            _field('cost-meter-invoice', _meterInvoice, l10n.costInvoiceRef),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const Key('cost-meter-classification'),
              initialValue: _meterClassification,
              decoration: InputDecoration(labelText: l10n.costClassification),
              items: <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: 'actual', child: Text(l10n.costActual)),
                DropdownMenuItem<String>(value: 'estimated', child: Text(l10n.costEstimated)),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _meterClassification = value ?? 'estimated'),
            ),
            DropdownButtonFormField<String>(
              key: const Key('cost-meter-allocation'),
              initialValue: _meterAllocation,
              decoration: InputDecoration(labelText: l10n.costAllocationMethod),
              items: <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: 'direct', child: Text(l10n.costAllocationDirect)),
                DropdownMenuItem<String>(
                  value: 'usage_share',
                  child: Text(l10n.costAllocationUsageShare),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _meterAllocation = value ?? 'direct'),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('cost-meter-submit'),
              onPressed: _busy ? null : () => unawaited(_recordMeter()),
              child: Text(l10n.costRecordMeter),
            ),
          ],
        ),
      ),
    );
  }

  Widget _poolForm(AppLocalizations l10n) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(l10n.costPoolForm, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const Key('cost-pool-category'),
              initialValue: _poolCategory,
              decoration: InputDecoration(labelText: l10n.costCategory),
              items: <DropdownMenuItem<String>>[
                for (final category in _categories)
                  DropdownMenuItem<String>(value: category, child: Text(_categoryLabel(category))),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _poolCategory = value ?? 'cloud_compute_database'),
            ),
            _field('cost-pool-provider', _poolProvider, l10n.costProvider),
            _field('cost-pool-description', _poolDescription, l10n.costPoolDescription),
            _field('cost-pool-total', _poolTotal, l10n.costPoolTotal,
                keyboard: const TextInputType.numberWithOptions(decimal: true)),
            _field('cost-pool-currency', _poolCurrency, l10n.costCurrency),
            _field('cost-pool-basis', _poolBasis, l10n.costBasisMetric),
            _field('cost-pool-invoice', _poolInvoice, l10n.costInvoiceRef),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: const Key('cost-pool-classification'),
              initialValue: _poolClassification,
              decoration: InputDecoration(labelText: l10n.costClassification),
              items: <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: 'actual', child: Text(l10n.costActual)),
                DropdownMenuItem<String>(value: 'estimated', child: Text(l10n.costEstimated)),
              ],
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _poolClassification = value ?? 'estimated'),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('cost-pool-submit'),
              onPressed: _busy ? null : () => unawaited(_createPool()),
              child: Text(l10n.costRecordPool),
            ),
          ],
        ),
      ),
    );
  }

  Widget _activeForm(AppLocalizations l10n) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(l10n.costActiveForm, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            _field('cost-active-count', _activeCount, l10n.costActiveStudents,
                keyboard: TextInputType.number),
            _field('cost-active-reason', _activeReason, l10n.costReason),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('cost-active-submit'),
              onPressed: _busy ? null : () => unawaited(_saveActiveStudents()),
              child: Text(l10n.costActiveSave),
            ),
          ],
        ),
      ),
    );
  }

  Widget _budgetForm(AppLocalizations l10n) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(l10n.costBudgetForm, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            _field('cost-budget-soft', _budgetSoft, l10n.costBudgetSoft,
                keyboard: const TextInputType.numberWithOptions(decimal: true)),
            _field('cost-budget-hard', _budgetHard, l10n.costBudgetHard,
                keyboard: const TextInputType.numberWithOptions(decimal: true)),
            _field('cost-budget-currency', _budgetCurrency, l10n.costCurrency),
            _field('cost-budget-reason', _budgetReason, l10n.costReason),
            SwitchListTile(
              key: const Key('cost-budget-auto'),
              contentPadding: EdgeInsets.zero,
              title: Text(l10n.costBudgetAuto),
              value: _budgetAuto,
              onChanged: _busy ? null : (value) => setState(() => _budgetAuto = value),
            ),
            Text(l10n.costBudgetChannels),
            for (final channel in _channels)
              CheckboxListTile(
                key: Key('cost-channel-$channel'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(_channelLabel(channel)),
                value: _budgetChannels.contains(channel),
                onChanged: _busy
                    ? null
                    : (checked) {
                        setState(() {
                          if (checked == true) {
                            _budgetChannels.add(channel);
                          } else {
                            _budgetChannels.remove(channel);
                          }
                        });
                      },
              ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('cost-budget-submit'),
              onPressed: _busy ? null : () => unawaited(_saveBudget()),
              child: Text(l10n.costBudgetSave),
            ),
          ],
        ),
      ),
    );
  }

  Widget _budgetMeter(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(l10n.costLiveMeter, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (_budgets.isEmpty)
          Text(l10n.costNoBudgets, key: const Key('cost-no-budgets'))
        else
          for (final budget in _budgets)
            Card(
              key: Key('cost-budget-${budget.id}'),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '${l10n.costBranch}: ${_branchLabel(budget.branchId)}',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    Text(
                      l10n.costBudgetSpent(
                        _ltr(_money(budget.currency, budget.spentMinor)),
                        _ltr(_money(budget.currency, budget.hardCapMinor)),
                      ),
                    ),
                    Text(
                      '${l10n.costBudgetSoft}: ${_ltr(_money(budget.currency, budget.softWarningMinor))}',
                    ),
                    Text(_levelLabel(budget.level), key: Key('cost-budget-level-${budget.id}')),
                    if (budget.autoThrottle)
                      Text(
                        budget.throttleActive
                            ? l10n.costThrottled(
                                budget.throttledChannels.map(_channelLabel).join(', '),
                              )
                            : l10n.costNoThrottle,
                      ),
                    if (budget.alerts.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(l10n.costAlerts, style: Theme.of(context).textTheme.titleSmall),
                      for (final alert in budget.alerts)
                        Text(
                          '${_alertLabel(alert.level)} · ${l10n.costBudgetSpent(_ltr(_money(budget.currency, alert.spentMinor)), _ltr(_money(budget.currency, budget.hardCapMinor)))}',
                        ),
                    ],
                  ],
                ),
              ),
            ),
      ],
    );
  }
}
