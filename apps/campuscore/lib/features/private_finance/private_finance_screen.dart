import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'private_finance_crypto.dart';
import 'private_finance_data_source.dart';
import 'private_finance_engine.dart';
import 'private_finance_models.dart';
import 'private_finance_repository.dart';

/// Owner private finance screen (FAM-24: PF-05..PF-14). It opens with a lock
/// screen, never shows plaintext while locked, auto-locks on inactivity and
/// keeps the assistant, forecast and exports on the device.
class PrivateFinanceScreen extends StatefulWidget {
  const PrivateFinanceScreen({
    super.key,
    required this.repository,
    this.branchId = '',
    this.canApproveDraw = false,
  });

  final PrivateFinanceRepository repository;
  final String branchId;
  final bool canApproveDraw;

  @override
  State<PrivateFinanceScreen> createState() => _PrivateFinanceScreenState();
}

class _PrivateFinanceScreenState extends State<PrivateFinanceScreen> {
  final _pin = TextEditingController();
  final _recovery = TextEditingController();
  final _question = TextEditingController();
  final _expenseAmount = TextEditingController();
  final _expenseNote = TextEditingController();
  final _budgetAmount = TextEditingController();
  final _billName = TextEditingController();
  final _billAmount = TextEditingController();
  final _exportPassword = TextEditingController();
  final _importName = TextEditingController();
  final _importContent = TextEditingController();
  final _sharePhone = TextEditingController();
  final _drawAmount = TextEditingController();
  final _drawPurpose = TextEditingController();
  final _newPin = TextEditingController();
  final _loanPerson = TextEditingController();
  final _loanAmount = TextEditingController();
  final _goalName = TextEditingController();
  final _goalTarget = TextEditingController();
  final _charityAmount = TextEditingController();
  final _charityReceipt = TextEditingController();
  final _charityNote = TextEditingController();
  final _rotateRecovery = TextEditingController();
  final _biometricPin = TextEditingController();
  final Map<String, TextEditingController> _repayControllers =
      <String, TextEditingController>{};
  final Map<String, TextEditingController> _goalContribControllers =
      <String, TextEditingController>{};

  TextEditingController _itemController(
    Map<String, TextEditingController> map,
    String id,
  ) => map.putIfAbsent(id, TextEditingController.new);

  Timer? _autoLockTimer;
  bool _ready = false;
  bool _busy = false;
  bool _showRecovery = false;
  String _message = '';
  String _category = 'groceries';
  String _goalKind = 'savings';
  String _drawDirection = 'draw';
  String _shareRole = 'view';
  bool _phoneVerified = false;
  bool _delayIncome = false;
  AssistantAnswer? _assistantAnswer;
  List<OwnerDrawRequest> _drawRequests = const <OwnerDrawRequest>[];
  List<OwnerDraw> _draws = const <OwnerDraw>[];
  PasswordExport? _lastExport;
  String _savedExportPath = '';
  ImportOutcome? _lastImport;
  HouseholdShare? _lastShare;

