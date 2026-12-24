import 'dart:math';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../fees_models.dart';
import '../fees_repository.dart';
import '../print/fee_counter_printing.dart';
import '../print/receipt_number.dart';
import '../print/receipt_print_dialog.dart';
import 'quick_collect.dart';
import 'void_models.dart';
import 'void_repository.dart';
import 'void_screens.dart';

/// Quick collect counter (C-34).
///
/// One screen for a queue: search or scan, pick a suggested amount chip, choose
/// the method (or split cash and wallet), take cash tendered and collect and
/// print. Keyboard: F focuses search, Tab walks the chips and fields, Enter
/// collects. It stays offline through the same local outbox repository.
class QuickCounterScreen extends StatefulWidget {
  const QuickCounterScreen({
    super.key,
    required this.repository,
    this.printing,
    this.voidRepository,
    this.voidPolicy,
    this.approver = const VoidApproverIdentity(userId: ''),
    this.now,
    this.initialQuery = '',
  });

  final FeeCounterRepository repository;
  final FeeCounterPrinting? printing;
  final FeeVoidRepository? voidRepository;

  /// Optional test override. Null reads the server policy from the trail.
  final VoidPolicy? voidPolicy;
  final VoidApproverIdentity approver;
  final DateTime? now;
  final String initialQuery;

  @override
  State<QuickCounterScreen> createState() => _QuickCounterScreenState();
}

class _QuickCounterScreenState extends State<QuickCounterScreen> {
  final TextEditingController _search = TextEditingController();
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _tendered = TextEditingController();
  final TextEditingController _splitCash = TextEditingController();
  final FocusNode _pageFocus = FocusNode(debugLabel: 'quick-page');
  final FocusNode _searchFocus = FocusNode(debugLabel: 'quick-search');
  final FocusNode _amountFocus = FocusNode(debugLabel: 'quick-amount');
  final FocusNode _tenderedFocus = FocusNode(debugLabel: 'quick-tendered');
  final FocusNode _splitFocus = FocusNode(debugLabel: 'quick-split');

  late Future<List<StudentFees>> _future = _load(widget.initialQuery)..ignore();
  FeeVoidRepository? get _voids => widget.voidRepository;

  StudentFees? _selected;
  PaymentMethod _method = PaymentMethod.cash;
  PaymentMethod _walletMethod = PaymentMethod.jazzCash;
  bool _split = false;
  bool _busy = false;
  Receipt? _receipt;
  StudentFees? _receiptStudent;
  String? _error;
  String? _voidStatus;
  String _key = _newKey();
  List<_RecentReceipt> _recent = const <_RecentReceipt>[];

  Future<List<StudentFees>> _load(String query) async => widget.repository.search(query);

  @override
  void initState() {
    super.initState();
    _search.text = widget.initialQuery;
  }

  @override
  void dispose() {
    _search.dispose();
    _amount.dispose();
    _tendered.dispose();
    _splitCash.dispose();
    _pageFocus.dispose();
    _searchFocus.dispose();
    _amountFocus.dispose();
    _tenderedFocus.dispose();
    _splitFocus.dispose();
    super.dispose();
  }

