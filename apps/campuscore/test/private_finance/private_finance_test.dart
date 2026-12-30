import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/features/private_finance/private_finance_crypto.dart';
import 'package:campuscore_app/features/private_finance/private_finance_data_source.dart';
import 'package:campuscore_app/features/private_finance/private_finance_engine.dart';
import 'package:campuscore_app/features/private_finance/private_finance_local_store.dart';
import 'package:campuscore_app/features/private_finance/private_finance_models.dart';
import 'package:campuscore_app/features/private_finance/private_finance_repository.dart';
import 'package:campuscore_app/features/private_finance/private_finance_screen.dart';
import 'package:campuscore_app/features/private_finance/private_finance_security.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String kBranch = '22222222-2222-4222-8222-222222222222';

class FakePrivateFinanceSource implements PrivateFinanceDataSource {
  bool online = true;
  bool header = false;
  int calls = 0;
  int appendCalls = 0;
  final List<SealedVaultRecord> records = <SealedVaultRecord>[];
  final List<OwnerDrawRequest> requests = <OwnerDrawRequest>[];
  final List<OwnerDraw> draws = <OwnerDraw>[];
  int _reqCounter = 0;
  String deviceId = '';
  SealedBytes? recovery;
  final Map<String, VaultDevice> devices = <String, VaultDevice>{};

  @override
  void setDeviceId(String id) {
    deviceId = id;
  }

  void _checkDevice() {
    if (deviceId.isNotEmpty && (devices[deviceId]?.isWiped ?? false)) {
      throw const PrivateFinanceException(
        'device_wiped',
        'This device was wiped by the vault owner.',
      );
    }
  }

  @override
  Future<void> putRecoveryEnvelope({
    required List<int> ciphertext,
    required List<int> nonce,
    required int keyVersion,
  }) async {
    calls++;
    _checkOnline();
    _checkDevice();
    recovery = SealedBytes(ciphertext: ciphertext, nonce: nonce);
  }

  @override
  Future<SealedBytes?> getRecoveryEnvelope() async {
    calls++;
    _checkOnline();
    return recovery;
  }

  @override
  Future<VaultDevice> registerDevice({
    required String deviceId,
    required String deviceName,
  }) async {
    calls++;
    _checkOnline();
    final existing = devices[deviceId];
    if (existing != null && existing.isWiped) {
      throw const PrivateFinanceException(
        'device_wiped',
        'This device was wiped by the vault owner.',
      );
    }
    final device = VaultDevice(
      deviceId: deviceId,
      deviceName: deviceName,
      state: 'active',
      createdAt: existing?.createdAt ?? '2027-03-10T08:00:00Z',
      lastSeenAt: '2027-03-10T08:00:00Z',
    );
    devices[deviceId] = device;
    return device;
  }

  @override
  Future<List<VaultDevice>> listDevices() async {
    calls++;
    _checkOnline();
    _checkDevice();
    return devices.values.toList(growable: false);
  }

  @override
  Future<VaultDevice> wipeDevice(String deviceId) async {
    calls++;
    _checkOnline();
    _checkDevice();
    final existing = devices[deviceId];
    if (existing == null) {
      throw const PrivateFinanceException('not_found', 'No device.');
    }
    final wiped = VaultDevice(
      deviceId: existing.deviceId,
      deviceName: existing.deviceName,
      state: 'wiped',
      createdAt: existing.createdAt,
      lastSeenAt: existing.lastSeenAt,
      wipedAt: '2027-03-10T10:00:00Z',
    );
    devices[deviceId] = wiped;
    return wiped;
  }

  void _checkOnline() {
    if (!online)
      throw const PrivateFinanceException(
        'offline',
        'This device cannot reach the server.',
      );
  }

  @override
  Future<void> upsertVaultHeader({
    required int keyVersion,
    required String wrappedKeyCheck,
  }) async {
    calls++;
    _checkOnline();
    header = true;
  }

  @override
  Future<void> appendVaultRecord(SealedVaultRecord record) async {
    calls++;
    appendCalls++;
    _checkOnline();
    _checkDevice();
    if (!header)
      throw const PrivateFinanceException(
        'vault_header_missing',
        'Create the private vault header first.',
      );
    if (!records.any((r) => r.operationId == record.operationId))
      records.add(record);
  }

  @override
  Future<List<SealedVaultRecord>> listVaultRecords() async {
    calls++;
    _checkOnline();
    _checkDevice();
    return List<SealedVaultRecord>.from(records);
  }

  @override
  Future<OwnerDrawRequest> createDrawRequest({
    required String branchId,
    required String operationId,
    required String direction,
    required int amountMinor,
    required String currency,
    required String purpose,
    required String vaultRef,
    required List<int> ciphertext,
    required List<int> nonce,
    required int keyVersion,
  }) async {
    calls++;
    _checkOnline();
    if (!header)
      throw const PrivateFinanceException(
        'vault_header_missing',
        'Create the private vault header first.',
      );
    records.add(
      SealedVaultRecord(
        operationId: vaultRef,
        recordType: direction == 'loan_to_school' ? 'loan' : 'income',
        ciphertext: ciphertext,
        nonce: nonce,
        keyVersion: keyVersion,
      ),
    );
    final request = OwnerDrawRequest(
      id: 'req-${++_reqCounter}',
      branchId: branchId,
      direction: direction,
      amountMinor: amountMinor,
      currency: currency,
      purpose: purpose,
      vaultRef: vaultRef,
      status: 'pending',
      createdAt: '2027-03-10T08:00:00Z',
    );
    requests.add(request);
    return request;
  }

  @override
  Future<List<OwnerDrawRequest>> listDrawRequests(String branchId) async {
    calls++;
    _checkOnline();
    return List<OwnerDrawRequest>.from(
      requests.where((r) => r.branchId == branchId),
    );
  }

  @override
  Future<List<OwnerDraw>> listDraws(String branchId) async {
    calls++;
    _checkOnline();
    return List<OwnerDraw>.from(draws);
  }

