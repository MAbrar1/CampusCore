import 'dart:convert';

import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../fees/fees_models.dart' show formatMinor;
import 'cash_approval_screen.dart';
import 'cash_close_queue.dart';
import 'cash_day_history_screen.dart';
import 'cash_expense_queue.dart';
import 'cash_models.dart';
import 'cash_permissions.dart';
import 'cash_photo.dart';
import 'cash_repository.dart';
import 'cash_text.dart';
import 'handover_inbox_screen.dart';

/// The cashier's close screen (MON-06).
///
/// Open the counter, record drawer expenses, see the cash the ledger links to
/// the shift, close the day and show the one-time verification code. A wrong
/// close can be reopened with a reason, and a printed slip can be checked.
/// A close made without a connection is kept in the queue with its idempotency
/// key and sent later.
class CashCloseScreen extends StatefulWidget {
  const CashCloseScreen({
    super.key,
    required this.repository,
    required this.queue,
    this.expenseQueue,
    this.now,
    this.permissions = CashPermissions.all,
    this.capturePhoto = pickCashPhoto,
  });

  final CashRepository repository;
  final CashCloseQueue queue;

  /// Expenses that could not reach the server, with their photo bytes. When
  /// null the screen uses an in-memory queue over the same repository.
  final CashExpenseQueue? expenseQueue;

  /// Fixed clock for tests; production reads the device clock.
  final DateTime? now;

  /// The controls the shell may show. [CashPermissions.all] keeps every control
  /// and lets the server refuse what the caller may not do.
  final CashPermissions permissions;

  /// Opens the camera or the file picker. A test can inject its own.
  final CashPhotoCapture capturePhoto;

  @override
  State<CashCloseScreen> createState() => _CashCloseScreenState();
}

class _CashCloseScreenState extends State<CashCloseScreen> {
  final TextEditingController _counter = TextEditingController(text: 'C-1');
  final TextEditingController _float = TextEditingController();
  final TextEditingController _expenseAmount = TextEditingController();
  final TextEditingController _expenseNote = TextEditingController();
  final TextEditingController _verifySlip = TextEditingController();
  final TextEditingController _verifyCode = TextEditingController();

  CashDay? _day;
  HandoverSlip? _slip;
  String _key = newCashKey();
  bool _busy = false;
  String? _error;
  String? _queuedMessage;
  List<QueuedClose> _pending = const <QueuedClose>[];
  late final CashExpenseQueue _expenseQueue = widget.expenseQueue ??
      CashExpenseQueue(repository: widget.repository, store: MemoryCashExpenseQueueStore());
  List<QueuedExpense> _pendingExpenses = const <QueuedExpense>[];

  List<ExpenseCategory> _categories = const <ExpenseCategory>[];
  List<ExpenseEntry> _expenses = const <ExpenseEntry>[];
  bool _expensesLoaded = false;
  String? _categoryId;
  String? _expenseStatus;
  String? _categoryError;
  bool? _codeValid;
  CashPhoto? _photo;
  bool _photoBusy = false;

  /// One category lookup keeps the card short: the dropdown stores only the id.
  ExpenseCategory? get _selectedCategory {
    for (final category in _categories) {
      if (category.id == _categoryId) return category;
    }
    return null;
  }

  bool get _hasPendingExpense => _expenses.any((expense) => expense.isPending);

  bool get _needsPhoto => _selectedCategory?.requiresPhoto ?? false;

  bool _hasQueuedClose(CashDay day) =>
      _pending.any((item) => item.counterCode == day.counterCode && item.businessDate == day.businessDate);

  /// Expenses that reduce the hand-over: recorded or approved, not pending or
  /// rejected. The server applies the same rule when it plans the slip.
  int get _countedExpensesMinor {
    var total = 0;
    for (final expense in _expenses) {
      if (expense.isRejected || expense.isPending) continue;
      total += expense.amountMinor;
    }
    return total;
  }

  /// What the desk expects to hand over: opening float plus the ledger's cash
  /// minus counted expenses. The server computes the slip figure again at
  /// close and stays the authority.
  int get _toHandOverMinor {
    final day = _day;
    if (day == null) return 0;
    return day.openingFloatMinor + day.ledgerCashMinor - _countedExpensesMinor;
  }