  bool get _typing =>
      _searchFocus.hasFocus ||
      _amountFocus.hasFocus ||
      _tenderedFocus.hasFocus ||
      _splitFocus.hasFocus;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.keyF && !_typing) {
      _searchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter &&
        !_typing &&
        !_busy &&
        _selected != null &&
        _receipt == null) {
      _collect();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _searchNow({bool pickSingle = false}) async {
    final future = _load(_search.text);
    setState(() {
      _selected = null;
      _receipt = null;
      _error = null;
      _voidStatus = null;
      _future = future;
    });
    if (!pickSingle) return;
    try {
      final results = await future;
      if (!mounted) return;
      if (results.length == 1) {
        _select(results.single);
        _pageFocus.requestFocus();
      }
    } catch (_) {
      // The FutureBuilder shows the error state.
    }
  }

  void _select(StudentFees student) {
    setState(() {
      _selected = student;
      _receipt = null;
      _receiptStudent = null;
      _error = null;
      _voidStatus = null;
      _method = PaymentMethod.cash;
      _walletMethod = PaymentMethod.jazzCash;
      _split = false;
      _amount.text = plainQuickMinor(student.outstandingMinor);
      _tendered.clear();
      _splitCash.clear();
      _key = _newKey();
    });
  }

  void _applyChip(AmountChip chip) {
    setState(() {
      _amount.text = plainQuickMinor(chip.amountMinor);
      _error = null;
    });
  }

  int? _previewAmount() => parseQuickMinor(_amount.text);

  int _previewCashDue() {
    final amount = _previewAmount() ?? 0;
    if (_split) return parseQuickMinor(_splitCash.text) ?? 0;
    return _method == PaymentMethod.cash ? amount : 0;
  }

  Future<void> _collect() async {
    final student = _selected;
    if (student == null || _busy) return;
    final amount = _previewAmount();
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter an amount above zero, for example 5000.');
      return;
    }
    final List<PaymentTender> tenders;
    if (_split) {
      final cash = parseQuickMinor(_splitCash.text);
      if (cash == null || cash <= 0 || cash >= amount) {
        setState(() => _error = 'The cash part must be above zero and less than the total.');
        return;
      }
      tenders = QuickSplit(
        cashMinor: cash,
        walletMinor: amount - cash,
        walletMethod: _walletMethod,
      ).tenders;
    } else {
      tenders = <PaymentTender>[PaymentTender(method: _method, amountMinor: amount)];
    }
    final cashDue = tenders
        .where((tender) => tender.method == PaymentMethod.cash)
        .fold<int>(0, (sum, tender) => sum + tender.amountMinor);
    var change = 0;
    if (cashDue > 0) {
      final raw = _tendered.text.trim();
      final tendered = raw.isEmpty ? cashDue : parseQuickMinor(raw);
      if (tendered == null) {
        setState(() => _error = 'Enter the cash tendered, for example 5000 or 5000.50.');
        return;
      }
      final result = quickChangeMinor(cashDueMinor: cashDue, tenderedMinor: tendered);
      if (result == null) {
        setState(() => _error = 'Cash tendered is less than the cash due.');
        return;
      }
      change = result;
    }
    setState(() {
      _busy = true;
      _error = null;
      _voidStatus = null;
    });
    try {
      final receipt = await widget.repository.collect(CollectRequest(
        studentId: student.id,
        amountMinor: amount,
        method: tenders.first.method,
        idempotencyKey: _key,
        vouchers: student.oldestFirst,
        tenders: tenders,
      ));
      if (!mounted) return;
      setState(() {
        _receipt = receipt;
        _receiptStudent = student;
        _recent = <_RecentReceipt>[
          _RecentReceipt(receipt: receipt, student: student, changeMinor: change),
          ..._recent,
        ].take(5).toList();
        _key = _newKey();
        _busy = false;
        _tendered.clear();
      });
      if (widget.printing != null) {
        await _openPrint(receipt, student);
      }
    } on FeeCollectException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _message(error.code);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The receipt was not saved. Try again.';
      });
    }
  }

  Future<void> _openPrint(Receipt receipt, StudentFees student) async {
    final printing = widget.printing;
    if (printing == null || _busy) return;
    final int number;
    try {
      number = await printing.numbers.issue(receiptReference: receipt.reference);
    } on ReceiptNumberUnavailable {
      if (!mounted) return;
      setState(() => _error =
          'This device has no receipt number block. Ask the server for one before printing.');
      return;
    } on ReceiptNumberExhausted {
      if (!mounted) return;
      setState(() => _error =
          'The receipt number block is used up. Ask the server for a new block.');
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'The receipt number was not issued. Try again.');
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => ReceiptPrintDialog(
        document: printing.documentFor(receipt: receipt, student: student, number: number),
        service: printing.service,
        queue: printing.queue,
      ),
    );
  }

  Future<void> _requestVoid(Receipt receipt) async {
    final repository = _voids;
    if (repository == null) return;
    final reason = await showVoidReasonDialog(
      context,
      title: 'Request a void for ${receipt.reference}',
      body: 'Nothing is deleted. A second person decides. An approved void posts a mirrored entry.',
      confirm: 'Send request',
    );
    if (reason == null || !mounted) return;
    try {
      await repository.requestVoid(
        receipt: receipt,
        reason: reason,
      );
      if (!mounted) return;
      setState(() => _voidStatus = 'Void request saved. It waits for a decision.');
    } on FeeCollectException catch (error) {
      if (!mounted) return;
      setState(() => _error = _message(error.code));
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'The void request was not saved. Try again.');
    }
  }

  void _openVoidRequests() {
    final repository = _voids;
    if (repository == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => VoidRequestsScreen(
        repository: repository,
        policy: widget.voidPolicy,
        approver: widget.approver,
        now: widget.now,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _pageFocus,
      autofocus: true,
      onKeyEvent: _handleKey,
      child: FocusTraversalGroup(
        child: FutureBuilder<List<StudentFees>>(
          future: _future,
          builder: (context, snapshot) {
            final theme = Theme.of(context);
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator(key: Key('quick-loading')));
            }
            if (snapshot.hasError) {
              final denied = snapshot.error is FeeCounterDeniedException;
              return CampusCoreEmptyState(
                key: Key(denied ? 'quick-denied' : 'quick-error-state'),
                title: denied ? 'No permission to collect fees' : 'The fee list did not load',
                description: denied
                    ? 'Ask the accountant to grant the fee cashier role.'
                    : 'This device could not read its local fee data. Try again.',
                icon: denied ? Icons.lock_outline : Icons.error_outline,
                action: denied
                    ? null
                    : FilledButton(
                        key: const Key('quick-retry'),
                        onPressed: () => _searchNow(),
                        child: const Text('Try again'),
                      ),
              );
            }
            final results = snapshot.data ?? const <StudentFees>[];
            return ListView(
              padding: const EdgeInsets.all(CampusCoreSpacing.x6),
              children: [
                CampusCorePageHeader(
                  title: 'Quick collect',
                  subtitle: 'Pick the student, tap the amount, collect and print. '
                      'Keyboard: F search · Tab chips · Enter collect.',
                  actions: [
                    if (_voids != null)
                      OutlinedButton.icon(
                        key: const Key('quick-voids-open'),
                        onPressed: _openVoidRequests,
                        icon: const Icon(Icons.undo_outlined, size: 18),
                        label: const Text('Void requests'),
                      ),
                  ],
                ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final field = TextField(
                      key: const Key('quick-search'),
                      controller: _search,
                      focusNode: _searchFocus,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _searchNow(pickSingle: true),
                      decoration: const InputDecoration(
                        labelText: 'Student name, admission number or scan',
                        prefixIcon: Icon(Icons.search),
                      ),
                    );
                    final button = FilledButton(
                      key: const Key('quick-search-go'),
                      onPressed: () => _searchNow(pickSingle: true),
                      child: const Text('Search'),
                    );
                    if (constraints.maxWidth < 480) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          field,
                          const SizedBox(height: CampusCoreSpacing.x2),
                          button,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: field),
                        const SizedBox(width: CampusCoreSpacing.x3),
                        button,
                      ],
                    );
                  },
                ),
                const SizedBox(height: CampusCoreSpacing.x3),
                if (results.isEmpty)
                  CampusCoreEmptyState(
                    key: const Key('quick-empty'),
                    title: 'No student found',
                    description: _search.text.trim().isEmpty
                        ? 'Search by name or admission number to start.'
                        : 'Check the spelling, or search by admission number.',
                    icon: Icons.person_search_outlined,
                  )
                else
                  Wrap(
                    spacing: CampusCoreSpacing.x2,
                    runSpacing: CampusCoreSpacing.x2,
                    children: [
                      for (final student in results)
                        ChoiceChip(
                          key: Key('quick-student-${student.id}'),
                          label: Text(student.name),
                          selected: _selected?.id == student.id,
                          onSelected: _busy ? null : (_) => _select(student),
                        ),
                    ],
                  ),
                if (_selected != null) ...[
                  const SizedBox(height: CampusCoreSpacing.x4),
                  _panel(context, theme, _selected!),
                ],
                if (_recent.isNotEmpty) ...[
                  const SizedBox(height: CampusCoreSpacing.x4),
                  _recentCard(context, theme),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _panel(BuildContext context, ThemeData theme, StudentFees student) {
    final chips = suggestedAmountChips(student);
    final amount = _previewAmount();
    final cashDue = _previewCashDue();
    final rawTendered = _tendered.text.trim();
    final tendered = rawTendered.isEmpty ? cashDue : parseQuickMinor(rawTendered);
    final change = tendered == null
        ? null
        : quickChangeMinor(cashDueMinor: cashDue, tenderedMinor: tendered);
    final splitCash = parseQuickMinor(_splitCash.text);
    final walletPart = amount == null || splitCash == null ? null : amount - splitCash;
    final semantic = CampusCoreSemantic.of(context);
    return Card(
      key: const Key('quick-panel'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(student.name, style: theme.textTheme.titleLarge),
            const SizedBox(height: CampusCoreSpacing.x1),
            Text(
              '${student.className.isEmpty ? '' : '${student.className} · '}'
              'Total due ${formatMinor(student.outstandingMinor)}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x2,
              children: [
                for (final chip in chips)
                  ActionChip(
                    key: Key('quick-chip-${chip.kind}'),
                    label: Text('${formatMinor(chip.amountMinor)} · ${chip.label}'),
                    onPressed: _busy ? null : () => _applyChip(chip),
                  ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            LayoutBuilder(
              builder: (context, constraints) {
                final amountField = TextField(
                  key: const Key('quick-amount'),
                  controller: _amount,
                  focusNode: _amountFocus,
                  enabled: !_busy,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _collect(),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: const InputDecoration(
                    labelText: 'Amount received',
                    prefixText: 'PKR ',
                  ),
                );
                final methodWrap = Wrap(
                  spacing: CampusCoreSpacing.x2,
                  runSpacing: CampusCoreSpacing.x2,
                  children: [
                    for (final value in PaymentMethod.values)
                      ChoiceChip(
                        key: Key('quick-method-${value.name}'),
                        label: Text(value.label),
                        selected: !_split && _method == value,
                        onSelected: _busy || _split ? null : (_) => setState(() => _method = value),
                      ),
                  ],
                );
                if (constraints.maxWidth < 620) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      amountField,
                      const SizedBox(height: CampusCoreSpacing.x2),
                      methodWrap,
                    ],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 260, child: amountField),
                    const SizedBox(width: CampusCoreSpacing.x3),
                    Expanded(child: methodWrap),
                  ],
                );
              },
            ),
            SwitchListTile(
              key: const Key('quick-split-toggle'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Split payment'),
              subtitle: const Text('Take part in cash and the rest by wallet.'),
              value: _split,
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                        _split = value;
                        if (value && _splitCash.text.trim().isEmpty) {
                          final total = _previewAmount() ?? 0;
                          final half = (total ~/ 2) ~/ 100 * 100;
                          _splitCash.text = half > 0 ? plainQuickMinor(half) : '';
                        }
                        _error = null;
                      }),
            ),
            if (_split) ...[
              LayoutBuilder(
                builder: (context, constraints) {
                  final cash = TextField(
                    key: const Key('quick-split-cash'),
                    controller: _splitCash,
                    focusNode: _splitFocus,
                    enabled: !_busy,
                    onChanged: (_) => setState(() {}),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                    decoration: const InputDecoration(
                      labelText: 'Cash part',
                      prefixText: 'PKR ',
                    ),
                  );
                  final wallet = Wrap(
                    spacing: CampusCoreSpacing.x2,
                    runSpacing: CampusCoreSpacing.x2,
                    children: [
                      for (final value in const [
                        PaymentMethod.jazzCash,
                        PaymentMethod.easyPaisa,
                        PaymentMethod.bankTransfer,
                      ])
                        ChoiceChip(
                          key: Key('quick-wallet-${value.name}'),
                          label: Text(value.label),
                          selected: _walletMethod == value,
                          onSelected: _busy
                              ? null
                              : (_) => setState(() => _walletMethod = value),
                        ),
                    ],
                  );
                  if (constraints.maxWidth < 620) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        cash,
                        const SizedBox(height: CampusCoreSpacing.x2),
                        wallet,
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 260, child: cash),
                      const SizedBox(width: CampusCoreSpacing.x3),
                      Expanded(child: wallet),
                    ],
                  );
                },
              ),
              if (walletPart != null)
                Padding(
                  padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                  child: Text(
                    walletPart > 0
                        ? 'Wallet part: ${formatMinor(walletPart)} (${_walletMethod.label})'
                        : 'The cash part must be less than the total.',
                    key: const Key('quick-split-wallet'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: CampusCoreSpacing.x2),
            ],
            const SizedBox(height: CampusCoreSpacing.x2),
            TextField(
              key: const Key('quick-tendered'),
              controller: _tendered,
              focusNode: _tenderedFocus,
              enabled: !_busy && cashDue > 0,
              onChanged: (_) => setState(() {}),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: const InputDecoration(
                labelText: 'Cash tendered (blank for exact)',
                prefixText: 'PKR ',
              ),
            ),
            if (cashDue > 0 && rawTendered.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x1),
                child: Text(
                  change == null
                      ? 'Cash tendered is less than the cash due.'
                      : 'Change: ${formatMinor(change)}',
                  key: const Key('quick-change'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: change == null ? semantic.dangerFg : semantic.successFg,
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  _error!,
                  key: const Key('quick-error'),
                  style: theme.textTheme.bodySmall?.copyWith(color: semantic.dangerFg),
                ),
              ),
            const SizedBox(height: CampusCoreSpacing.x3),
            FilledButton.icon(
              key: const Key('quick-collect'),
              onPressed: _busy ? null : _collect,
              icon: const Icon(Icons.receipt_long_outlined, size: 18),
              label: Text(
                _busy
                    ? 'Saving…'
                    : widget.printing == null
                        ? 'Collect'
                        : 'Collect and print',
              ),
            ),
            if (_voidStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  _voidStatus!,
                  key: const Key('quick-void-status'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (_receipt != null) ...[
              const SizedBox(height: CampusCoreSpacing.x4),
              _receiptCard(context, theme, _receipt!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _recentCard(BuildContext context, ThemeData theme) {
    final counts = <PaymentMethod, int>{};
    for (final item in _recent) {
      final tenders = item.receipt.tenders.isEmpty
          ? <PaymentTender>[PaymentTender(method: item.receipt.method, amountMinor: item.receipt.amountMinor)]
          : item.receipt.tenders;
      for (final tender in tenders) {
        counts[tender.method] = (counts[tender.method] ?? 0) + 1;
      }
    }
    return Card(
      key: const Key('quick-recent-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Recent receipts', style: theme.textTheme.titleMedium),
            const SizedBox(height: CampusCoreSpacing.x2),
            Wrap(
              key: const Key('quick-tally'),
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x1,
              children: [
                for (final entry in counts.entries)
                  Chip(
                    key: Key('quick-tally-${entry.key.name}'),
                    label: Text('${entry.key.label}: ${entry.value}'),
                  ),
              ],
            ),
            for (final item in _recent)
              ListTile(
                key: Key('quick-recent-${item.receipt.reference}'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.receipt_long_outlined),
                title: Text(item.receipt.reference),
                subtitle: Text(
                  '${formatMinor(item.receipt.amountMinor, currency: item.receipt.currency)} · '
                  '${item.receipt.method.label}',
                ),
                trailing: widget.printing == null
                    ? null
                    : TextButton.icon(
                        key: Key('quick-reprint-${item.receipt.reference}'),
                        onPressed: _busy ? null : () => _openPrint(item.receipt, item.student),
                        icon: const Icon(Icons.print_outlined, size: 16),
                        label: const Text('Reprint'),
                      ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _receiptCard(BuildContext context, ThemeData theme, Receipt receipt) {
    final semantic = CampusCoreSemantic.of(context);
    return Container(
      key: const Key('quick-receipt'),
      width: double.infinity,
      padding: const EdgeInsets.all(CampusCoreSpacing.x4),
      decoration: BoxDecoration(
        color: semantic.successBg,
        borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Receipt ${receipt.reference}', style: theme.textTheme.titleMedium),
          const SizedBox(height: CampusCoreSpacing.x1),
          Text(
            '${formatMinor(receipt.amountMinor, currency: receipt.currency)} · '
            '${receipt.method.label}',
            style: theme.textTheme.bodyLarge,
          ),
          if (receipt.tenders.isNotEmpty)
            for (final tender in receipt.tenders)
              Text(
                '${tender.method.label}: ${formatMinor(tender.amountMinor, currency: receipt.currency)}',
                style: theme.textTheme.bodySmall,
              ),
          for (final line in receipt.lines)
            Text(
              '${line.voucherId} · ${formatMinor(line.amountMinor, currency: receipt.currency)}',
              style: theme.textTheme.bodySmall,
            ),
          if (receipt.advanceMinor > 0)
            Text(
              'Advance kept: ${formatMinor(receipt.advanceMinor, currency: receipt.currency)}',
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: CampusCoreSpacing.x2),
          Text('Saved on this device. It will sync once.', style: theme.textTheme.bodySmall),
          const SizedBox(height: CampusCoreSpacing.x2),
          Wrap(
            spacing: CampusCoreSpacing.x2,
            runSpacing: CampusCoreSpacing.x2,
            children: [
              if (widget.printing != null && _receiptStudent != null)
                OutlinedButton.icon(
                  key: const Key('quick-print'),
                  onPressed: _busy ? null : () => _openPrint(receipt, _receiptStudent!),
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: const Text('Print receipt'),
                ),
              if (_voids != null)
                TextButton.icon(
                  key: const Key('quick-void-request'),
                  onPressed: _busy ? null : () => _requestVoid(receipt),
                  icon: const Icon(Icons.undo_outlined, size: 18),
                  label: const Text('Request void'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecentReceipt {
  const _RecentReceipt({
    required this.receipt,
    required this.student,
    required this.changeMinor,
  });

  final Receipt receipt;
  final StudentFees student;
  final int changeMinor;
}

String _message(String code) => switch (code) {
      'excess_payment' => 'The amount is more than the open charges. Turn on "Accept an advance".',
      'nothing_to_pay' => 'This student has no open charges.',
      'amount' => 'Enter a valid amount.',
      'tenders' => 'The split payment does not add up.',
      'reason_required' => 'Write a short reason for the void.',
      'approver_is_requester' => 'The approver must be a different person.',
      'approver_role' => 'Only the Owner or Super Admin may approve this void.',
      'already_decided' => 'This void request already has a decision.',
      'void_not_found' => 'The receipt or void request does not exist in this branch.',
      'invalid_void' => 'The void request was refused. Check the receipt and reason.',
      'void_not_configured' => 'Void requests are not configured on this server.',
      'offline' => 'This device cannot reach the server. Try again when online.',
      'idempotency_key' => 'The receipt key is missing. Reopen the student.',
      _ => 'The receipt was not saved. Try again.',
    };

String _newKey() {
  final random = Random.secure();
  return List<String>.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
      .join();
}