  @override
  Future<OwnerDrawDecisionResult> approveDraw(
    String requestId, {
    required String branchId,
    required String operationId,
  }) async {
    calls++;
    _checkOnline();
    final index = requests.indexWhere((r) => r.id == requestId);
    if (index < 0)
      throw const PrivateFinanceException('not_found', 'No request.');
    final old = requests[index];
    if (old.status != 'pending')
      throw const PrivateFinanceException('state_conflict', 'Already decided.');
    final updated = OwnerDrawRequest(
      id: old.id,
      branchId: old.branchId,
      direction: old.direction,
      amountMinor: old.amountMinor,
      currency: old.currency,
      purpose: old.purpose,
      vaultRef: old.vaultRef,
      status: 'approved',
      approvedBy: 'second-person',
      decidedAt: '2027-03-10T09:00:00Z',
      createdAt: old.createdAt,
    );
    requests[index] = updated;
    final draw = OwnerDraw(
      id: 'draw-1',
      direction: old.direction,
      amountMinor: old.amountMinor,
      currency: old.currency,
      purpose: old.purpose,
      approvedBy: 'second-person',
      vaultRef: old.vaultRef,
      journalId: 'journal-1',
      postedAt: '2027-03-10T09:00:00Z',
    );
    draws.add(draw);
    return OwnerDrawDecisionResult(request: updated, draw: draw);
  }

  @override
  Future<OwnerDrawDecisionResult> rejectDraw(
    String requestId, {
    required String branchId,
    required String operationId,
  }) async {
    calls++;
    _checkOnline();
    final index = requests.indexWhere((r) => r.id == requestId);
    if (index < 0)
      throw const PrivateFinanceException('not_found', 'No request.');
    final old = requests[index];
    final updated = OwnerDrawRequest(
      id: old.id,
      branchId: old.branchId,
      direction: old.direction,
      amountMinor: old.amountMinor,
      currency: old.currency,
      purpose: old.purpose,
      vaultRef: old.vaultRef,
      status: 'rejected',
      decidedAt: '2027-03-10T09:00:00Z',
      createdAt: old.createdAt,
    );
    requests[index] = updated;
    return OwnerDrawDecisionResult(request: updated);
  }
}

PrivateFinanceRepository makeRepo(
  FakePrivateFinanceSource source,
  MemoryPrivateVaultLocalStore local,
  DateTime Function() now, {
  Duration autoLock = const Duration(minutes: 1),
  MemoryPrivateVaultSecureStorage? secure,
  MemoryPrivateExportStore? exports,
}) => PrivateFinanceRepository(
  source: source,
  localStore: local,
  crypto: const PrivateVaultCrypto(),
  now: now,
  ownerLabel: 'Test Owner',
  autoLock: autoLock,
  secureStorage: secure ?? MemoryPrivateVaultSecureStorage(),
  exportStore: exports ?? MemoryPrivateExportStore(),
);

