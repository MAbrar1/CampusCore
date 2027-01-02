import 'dart:async';
import 'dart:math';

import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'fees_models.dart';
import 'fees_repository.dart';
import 'print/fee_counter_printing.dart';
import 'print/print_audit_screen.dart';
import 'print/print_queue_screen.dart';
import 'quick/quick_counter_screen.dart';
import 'quick/void_models.dart';
import 'quick/void_repository.dart';
import 'print/receipt_number.dart';
import 'print/receipt_print_dialog.dart';
import 'reversal/reversal_history.dart';
import 'reversal/reversal_history_screen.dart';

/// Offline fee counter (C-04, C-06).
///
/// Search a student, see open charges oldest first, take an amount and a method,
/// and save the receipt as an append-only operation. The screen never needs the
/// network: the local outbox keeps the receipt until a sync accepts it.
class FeeCounterScreen extends StatefulWidget {
  const FeeCounterScreen({
    super.key,
    required this.repository,
    this.printing,
    this.reversalHistory,
    this.voidRepository,
    this.voidApprover = const VoidApproverIdentity(userId: ''),
    this.now,
    this.initialQuery = '',
    this.initialReceiptKey = '',
  });

  final FeeCounterRepository repository;

  /// The void routes. Null hides void actions on the quick counter instead of
  /// pretending a local trail is the server's trail.
  final FeeVoidRepository? voidRepository;

  /// The signed-in person and roles used for the void approval guard. The
  /// server still enforces identity, permission and policy.
  final VoidApproverIdentity voidApprover;

  /// Reversals saved on this device, each with a link to its original receipt.
  /// Null hides the action rather than opening a screen that cannot answer.
  final ReversalHistory? reversalHistory;

  /// Print actions. Null means this device has no tenant identity or no printer
  /// service, so the counter collects without offering to print.
  final FeeCounterPrinting? printing;

  /// Fixed clock for tests; production reads the device clock.
  final DateTime? now;
  final String initialQuery;

  /// Receipt idempotency key from a deep link. When set, the screen tries to
  /// load that saved local receipt and shows it above the search results.
  final String initialReceiptKey;

  @override
  State<FeeCounterScreen> createState() => _FeeCounterScreenState();
}

class _FeeCounterScreenState extends State<FeeCounterScreen> {
  late final TextEditingController _search = TextEditingController(text: widget.initialQuery);
  final TextEditingController _amount = TextEditingController();
  late Future<List<StudentFees>> _future = _load(widget.initialQuery)..ignore();

  StudentFees? _selected;
  PaymentMethod _method = PaymentMethod.cash;
  bool _allowAdvance = false;
  bool _busy = false;
  String? _error;
  Receipt? _receipt;
  Receipt? _linkedReceipt;
  String? _linkedReceiptError;
  ReceiptReversal? _reversal;
  String? _reverseError;
  bool _reverseBusy = false;
  String _key = _newKey();

  Future<List<StudentFees>> _load(String query) async => widget.repository.search(query);

  @override
  void initState() {
    super.initState();
    final key = widget.initialReceiptKey.trim();
    if (key.isNotEmpty) unawaited(_loadLinkedReceipt(key));
  }

  @override
  void didUpdateWidget(covariant FeeCounterScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final key = widget.initialReceiptKey.trim();
    if (key == oldWidget.initialReceiptKey.trim()) return;
    _linkedReceipt = null;
    _linkedReceiptError = null;
    if (key.isNotEmpty) unawaited(_loadLinkedReceipt(key));
  }

  Future<void> _loadLinkedReceipt(String key) async {
    try {
      final receipt = await widget.repository.findReceipt(key);
      if (!mounted || widget.initialReceiptKey.trim() != key) return;
      setState(() {
        _linkedReceipt = receipt;
        _linkedReceiptError = receipt == null
            ? 'This receipt is not saved on this device.'
            : null;
      });
    } catch (_) {
      if (!mounted || widget.initialReceiptKey.trim() != key) return;
      setState(() {
        _linkedReceipt = null;
        _linkedReceiptError = 'This receipt could not be read from this device.';
      });
    }
  }