  PrivateFinanceRepository get repo => widget.repository;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    await repo.restore();
    if (mounted) setState(() => _ready = true);
    _resetAutoLock();
  }

  @override
  void dispose() {
    _autoLockTimer?.cancel();
    _pin.dispose();
    _recovery.dispose();
    _question.dispose();
    _expenseAmount.dispose();
    _expenseNote.dispose();
    _budgetAmount.dispose();
    _billName.dispose();
    _billAmount.dispose();
    _exportPassword.dispose();
    _importName.dispose();
    _importContent.dispose();
    _sharePhone.dispose();
    _drawAmount.dispose();
    _drawPurpose.dispose();
    _newPin.dispose();
    _loanPerson.dispose();
    _loanAmount.dispose();
    _goalName.dispose();
    _goalTarget.dispose();
    _charityAmount.dispose();
    _charityReceipt.dispose();
    _charityNote.dispose();
    _rotateRecovery.dispose();
    _biometricPin.dispose();
    for (final c in _repayControllers.values) {
      c.dispose();
    }
    for (final c in _goalContribControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _resetAutoLock() {
    _autoLockTimer?.cancel();
    if (!repo.isUnlocked) return;
    _autoLockTimer = Timer(repo.autoLock, () {
      if (!mounted) return;
      unawaited(repo.lock());
      if (mounted) setState(() => _message = 'Locked after inactivity.');
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = '';
    });
    try {
      await action();
      _resetAutoLock();
    } on PrivateFinanceException catch (e) {
      _message = e.message;
    } on VaultUnlockException catch (e) {
      _message = e.message;
    } catch (_) {
      _message = 'The request could not be completed.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Private finance'),
        actions: [
          if (repo.isUnlocked)
            IconButton(
              key: const Key('pf-lock'),
              tooltip: 'Lock vault',
              icon: const Icon(Icons.lock_outline),
              onPressed: () async {
                await repo.lock();
                if (mounted) setState(() => _message = '');
              },
            ),
        ],
      ),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _resetAutoLock,
        child: !_ready
            ? const Center(child: CircularProgressIndicator())
            : repo.isUnlocked
            ? _buildUnlocked(context)
            : _buildLock(context),
      ),
    );
  }

  Widget _buildLock(BuildContext context) {
    final hasVault = repo.hasVault;
    if (!hasVault) {
      return ListView(
        key: const Key('pf-create'),
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Create your private vault',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          const Text(
            'It stays encrypted on this device and syncs only as ciphertext. School staff and platform admins cannot read it.',
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('pf-new-pin'),
            controller: _pin,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'PIN (at least 4 characters)',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('pf-new-recovery'),
            controller: _recovery,
            decoration: const InputDecoration(
              labelText: 'Recovery code (at least 8 characters)',
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Keep the recovery code offline. If you forget both the PIN and the recovery code, the vault cannot be opened.',
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('pf-create-button'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await repo.createVault(
                      pin: _pin.text,
                      recoveryCode: _recovery.text,
                    );
                    _finishUnlock();
                  }),
            child: const Text('Create vault'),
          ),
          if (_message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_message, key: const Key('pf-message')),
            ),
        ],
      );
    }
    return ListView(
      key: const Key('pf-lock'),
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Private finance is locked',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        const Text('No balance, entry or note is shown while locked.'),
        const SizedBox(height: 16),
        if (!_showRecovery) ...[
          TextField(
            key: const Key('pf-pin'),
            controller: _pin,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'PIN'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('pf-unlock-button'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await repo.unlock(_pin.text);
                    _finishUnlock();
                  }),
            child: const Text('Unlock'),
          ),
          if (repo.biometricEnabled) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              key: const Key('pf-unlock-biometric'),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      await repo.unlockWithBiometrics();
                      _finishUnlock();
                    }),
              child: const Text('Unlock with biometrics'),
            ),
          ],
          TextButton(
            key: const Key('pf-show-recovery'),
            onPressed: () => setState(() => _showRecovery = true),
            child: const Text('Forgot PIN? Use recovery code'),
          ),
        ] else ...[
          TextField(
            key: const Key('pf-recovery'),
            controller: _recovery,
            decoration: const InputDecoration(labelText: 'Recovery code'),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('pf-new-pin'),
            controller: _newPin,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'New PIN (optional)'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            key: const Key('pf-recover-button'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await repo.recoverWithCode(
                      _recovery.text,
                      newPin: _newPin.text.trim().isEmpty ? null : _newPin.text,
                    );
                    _finishUnlock();
                  }),
            child: const Text('Recover vault'),
          ),
          TextButton(
            onPressed: () => setState(() => _showRecovery = false),
            child: const Text('Back to PIN'),
          ),
        ],
        if (repo.isLockedOut)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              'Too many wrong PIN attempts. Try again later or use the recovery code.',
              key: const Key('pf-lockout'),
            ),
          ),
        if (_message.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_message, key: const Key('pf-message')),
          ),
      ],
    );
  }

  void _finishUnlock() {
    _pin.clear();
    _recovery.clear();
    _newPin.clear();
    _biometricPin.clear();
    _rotateRecovery.clear();
    _savedExportPath = '';
    _message = '';
    _assistantAnswer = null;
    if (mounted) setState(() {});
  }

  Widget _buildUnlocked(BuildContext context) {
    final engine = repo.engine;
    final now = engine.now;
    final forecast = engine.forecast(
      delayedIncomeIds: _delayIncome
          ? _expectedIncomeIds(engine)
          : const <String>{},
    );
    final budgets = engine.budgetStatus();
    final bills = engine.unpaidBills(days: 30);
    final loans = engine.loans();
    final goals = engine.goals();
    final charity = engine.charityLog();
    final shares = repo.householdMembers();
    final monthExpenses = engine.spentByCategory(month: now);

    return ListView(
      key: const Key('pf-dashboard'),
      padding: const EdgeInsets.all(16),
      children: [
        if (_message.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_message, key: const Key('pf-message')),
          ),
        if (repo.pendingCount > 0 || repo.lastSyncError != null)
          Card(
            key: const Key('pf-sync-card'),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                repo.pendingCount > 0
                    ? '${repo.pendingCount} change(s) saved in the vault and waiting to sync.'
                    : 'Sync: ${repo.lastSyncError}',
                key: const Key('pf-sync-status'),
              ),
            ),
          ),
        _card('Vault security', <Widget>[
          const Text(
            'Key material stays in the OS secure store. A wiped device loses access immediately.',
          ),
          const SizedBox(height: 8),
          TextField(
            key: const Key('pf-rotate-recovery-input'),
            controller: _rotateRecovery,
            decoration: const InputDecoration(
              labelText: 'New recovery code (at least 8 characters)',
            ),
          ),
          TextButton(
            key: const Key('pf-rotate-recovery'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await repo.rotateRecoveryCode(_rotateRecovery.text.trim());
                    _rotateRecovery.clear();
                    _message =
                        'Recovery code rotated. The old code no longer works.';
                  }),
            child: const Text('Rotate recovery code'),
          ),
          const Divider(),
          if (repo.biometricEnabled) ...[
            const Text('Biometric unlock is on for this device.'),
            TextButton(
              key: const Key('pf-bio-disable'),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      await repo.disableBiometricUnlock();
                      _message = 'Biometric unlock disabled.';
                    }),
              child: const Text('Disable biometric unlock'),
            ),
          ] else ...[
            TextField(
              key: const Key('pf-bio-pin'),
              controller: _biometricPin,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'PIN to enable biometric unlock',
              ),
            ),
            TextButton(
              key: const Key('pf-bio-enable'),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      await repo.enableBiometricUnlock(_biometricPin.text);
                      _biometricPin.clear();
                      _message = 'Biometric unlock enabled for this device.';
                    }),
              child: const Text('Enable biometric unlock'),
            ),
          ],
          const Divider(),
          TextButton(
            key: const Key('pf-devices-refresh'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    await repo.loadDevices();
                    _message = repo.remoteWiped
                        ? 'This device was wiped by the vault owner.'
                        : 'Devices refreshed.';
                  }),
            child: const Text('Refresh devices'),
          ),
          if (repo.devices.isEmpty) const Text('No devices loaded yet.'),
          for (final d in repo.devices)
            ListTile(
              key: Key('pf-device-${d.deviceId}'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${d.deviceName.isEmpty ? d.deviceId : d.deviceName}${d.deviceId == repo.deviceId ? ' (this device)' : ''}',
              ),
              subtitle: Text(d.state),
              trailing: d.isWiped
                  ? null
                  : TextButton(
                      key: Key('pf-device-wipe-${d.deviceId}'),
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              await repo.wipeDevice(d.deviceId);
                              _message = repo.remoteWiped
                                  ? 'This device was wiped. Its local key was erased.'
                                  : 'Device wiped. It can no longer open the vault.';
                            }),
                      child: const Text('Wipe'),
                    ),
            ),
        ]),
        _card('Net worth', <Widget>[
          Text(
            '${formatMinor(engine.netWorthMinor())} tracked',
            key: const Key('pf-net-worth'),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600),
          ),
          Text(
            'Income this month ${formatMinor(engine.incomeTotal(month: now))} · Spent ${formatMinor(engine.spentTotal(month: now))}',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              Chip(
                label: Text('Today ${formatMinor(forecast.safeTodayMinor)}'),
              ),
              Chip(
                label: Text('This week ${formatMinor(forecast.safeWeekMinor)}'),
              ),
              Chip(
                label: Text(
                  'This month ${formatMinor(forecast.safeMonthMinor)}',
                ),
              ),
              Chip(
                label: Text(
                  'Runway ${forecast.runwayDays == 999 ? 'steady' : '${forecast.runwayDays} days'}',
                ),
              ),
            ],
          ),
          for (var i = 0; i < forecast.warnings.length; i++)
            Text(
              forecast.warnings[i],
              key: Key('pf-forecast-warning-$i'),
              style: const TextStyle(color: Colors.red),
            ),
          SwitchListTile(
            key: const Key('pf-what-if-delay'),
            contentPadding: EdgeInsets.zero,
            title: const Text('What if expected income is delayed 7 days?'),
            value: _delayIncome,
            onChanged: (v) => setState(() => _delayIncome = v),
          ),
        ]),
        _card('Add expense', <Widget>[
          TextField(
            key: const Key('pf-expense-amount'),
            controller: _expenseAmount,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Amount in Rs'),
          ),
          TextField(
            key: const Key('pf-expense-note'),
            controller: _expenseNote,
            decoration: const InputDecoration(labelText: 'Note'),
          ),
          const SizedBox(height: 8),
          DropdownButton<String>(
            key: const Key('pf-expense-category'),
            value: _category,
            isExpanded: true,
            items: [
              for (final c in kFinCategories)
                DropdownMenuItem(value: c, child: Text(c)),
            ],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('pf-add-expense'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final major = num.tryParse(_expenseAmount.text.trim());
                    if (major == null)
                      throw const PrivateFinanceException(
                        'invalid_request',
                        'Enter an amount.',
                      );
                    await repo.addExpense(
                      amountMinor: (major * 100).round(),
                      category: _category,
                      note: _expenseNote.text.trim(),
                    );
                    _expenseAmount.clear();
                    _expenseNote.clear();
                    _message = 'Expense saved in the vault.';
                  }),
            child: const Text('Save expense'),
          ),
        ]),
        _card('Spending by category', <Widget>[
          if (monthExpenses.isEmpty) const Text('No spending this month yet.'),
          for (final entry in monthExpenses.entries)
            Text('${entry.key}: ${formatMinor(entry.value)}'),
        ]),
        _card('Budgets and alerts', <Widget>[
          if (budgets.isEmpty)
            const Text('No budget yet. Add a limit for a category.'),
          for (final b in budgets)
            ListTile(
              key: Key('pf-budget-${b.category}'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${b.category}: ${formatMinor(b.spentMinor)} of ${formatMinor(b.limitMinor)}',
              ),
              subtitle: Text(
                b.over
                    ? 'Over budget by ${formatMinor(-b.remainingMinor)}'
                    : b.warning
                    ? 'Near limit: ${formatMinor(b.remainingMinor)} left'
                    : '${formatMinor(b.remainingMinor)} left · suggested ${formatMinor(b.suggestedMinor)}',
              ),
            ),
          DropdownButton<String>(
            key: const Key('pf-budget-category'),
            value: _category,
            isExpanded: true,
            items: [
              for (final c in kFinCategories)
                DropdownMenuItem(value: c, child: Text(c)),
            ],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          TextField(
            key: const Key('pf-budget-amount'),
            controller: _budgetAmount,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Monthly limit in Rs'),
          ),
          TextButton(
            key: const Key('pf-save-budget'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final major = num.tryParse(_budgetAmount.text.trim());
                    if (major == null)
                      throw const PrivateFinanceException(
                        'invalid_request',
                        'Enter a budget amount.',
                      );
                    await repo.upsertBudget(
                      category: _category,
                      limitMinor: (major * 100).round(),
                    );
                    _message = 'Budget saved.';
                  }),
            child: const Text('Save budget'),
          ),
        ]),
        _card('Bills and reminders', <Widget>[
          if (bills.isEmpty) const Text('No unpaid bills in the next 30 days.'),
          for (final bill in bills)
            ListTile(
              key: Key('pf-bill-${bill.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${bill.note.isEmpty ? bill.category : bill.note} · ${formatMinor(bill.amountMinor)}',
              ),
              subtitle: Text(
                'Due ${engine.billDueDate(bill).toIso8601String().substring(0, 10)}${_dueSoon(engine, bill, now) ? ' · due soon' : ''}',
              ),
              trailing: TextButton(
                key: Key('pf-pay-${bill.id}'),
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        await repo.markBillPaid(bill.id);
                        _message = 'Bill marked paid and expense added.';
                      }),
                child: const Text('Mark paid'),
              ),
            ),
          TextField(
            key: const Key('pf-bill-name'),
            controller: _billName,
            decoration: const InputDecoration(labelText: 'Bill name'),
          ),
          TextField(
            key: const Key('pf-bill-amount'),
            controller: _billAmount,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Amount in Rs'),
          ),
          TextButton(
            key: const Key('pf-add-bill'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final major = num.tryParse(_billAmount.text.trim());
                    if (major == null || _billName.text.trim().isEmpty)
                      throw const PrivateFinanceException(
                        'invalid_request',
                        'Enter a bill name and amount.',
                      );
                    await repo.addBill(
                      name: _billName.text.trim(),
                      amountMinor: (major * 100).round(),
                      dueOn: now.add(const Duration(days: 3)),
                    );
                    _billName.clear();
                    _billAmount.clear();
                    _message = 'Bill added.';
                  }),
            child: const Text('Add bill'),
          ),
        ]),
        _card('Loans', <Widget>[
          if (loans.isEmpty)
            const Text(
              'No loans recorded. Loans are interest-free by default.',
            ),
          for (final loan in loans)
            ListTile(
              key: Key('pf-loan-${loan.record.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${loan.person} · ${loan.direction == 'given' ? 'given' : 'taken'} · balance ${formatMinor(loan.balanceMinor)}',
              ),
              subtitle: Text(
                loan.disputeNote.isEmpty
                    ? (loan.statementSent
                          ? 'Statement sent (locked)'
                          : 'No statement sent')
                    : 'Dispute note: ${loan.disputeNote}',
              ),
              trailing: TextButton(
                key: Key('pf-loan-statement-${loan.record.id}'),
                onPressed: _busy
                    ? null
                    : () => _run(() async {
                        final result = await repo.sendLoanStatement(
                          loan.record.id,
                        );
                        _message = result.alreadySent
                            ? 'Statement already sent; it cannot be edited.'
                            : 'Statement prepared: ${result.fingerprint}';
                      }),
                child: const Text('Statement'),
              ),
            ),
          for (final loan in loans)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: Key('pf-repay-amount-${loan.record.id}'),
                      controller: _itemController(
                        _repayControllers,
                        loan.record.id,
                      ),
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Repayment in Rs',
                      ),
                    ),
                  ),
                  TextButton(
                    key: Key('pf-repay-${loan.record.id}'),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            final major = num.tryParse(
                              _itemController(
                                _repayControllers,
                                loan.record.id,
                              ).text.trim(),
                            );
                            if (major == null)
                              throw const PrivateFinanceException(
                                'invalid_request',
                                'Enter a repayment amount.',
                              );
                            await repo.repayLoan(
                              loan.record.id,
                              (major * 100).round(),
                            );
                            _itemController(
                              _repayControllers,
                              loan.record.id,
                            ).clear();
                            _message = 'Loan repayment recorded.';
                          }),
                    child: const Text('Repay'),
                  ),
                ],
              ),
            ),
          TextField(
            key: const Key('pf-loan-person'),
            controller: _loanPerson,
            decoration: const InputDecoration(labelText: 'Person'),
          ),
          TextField(
            key: const Key('pf-loan-amount'),
            controller: _loanAmount,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Loan amount in Rs'),
          ),
          TextButton(
            key: const Key('pf-add-loan'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final major = num.tryParse(_loanAmount.text.trim());
                    if (major == null || _loanPerson.text.trim().isEmpty)
                      throw const PrivateFinanceException(
                        'invalid_request',
                        'Enter a person and amount.',
                      );
                    await repo.addLoan(
                      person: _loanPerson.text.trim(),
                      amountMinor: (major * 100).round(),
                    );
                    _loanPerson.clear();
                    _loanAmount.clear();
                    _message = 'Loan added.';
                  }),
            child: const Text('Add loan'),
          ),
        ]),
        _card('Goals, zakat and charity', <Widget>[
          for (final g in goals) ...[
            Text(
              '${g.name}: ${formatMinor(g.savedMinor)} of ${formatMinor(g.targetMinor)}${g.projectedDate != null ? ' · projected ${g.projectedDate!.toIso8601String().substring(0, 10)}' : ''}',
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: Key('pf-goal-contribution-${g.record.id}'),
                      controller: _itemController(
                        _goalContribControllers,
                        g.record.id,
                      ),
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Contribution in Rs',
                      ),
                    ),
                  ),
                  TextButton(
                    key: Key('pf-contribute-goal-${g.record.id}'),
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            final major = num.tryParse(
                              _itemController(
                                _goalContribControllers,
                                g.record.id,
                              ).text.trim(),
                            );
                            if (major == null)
                              throw const PrivateFinanceException(
                                'invalid_request',
                                'Enter a contribution amount.',
                              );
                            await repo.contributeGoal(
                              g.record.id,
                              (major * 100).round(),
                            );
                            _itemController(
                              _goalContribControllers,
                              g.record.id,
                            ).clear();
                            _message = 'Goal contribution saved.';
                          }),
                    child: const Text('Contribute'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 6),
          DropdownButton<String>(
            key: const Key('pf-goal-kind'),
            value: _goalKind,
            items: const [
              DropdownMenuItem(value: 'savings', child: Text('Savings goal')),
              DropdownMenuItem(value: 'hajj', child: Text('Hajj goal')),
            ],
            onChanged: (v) => setState(() => _goalKind = v ?? _goalKind),
          ),
          TextField(
            key: const Key('pf-goal-name'),
            controller: _goalName,
            decoration: const InputDecoration(labelText: 'Goal name'),
          ),
          TextField(
            key: const Key('pf-goal-target'),
            controller: _goalTarget,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Target in Rs'),
          ),
          TextButton(
            key: const Key('pf-add-goal'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final major = num.tryParse(_goalTarget.text.trim());
                    if (major == null || _goalName.text.trim().isEmpty)
                      throw const PrivateFinanceException(
                        'invalid_request',
                        'Enter a goal name and target.',
                      );
                    await repo.addGoal(
                      name: _goalName.text.trim(),
                      targetMinor: (major * 100).round(),
                      monthlyContributionMinor: 500000,
                      goalKind: _goalKind,
                    );
                    _goalName.clear();
                    _goalTarget.clear();
                    _message = 'Goal added.';
                  }),
            child: const Text('Add goal'),
          ),
          const Divider(),
          const Text(
            'Zakat calculator (uses your own nisab and rate; not a ruling)',
          ),
          Builder(
            builder: (context) {
              final z = PrivateFinanceEngine.zakat(
                cashMinor: engine.netWorthMinor(),
                otherAssetsMinor: 0,
                liabilitiesMinor: 0,
                nisabMinor: 20000000,
                rateBps: 250,
              );
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  'Zakat estimate: ${formatMinor(z.dueMinor)}${z.belowNisab ? ' (below nisab)' : ''}',
                  key: const Key('pf-zakat'),
                ),
              );
            },
          ),
          Text('Charity receipts logged: ${charity.length}'),
          for (final c in charity)
            Text(
              '${c.meta['receiptNo'] ?? ''} · ${formatMinor(c.amountMinor)}${c.note.isEmpty ? '' : ' · ${c.note}'}',
            ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('pf-charity-amount'),
            controller: _charityAmount,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Charity amount in Rs'),
          ),
          TextField(
            key: const Key('pf-charity-receipt'),
            controller: _charityReceipt,
            decoration: const InputDecoration(labelText: 'Receipt number'),
          ),
          TextField(
            key: const Key('pf-charity-note'),
            controller: _charityNote,
            decoration: const InputDecoration(labelText: 'Charity note'),
          ),
          TextButton(
            key: const Key('pf-add-charity'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final major = num.tryParse(_charityAmount.text.trim());
                    if (major == null)
                      throw const PrivateFinanceException(
                        'invalid_request',
                        'Enter a charity amount.',
                      );
                    await repo.addCharity(
                      amountMinor: (major * 100).round(),
                      receiptNo: _charityReceipt.text.trim(),
                      note: _charityNote.text.trim(),
                    );
                    _charityAmount.clear();
                    _charityReceipt.clear();
                    _charityNote.clear();
                    _message = 'Charity receipt saved in the vault.';
                  }),
            child: const Text('Add charity receipt'),
          ),
        ]),
        _card('Private assistant', <Widget>[
          const Text(
            'Answers come from your own entries only. No tax or investment advice. Nothing is sent to school logs.',
          ),
          TextField(
            key: const Key('pf-assistant-question'),
            controller: _question,
            decoration: const InputDecoration(
              labelText: 'Ask about your spending, bills or safe to spend',
            ),
          ),
          TextButton(
            key: const Key('pf-assistant-ask'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    _assistantAnswer = repo.askAssistant(_question.text);
                    _message =
                        'Assistant questions asked on this device: ${repo.assistantQuestionCount}';
                  }),
            child: const Text('Ask'),
          ),
          if (_assistantAnswer != null)
            Column(
              key: const Key('pf-assistant-answer'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_assistantAnswer!.text),
                if (_assistantAnswer!.citations.isNotEmpty)
                  Text(
                    'Sources: ${_assistantAnswer!.citations.length} vault entr(ies)',
                  ),
                if (_assistantAnswer!.disclaimer.isNotEmpty)
                  Text(_assistantAnswer!.disclaimer),
              ],
            ),
        ]),
        _card('Statements and exports', <Widget>[
          const Text(
            'Exports are password protected and watermarked. Export history stays in this vault only.',
          ),
          TextField(
            key: const Key('pf-export-password'),
            controller: _exportPassword,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Export password'),
          ),
          TextButton(
            key: const Key('pf-export'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final export = await repo.exportStatement(
                      password: _exportPassword.text,
                      from: DateTime.utc(now.year, now.month - 1, 1),
                      to: now,
                    );
                    _lastExport = export;
                    _message =
                        'Export ready: ${export.fileName} (${export.format}).';
                  }),
            child: const Text('Create encrypted statement'),
          ),
          if (_lastExport != null) ...[
            Text(
              'Watermark: ${_lastExport!.watermark}',
              key: const Key('pf-export-result'),
            ),
            TextButton(
              key: const Key('pf-export-save'),
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final path = await repo.saveStatementExport(_lastExport!);
                      _savedExportPath = path;
                      _message = 'Encrypted export saved.';
                    }),
              child: const Text('Save encrypted export to file'),
            ),
            if (_savedExportPath.isNotEmpty)
              Text(
                'Saved to: $_savedExportPath',
                key: const Key('pf-export-saved-path'),
              ),
          ],
          const Divider(),
          const Text('Import CSV or simple PDF statement'),
          TextField(
            key: const Key('pf-import-name'),
            controller: _importName,
            decoration: const InputDecoration(
              labelText: 'File name (e.g. statement.csv)',
            ),
          ),
          TextField(
            key: const Key('pf-import-content'),
            controller: _importContent,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Paste statement content',
            ),
          ),
          TextButton(
            key: const Key('pf-import'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final outcome = await repo.importStatement(
                      fileName: _importName.text.trim().isEmpty
                          ? 'statement.csv'
                          : _importName.text.trim(),
                      content: _importContent.text,
                    );
                    _lastImport = outcome;
                    _message =
                        'Imported ${outcome.imported.length}, matched ${outcome.matchedCount}, ambiguous ${outcome.ambiguous.length}, missing ${outcome.missingRecordIds.length}.';
                  }),
            child: const Text('Import statement'),
          ),
          if (_lastImport != null)
            Text(_message, key: const Key('pf-import-result')),
        ]),
        _card('Household sharing', <Widget>[
          const Text(
            'Each invitation gives scoped access to chosen accounts or categories. Changes are visible only to you in this vault.',
          ),
          for (final s in shares)
            Column(
              key: Key('pf-share-${s.shareId}'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${s.phone} · ${s.role} · ${s.accounts.isEmpty ? 'all accounts' : s.accounts.join(', ')}',
                ),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButton<String>(
                        key: Key('pf-share-role-${s.shareId}'),
                        value: s.role,
                        isExpanded: true,
                        items: const [
                          DropdownMenuItem(
                            value: 'view',
                            child: Text('View only'),
                          ),
                          DropdownMenuItem(
                            value: 'contribute',
                            child: Text('Contribute'),
                          ),
                        ],
                        onChanged: _busy
                            ? null
                            : (v) => _run(() async {
                                if (v == null || v == s.role) return;
                                await repo.setHouseholdRole(
                                  shareId: s.shareId,
                                  role: v,
                                );
                                _message = 'Household role updated.';
                              }),
                      ),
                    ),
                    TextButton(
                      key: Key('pf-share-remove-${s.shareId}'),
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              await repo.removeHouseholdMember(s.shareId);
                              _message = 'Household member removed.';
                            }),
                      child: const Text('Remove'),
                    ),
                  ],
                ),
              ],
            ),
          TextField(
            key: const Key('pf-share-phone'),
            controller: _sharePhone,
            decoration: const InputDecoration(labelText: 'Phone number'),
          ),
          DropdownButton<String>(
            key: const Key('pf-share-role'),
            value: _shareRole,
            items: const [
              DropdownMenuItem(value: 'view', child: Text('View only')),
              DropdownMenuItem(value: 'contribute', child: Text('Contribute')),
            ],
            onChanged: (v) => setState(() => _shareRole = v ?? _shareRole),
          ),
          CheckboxListTile(
            key: const Key('pf-share-verified'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Phone verified'),
            value: _phoneVerified,
            onChanged: (v) => setState(() => _phoneVerified = v ?? false),
          ),
          TextButton(
            key: const Key('pf-share-invite'),
            onPressed: _busy
                ? null
                : () => _run(() async {
                    final share = await repo.inviteHouseholdMember(
                      phone: _sharePhone.text,
                      role: _shareRole,
                      phoneVerified: _phoneVerified,
                    );
                    _lastShare = share;
                    _sharePhone.clear();
                    _message =
                        'Household member invited. Access log entries: ${repo.householdAccessLog().length}.';
                  }),
            child: const Text('Invite household member'),
          ),
          if (_lastShare != null)
            Text(
              'Share id: ${_lastShare!.shareId}',
              key: const Key('pf-share-result'),
            ),
        ]),
        _card('Owner draw bridge', <Widget>[
          const Text(
            'The school sees only the amount, direction, purpose and an opaque vault reference. A second person must approve it in the school books.',
          ),
          DropdownButton<String>(
            key: const Key('pf-draw-direction'),
            value: _drawDirection,
            items: const [
              DropdownMenuItem(value: 'draw', child: Text('Owner draw')),
              DropdownMenuItem(
                value: 'loan_to_school',
                child: Text('Loan to school'),
              ),
              DropdownMenuItem(
                value: 'repayment',
                child: Text('Repayment received'),
              ),
            ],
            onChanged: (v) =>
                setState(() => _drawDirection = v ?? _drawDirection),
          ),
          TextField(
            key: const Key('pf-draw-amount'),
            controller: _drawAmount,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Amount in Rs'),
          ),
          TextField(
            key: const Key('pf-draw-purpose'),
            controller: _drawPurpose,
            decoration: const InputDecoration(labelText: 'Purpose'),
          ),
          TextButton(
            key: const Key('pf-draw-request'),
            onPressed: _busy || widget.branchId.isEmpty
                ? null
                : () => _run(() async {
                    final major = num.tryParse(_drawAmount.text.trim());
                    if (major == null)
                      throw const PrivateFinanceException(
                        'invalid_request',
                        'Enter an amount.',
                      );
                    final request = await repo.requestOwnerDraw(
                      branchId: widget.branchId,
                      direction: _drawDirection,
                      amountMinor: (major * 100).round(),
                      purpose: _drawPurpose.text.trim(),
                    );
                    _drawAmount.clear();
                    _drawPurpose.clear();
                    _message =
                        'Owner draw request created (${request.status}). A second person must approve it.';
                  }),
            child: const Text('Request owner draw'),
          ),
          TextButton(
            key: const Key('pf-draw-refresh'),
            onPressed: _busy || widget.branchId.isEmpty
                ? null
                : () => _run(() async {
                    final requests = await repo.listDrawRequests(
                      widget.branchId,
                    );
                    final draws = await repo.listDraws(widget.branchId);
                    setState(() {
                      _drawRequests = requests;
                      _draws = draws;
                    });
                  }),
            child: const Text('Refresh school owner draws'),
          ),
          for (final r in _drawRequests)
            ListTile(
              key: Key('pf-draw-request-${r.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                '${r.direction} · ${formatMinor(r.amountMinor)} · ${r.status}',
              ),
              subtitle: Text(r.purpose),
              trailing: widget.canApproveDraw && r.status == 'pending'
                  ? Wrap(
                      children: [
                        TextButton(
                          key: Key('pf-draw-approve-${r.id}'),
                          onPressed: _busy
                              ? null
                              : () => _run(
                                  () async => await repo
                                      .approveDraw(
                                        r.id,
                                        branchId: widget.branchId,
                                      )
                                      .then((_) {}),
                                ),
                          child: const Text('Approve'),
                        ),
                        TextButton(
                          key: Key('pf-draw-reject-${r.id}'),
                          onPressed: _busy
                              ? null
                              : () => _run(
                                  () async => await repo
                                      .rejectDraw(
                                        r.id,
                                        branchId: widget.branchId,
                                      )
                                      .then((_) {}),
                                ),
                          child: const Text('Reject'),
                        ),
                      ],
                    )
                  : null,
            ),
          for (final d in _draws)
            Text(
              'Posted ${d.direction} ${formatMinor(d.amountMinor)} · ${d.purpose}',
            ),
        ]),
      ],
    );
  }

  bool _dueSoon(
    PrivateFinanceEngine engine,
    PrivateRecord bill,
    DateTime now,
  ) => engine.billDueDate(bill).difference(now).inDays <= 7;

  Set<String> _expectedIncomeIds(PrivateFinanceEngine engine) => engine
      .ofKind('income')
      .where((r) => r.meta['expected'] == true)
      .map((r) => r.id)
      .toSet();

  Widget _card(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          ...children,
        ],
      ),
    ),
  );
}