void main() {
  test(
    'create, lock, wrong PIN back-off, unlock and offline restart',
    () async {
      var current = DateTime.utc(2027, 3, 10, 8);
      final source = FakePrivateFinanceSource();
      final local = MemoryPrivateVaultLocalStore();
      final secure = MemoryPrivateVaultSecureStorage();
      final repo = makeRepo(source, local, () => current, secure: secure);

      await repo.createVault(pin: '1234', recoveryCode: 'recover-1234');
      expect(repo.isUnlocked, isTrue);
      expect(repo.hasVault, isTrue);
      expect(source.header, isTrue);
      await repo.addExpense(
        amountMinor: 450000,
        category: 'groceries',
        note: 'Weekly groceries',
      );
      await repo.lock();
      expect(repo.isLocked, isTrue);

      for (var i = 0; i < 4; i++) {
        await expectLater(
          repo.unlock('0000'),
          throwsA(
            isA<PrivateFinanceException>().having(
              (e) => e.code,
              'code',
              'wrong_pin',
            ),
          ),
        );
      }
      await expectLater(
        repo.unlock('0000'),
        throwsA(
          isA<PrivateFinanceException>().having(
            (e) => e.code,
            'code',
            'locked_out',
          ),
        ),
      );
      expect(repo.isLockedOut, isTrue);
      await expectLater(
        repo.unlock('1234'),
        throwsA(
          isA<PrivateFinanceException>().having(
            (e) => e.code,
            'code',
            'locked_out',
          ),
        ),
      );

      current = current.add(const Duration(minutes: 16));
      expect(repo.isLockedOut, isFalse);
      await repo.unlock('1234');
      expect(repo.isUnlocked, isTrue);
      expect(repo.records.any((r) => r.note == 'Weekly groceries'), isTrue);

      // Offline restart from the local store still opens with the right PIN.
      await repo.lock();
      source.online = false;
      final repo2 = makeRepo(source, local, () => current, secure: secure);
      await repo2.restore();
      expect(repo2.hasVault, isTrue);
      await repo2.unlock('1234');
      expect(repo2.isUnlocked, isTrue);
      expect(repo2.records.any((r) => r.note == 'Weekly groceries'), isTrue);
    },
  );

  test(
    'recovery code restores the vault on a new device and sets a new PIN',
    () async {
      var current = DateTime.utc(2027, 3, 10, 8);
      final source = FakePrivateFinanceSource();
      final deviceA = MemoryPrivateVaultLocalStore();
      final repoA = makeRepo(source, deviceA, () => current);
      await repoA.createVault(pin: '1234', recoveryCode: 'recover-c0de-1234');
      await repoA.addExpense(
        amountMinor: 450000,
        category: 'groceries',
        note: 'Groceries secret',
      );

      // Local file holds ciphertext only, never the entry text or raw amounts.
      final localJson = jsonEncode(await deviceA.read());
      expect(localJson.contains('Groceries secret'), isFalse);
      expect(localJson.contains('450000'), isFalse);

      final deviceB = MemoryPrivateVaultLocalStore();
      final repoB = makeRepo(source, deviceB, () => current);
      await repoB.restore();
      expect(repoB.hasVault, isFalse);
      await expectLater(
        repoB.recoverWithCode('wrong-code', newPin: '2468'),
        throwsA(
          isA<PrivateFinanceException>().having(
            (e) => e.code,
            'code',
            'wrong_recovery',
          ),
        ),
      );
      expect(repoB.hasVault, isFalse);

      await repoB.recoverWithCode('recover-c0de-1234', newPin: '2468');
      expect(repoB.isUnlocked, isTrue);
      expect(repoB.records.any((r) => r.note == 'Groceries secret'), isTrue);
      await repoB.lock();
      await expectLater(
        repoB.unlock('1234'),
        throwsA(
          isA<PrivateFinanceException>().having(
            (e) => e.code,
            'code',
            'wrong_pin',
          ),
        ),
      );
      await repoB.unlock('2468');
      expect(repoB.isUnlocked, isTrue);

      // Same-device recovery also changes the PIN.
      await repoB.lock();
      await repoB.recoverWithCode('recover-c0de-1234', newPin: '1357');
      expect(repoB.unlockedWith, 'recovery');
      await repoB.lock();
      await repoB.unlock('1357');
      expect(repoB.isUnlocked, isTrue);
    },
  );

  test('offline changes stay encrypted locally and sync once online', () async {
    var current = DateTime.utc(2027, 3, 10, 8);
    final source = FakePrivateFinanceSource()..online = false;
    final local = MemoryPrivateVaultLocalStore();
    final secure = MemoryPrivateVaultSecureStorage();
    final repo = makeRepo(source, local, () => current, secure: secure);

    await repo.createVault(pin: '1234', recoveryCode: 'recover-offline');
    await repo.addExpense(
      amountMinor: 250000,
      category: 'fuel',
      note: 'Petrol offline',
    );
    final homeExpense = await repo.addExpense(
      amountMinor: 120000,
      category: 'groceries',
      note: 'Home expense offline',
    );
    expect(homeExpense.category, 'groceries');
    final bill = await repo.addBill(
      name: 'Electricity offline',
      amountMinor: 180000,
      dueOn: DateTime.utc(2027, 3, 12),
    );
    await repo.attachBillPhoto(
      billId: bill.id,
      fileName: 'bill-receipt.jpg',
      bytes: const <int>[1, 2, 3, 4, 5, 6, 7, 8],
    );
    expect(repo.pendingCount, greaterThan(0));
    expect(source.records, isEmpty);
    final localJson = jsonEncode(await local.read());
    expect(localJson.contains('Petrol offline'), isFalse);
    expect(localJson.contains('Home expense offline'), isFalse);
    expect(localJson.contains('bill-receipt.jpg'), isFalse);
    expect(localJson.contains('250000'), isFalse);

    // The private assistant works offline and does not call the server.
    final callsBefore = source.calls;
    final answer = repo.askAssistant(
      'How much did I spend on fuel this month?',
    );
    expect(answer.citations, hasLength(1));
    expect(source.calls, callsBefore);
    expect(repo.assistantQuestionCount, 1);

    source.online = true;
    final synced = await repo.syncPending();
    expect(synced, isTrue);
    expect(repo.pendingCount, 0);
    expect(source.header, isTrue);
    // Fuel expense + home expense + bill + bill photo note. The recovery
    // envelope lives in its own endpoint, not in vault records.
    expect(source.records.length, 4);
    expect(source.recovery, isNotNull);
    expect(source.devices.values.single.state, 'active');
    expect(repo.lastSyncError, isNull);

    final repo2 = makeRepo(source, local, () => current, secure: secure);
    await repo2.restore();
    await repo2.unlock('1234');
    expect(repo2.records.any((r) => r.note == 'Petrol offline'), isTrue);
    final photo = repo2.records.firstWhere(
      (r) => r.meta['noteKind'] == 'bill_photo',
    );
    expect(photo.meta['fileName'], 'bill-receipt.jpg');
    expect(base64Decode('${photo.meta['imageBase64']}'), <int>[
      1,
      2,
      3,
      4,
      5,
      6,
      7,
      8,
    ]);
  });

  test('owner draw request seals vault entry and uses school bridge', () async {
    final current = DateTime.utc(2027, 3, 10, 8);
    final source = FakePrivateFinanceSource();
    final local = MemoryPrivateVaultLocalStore();
    final repo = makeRepo(source, local, () => current);
    await repo.createVault(pin: '1234', recoveryCode: 'recover-draw');

    final request = await repo.requestOwnerDraw(
      branchId: kBranch,
      direction: 'draw',
      amountMinor: 20000000,
      purpose: 'Shop stock',
    );
    expect(request.status, 'pending');
    expect(request.amountMinor, 20000000);
    expect(
      repo.records.any(
        (r) =>
            r.category == 'owner_draw' &&
            r.meta['vaultRef'] == request.vaultRef,
      ),
      isTrue,
    );

    // The sealed vault record sent to the school contains no plaintext.
    final sealed = source.records.firstWhere(
      (r) => r.operationId == request.vaultRef,
    );
    expect(
      String.fromCharCodes(sealed.ciphertext).contains('Shop stock'),
      isFalse,
    );
    expect(sealed.recordType, 'income');

    final listed = await repo.listDrawRequests(kBranch);
    expect(listed, hasLength(1));
    final approved = await repo.approveDraw(request.id, branchId: kBranch);
    expect(approved.request.status, 'approved');
    expect(approved.draw?.journalId, 'journal-1');
    expect((await repo.listDraws(kBranch)), hasLength(1));

    final loanRequest = await repo.requestOwnerDraw(
      branchId: kBranch,
      direction: 'loan_to_school',
      amountMinor: 5000000,
      purpose: 'Building fund',
    );
    expect(
      source.records.any(
        (r) => r.operationId == loanRequest.vaultRef && r.recordType == 'loan',
      ),
      isTrue,
    );
    final rejected = await repo.rejectDraw(loanRequest.id, branchId: kBranch);
    expect(rejected.request.status, 'rejected');
    expect(rejected.draw, isNull);
  });

  test(
    'assistant cites vault entries and refuses tax or investment advice',
    () async {
      final current = DateTime.utc(2027, 3, 10, 8);
      final source = FakePrivateFinanceSource();
      final local = MemoryPrivateVaultLocalStore();
      final repo = makeRepo(source, local, () => current);
      await repo.createVault(pin: '1234', recoveryCode: 'recover-assist');
      final fuel1 = await repo.addExpense(
        amountMinor: 250000,
        category: 'fuel',
        note: 'Petrol',
      );
      final fuel2 = await repo.addExpense(
        amountMinor: 150000,
        category: 'fuel',
        note: 'Diesel',
      );
      await repo.addExpense(
        amountMinor: 300000,
        category: 'groceries',
        note: 'Mart',
      );

      final callsBefore = source.calls;
      final answer = repo.askAssistant(
        'How much did I spend on fuel this month?',
      );
      expect(answer.refused, isFalse);
      expect(answer.text, contains('4,000'));
      expect(answer.citations.toSet(), <String>{fuel1.id, fuel2.id});
      expect(repo.assistantQuestionCount, 1);

      final refused = repo.askAssistant(
        'Should I invest in stocks to save tax?',
      );
      expect(refused.refused, isTrue);
      expect(refused.citations, isEmpty);
      expect(refused.disclaimer, isNotEmpty);

      final safe = repo.askAssistant('How much is safe to spend this week?');
      expect(safe.text, contains('Safe to spend this week'));
      expect(source.calls, callsBefore);
    },
  );

  test('budgets warn and go over, bills mark paid, forecast handles delayed income', () async {
    var current = DateTime.utc(2027, 3, 10, 8);
    final source = FakePrivateFinanceSource()..online = false;
    final local = MemoryPrivateVaultLocalStore();
    final repo = makeRepo(source, local, () => current);
    await repo.createVault(pin: '1234', recoveryCode: 'recover-budget');

    // Last three months of groceries set the suggested budget.
    await repo.addExpense(
      amountMinor: 300000,
      category: 'groceries',
      note: 'Jan',
      occurredAt: DateTime.utc(2027, 1, 15),
    );
    await repo.addExpense(
      amountMinor: 300000,
      category: 'groceries',
      note: 'Feb',
      occurredAt: DateTime.utc(2027, 2, 15),
    );
    await repo.addExpense(
      amountMinor: 450000,
      category: 'groceries',
      note: 'Mar',
      occurredAt: DateTime.utc(2027, 3, 5),
    );
    await repo.upsertBudget(category: 'groceries', limitMinor: 400000);
    await repo.upsertBudget(category: 'utilities', limitMinor: 100000);
    await repo.addExpense(
      amountMinor: 90000,
      category: 'utilities',
      note: 'Bill share',
    );
    final budgets = repo.engine.budgetStatus();
    final groceries = budgets.firstWhere((b) => b.category == 'groceries');
    expect(groceries.over, isTrue);
    expect(groceries.remainingMinor, -50000);
    expect(groceries.suggestedMinor, greaterThan(0));
    final utilities = budgets.firstWhere((b) => b.category == 'utilities');
    expect(utilities.warning, isTrue);
    expect(utilities.over, isFalse);

    final bill = await repo.addBill(
      name: 'Electricity',
      amountMinor: 200000,
      dueOn: DateTime.utc(2027, 3, 13),
    );
    final expense = await repo.markBillPaid(bill.id);
    expect(expense.amountMinor, 200000);
    expect(repo.engine.unpaidBills(days: 30), isEmpty);
    final paidAgain = await repo.markBillPaid(bill.id);
    expect(paidAgain.id, expense.id);
    expect(
      repo.records.where(
        (r) => r.kind == 'expense' && r.meta['billId'] == bill.id,
      ),
      hasLength(1),
    );

    await repo.addIncome(
      amountMinor: 1000000,
      category: 'salary',
      note: 'Expected fee share',
      occurredAt: DateTime.utc(2027, 3, 28),
      expected: true,
    );
    var forecast = repo.engine.forecast();
    expect(forecast.expectedIncomeMinor, 1000000);
    expect(forecast.projectedMinor, forecast.balanceMinor + 1000000);
    final expectedId = repo.records.firstWhere((r) => r.kind == 'income').id;
    forecast = repo.engine.forecast(delayedIncomeIds: <String>{expectedId});
    expect(forecast.expectedIncomeMinor, 0);
    expect(forecast.warnings.any((w) => w.contains('Delayed income')), isTrue);
  });

  test(
    'loan repayment, dispute note and sent statement cannot be edited',
    () async {
      final current = DateTime.utc(2027, 3, 10, 8);
      final source = FakePrivateFinanceSource()..online = false;
      final repo = makeRepo(
        source,
        MemoryPrivateVaultLocalStore(),
        () => current,
      );
      await repo.createVault(pin: '1234', recoveryCode: 'recover-loan');

      final loan = await repo.addLoan(
        person: 'Ali',
        amountMinor: 1000000,
        direction: 'given',
        disputeNote: 'Agreed 3 instalments',
      );
      await repo.repayLoan(loan.id, 300000);
      expect(repo.engine.loanById(loan.id)!.balanceMinor, 700000);
      await expectLater(
        repo.repayLoan(loan.id, 900000),
        throwsA(
          isA<PrivateFinanceException>().having(
            (e) => e.code,
            'code',
            'invalid_request',
          ),
        ),
      );

      final first = await repo.sendLoanStatement(loan.id);
      expect(first.alreadySent, isFalse);
      expect(first.text, contains('Balance: Rs 7,000'));
      expect(first.text, contains('Agreed 3 instalments'));

      await repo.repayLoan(loan.id, 200000);
      expect(repo.engine.loanById(loan.id)!.balanceMinor, 500000);
      final second = await repo.sendLoanStatement(loan.id);
      expect(second.alreadySent, isTrue);
      expect(second.text, first.text);
      expect(second.fingerprint, first.fingerprint);
    },
  );

  test('goals, zakat calculator and charity receipts', () async {
    final current = DateTime.utc(2027, 3, 10, 8);
    final source = FakePrivateFinanceSource()..online = false;
    final repo = makeRepo(
      source,
      MemoryPrivateVaultLocalStore(),
      () => current,
    );
    await repo.createVault(pin: '1234', recoveryCode: 'recover-goal');

    final hajj = await repo.addGoal(
      name: 'Hajj',
      targetMinor: 5000000,
      savedMinor: 1000000,
      monthlyContributionMinor: 500000,
      goalKind: 'hajj',
    );
    await repo.contributeGoal(hajj.id, 500000);
    final summary = repo.engine.goals().firstWhere(
      (g) => g.record.id == hajj.id,
    );
    expect(summary.savedMinor, 1500000);
    expect(summary.projectedDate, isNotNull);
    await repo.addCharity(
      amountMinor: 100000,
      receiptNo: 'R-1',
      note: 'Sadaqah',
    );
    final charity = repo.engine.charityLog();
    expect(charity, hasLength(1));
    expect(charity.first.meta['receiptNo'], 'R-1');

    final below = PrivateFinanceEngine.zakat(
      cashMinor: 10000000,
      otherAssetsMinor: 0,
      liabilitiesMinor: 0,
      nisabMinor: 20000000,
      rateBps: 250,
    );
    expect(below.belowNisab, isTrue);
    expect(below.dueMinor, 0);
    final due = PrivateFinanceEngine.zakat(
      cashMinor: 30000000,
      otherAssetsMinor: 0,
      liabilitiesMinor: 0,
      nisabMinor: 20000000,
      rateBps: 250,
    );
    expect(due.dueMinor, 750000);
    expect(due.disclaimer, contains('not a religious ruling'));
  });

  test(
    'export is password protected, watermarked and the log stays in the vault',
    () async {
      final current = DateTime.utc(2027, 3, 10, 8);
      final source = FakePrivateFinanceSource();
      final local = MemoryPrivateVaultLocalStore();
      final repo = makeRepo(source, local, () => current);
      await repo.createVault(pin: '1234', recoveryCode: 'recover-export');
      await repo.addIncome(
        amountMinor: 500000,
        category: 'salary',
        note: 'March salary',
        occurredAt: DateTime.utc(2027, 3, 1),
      );
      await repo.addExpense(
        amountMinor: 450000,
        category: 'groceries',
        note: 'Groceries',
        occurredAt: DateTime.utc(2027, 3, 5),
      );
      await repo.inviteHouseholdMember(
        phone: '+923001234567',
        phoneVerified: true,
      );

      final export = await repo.exportStatement(
        password: 'statement-pass',
        from: DateTime.utc(2027, 3, 1),
        to: DateTime.utc(2027, 3, 31),
      );
      expect(export.fileName, endsWith('.csv.enc'));
      expect(export.watermark, contains('Test Owner'));
      expect(export.watermark, contains('confidential'));
      expect(
        String.fromCharCodes(export.ciphertext).contains('Groceries'),
        isFalse,
      );

      await expectLater(
        repo.openStatementExport(export, 'wrong-pass'),
        throwsA(
          isA<PrivateFinanceException>().having(
            (e) => e.code,
            'code',
            'wrong_export_password',
          ),
        ),
      );
      final content = await repo.openStatementExport(export, 'statement-pass');
      expect(
        content,
        contains('CampusCore private statement — Test Owner — confidential'),
      );
      expect(content, contains('groceries'));
      expect(content.contains('household_share'), isFalse);

      final log = repo.records
          .where((r) => r.meta['noteKind'] == 'export_log')
          .toList();
      expect(log, hasLength(1));
      expect(log.first.meta['fileName'], export.fileName);
      final localJson = jsonEncode(await local.read());
      expect(localJson.contains('Groceries'), isFalse);
      expect(localJson.contains(export.watermark), isFalse);
    },
  );

  test('statement import matches, flags ambiguous and missing rows, keeps the file in the vault', () async {
    final current = DateTime.utc(2027, 3, 10, 8);
    final source = FakePrivateFinanceSource();
    final local = MemoryPrivateVaultLocalStore();
    final repo = makeRepo(source, local, () => current);
    await repo.createVault(pin: '1234', recoveryCode: 'recover-import');

    await repo.addExpense(
      amountMinor: 450000,
      category: 'fuel',
      note: 'Fuel station',
      occurredAt: DateTime.utc(2027, 3, 5),
    );
    final feb = await repo.addExpense(
      amountMinor: 100000,
      category: 'groceries',
      note: 'Feb mart',
      occurredAt: DateTime.utc(2027, 2, 1),
    );
    await repo.addExpense(
      amountMinor: 300000,
      category: 'fuel',
      note: 'Fuel A',
      occurredAt: DateTime.utc(2027, 3, 7),
    );
    await repo.addExpense(
      amountMinor: 300000,
      category: 'fuel',
      note: 'Fuel B',
      occurredAt: DateTime.utc(2027, 3, 7),
    );

    const csv =
        'date,description,amount\n'
        '2027-03-05,Fuel Station,-4500.00\n'
        '2027-03-06,New Shop,-2000.00\n'
        '2027-03-07,Fuel,-3000.00\n';
    final outcome = await repo.importStatement(
      fileName: 'statement.csv',
      content: csv,
    );
    expect(outcome.rows, hasLength(3));
    expect(outcome.matchedCount, 1);
    expect(outcome.imported, hasLength(1));
    expect(outcome.imported.first.note, 'New Shop');
    expect(outcome.imported.first.amountMinor, 200000);
    expect(outcome.ambiguous, hasLength(1));
    expect(outcome.ambiguous.first.candidateIds, hasLength(2));
    expect(outcome.missingRecordIds, contains(feb.id));
    expect(repo.records.any((r) => r.note == 'New Shop'), isTrue);
    final fileRecord = repo.records.firstWhere(
      (r) => r.meta['noteKind'] == 'import_file',
    );
    expect(fileRecord.meta['fileName'], 'statement.csv');
    expect(base64Decode('${fileRecord.meta['contentBase64']}'), isNotEmpty);

    // The bank file and its rows are stored as ciphertext only.
    final localJson = jsonEncode(await local.read());
    expect(localJson.contains('New Shop'), isFalse);
    expect(localJson.contains('Fuel Station'), isFalse);
    expect(
      source.records.any(
        (r) => String.fromCharCodes(r.ciphertext).contains('New Shop'),
      ),
      isFalse,
    );

    // Simple text PDF statements are also read.
    const pdf = '%PDF-1.4\n(2027-03-08) Tj (Medicines) Tj (-1500.00) Tj\n%%EOF';
    final pdfOutcome = await repo.importStatement(
      fileName: 'bank.pdf',
      content: pdf,
    );
    expect(pdfOutcome.rows, hasLength(1));
    expect(pdfOutcome.rows.first.description, 'Medicines');
    expect(pdfOutcome.rows.first.amountMinor, 150000);
    expect(pdfOutcome.imported.single.category, 'medical');
    expect(pdfOutcome.fileRecord.meta['fileName'], 'bank.pdf');
  });

  test('household sharing needs a verified phone, supports scopes and logs in the vault only', () async {
    final current = DateTime.utc(2027, 3, 10, 8);
    final source = FakePrivateFinanceSource();
    final local = MemoryPrivateVaultLocalStore();
    final repo = makeRepo(source, local, () => current);
    await repo.createVault(pin: '1234', recoveryCode: 'recover-share');

    await expectLater(
      repo.inviteHouseholdMember(phone: '+923001234567', phoneVerified: false),
      throwsA(
        isA<PrivateFinanceException>().having(
          (e) => e.code,
          'code',
          'phone_not_verified',
        ),
      ),
    );
    await expectLater(
      repo.inviteHouseholdMember(phone: '123', phoneVerified: true),
      throwsA(
        isA<PrivateFinanceException>().having(
          (e) => e.code,
          'code',
          'invalid_phone',
        ),
      ),
    );

    final callsBefore = source.calls;
    final share = await repo.inviteHouseholdMember(
      phone: '+92 300 1234567',
      role: 'view',
      accounts: const <String>['cash'],
      categories: const <String>['groceries'],
      phoneVerified: true,
    );
    expect(repo.householdMembers(), hasLength(1));
    expect(repo.householdMembers().first.phone, '+923001234567');
    expect(repo.householdMembers().first.accounts, <String>['cash']);

    await repo.setHouseholdRole(
      shareId: share.shareId,
      role: 'contribute',
      accounts: const <String>['cash', 'bank'],
    );
    expect(repo.householdMembers().first.role, 'contribute');
    await repo.removeHouseholdMember(share.shareId);
    expect(repo.householdMembers(), isEmpty);
    final log = repo.householdAccessLog();
    expect(log.map((e) => e.action).toList(), <String>[
      'invite',
      'update',
      'remove',
    ]);
    expect(log.last.active, isFalse);
    expect(repo.householdMembers(includeRemoved: true).single.active, isFalse);

    // Sharing uses only encrypted vault notes; phone numbers never reach the server in plaintext.
    expect(
      source.records.any(
        (r) => String.fromCharCodes(r.ciphertext).contains('+923001234567'),
      ),
      isFalse,
    );
    final localJson = jsonEncode(await local.read());
    expect(localJson.contains('+923001234567'), isFalse);
    expect(source.calls, greaterThanOrEqualTo(callsBefore));
  });

  test('DAT-07: OS keystore bundle, biometric unlock, recovery rotation and remote device wipe', () async {
    final current = DateTime.utc(2027, 3, 10, 8);
    final source = FakePrivateFinanceSource();
    final local = MemoryPrivateVaultLocalStore();
    final secure = MemoryPrivateVaultSecureStorage()..biometricAvailable = true;
    final repo = makeRepo(source, local, () => current, secure: secure);

    await repo.createVault(pin: '1234', recoveryCode: 'recover-old-1234');
    await repo.addExpense(
      amountMinor: 450000,
      category: 'groceries',
      note: 'Keystore groceries',
    );
    final rawLocal = await local.read();
    expect(rawLocal!.containsKey('bundle'), isFalse);
    expect(secure.hasStoredBundle, isTrue);
    expect(jsonEncode(rawLocal).contains('wrappedByPin'), isFalse);
    expect(jsonEncode(rawLocal).contains('Keystore groceries'), isFalse);

    // Biometric setup checks the PIN and stores the key only in the OS store.
    await expectLater(
      repo.enableBiometricUnlock('0000'),
      throwsA(
        isA<PrivateFinanceException>().having(
          (e) => e.code,
          'code',
          'wrong_pin',
        ),
      ),
    );
    await repo.enableBiometricUnlock('1234');
    expect(repo.biometricEnabled, isTrue);
    expect(secure.hasBiometricKey, isTrue);
    await repo.lock();
    // Enabling biometrics on a locked vault unlocks and loads records.
    await repo.enableBiometricUnlock('1234');
    expect(repo.isUnlocked, isTrue);
    expect(repo.unlockedWith, 'biometric_setup');
    expect(repo.records.any((r) => r.note == 'Keystore groceries'), isTrue);
    await repo.lock();
    expect(repo.isUnlocked, isFalse);
    secure.biometricResult = false;
    await expectLater(
      repo.unlockWithBiometrics(),
      throwsA(
        isA<PrivateFinanceException>().having(
          (e) => e.code,
          'code',
          'biometric_failed',
        ),
      ),
    );
    secure.biometricResult = true;
    expect(await repo.unlockWithBiometrics(), isTrue);
    expect(repo.unlockedWith, 'biometric');
    expect(repo.records.any((r) => r.note == 'Keystore groceries'), isTrue);

    // Recovery rotation replaces the envelope; the old code stops working.
    await expectLater(
      repo.rotateRecoveryCode('short'),
      throwsA(
        isA<PrivateFinanceException>().having(
          (e) => e.code,
          'code',
          'invalid_recovery_code',
        ),
      ),
    );
    final oldEnvelope = jsonEncode(source.recovery!.ciphertext);
    await repo.rotateRecoveryCode('recover-new-5678');
    expect(jsonEncode(source.recovery!.ciphertext), isNot(oldEnvelope));
    final oldDevice = makeRepo(
      source,
      MemoryPrivateVaultLocalStore(),
      () => current,
      secure: MemoryPrivateVaultSecureStorage(),
    );
    await expectLater(
      oldDevice.recoverWithCode('recover-old-1234'),
      throwsA(
        isA<PrivateFinanceException>().having(
          (e) => e.code,
          'code',
          'wrong_recovery',
        ),
      ),
    );

    // A second device recovers with the new code and registers itself.
    final localB = MemoryPrivateVaultLocalStore();
    final secureB = MemoryPrivateVaultSecureStorage();
    final repoB = makeRepo(source, localB, () => current, secure: secureB);
    await repoB.recoverWithCode('recover-new-5678');
    expect(repoB.isUnlocked, isTrue);
    expect(repoB.deviceId, isNotEmpty);
    expect(repoB.deviceId, isNot(repo.deviceId));
    expect(repoB.records.any((r) => r.note == 'Keystore groceries'), isTrue);
    expect(source.devices.length, 2);

    // Device A wipes device B. Device B erases its local vault on refresh.
    await repo.loadDevices();
    expect(repo.devices.length, 2);
    await repo.wipeDevice(repoB.deviceId);
    expect(source.devices[repoB.deviceId]!.isWiped, isTrue);
    expect(await repoB.refreshSecurityState(), isTrue);
    expect(repoB.remoteWiped, isTrue);
    expect(repoB.hasVault, isFalse);
    expect(await localB.read(), isNull);
    expect(secureB.hasStoredBundle, isFalse);
    expect(secureB.hasBiometricKey, isFalse);
    expect(await repoB.refreshSecurityState(), isFalse);

    // Wiping this device also erases its own key immediately.
    await repo.wipeDevice(repo.deviceId);
    expect(repo.remoteWiped, isTrue);
    expect(repo.hasVault, isFalse);
    expect(await local.read(), isNull);
    expect(secure.hasStoredBundle, isFalse);
    expect(secure.hasBiometricKey, isFalse);
  });

  test(
    'statement exports save as encrypted envelope files and decrypt again',
    () async {
      final current = DateTime.utc(2027, 3, 10, 8);
      final source = FakePrivateFinanceSource();
      final exports = MemoryPrivateExportStore();
      final repo = makeRepo(
        source,
        MemoryPrivateVaultLocalStore(),
        () => current,
        exports: exports,
      );
      await repo.createVault(pin: '1234', recoveryCode: 'recover-export');
      await repo.addExpense(
        amountMinor: 150000,
        category: 'groceries',
        note: 'Export secret row',
      );
      final export = await repo.exportStatement(
        password: 'export-pass-123',
        from: DateTime.utc(2027, 2, 1),
        to: current,
      );
      final handle = await repo.saveStatementExport(export);
      expect(handle, contains(export.fileName));
      expect(exports.files, hasLength(1));
      final storedJson = jsonEncode(exports.files);
      expect(storedJson.contains('Export secret row'), isFalse);
      expect(storedJson.contains('150000'), isFalse);
      final loaded = await repo.readSavedExport(export.fileName);
      expect(loaded, isNotNull);
      final content = await repo.openStatementExport(
        loaded!,
        'export-pass-123',
      );
      expect(content, contains('Export secret row'));

      final dir = await Directory.systemTemp.createTemp('pf-export-');
      try {
        final fileStore = FilePrivateExportStore(dir);
        await expectLater(
          fileStore.read('../escape.json'),
          throwsArgumentError,
        );
        await expectLater(
          fileStore.read('nested/escape.json'),
          throwsArgumentError,
        );
        await expectLater(
          fileStore.read(r'nested\\escape.json'),
          throwsArgumentError,
        );
        final path = await fileStore.save(export);
        final file = File(path);
        expect(await file.exists(), isTrue);
        final text = await file.readAsString();
        expect(text.contains('Export secret row'), isFalse);
        expect(text.contains('ciphertext'), isTrue);
        final fromFile = await fileStore.read(export.fileName);
        expect(
          await repo.openStatementExport(fromFile!, 'export-pass-123'),
          contains('Export secret row'),
        );
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  testWidgets(
    'private finance screen wires loan, goal, charity, household, export saving and devices',
    (tester) async {
      final current = DateTime.utc(2027, 3, 10, 8);
      final source = FakePrivateFinanceSource();
      final exports = MemoryPrivateExportStore();
      final secure = MemoryPrivateVaultSecureStorage()
        ..biometricAvailable = true;
      final repo = makeRepo(
        source,
        MemoryPrivateVaultLocalStore(),
        () => current,
        autoLock: const Duration(minutes: 10),
        secure: secure,
        exports: exports,
      );
      late String loanId;
      late String goalId;
      await tester.runAsync(() async {
        await repo.createVault(pin: '1234', recoveryCode: 'recover-widget');
        final loan = await repo.addLoan(person: 'Ali', amountMinor: 100000);
        loanId = loan.id;
        final goal = await repo.addGoal(
          name: 'Laptop',
          targetMinor: 500000,
          monthlyContributionMinor: 50000,
        );
        goalId = goal.id;
        await repo.inviteHouseholdMember(
          phone: '+923001234567',
          role: 'view',
          phoneVerified: true,
        );
      });
      final shareId = repo.householdMembers().single.shareId;

      Future<void> settle([int ms = 300]) async {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(Duration(milliseconds: ms)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }

      Future<void> reveal(Key key) async {
        final finder = find.byKey(key);
        for (var pass = 0; pass < 2 && finder.evaluate().isEmpty; pass++) {
          final offset = pass == 0
              ? const Offset(0, -300)
              : const Offset(0, 300);
          for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
            await tester.drag(find.byKey(const Key('pf-dashboard')), offset);
            await tester.pumpAndSettle();
          }
        }
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(
        MaterialApp(
          home: PrivateFinanceScreen(repository: repo, branchId: kBranch),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('pf-dashboard')), findsOneWidget);

      // Loan repayment.
      await reveal(Key('pf-repay-amount-$loanId'));
      await tester.enterText(find.byKey(Key('pf-repay-amount-$loanId')), '500');
      await reveal(Key('pf-repay-$loanId'));
      await tester.tap(find.byKey(Key('pf-repay-$loanId')));
      await settle();
      expect(repo.engine.loans().single.balanceMinor, 50000);

      // Goal contribution.
      await reveal(Key('pf-goal-contribution-$goalId'));
      await tester.enterText(
        find.byKey(Key('pf-goal-contribution-$goalId')),
        '1000',
      );
      await reveal(Key('pf-contribute-goal-$goalId'));
      await tester.tap(find.byKey(Key('pf-contribute-goal-$goalId')));
      await settle();
      expect(repo.engine.goals().single.savedMinor, 100000);

      // Charity receipt.
      await reveal(const Key('pf-charity-amount'));
      await tester.enterText(find.byKey(const Key('pf-charity-amount')), '250');
      await tester.enterText(
        find.byKey(const Key('pf-charity-receipt')),
        'RCPT-77',
      );
      await tester.enterText(
        find.byKey(const Key('pf-charity-note')),
        'Masjid fund',
      );
      await reveal(const Key('pf-add-charity'));
      await tester.tap(find.byKey(const Key('pf-add-charity')));
      await settle();
      expect(repo.engine.charityLog().single.meta['receiptNo'], 'RCPT-77');

      // Household role change and removal.
      await reveal(Key('pf-share-role-$shareId'));
      await tester.tap(find.byKey(Key('pf-share-role-$shareId')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Contribute').last);
      await settle();
      expect(repo.householdMembers().single.role, 'contribute');
      await reveal(Key('pf-share-remove-$shareId'));
      await tester.tap(find.byKey(Key('pf-share-remove-$shareId')));
      await settle();
      expect(repo.householdMembers(), isEmpty);
      expect(
        repo.householdMembers(includeRemoved: true).single.active,
        isFalse,
      );

      // Export creation and saving to an encrypted file.
      await reveal(const Key('pf-export-password'));
      await tester.enterText(
        find.byKey(const Key('pf-export-password')),
        'export-pass-123',
      );
      await reveal(const Key('pf-export'));
      await tester.tap(find.byKey(const Key('pf-export')));
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 300)),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (find.byKey(const Key('pf-export-result')).evaluate().isNotEmpty) {
          break;
        }
      }
      expect(find.byKey(const Key('pf-export-result')), findsOneWidget);
      await reveal(const Key('pf-export-save'));
      await tester.tap(find.byKey(const Key('pf-export-save')));
      await settle();
      expect(exports.files, hasLength(1));
      expect(find.byKey(const Key('pf-export-saved-path')), findsOneWidget);

      // Enabling biometric unlock from the screen adds the lock-screen button.
      await reveal(const Key('pf-bio-pin'));
      await tester.enterText(find.byKey(const Key('pf-bio-pin')), '1234');
      await reveal(const Key('pf-bio-enable'));
      await tester.tap(find.byKey(const Key('pf-bio-enable')));
      await settle(600);
      expect(repo.biometricEnabled, isTrue);
      await reveal(const Key('pf-devices-refresh'));
      await tester.tap(find.byKey(const Key('pf-devices-refresh')));
      await settle();
      expect(find.byKey(Key('pf-device-${repo.deviceId}')), findsOneWidget);
      await tester.tap(find.byKey(const Key('pf-lock')));
      await tester.pump();
      expect(find.byKey(const Key('pf-unlock-biometric')), findsOneWidget);
    },
  );

  testWidgets(
    'private finance screen hides data while locked and unlocks with PIN',
    (tester) async {
      final current = DateTime.utc(2027, 3, 10, 8);
      final source = FakePrivateFinanceSource()..online = false;
      final local = MemoryPrivateVaultLocalStore();
      final repo = makeRepo(
        source,
        local,
        () => current,
        autoLock: const Duration(seconds: 2),
      );
      await tester.runAsync(() async {
        await repo.createVault(pin: '1234', recoveryCode: 'recover-widget');
        await repo.addExpense(
          amountMinor: 450000,
          category: 'groceries',
          note: 'Widget groceries',
        );
        await repo.lock();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: PrivateFinanceScreen(repository: repo, branchId: kBranch),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('pf-lock')), findsOneWidget);
      expect(find.textContaining('Widget groceries'), findsNothing);
      expect(find.byKey(const Key('pf-dashboard')), findsNothing);

      await tester.enterText(find.byKey(const Key('pf-pin')), '1234');
      await tester.tap(find.byKey(const Key('pf-unlock-button')));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 2)),
      );
      for (
        var i = 0;
        i < 10 && find.byKey(const Key('pf-dashboard')).evaluate().isEmpty;
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const Key('pf-dashboard')), findsOneWidget);
      expect(find.byKey(const Key('pf-net-worth')), findsOneWidget);
      expect(find.textContaining('Net worth'), findsOneWidget);

      // Inactivity auto-locks after the configured timer.
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      expect(find.byKey(const Key('pf-lock')), findsOneWidget);
      expect(find.byKey(const Key('pf-dashboard')), findsNothing);
    },
  );
}