  void _searchNow() {
    setState(() {
      _selected = null;
      _receipt = null;
      _linkedReceipt = null;
      _linkedReceiptError = null;
      _error = null;
      _future = _load(_search.text)..ignore();
    });
  }

  void _select(StudentFees student) {
    setState(() {
      _selected = student;
      _receipt = null;
      _linkedReceipt = null;
      _linkedReceiptError = null;
      _reversal = null;
      _reverseError = null;
      _error = null;
      _method = PaymentMethod.cash;
      _allowAdvance = false;
      _key = _newKey();
      _amount.text = _plain(student.outstandingMinor);
    });
  }

  Future<void> _collect() async {
    final student = _selected;
    if (student == null || _busy) return;
    final amount = _parseMinor(_amount.text);
    if (amount == null) {
      setState(() => _error = 'Enter an amount in rupees, for example 5000 or 5000.50.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final receipt = await widget.repository.collect(CollectRequest(
        studentId: student.id,
        amountMinor: amount,
        method: _method,
        allowAdvance: _allowAdvance,
        idempotencyKey: _key,
        vouchers: student.oldestFirst,
      ));
      if (!mounted) return;
      setState(() {
        _receipt = receipt;
        _reversal = null;
        _reverseError = null;
        _busy = false;
      });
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

  /// Corrects a wrong receipt by appending a reversal, never by editing it.
  ///
  /// The cashier must give a reason. The server decides whether a second
  /// approver is needed; the field is only a way to name one.
  Future<void> _reverseReceipt() async {
    final receipt = _receipt;
    if (receipt == null || _reverseBusy) return;
    final input = await showDialog<_ReverseInput>(
      context: context,
      builder: (context) => _ReverseDialog(receipt: receipt),
    );
    if (input == null || !mounted) return;
    setState(() {
      _reverseBusy = true;
      _reverseError = null;
    });
    try {
      final reversal = await widget.repository.reverse(ReverseRequest(
        receipt: receipt,
        reason: input.reason,
        approvedBy: input.approvedBy,
      ));
      if (!mounted) return;
      setState(() {
        _reversal = reversal;
        _reverseBusy = false;
      });
    } on FeeCollectException catch (error) {
      if (!mounted) return;
      setState(() {
        _reverseBusy = false;
        _reverseError = _reverseMessage(error.code);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _reverseBusy = false;
        _reverseError = 'The reversal was not saved. Try again.';
      });
    }
  }

  /// Opens the print preview for the receipt just saved.
  ///
  /// The receipt number is issued before the preview opens, so the number on the
  /// screen is the number on the paper. The issuer stores one number per receipt,
  /// so a retry or a reprint after a restart reuses it; a cancelled preview
  /// spends a number, it never repeats one.
  Future<void> _openPrint() async {
    final receipt = _receipt;
    final student = _selected;
    final printing = widget.printing;
    if (receipt == null || student == null || printing == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final int number;
    try {
      number = await printing.numbers.issue(receiptReference: receipt.reference);
    } on ReceiptNumberUnavailable {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'This device has no receipt number block. Ask the server for one before printing.';
      });
      return;
    } on ReceiptNumberExhausted {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The receipt number block is used up. Ask the server for a new block.';
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'The receipt number was not issued. Try again.';
      });
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await showDialog<void>(
      context: context,
      builder: (context) => ReceiptPrintDialog(
        document: printing.documentFor(receipt: receipt, student: student, number: number),
        service: printing.service,
        queue: printing.queue,
      ),
    );
  }

  void _openQueue() {
    final printing = widget.printing;
    if (printing == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => PrintQueueScreen(
        queue: printing.queue,
        service: printing.service,
      ),
    ));
  }

  void _openAudit() {
    final audit = widget.printing?.audit;
    if (audit == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => PrintAuditScreen(repository: audit),
    ));
  }

  void _openReversals() {
    final history = widget.reversalHistory;
    if (history == null) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => ReversalHistoryScreen(history: history),
    ));
  }

  void _openQuick() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => QuickCounterScreen(
        repository: widget.repository,
        printing: widget.printing,
        voidRepository: widget.voidRepository,
        approver: widget.voidApprover,
        now: widget.now,
      ),
    ));
  }

  @override
  void dispose() {
    _search.dispose();
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<StudentFees>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator(key: Key('fee-loading')));
        }
        if (snapshot.hasError) {
          final denied = snapshot.error is FeeCounterDeniedException;
          return CampusCoreEmptyState(
            key: Key(denied ? 'fee-denied' : 'fee-error'),
            title: denied ? 'No permission to collect fees' : 'The fee list did not load',
            description: denied
                ? 'Ask the accountant to grant the fee cashier role.'
                : 'This device could not read its local fee data. Try again.',
            icon: denied ? Icons.lock_outline : Icons.error_outline,
            action: denied
                ? null
                : FilledButton(
                    key: const Key('fee-retry'),
                    onPressed: _searchNow,
                    child: const Text('Try again'),
                  ),
          );
        }
        final results = snapshot.data ?? const <StudentFees>[];
        return ListView(
          padding: const EdgeInsets.all(CampusCoreSpacing.x6),
          children: [
            CampusCorePageHeader(
              title: 'Fee counter',
              subtitle: 'Collect without internet. The receipt is saved on this device first.',
              actions: [
                OutlinedButton.icon(
                  key: const Key('fee-quick-open'),
                  onPressed: _openQuick,
                  icon: const Icon(Icons.bolt_outlined, size: 18),
                  label: const Text('Quick collect'),
                ),
              ],
            ),
            if (_linkedReceiptError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x3),
                child: Text(
                  _linkedReceiptError!,
                  key: const Key('fee-linked-receipt-error'),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: CampusCoreSemantic.of(context).dangerFg,
                      ),
                ),
              ),
            if (_linkedReceipt != null)
              Padding(
                padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x3),
                child: _ReceiptCard(
                  key: const Key('fee-linked-receipt'),
                  receipt: _linkedReceipt!,
                ),
              ),
            LayoutBuilder(
              builder: (context, constraints) {
                final field = TextField(
                  key: const Key('fee-search'),
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _searchNow(),
                  decoration: const InputDecoration(
                    labelText: 'Student name or admission number',
                    prefixIcon: Icon(Icons.search),
                  ),
                );
                final button = FilledButton(
                  key: const Key('fee-search-go'),
                  onPressed: _searchNow,
                  child: const Text('Search'),
                );
                // A narrow window (a small tablet in a portrait bracket) stacks
                // the field and the button instead of squeezing both.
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
            Wrap(
              spacing: CampusCoreSpacing.x3,
              runSpacing: CampusCoreSpacing.x2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const CampusCoreStatusPill(
                  label: 'Offline ready',
                  tone: CampusCoreTone.success,
                ),
                if (widget.printing != null)
                  OutlinedButton.icon(
                    key: const Key('fee-print-queue'),
                    onPressed: _openQueue,
                    icon: const Icon(Icons.print_outlined, size: 18),
                    label: const Text('Print queue'),
                  ),
                if (widget.printing?.audit != null)
                  OutlinedButton.icon(
                    key: const Key('fee-print-audit'),
                    onPressed: _openAudit,
                    icon: const Icon(Icons.receipt_long_outlined, size: 18),
                    label: const Text('Print audit'),
                  ),
                if (widget.reversalHistory != null)
                  OutlinedButton.icon(
                    key: const Key('fee-reversals'),
                    onPressed: _openReversals,
                    icon: const Icon(Icons.undo_outlined, size: 18),
                    label: const Text('Reversals'),
                  ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x5),
            if (results.isEmpty)
              CampusCoreEmptyState(
                key: const Key('fee-empty'),
                title: 'No student found',
                description: _search.text.trim().isEmpty
                    ? 'Search by name or admission number to start.'
                    : 'Check the spelling, or search by admission number.',
                icon: Icons.person_search_outlined,
              )
            else ...results.map(
              (student) => Card(
                key: Key('fee-student-${student.id}'),
                child: ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(student.name),
                                      subtitle: Text(
                      [
                        if (student.className.isNotEmpty) student.className,
                        if (student.outstandingMinor > 0)
                          'due ${formatMinor(student.outstandingMinor)}'
                        else
                          'no open charges',
                      ].join(' · '),
                    ),
                  trailing: const Icon(Icons.chevron_right),
                  selected: _selected?.id == student.id,
                  onTap: () => _select(student),
                ),
              ),
            ),
            if (_selected != null) ...[
              const SizedBox(height: CampusCoreSpacing.x5),
              _CollectPanel(
                student: _selected!,
                amount: _amount,
                method: _method,
                allowAdvance: _allowAdvance,
                busy: _busy,
                error: _error,
                receipt: _receipt,
                printing: widget.printing,
                onPrint: _openPrint,
                onMethod: (method) => setState(() => _method = method),
                onAdvance: (value) => setState(() => _allowAdvance = value),
                onCollect: _collect,
                reversal: _reversal,
                reverseError: _reverseError,
                reverseBusy: _reverseBusy,
                onReverse: _reverseReceipt,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _CollectPanel extends StatelessWidget {
  const _CollectPanel({
    required this.student,
    required this.amount,
    required this.method,
    required this.allowAdvance,
    required this.busy,
    required this.error,
    required this.receipt,
    required this.printing,
    required this.onPrint,
    required this.onMethod,
    required this.onAdvance,
    required this.onCollect,
    required this.reversal,
    required this.reverseError,
    required this.reverseBusy,
    required this.onReverse,
  });

  final StudentFees student;
  final TextEditingController amount;
  final PaymentMethod method;
  final bool allowAdvance;
  final bool busy;
  final String? error;
  final Receipt? receipt;
  final FeeCounterPrinting? printing;
  final VoidCallback onPrint;
  final ValueChanged<PaymentMethod> onMethod;
  final ValueChanged<bool> onAdvance;
  final VoidCallback onCollect;
  final ReceiptReversal? reversal;
  final String? reverseError;
  final bool reverseBusy;
  final VoidCallback onReverse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasDues = student.outstandingMinor > 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(student.name, style: theme.textTheme.titleLarge),
            const SizedBox(height: CampusCoreSpacing.x1),
            Text(
              student.className.isEmpty
                  ? 'Total due ${formatMinor(student.outstandingMinor)}'
                  : '${student.className} · total due ${formatMinor(student.outstandingMinor)}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: CampusCoreSpacing.x4),
            Text('Open charges, oldest first', style: theme.textTheme.titleSmall),
            const SizedBox(height: CampusCoreSpacing.x2),
            for (final voucher in student.oldestFirst)
              Padding(
                key: Key('fee-due-${voucher.id}'),
                padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x1),
                child: Row(
                  children: [
                    Expanded(child: Text(voucher.label, style: theme.textTheme.bodyMedium)),
                    Text(formatMinor(voucher.outstandingMinor), style: theme.textTheme.labelLarge),
                  ],
                ),
              ),
            if (!hasDues) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              Text(
                'This student has no open charges. Nothing is owed.',
                key: const Key('fee-nothing-due'),
                style: theme.textTheme.bodyMedium,
              ),
            ] else ...[
            const SizedBox(height: CampusCoreSpacing.x4),
            TextField(
              key: const Key('fee-amount'),
              controller: amount,
              enabled: !busy,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: const InputDecoration(
                labelText: 'Amount received',
                prefixText: 'PKR ',
              ),
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x2,
              children: [
                for (final value in PaymentMethod.values)
                  ChoiceChip(
                    key: Key('fee-method-${value.name}'),
                    label: Text(value.label),
                    selected: method == value,
                    onSelected: busy ? null : (_) => onMethod(value),
                  ),
              ],
            ),
            SwitchListTile(
              key: const Key('fee-advance'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Accept an advance'),
              subtitle: const Text('Money left after all open charges is kept as credit.'),
              value: allowAdvance,
              onChanged: busy ? null : onAdvance,
            ),
            if (error != null) ...[
              Text(
                error!,
                key: const Key('fee-form-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: CampusCoreSemantic.of(context).dangerFg,
                ),
              ),
              const SizedBox(height: CampusCoreSpacing.x2),
            ],
            FilledButton.icon(
              key: const Key('fee-collect'),
              onPressed: busy ? null : onCollect,
              icon: const Icon(Icons.receipt_long_outlined, size: 18),
              label: Text(busy ? 'Saving…' : 'Take payment'),
            ),
            ],
            if (receipt != null) ...[
              const SizedBox(height: CampusCoreSpacing.x5),
              _ReceiptCard(
                receipt: receipt!,
                onPrint: printing == null ? null : onPrint,
                reversal: reversal,
                reverseError: reverseError,
                reverseBusy: reverseBusy,
                onReverse: onReverse,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReceiptCard extends StatelessWidget {
  const _ReceiptCard({
    super.key,
    required this.receipt,
    this.onPrint,
    this.reversal,
    this.reverseError,
    this.reverseBusy = false,
    this.onReverse,
  });

  final Receipt receipt;

  /// Null when this device cannot print a numbered receipt.
  final VoidCallback? onPrint;
  final ReceiptReversal? reversal;
  final String? reverseError;
  final bool reverseBusy;
  final VoidCallback? onReverse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const Key('fee-receipt'),
      width: double.infinity,
      padding: const EdgeInsets.all(CampusCoreSpacing.x4),
      decoration: BoxDecoration(
        color: CampusCoreSemantic.of(context).successBg,
        borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_outline, size: 20),
              const SizedBox(width: CampusCoreSpacing.x2),
              Text('Receipt ${receipt.reference}', style: theme.textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: CampusCoreSpacing.x2),
          Text(
            '${formatMinor(receipt.amountMinor, currency: receipt.currency)} · ${receipt.method.label}',
            style: theme.textTheme.bodyLarge,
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
          Text(
            'Saved on this device. It will sync once.',
            style: theme.textTheme.bodySmall,
          ),
          if (onPrint != null) ...[
            const SizedBox(height: CampusCoreSpacing.x3),
            FilledButton.icon(
              key: const Key('fee-print-receipt'),
              onPressed: onPrint,
              icon: const Icon(Icons.print_outlined, size: 18),
              label: const Text('Print receipt'),
            ),
          ],
          if (reversal != null) ...[
            const SizedBox(height: CampusCoreSpacing.x3),
            Container(
              key: const Key('fee-reversed'),
              width: double.infinity,
              padding: const EdgeInsets.all(CampusCoreSpacing.x3),
              decoration: BoxDecoration(
                color: CampusCoreSemantic.of(context).dangerBg,
                borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Reversed: ${reversal!.reference}',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: CampusCoreSpacing.x1),
                  Text(
                    '${formatMinor(reversal!.amountMinor, currency: reversal!.currency)} '
                    '· ${reversal!.reason}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: CampusCoreSpacing.x1),
                  Text(
                    'The original receipt is kept. The reversal syncs once.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ] else if (onReverse != null) ...[
            const SizedBox(height: CampusCoreSpacing.x2),
            TextButton.icon(
              key: const Key('fee-reverse-open'),
              onPressed: reverseBusy ? null : onReverse,
              icon: const Icon(Icons.undo_outlined, size: 18),
              label: Text(reverseBusy ? 'Saving…' : 'Reverse this receipt'),
            ),
          ],
          if (reverseError != null) ...[
            const SizedBox(height: CampusCoreSpacing.x1),
            Text(
              reverseError!,
              key: const Key('fee-reverse-error'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: CampusCoreSemantic.of(context).dangerFg,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The reason and optional approver for one reversal.
class _ReverseInput {
  const _ReverseInput({required this.reason, required this.approvedBy});

  final String reason;
  final String approvedBy;
}

class _ReverseDialog extends StatefulWidget {
  const _ReverseDialog({required this.receipt});

  final Receipt receipt;

  @override
  State<_ReverseDialog> createState() => _ReverseDialogState();
}

class _ReverseDialogState extends State<_ReverseDialog> {
  final TextEditingController _reason = TextEditingController();
  final TextEditingController _approver = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    _approver.dispose();
    super.dispose();
  }

  void _submit() {
    final reason = _reason.text.trim();
    if (reason.length < 4) {
      setState(() => _error = 'Write a short reason, for example "wrong class charged".');
      return;
    }
    Navigator.of(context).pop(
      _ReverseInput(reason: reason, approvedBy: _approver.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text('Reverse ${widget.receipt.reference}'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The receipt stays on record. A new entry with the opposite amount is added, '
              'and the server writes one reversal only.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: CampusCoreSpacing.x3),
            TextField(
              key: const Key('fee-reverse-reason'),
              controller: _reason,
              autofocus: true,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(labelText: 'Reason'),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            TextField(
              key: const Key('fee-reverse-approver'),
              controller: _approver,
              decoration: const InputDecoration(
                labelText: 'Second approver (only if the amount needs one)',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Text(
                _error!,
                key: const Key('fee-reverse-dialog-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: CampusCoreSemantic.of(context).dangerFg,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          key: const Key('fee-reverse-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('fee-reverse-confirm'),
          onPressed: _submit,
          child: const Text('Reverse'),
        ),
      ],
    );
  }
}

String _message(String code) => switch (code) {
      'excess_payment' => 'The amount is more than the open charges. Turn on "Accept an advance".',
      'nothing_to_pay' => 'This student has no open charges.',
      'amount_must_be_positive' => 'Enter an amount above zero.',
      'amount' => 'Enter a valid amount.',
      'idempotency_key' => 'The receipt key is missing. Reopen the student.',
      _ => 'The payment was not saved. Try again.',
    };

String _reverseMessage(String code) => switch (code) {
      'reason_required' => 'Write a short reason for the reversal.',
      'approver_is_cashier' => 'The second approver must be a different person.',
      'idempotency_key' => 'This receipt has no key, so it cannot be reversed.',
      'stored_reversal' => 'The saved reversal cannot be read. Ask the accountant to check it.',
      _ => 'The reversal was not saved. Try again.',
    };

/// Parses "5000" or "5000.50" to minor units without a floating-point step.
int? _parseMinor(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final parts = text.split('.');
  if (parts.length > 2) return null;
  final whole = parts[0].isEmpty ? '0' : parts[0];
  final fraction = parts.length == 2 ? parts[1] : '';
  if (fraction.length > 2) return null;
  if (!RegExp(r'^[0-9]+$').hasMatch(whole) ||
      (fraction.isNotEmpty && !RegExp(r'^[0-9]+$').hasMatch(fraction))) {
    return null;
  }
  final rupees = int.tryParse(whole);
  if (rupees == null) return null;
  final paisa = int.parse(fraction.padRight(2, '0'));
  final value = rupees * 100 + paisa;
  return value > 0 ? value : null;
}

String _plain(int minor) {
  final whole = minor ~/ 100;
  final paisa = minor % 100;
  return paisa == 0 ? '$whole' : '$whole.${paisa.toString().padLeft(2, '0')}';
}

String _newKey() {
  final random = Random.secure();
  final hex = List<String>.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  return hex;
}