  /// The device's own date. The server converts it to the branch's business
  /// day, so an evening close is not sent as the next UTC day.
  DateTime get _businessDate => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _reloadQueue();
  }

  Future<void> _reloadQueue() async {
    await widget.queue.reload();
    await _expenseQueue.reload();
    if (!mounted) return;
    setState(() {
      _pending = widget.queue.pending;
      _pendingExpenses = _expenseQueue.pending;
    });
  }

  Future<void> _loadCategories() async {
    try {
      final categories = await widget.repository.expenseCategories();
      if (!mounted) return;
      setState(() {
        _categories = categories;
        _categoryError = null;
        _categoryId = categories.isEmpty ? null : (_categoryId ?? categories.first.id);
      });
    } on CashException {
      // A missing category list must not hide the close. It must still say why
      // the expense form is empty.
      if (!mounted) return;
      setState(() {
        _categories = const <ExpenseCategory>[];
        _categoryError = AppLocalizations.of(context).cashExpenseLoadFailed;
      });
    }
  }

  Future<void> _loadExpenses(String cashDayId) async {
    try {
      final expenses = await widget.repository.expenses(cashDayId);
      if (!mounted) return;
      setState(() {
        _expenses = expenses;
        _expensesLoaded = true;
      });
    } on CashException {
      if (!mounted) return;
      setState(() {
        _expenses = const <ExpenseEntry>[];
        _expensesLoaded = false;
      });
    }
  }

  Future<void> _open() async {
    final counter = _counter.text.trim();
    final opening = parseCashAmount(_float.text) ?? 0;
    if (counter.isEmpty) {
      setState(() => _error = AppLocalizations.of(context).cashCounterRequired);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _queuedMessage = null;
    });
    try {
      final opened = await widget.repository.openDay(
        counterCode: counter,
        businessDate: _businessDate,
        currency: 'PKR',
        openingFloatMinor: opening,
      );
      final day = await widget.repository.day(opened.id);
      if (!mounted) return;
      setState(() {
        _day = day;
        _slip = null;
        _expenses = const <ExpenseEntry>[];
        _expensesLoaded = false;
        _key = newCashKey();
        _busy = false;
      });
      await _loadCategories();
      await _loadExpenses(day.id);
    } on CashException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = cashMessage(context, error);
      });
    }
  }

  Future<void> _takePhoto() async {
    if (_photoBusy) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _photoBusy = true;
      _expenseStatus = null;
    });
    CashPhoto? photo;
    try {
      photo = await widget.capturePhoto();
    } on CashException catch (error) {
      if (!mounted) return;
      setState(() {
        _photoBusy = false;
        _expenseStatus = cashMessage(context, error);
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _photoBusy = false;
        _expenseStatus = l10n.cashExpensePhotoInvalid;
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _photoBusy = false;
      if (photo != null) {
        _photo = photo;
        _expenseStatus = l10n.cashExpensePhotoAttached;
      }
    });
  }

  Future<void> _addExpense() async {
    final day = _day;
    if (day == null || _busy) return;
    final l10n = AppLocalizations.of(context);
    if (_needsPhoto && _photo == null) {
      setState(() => _expenseStatus = l10n.cashExpensePhotoNeeded);
      return;
    }
    final amount = parseCashAmount(_expenseAmount.text);
    if (amount == null || amount <= 0) {
      setState(() => _expenseStatus = l10n.cashErrorAmount);
      return;
    }
    // One key for the photo and the expense. A retry after a lost reply
    // returns the stored photo and the stored expense instead of new rows.
    final key = newCashKey();
    final photo = _photo;
    final note = _expenseNote.text.trim();
    setState(() {
      _busy = true;
      _error = null;
      _expenseStatus = null;
    });
    String? photoFileId;
    try {
      // The photo goes first, so the expense names stored evidence. The server
      // still refuses a photo-required category that names none.
      if (photo != null) {
        photoFileId = await widget.repository.uploadExpensePhoto(
          bytes: photo.bytes,
          contentType: photo.contentType,
          idempotencyKey: key,
        );
      }
      await widget.repository.addExpense(
        cashDayId: day.id,
        categoryId: _categoryId ?? '',
        amountMinor: amount,
        note: note,
        idempotencyKey: key,
        photoFileId: photoFileId,
      );
      _expenseAmount.clear();
      _expenseNote.clear();
      await _loadExpenses(day.id);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _photo = null;
        _expenseStatus = l10n.cashExpenseAdded;
      });
    } on CashException catch (error) {
      if (!mounted) return;
      if (error.offline) {
        // Keep the photo and the expense under the one key; the flush sends
        // the photo first and then the expense with that same key.
        try {
          await _expenseQueue.add(QueuedExpense(
            idempotencyKey: key,
            cashDayId: day.id,
            categoryId: _categoryId ?? '',
            amountMinor: amount,
            note: note,
            photoBytesBase64: photo != null && (photoFileId == null || photoFileId.isEmpty)
                ? base64Encode(photo.bytes)
                : '',
            photoContentType: photo?.contentType ?? '',
            photoFileId: photoFileId ?? '',
          ));
        } on CashException catch (queueError) {
          // The photo is too large for this device, or the queue is full. Keep
          // the form as it is, so the person can send it when the link returns.
          if (!mounted) return;
          setState(() {
            _busy = false;
            _expenseStatus = cashMessage(context, queueError);
          });
          return;
        }
        if (!mounted) return;
        _expenseAmount.clear();
        _expenseNote.clear();
        setState(() {
          _busy = false;
          _photo = null;
          _pendingExpenses = _expenseQueue.pending;
          _expenseStatus = l10n.cashExpenseQueued;
        });
        return;
      }
      setState(() {
        _busy = false;
        _expenseStatus = cashMessage(context, error);
      });
    }
  }

  Future<void> _decideExpense(ExpenseEntry expense, String decision) async {
    if (_busy) return;
    final l10n = AppLocalizations.of(context);
    String reason = '';
    if (decision == 'rejected') {
      final text = await showDialog<_ReasonResult>(
        context: context,
        builder: (context) => _ReasonDialog(
          key: const Key('cash-expense-reason-dialog'),
          title: l10n.cashExpenseReject,
          hint: l10n.cashExpenseDecisionReason,
          requiredError: l10n.cashReasonRequired,
        ),
      );
      if (text == null || !mounted) return;
      reason = text.reason;
    }
    setState(() {
      _busy = true;
      _error = null;
      _expenseStatus = null;
    });
    try {
      await widget.repository.decideExpense(
        expenseId: expense.id,
        decision: decision,
        reason: reason,
      );
      if (_day != null) await _loadExpenses(_day!.id);
      if (!mounted) return;
      setState(() => _busy = false);
    } on CashException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _expenseStatus = cashMessage(context, error);
      });
    }
  }

  Future<void> _reopen() async {
    final day = _day;
    if (day == null || _busy) return;
    final l10n = AppLocalizations.of(context);
    // A reopen needs two people. The dialog offers the active staff of this
    // branch; the server and the database still refuse a reopen that names
    // nobody, names the actor, or names a user without an active role.
    final List<CashApprover> approvers;
    try {
      approvers = await widget.repository.cashApprovers();
    } on CashException catch (error) {
      if (!mounted) return;
      setState(() => _error = cashMessage(context, error));
      return;
    }
    if (!mounted) return;
    if (approvers.isEmpty) {
      // A dialog that cannot be submitted is worse than a sentence: say why
      // and send nothing.
      setState(() => _error = l10n.cashReopenNoApprover);
      return;
    }
    final result = await showDialog<_ReasonResult>(
      context: context,
      builder: (context) => _ReasonDialog(
        key: const Key('cash-reopen-dialog'),
        title: l10n.cashReopenTitle,
        body: l10n.cashReopenBody,
        hint: l10n.cashReopenReason,
        confirm: l10n.cashReopenConfirm,
        requiredError: l10n.cashReasonRequired,
        requiresApprover: true,
        approvers: approvers,
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _queuedMessage = null;
    });
    try {
      final reopened = await widget.repository.reopenDay(
        cashDayId: day.id,
        reason: result.reason,
        idempotencyKey: newCashKey(),
        approvedBy: result.approver,
      );
      if (!mounted) return;
      setState(() {
        _day = reopened;
        _slip = null;
        _busy = false;
        _key = newCashKey();
        _codeValid = null;
        _verifyCode.clear();
        _queuedMessage = l10n.cashReopenDone;
      });
      await _loadExpenses(reopened.id);
    } on CashException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = cashMessage(context, error);
      });
    }
  }

  Future<void> _verify() async {
    final l10n = AppLocalizations.of(context);
    final slip = _verifySlip.text.trim();
    final code = _verifyCode.text.trim();
    if (slip.isEmpty || code.isEmpty) {
      setState(() {
        _codeValid = null;
        _error = l10n.cashVerifyCodeRequired;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _codeValid = null;
    });
    try {
      final valid = await widget.repository.verifyCode(slipNo: slip, code: code);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _codeValid = valid;
      });
    } on CashException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = cashMessage(context, error);
      });
    }
  }

  Future<void> _queueClose(CashDay day) async {
    await widget.queue.add(QueuedClose(
      idempotencyKey: _key,
      counterCode: day.counterCode,
      businessDate: day.businessDate,
      currency: day.currency,
      openingFloatMinor: day.openingFloatMinor,
    ));
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pending = widget.queue.pending;
      _queuedMessage = AppLocalizations.of(context).cashQueuedSaved;
      _key = newCashKey();
    });
  }

  Future<void> _close() async {
    final day = _day;
    if (day == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _queuedMessage = null;
    });
    // A queued expense must reach the server before the slip is planned. Queue
    // the close too, so the flush sends the expense first and the slip
    // subtracts it. A close that already waits is not queued a second time.
    if (_pendingExpenses.isNotEmpty) {
      if (!_hasQueuedClose(day)) await _queueClose(day);
      return;
    }
    if (_hasQueuedClose(day)) return;
    try {
      final slip = await widget.repository.closeDay(
        counterCode: day.counterCode,
        businessDate: DateTime.parse(day.businessDate),
        currency: day.currency,
        openingFloatMinor: day.openingFloatMinor,
        idempotencyKey: _key,
      );
      // Read the day again so its state and ledger cash match the slip. Without
      // this a closed day would still look open, and the reopen control for a
      // day closed in an earlier session would never appear.
      CashDay? refreshed;
      try {
        refreshed = await widget.repository.day(day.id);
      } on CashException {
        refreshed = null;
      }
      if (!mounted) return;
      setState(() {
        _slip = slip;
        _day = refreshed ?? day;
        _busy = false;
        if (_verifySlip.text.trim().isEmpty) _verifySlip.text = slip.slipNo;
      });
    } on CashException catch (error) {
      if (error.offline) {
        // Keep the close and its key. The retry can never make a second slip.
        await _queueClose(day);
        return;
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = cashMessage(context, error);
      });
    }
  }

  Future<void> _flush() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _queuedMessage = null;
    });
    // Send the expenses first. A close that runs before them would plan a slip
    // that does not subtract the drawer cost. When an expense still waits, keep
    // every queued close waiting too.
    final expenses = await _expenseQueue.flush();
    final result = expenses.remaining.isEmpty
        ? await widget.queue.flush()
        : CashQueueFlush(sent: const <HandoverSlip>[], remaining: widget.queue.pending);
    if (!mounted) return;
    final dayId = _day?.id;
    if (expenses.sent.isNotEmpty && dayId != null) {
      await _loadExpenses(dayId);
      if (!mounted) return;
    }
    if (result.sent.isNotEmpty && dayId != null) {
      try {
        final refreshed = await widget.repository.day(dayId);
        if (!mounted) return;
        _day = refreshed;
      } on CashException {
        // Keep the open day; the slip is already in hand.
      }
    }
    final l10n = AppLocalizations.of(context);
    final remaining = result.remaining.length + expenses.remaining.length;
    setState(() {
      _busy = false;
      _pending = result.remaining;
      _pendingExpenses = expenses.remaining;
      if (result.sent.isNotEmpty) _slip = result.sent.first;
      _queuedMessage = remaining == 0
          ? l10n.cashQueuedSent
          : l10n.cashQueuedRemain(remaining);
    });
  }

  void _openInbox() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => HandoverInboxScreen(repository: widget.repository),
    ));
  }

  void _openApprovals() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => CashApprovalScreen(repository: widget.repository),
    ));
  }

  void _openHistory() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => CashDayHistoryScreen(repository: widget.repository),
    ));
  }

  @override
  void dispose() {
    _counter.dispose();
    _float.dispose();
    _expenseAmount.dispose();
    _expenseNote.dispose();
    _verifySlip.dispose();
    _verifyCode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final day = _day;
    return ListView(
      padding: const EdgeInsets.all(CampusCoreSpacing.x6),
      children: [
        CampusCorePageHeader(
          title: l10n.cashTitle,
          subtitle: l10n.cashSubtitle,
          actions: [
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x1,
              children: [
                if (widget.permissions.receive)
                  OutlinedButton.icon(
                    key: const Key('cash-inbox-open'),
                    onPressed: _openInbox,
                    icon: const Icon(Icons.inbox_outlined, size: 18),
                    label: Text(l10n.cashInboxOpen),
                  ),
                if (widget.permissions.approveExpense)
                  OutlinedButton.icon(
                    key: const Key('cash-approvals-open'),
                    onPressed: _openApprovals,
                    icon: const Icon(Icons.fact_check_outlined, size: 18),
                    label: Text(l10n.cashApprovalsOpen),
                  ),
                if (widget.permissions.history)
                  OutlinedButton.icon(
                    key: const Key('cash-history-open'),
                    onPressed: _openHistory,
                    icon: const Icon(Icons.history_outlined, size: 18),
                    label: Text(l10n.cashHistoryOpen),
                  ),
              ],
            ),
          ],
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.cashOpenHeading, style: theme.textTheme.titleMedium),
                const SizedBox(height: CampusCoreSpacing.x3),
                TextField(
                  key: const Key('cash-counter'),
                  controller: _counter,
                  enabled: day == null && !_busy,
                  decoration: InputDecoration(labelText: l10n.cashCounter),
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                TextField(
                  key: const Key('cash-float'),
                  controller: _float,
                  enabled: day == null && !_busy,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: InputDecoration(
                    labelText: l10n.cashOpeningFloat,
                    prefixText: 'PKR ',
                  ),
                ),
                const SizedBox(height: CampusCoreSpacing.x3),
                FilledButton.icon(
                  key: const Key('cash-open'),
                  onPressed: _busy || day != null ? null : _open,
                  icon: const Icon(Icons.lock_open_outlined, size: 18),
                  label: Text(_busy && day == null ? l10n.cashOpening : l10n.cashOpenDay),
                ),
              ],
            ),
          ),
        ),
        if (day != null) ...[
          const SizedBox(height: CampusCoreSpacing.x5),
          LayoutBuilder(
            builder: (context, constraints) {
              final cards = [
                CampusCoreMetricCard(
                  key: const Key('cash-ledger-card'),
                  label: l10n.cashLedgerCash,
                  value: formatMinor(day.ledgerCashMinor, currency: day.currency),
                  helper: day.businessDate,
                  icon: Icons.payments_outlined,
                  tone: CampusCoreTone.info,
                ),
                CampusCoreMetricCard(
                  label: l10n.cashOpeningFloat,
                  value: formatMinor(day.openingFloatMinor, currency: day.currency),
                  helper: '${l10n.cashCounter}: ${day.counterCode}',
                ),
                CampusCoreMetricCard(
                  label: l10n.cashUnlinked,
                  value: '${day.unlinkedCount}',
                  helper: day.unlinkedCount == 0
                      ? l10n.cashUnlinkedHelp
                      : formatMinor(day.unlinkedMinor, currency: day.currency),
                  tone: day.unlinkedCount == 0
                      ? CampusCoreTone.success
                      : CampusCoreTone.warning,
                ),
              ];
              if (constraints.maxWidth < 720) {
                return Column(
                  children: [
                    for (final card in cards) ...[
                      card,
                      const SizedBox(height: CampusCoreSpacing.x3),
                    ],
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final card in cards) ... {
                    Expanded(child: card),
                    const SizedBox(width: CampusCoreSpacing.x3),
                  },
                ],
              );
            },
          ),
          const SizedBox(height: CampusCoreSpacing.x4),
          _expenseCard(context, day, l10n, theme),
          const SizedBox(height: CampusCoreSpacing.x4),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(CampusCoreSpacing.x5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SummaryRow(
                    label: l10n.cashOpeningFloat,
                    value: formatMinor(day.openingFloatMinor, currency: day.currency),
                  ),
                  _SummaryRow(
                    label: l10n.cashLedgerCash,
                    value: formatMinor(day.ledgerCashMinor, currency: day.currency),
                  ),
                  _SummaryRow(
                    label: l10n.cashExpenses,
                    value: _expensesLoaded
                        ? '-${formatMinor(_countedExpensesMinor, currency: day.currency)}'
                        : l10n.cashIncomplete,
                  ),
                  const Divider(height: CampusCoreSpacing.x4),
                  _SummaryRow(
                    key: const Key('cash-to-hand-over'),
                    label: l10n.cashToHandOver,
                    value: _expensesLoaded
                        ? formatMinor(_toHandOverMinor, currency: day.currency)
                        : l10n.cashIncomplete,
                    strong: true,
                  ),
                  const SizedBox(height: CampusCoreSpacing.x2),
                  if (!_expensesLoaded)
                    Padding(
                      padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
                      child: Text(
                        l10n.cashExpensesNotLoaded,
                        key: const Key('cash-expenses-load-error'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: CampusCoreSemantic.of(context).dangerFg,
                        ),
                      ),
                    ),
                  if (day.unlinkedCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
                      child: Text(
                        l10n.cashUnlinkedHelp,
                        key: const Key('cash-unlinked-warning'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: CampusCoreSemantic.of(context).dangerFg,
                        ),
                      ),
                    ),
                  if (_hasPendingExpense)
                    Padding(
                      padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
                      child: Text(
                        l10n.cashExpensePendingClose,
                        key: const Key('cash-expense-pending-warning'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: CampusCoreSemantic.of(context).dangerFg,
                        ),
                      ),
                    ),
                  if (_pendingExpenses.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
                      child: Text(
                        l10n.cashExpenseQueuedBeforeClose,
                        key: const Key('cash-expense-queued-warning'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: CampusCoreSemantic.of(context).dangerFg,
                        ),
                      ),
                    ),
                  FilledButton.icon(
                    key: const Key('cash-close'),
                    onPressed: _busy || !day.isOpen || _hasQueuedClose(day) ? null : _close,
                    icon: const Icon(Icons.lock_outline, size: 18),
                    label: Text(_busy ? l10n.cashClosing : l10n.cashCloseDay),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: CampusCoreSpacing.x3),
            child: Text(
              _error!,
              key: const Key('cash-error'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: CampusCoreSemantic.of(context).dangerFg,
              ),
            ),
          ),
        if (_slip != null) ...[
          const SizedBox(height: CampusCoreSpacing.x5),
          _SlipCard(slip: _slip!),
        ],
        // A closed day can be corrected even when this session did not raise
        // the slip: read the day again and offer the reopen here.
        if (_day != null && !_day!.isOpen) ...[
          if (_slip == null)
            Padding(
              padding: const EdgeInsets.only(top: CampusCoreSpacing.x4),
              child: Text(
                l10n.cashDayClosed,
                key: const Key('cash-day-closed-note'),
                style: theme.textTheme.bodyMedium,
              ),
            ),
          if (widget.permissions.reopen)
            Padding(
              padding: const EdgeInsets.only(top: CampusCoreSpacing.x3),
              child: OutlinedButton.icon(
                key: const Key('cash-reopen'),
                onPressed: _busy ? null : _reopen,
                icon: const Icon(Icons.undo, size: 18),
                label: Text(l10n.cashReopen),
              ),
            ),
        ],
        if (_queuedMessage != null)
          Padding(
            padding: const EdgeInsets.only(top: CampusCoreSpacing.x3),
            child: Text(
              _queuedMessage!,
              key: const Key('cash-queue-note'),
              style: theme.textTheme.bodyMedium,
            ),
          ),
        if (widget.permissions.receive) ...[
          const SizedBox(height: CampusCoreSpacing.x5),
          _verifyCard(context, l10n, theme),
        ],
        const SizedBox(height: CampusCoreSpacing.x5),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(CampusCoreSpacing.x5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) {
                    final heading = Text(
                      l10n.cashQueuedTitle,
                      style: theme.textTheme.titleMedium,
                    );
                    final send = OutlinedButton.icon(
                      key: const Key('cash-queue-send'),
                      onPressed: _busy || (_pending.isEmpty && _pendingExpenses.isEmpty)
                          ? null
                          : _flush,
                      icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                      label: Text(l10n.cashQueuedSend),
                    );
                    if (constraints.maxWidth < 400) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [heading, const SizedBox(height: CampusCoreSpacing.x2), send],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: heading),
                        send,
                      ],
                    );
                  },
                ),
                const SizedBox(height: CampusCoreSpacing.x2),
                if (_pending.isEmpty && _pendingExpenses.isEmpty)
                  Text(l10n.cashQueuedEmpty, key: const Key('cash-queue-empty'))
                else ...[
                  for (final item in _pending)
                    ListTile(
                      key: Key('cash-queue-${item.idempotencyKey}'),
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.schedule_outlined),
                      title: Text('${item.counterCode} · ${item.businessDate}'),
                      subtitle: Text(
                        [
                          formatMinor(item.openingFloatMinor),
                          l10n.cashQueuedAttempts(item.attempts),
                          if (item.lastError.isNotEmpty) item.lastError,
                        ].join(' · '),
                      ),
                    ),
                  if (_pendingExpenses.isNotEmpty) ...[
                    const SizedBox(height: CampusCoreSpacing.x2),
                    Text(l10n.cashExpenseQueueTitle, style: theme.textTheme.titleSmall),
                    for (final item in _pendingExpenses)
                      ListTile(
                        key: Key('cash-expense-queue-${item.idempotencyKey}'),
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.receipt_long_outlined),
                        title: Text(formatMinor(item.amountMinor)),
                        subtitle: Text(
                          [
                            if (item.note.isNotEmpty) item.note,
                            if (item.hasPhotoBytes || item.photoFileId.isNotEmpty)
                              l10n.cashExpensePhotoAttached,
                            l10n.cashQueuedAttempts(item.attempts),
                            if (item.lastError.isNotEmpty) item.lastError,
                          ].join(' · '),
                        ),
                      ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _expenseCard(
    BuildContext context,
    CashDay day,
    AppLocalizations l10n,
    ThemeData theme,
  ) {
    final editable = day.isOpen && !_busy;
    return Card(
      key: const Key('cash-expense-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.cashExpenseTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: CampusCoreSpacing.x2),
            if (_categoryError != null)
              Padding(
                padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
                child: Text(
                  _categoryError!,
                  key: const Key('cash-expense-category-error'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: CampusCoreSemantic.of(context).dangerFg,
                  ),
                ),
              ),
            if (_categories.isEmpty)
              Text(l10n.cashExpenseNoCategory, key: const Key('cash-expense-no-category'))
            else
              DropdownButtonFormField<String>(
                key: const Key('cash-expense-category'),
                initialValue: _categoryId,
                isExpanded: true,
                // The closed field does not ellipsize its menu item, so give it a
                // short label of its own: a long name and cap overflowed at 360 px.
                selectedItemBuilder: (context) => [
                  for (final category in _categories)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(category.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                decoration: InputDecoration(labelText: l10n.cashExpenseCategory),
                items: [
                  for (final category in _categories)
                    DropdownMenuItem(
                      value: category.id,
                      child: Text(
                        category.perEntryCapMinor == null
                            ? category.name
                            : '${category.name} · ${l10n.cashExpenseCap(formatMinor(category.perEntryCapMinor!))}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: editable
                    ? (value) => setState(() => _categoryId = value)
                    : null,
              ),
            const SizedBox(height: CampusCoreSpacing.x2),
            LayoutBuilder(
              builder: (context, constraints) {
                final amount = TextField(
                  key: const Key('cash-expense-amount'),
                  controller: _expenseAmount,
                  enabled: editable,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  decoration: InputDecoration(
                    labelText: l10n.cashExpenseAmount,
                    prefixText: 'PKR ',
                  ),
                );
                final note = TextField(
                  key: const Key('cash-expense-note'),
                  controller: _expenseNote,
                  enabled: editable,
                  decoration: InputDecoration(labelText: l10n.cashExpenseNote),
                );
                if (constraints.maxWidth < 520) {
                  return Column(
                    children: [
                      amount,
                      const SizedBox(height: CampusCoreSpacing.x2),
                      note,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: amount),
                    const SizedBox(width: CampusCoreSpacing.x2),
                    Expanded(flex: 2, child: note),
                  ],
                );
              },
            ),
            const SizedBox(height: CampusCoreSpacing.x1),
            // The prototype's amount chips save typing on a small drawer spend.
            Wrap(
              spacing: CampusCoreSpacing.x2,
              runSpacing: CampusCoreSpacing.x1,
              children: [
                for (final rupees in const [50, 100, 150, 300, 500])
                  ActionChip(
                    key: Key('cash-expense-chip-$rupees'),
                    label: Text('$rupees'),
                    onPressed: editable
                        ? () => setState(() => _expenseAmount.text = '$rupees')
                        : null,
                  ),
              ],
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            if (_needsPhoto) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              Wrap(
                spacing: CampusCoreSpacing.x2,
                runSpacing: CampusCoreSpacing.x1,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    key: const Key('cash-expense-photo'),
                    onPressed: editable && !_photoBusy ? _takePhoto : null,
                    icon: const Icon(Icons.photo_camera_outlined, size: 18),
                    label: Text(
                      _photo == null
                          ? l10n.cashExpensePhotoTake
                          : l10n.cashExpensePhotoRetake,
                    ),
                  ),
                  if (_photo != null)
                    Text(
                      l10n.cashExpensePhotoReady,
                      key: const Key('cash-expense-photo-ready'),
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
            ],
            const SizedBox(height: CampusCoreSpacing.x2),
            FilledButton.icon(
              key: const Key('cash-expense-add'),
              onPressed: editable ? _addExpense : null,
              icon: const Icon(Icons.add, size: 18),
              label: Text(l10n.cashExpenseAdd),
            ),
            if (_expenseStatus != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  _expenseStatus!,
                  key: const Key('cash-expense-status'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            if (_expenses.isNotEmpty) ...[
              const SizedBox(height: CampusCoreSpacing.x3),
              for (final expense in _expenses)
                _ExpenseRow(
                  expense: expense,
                  l10n: l10n,
                  theme: theme,
                  canDecide: widget.permissions.approveExpense &&
                      expense.isPending &&
                      !_busy,
                  onApprove: () => _decideExpense(expense, 'approved'),
                  onReject: () => _decideExpense(expense, 'rejected'),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _verifyCard(BuildContext context, AppLocalizations l10n, ThemeData theme) {
    final semantic = CampusCoreSemantic.of(context);
    return Card(
      key: const Key('cash-verify-card'),
      child: Padding(
        padding: const EdgeInsets.all(CampusCoreSpacing.x5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.cashVerifyTitle, style: theme.textTheme.titleMedium),
            const SizedBox(height: CampusCoreSpacing.x2),
            TextField(
              key: const Key('cash-verify-slip'),
              controller: _verifySlip,
              decoration: InputDecoration(labelText: l10n.cashVerifySlipNo),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            TextField(
              key: const Key('cash-verify-code'),
              controller: _verifyCode,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: l10n.cashVerifyCode),
            ),
            const SizedBox(height: CampusCoreSpacing.x2),
            FilledButton.icon(
              key: const Key('cash-verify'),
              onPressed: _busy ? null : _verify,
              icon: const Icon(Icons.verified_outlined, size: 18),
              label: Text(l10n.cashVerifyAction),
            ),
            if (_codeValid != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  _codeValid! ? l10n.cashVerifyValid : l10n.cashVerifyInvalid,
                  key: const Key('cash-verify-result'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: _codeValid! ? semantic.successFg : semantic.dangerFg,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ExpenseRow extends StatelessWidget {
  const _ExpenseRow({
    required this.expense,
    required this.l10n,
    required this.theme,
    required this.canDecide,
    required this.onApprove,
    required this.onReject,
  });

  final ExpenseEntry expense;
  final AppLocalizations l10n;
  final ThemeData theme;
  final bool canDecide;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final semantic = CampusCoreSemantic.of(context);
    final status = expense.isApproved
        ? l10n.cashExpenseApproved
        : expense.isRejected
            ? l10n.cashExpenseRejected
            : expense.needsApproval
                ? l10n.cashExpenseAwaiting
                : l10n.cashExpenseRecorded;
    final tone = expense.isRejected
        ? semantic.dangerFg
        : expense.isPending
            ? semantic.warningFg
            : semantic.successFg;
    return Container(
      key: Key('cash-expense-${expense.id}'),
      margin: const EdgeInsets.only(bottom: CampusCoreSpacing.x2),
      padding: const EdgeInsets.all(CampusCoreSpacing.x3),
      decoration: BoxDecoration(
        border: Border.all(color: theme.dividerColor),
        borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  expense.categoryLabel,
                  style: theme.textTheme.bodyMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                formatMinor(expense.amountMinor, currency: expense.currency),
                style: theme.textTheme.bodyMedium,
              ),
            ],
          ),
          if (expense.note.isNotEmpty)
            Text(expense.note, style: theme.textTheme.bodySmall),
          Text(status, style: theme.textTheme.bodySmall?.copyWith(color: tone)),
          if (expense.decisionReason.isNotEmpty)
            Text(expense.decisionReason, style: theme.textTheme.bodySmall),
          if (canDecide) ...[
            const SizedBox(height: CampusCoreSpacing.x2),
            Wrap(
              spacing: CampusCoreSpacing.x2,
              children: [
                FilledButton(
                  key: Key('cash-expense-approve-${expense.id}'),
                  onPressed: onApprove,
                  child: Text(l10n.cashExpenseApprove),
                ),
                OutlinedButton(
                  key: Key('cash-expense-reject-${expense.id}'),
                  onPressed: onReject,
                  child: Text(l10n.cashExpenseReject),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// What a reason dialog returned: the reason, and the second person when the
/// action needs one.
class _ReasonResult {
  const _ReasonResult(this.reason, this.approver);

  final String reason;
  final String approver;
}

/// One line of the close summary: a label on the left and a figure on the right.
class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    super.key,
    required this.label,
    required this.value,
    this.strong = false,
  });

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = strong ? theme.textTheme.titleSmall : theme.textTheme.bodyMedium;
    return Padding(
      padding: const EdgeInsets.only(bottom: CampusCoreSpacing.x1),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          Text(value, style: style),
        ],
      ),
    );
  }
}

/// Asks for a short reason and refuses a blank one. A dual-control action also
/// asks for the second person from the active staff of the branch.
class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog({
    super.key,
    required this.title,
    this.body,
    required this.hint,
    this.confirm,
    required this.requiredError,
    this.requiresApprover = false,
    this.approvers = const <CashApprover>[],
  });

  final String title;
  final String? body;
  final String hint;
  final String? confirm;
  final String requiredError;
  final bool requiresApprover;
  final List<CashApprover> approvers;

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final TextEditingController _reason = TextEditingController();
  String? _approver;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _reason.text.trim();
    if (value.length < 4) {
      setState(() => _error = widget.requiredError);
      return;
    }
    final approver = _approver ?? '';
    if (widget.requiresApprover && approver.isEmpty) {
      setState(() => _error = AppLocalizations.of(context).cashReopenApproverRequired);
      return;
    }
    Navigator.of(context).pop(_ReasonResult(value, approver));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.body != null) ...[
              Text(widget.body!),
              const SizedBox(height: CampusCoreSpacing.x3),
            ],
            TextField(
              key: const Key('cash-reason-field'),
              controller: _reason,
              autofocus: true,
              decoration: InputDecoration(labelText: widget.hint),
            ),
            if (widget.requiresApprover) ...[
              const SizedBox(height: CampusCoreSpacing.x2),
              DropdownButtonFormField<String>(
                key: const Key('cash-reopen-approver'),
                initialValue: _approver,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: l10n.cashReopenApprover,
                  helperText: l10n.cashReopenApproverHelp,
                ),
                items: [
                  for (final approver in widget.approvers)
                    DropdownMenuItem(
                      value: approver.id,
                      child: Text(approver.displayName, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) => setState(() {
                  _approver = value;
                  _error = null;
                }),
              ),
            ],
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: CampusCoreSpacing.x2),
                child: Text(
                  _error!,
                  key: const Key('cash-reason-error'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: CampusCoreSemantic.of(context).dangerFg,
                      ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cashInboxCancel),
        ),
        FilledButton(
          key: const Key('cash-reason-confirm'),
          onPressed: _submit,
          child: Text(widget.confirm ?? l10n.actionSave),
        ),
      ],
    );
  }
}

class _SlipCard extends StatelessWidget {
  const _SlipCard({required this.slip});

  final HandoverSlip slip;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final voted = CampusCoreSemantic.of(context);
    return Container(
      key: const Key('cash-slip'),
      width: double.infinity,
      padding: const EdgeInsets.all(CampusCoreSpacing.x5),
      decoration: BoxDecoration(
        color: voted.successBg,
        borderRadius: BorderRadius.circular(CampusCoreRadius.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.check_circle_outline, size: 20),
              const SizedBox(width: CampusCoreSpacing.x2),
              Expanded(
                child: Text('${l10n.cashSlip} ${slip.slipNo}', style: theme.textTheme.titleMedium),
              ),
              CampusCoreStatusPill(
                label: l10n.cashTotalHandover,
                tone: CampusCoreTone.success,
              ),
            ],
          ),
          const SizedBox(height: CampusCoreSpacing.x2),
          Text(
            formatMinor(slip.totalMinor, currency: slip.currency),
            style: theme.textTheme.headlineSmall,
          ),
          Text(
            '${slip.counterCode} · ${slip.businessDate}',
            style: theme.textTheme.bodySmall,
          ),
          if (slip.verificationCode.isNotEmpty) ...[
            const SizedBox(height: CampusCoreSpacing.x4),
            Text(l10n.cashCodeTitle, style: theme.textTheme.titleSmall),
            const SizedBox(height: CampusCoreSpacing.x1),
            SelectableText(
              slip.verificationCode,
              key: const Key('cash-code'),
              style: theme.textTheme.headlineMedium?.copyWith(
                letterSpacing: 4,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: CampusCoreSpacing.x1),
            Text(l10n.cashCodeOnce, style: theme.textTheme.bodySmall),
          ],
        ],
      ),
    );
  }
}
