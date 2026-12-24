import 'dart:convert';
import 'dart:typed_data';

import 'package:campuscore_app/features/cash/cash_approval_screen.dart';
import 'package:campuscore_app/features/cash/cash_close_queue.dart';
import 'package:campuscore_app/features/cash/cash_close_screen.dart';
import 'package:campuscore_app/features/cash/cash_expense_queue.dart';
import 'package:campuscore_app/features/cash/cash_day_history_screen.dart';
import 'package:campuscore_app/features/cash/cash_models.dart';
import 'package:campuscore_app/features/cash/cash_permissions.dart';
import 'package:campuscore_app/features/cash/cash_photo.dart';
import 'package:campuscore_app/features/cash/cash_repository.dart';
import 'package:campuscore_app/features/cash/handover_inbox_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A server double that records what the screen sent. It never invents a ledger
/// figure: the day object is the fixture, like the real route's reply.
class FakeCashRepository implements CashRepository {
  CashDay? opened;
  String? openedCounter;
  int? openedFloat;
  String? closedKey;
  final List<String> closeKeys = <String>[];
  String? receivedKey;
  ReceiveCall? received;
  String? reopenedReason;
  String? reopenedApprover;
  String? uploadedType;
  int? uploadedBytes;
  String? uploadedKey;
  String? addedKey;
  String? addedPhotoFileId;
  String? photoRequested;
  List<CashApprover> approvers = <CashApprover>[
    const CashApprover(id: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb', displayName: 'Sana Principal'),
  ];
  // A 1x1 transparent PNG, so the image decoder accepts the fake bytes.
  Uint8List photoBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );
  bool offlineExpense = false;
  bool offlineAdd = false;
  bool refuseAdd = false;
  bool failExpenses = false;
  final List<String> callOrder = <String>[];
  List<CashDayHistory> historyRows = <CashDayHistory>[];
  String? verifiedSlip;
  String? verifiedCode;
  bool verifyAnswer = true;
  bool offlineClose = false;
  String? receiveError;
  String state = 'open';

  final CashDay dayRecord = const CashDay(
    id: 'day-1',
    counterCode: 'C-1',
    businessDate: '2026-08-14',
    currency: 'PKR',
    openingFloatMinor: 500000,
    state: 'open',
    ledgerCashMinor: 1250000,
    unlinkedCount: 0,
    unlinkedMinor: 0,
  );

  final HandoverSlip slip = const HandoverSlip(
    id: 'slip-1',
    slipNo: 'HS-20260814-C-1-abc',
    counterCode: 'C-1',
    businessDate: '2026-08-14',
    currency: 'PKR',
    openingFloatMinor: 500000,
    cashReceivedMinor: 1250000,
    expensesMinor: 100000,
    totalMinor: 1650000,
    closedBy: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    closedAt: '2026-08-14T18:00:00Z',
    verificationCode: 'ABCD2345',
  );

  List<HandoverSlip> pending = <HandoverSlip>[];

  final List<ExpenseCategory> categories = <ExpenseCategory>[
    const ExpenseCategory(
      id: 'cat-supplies',
      name: 'Supplies',
      perEntryCapMinor: 50000,
    ),
    const ExpenseCategory(
      id: 'cat-repair',
      name: 'Repair',
      requiresPhoto: true,
    ),
  ];

  List<ExpenseEntry> expenseRows = <ExpenseEntry>[];

  CashDay dayWithState() => CashDay(
        id: dayRecord.id,
        counterCode: dayRecord.counterCode,
        businessDate: dayRecord.businessDate,
        currency: dayRecord.currency,
        openingFloatMinor: dayRecord.openingFloatMinor,
        state: state,
        ledgerCashMinor: dayRecord.ledgerCashMinor,
        unlinkedCount: dayRecord.unlinkedCount,
        unlinkedMinor: dayRecord.unlinkedMinor,
      );

  @override
  Future<CashDay> openDay({
    required String counterCode,
    required DateTime businessDate,
    required String currency,
    required int openingFloatMinor,
  }) async {
    openedCounter = counterCode;
    openedFloat = openingFloatMinor;
    opened = dayWithState();
    return opened!;
  }

  @override
  Future<CashDay> day(String cashDayId) async => dayWithState();

  @override
  Future<HandoverSlip> closeDay({
    required String counterCode,
    required DateTime businessDate,
    required String currency,
    required int openingFloatMinor,
    required String idempotencyKey,
  }) async {
    closedKey = idempotencyKey;
    if (offlineClose) {
      throw const CashException('offline', 'No connection.', offline: true);
    }
    callOrder.add('close');
    closeKeys.add(idempotencyKey);
    state = 'closed';
    return slip;
  }

  @override
  Future<CashDay> reopenDay({
    required String cashDayId,
    required String reason,
    required String idempotencyKey,
    String? approvedBy,
  }) async {
    reopenedReason = reason;
    reopenedApprover = approvedBy;
    state = 'open';
    return dayWithState();
  }

  @override
  Future<bool> verifyCode({required String slipNo, required String code}) async {
    verifiedSlip = slipNo;
    verifiedCode = code;
    return verifyAnswer;
  }

  @override
  Future<List<ExpenseCategory>> expenseCategories() async => categories;

  @override
  Future<List<ExpenseEntry>> expenses(String cashDayId) async {
    if (failExpenses) {
      throw const CashException('offline', 'No connection.', offline: true);
    }
    return expenseRows;
  }

  @override
  Future<List<ExpenseEntry>> pendingExpenses() async =>
      expenseRows.where((item) => item.isPending).toList();

  @override
  Future<String> uploadExpensePhoto({
    required Uint8List bytes,
    required String contentType,
    required String idempotencyKey,
  }) async {
    uploadedType = contentType;
    uploadedBytes = bytes.length;
    uploadedKey = idempotencyKey;
    if (offlineExpense) {
      throw const CashException('offline', 'No connection.', offline: true);
    }
    callOrder.add('photo');
    return 'photo-1';
  }

  @override
  Future<Uint8List> expensePhoto(String photoFileId) async {
    photoRequested = photoFileId;
    return photoBytes;
  }

  @override
  Future<List<CashApprover>> cashApprovers() async => approvers;

  @override
  Future<List<CashDayHistory>> cashDayHistory() async => historyRows;

  @override
  Future<ExpenseEntry> addExpense({
    required String cashDayId,
    required String categoryId,
    required int amountMinor,
    required String note,
    required String idempotencyKey,
    String? photoFileId,
  }) async {
    addedKey = idempotencyKey;
    addedPhotoFileId = photoFileId;
    if (offlineExpense || offlineAdd) {
      throw const CashException('offline', 'No connection.', offline: true);
    }
    if (refuseAdd) {
      throw const CashException('expense_category_invalid', 'That expense category is not active.');
    }
    callOrder.add('expense');
    final category = categories.firstWhere((item) => item.id == categoryId);
    final cap = category.perEntryCapMinor;
    final entry = ExpenseEntry(
      id: 'exp-${expenseRows.length + 1}',
      cashDayId: cashDayId,
      categoryId: categoryId,
      categoryLabel: category.name,
      amountMinor: amountMinor,
      currency: 'PKR',
      note: note,
      needsApproval: cap != null && amountMinor > cap,
      photoFileId: photoFileId ?? '',
    );
    expenseRows = <ExpenseEntry>[...expenseRows, entry];
    return entry;
  }

  @override
  Future<ExpenseEntry> decideExpense({
    required String expenseId,
    required String decision,
    required String reason,
  }) async {
    final current = expenseRows.firstWhere((item) => item.id == expenseId);
    final decided = ExpenseEntry(
      id: current.id,
      cashDayId: current.cashDayId,
      categoryId: current.categoryId,
      categoryLabel: current.categoryLabel,
      amountMinor: current.amountMinor,
      currency: current.currency,
      note: current.note,
      needsApproval: current.needsApproval,
      decision: decision,
      decisionReason: reason,
      decidedBy: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    );
    expenseRows = <ExpenseEntry>[
      for (final item in expenseRows) item.id == expenseId ? decided : item,
    ];
    return decided;
  }

  @override
  Future<List<HandoverSlip>> pendingHandovers() async => pending;

  @override
  Future<HandoverReceipt> receive({
    required String handoverId,
    required int countedMinor,
    required String outcome,
    required String varianceReason,
    required String verificationCode,
    required String idempotencyKey,
  }) async {
    if (receiveError != null) throw CashException(receiveError!, 'refused');
    receivedKey = idempotencyKey;
    received = ReceiveCall(handoverId, countedMinor, outcome, varianceReason, verificationCode);
    return HandoverReceipt(
      id: 'receipt-1',
      countedMinor: countedMinor,
      expectedMinor: slip.totalMinor,
      varianceMinor: countedMinor - slip.totalMinor,
      outcome: outcome,
      reason: varianceReason,
      receivedAt: '2026-08-14T19:00:00Z',
      approverId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
    );
  }
}

class ReceiveCall {
  const ReceiveCall(
    this.handoverId,
    this.countedMinor,
    this.outcome,
    this.reason,
    this.code,
  );

  final String handoverId;
  final int countedMinor;
  final String outcome;
  final String reason;
  final String code;
}

Widget wrap(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      locale: const Locale('en'),
      home: Scaffold(body: child),
    );

CashCloseQueue memoryQueue(CashRepository repository) =>
    CashCloseQueue(repository: repository, store: MemoryCashCloseQueueStore());

CashExpenseQueue memoryExpenseQueue(CashRepository repository) =>
    CashExpenseQueue(repository: repository, store: MemoryCashExpenseQueueStore());

/// Gives the test a window tall enough to mount the whole close list. The list
/// lazily builds its children, so a short window hides the lower cards.
void tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 2800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Taps a control after scrolling it into view: the close screen is a long list
/// and the test window is shorter than the live desktop window.
Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> openDay(WidgetTester tester) async {
  await tester.enterText(find.byKey(const Key('cash-float')), '5000');
  await tapKey(tester, 'cash-open');
}

void main() {
  testWidgets('the cashier opens a day, sees the ledger cash and closes it with a code',
      (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository();
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
    )));
    await tester.pumpAndSettle();

    await openDay(tester);

    expect(repo.openedCounter, 'C-1');
    expect(repo.openedFloat, 500000);
    expect(find.byKey(const Key('cash-ledger-card')), findsOneWidget);
    expect(find.byKey(const Key('cash-expense-card')), findsOneWidget);

    await tapKey(tester, 'cash-close');

    expect(find.byKey(const Key('cash-slip')), findsOneWidget);
    expect(find.byKey(const Key('cash-code')), findsOneWidget);
    expect(tester.widget<SelectableText>(find.byKey(const Key('cash-code'))).data, 'ABCD2345');
    expect(repo.closedKey, isNotEmpty);
    // The day is read again after the close, so its state is closed.
    expect(repo.state, 'closed');
  });

  testWidgets('two quick taps on close send one key, so the server keeps one slip',
      (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository();
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
    )));
    await tester.pumpAndSettle();
    await openDay(tester);

    final close = find.byKey(const Key('cash-close'));
    await tester.ensureVisible(close);
    await tester.pumpAndSettle();
    await tester.tap(close);
    await tester.tap(close);
    await tester.pumpAndSettle();

    expect(repo.closeKeys.toSet(), hasLength(1), reason: 'both taps carry one key');
    expect(find.byKey(const Key('cash-slip')), findsOneWidget);
  });

  testWidgets('the desk chips fill the amount and the summary shows the hand-over figure',
      (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository();
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
    )));
    await tester.pumpAndSettle();
    await openDay(tester);

    await tapKey(tester, 'cash-expense-chip-300');
    expect(
      tester.widget<TextField>(find.byKey(const Key('cash-expense-amount'))).controller!.text,
      '300',
    );
    await tapKey(tester, 'cash-expense-add');

    // Float 5,000.00 + ledger cash 12,500.00 - counted expense 300.00.
    expect(
      find.descendant(
        of: find.byKey(const Key('cash-to-hand-over')),
        matching: find.text('PKR 17,200.00'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a close without a connection waits with its key and sends once',
      (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository()..offlineClose = true;
    final queue = memoryQueue(repo);
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: queue,
      now: DateTime.utc(2026, 8, 14),
    )));
    await tester.pumpAndSettle();

    await tapKey(tester, 'cash-open');
    await tapKey(tester, 'cash-close');

    expect(find.byKey(const Key('cash-queue-note')), findsOneWidget);
    expect(queue.pending, hasLength(1));
    final key = queue.pending.single.idempotencyKey;

    repo.offlineClose = false;
    await tapKey(tester, 'cash-queue-send');

    expect(repo.closedKey, key, reason: 'the retry must carry the queued key');
    expect(queue.pending, isEmpty);
    expect(tester.widget<SelectableText>(find.byKey(const Key('cash-code'))).data, 'ABCD2345');
  });

  testWidgets('a closed day offers a reopen with a reason and returns to open', (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository();
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
      permissions: const CashPermissions(reopen: true)
    )));
    await tester.pumpAndSettle();

    await openDay(tester);
    await tapKey(tester, 'cash-close');
    expect(find.byKey(const Key('cash-reopen')), findsOneWidget);

    await tapKey(tester, 'cash-reopen');
    expect(find.byKey(const Key('cash-reopen-dialog')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('cash-reason-field')), 'wrong drawer count');
    await tester.tap(find.byKey(const Key('cash-reopen-approver')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sana Principal').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cash-reason-confirm')));
    await tester.pumpAndSettle();

    expect(repo.reopenedReason, 'wrong drawer count');
    expect(repo.reopenedApprover, 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
    expect(repo.state, 'open');
    expect(find.byKey(const Key('cash-slip')), findsNothing);
    expect(find.byKey(const Key('cash-queue-note')), findsOneWidget);
  });

  testWidgets('the reopen control is hidden without its permission', (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository();
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
      permissions: const CashPermissions()
    )));
    await tester.pumpAndSettle();

    await openDay(tester);
    await tapKey(tester, 'cash-close');

    expect(find.byKey(const Key('cash-slip')), findsOneWidget);
    expect(find.byKey(const Key('cash-reopen')), findsNothing);
    // The code check and the inbox are the receiver's tools, not the cashier's.
    expect(find.byKey(const Key('cash-verify-card')), findsNothing);
    expect(find.byKey(const Key('cash-inbox-open')), findsNothing);
  });

  testWidgets('the device checks a printed slip code and shows both answers', (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository();
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
      permissions: const CashPermissions(receive: true)
    )));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('cash-verify-slip')), 'HS-20260814-C-1-abc');
    await tester.enterText(find.byKey(const Key('cash-verify-code')), 'abcd2345');
    await tapKey(tester, 'cash-verify');

    expect(repo.verifiedSlip, 'HS-20260814-C-1-abc');
    expect(repo.verifiedCode, 'abcd2345');
    expect(
      tester.widget<Text>(find.byKey(const Key('cash-verify-result'))).data,
      'The code matches this slip.',
    );

    repo.verifyAnswer = false;
    await tapKey(tester, 'cash-verify');
    expect(
      tester.widget<Text>(find.byKey(const Key('cash-verify-result'))).data,
      'The code does not match this slip.',
    );
  });

  testWidgets('an expense is recorded, a cap makes it wait, and a second person approves it',
      (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository();
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
      permissions: const CashPermissions(approveExpense: true)
    )));
    await tester.pumpAndSettle();

    await openDay(tester);

    // 400 is under the 500 cap, so it counts at once.
    await tester.enterText(find.byKey(const Key('cash-expense-amount')), '400');
    await tapKey(tester, 'cash-expense-add');
    expect(repo.expenseRows.single.needsApproval, isFalse);
    expect(find.byKey(const Key('cash-expense-exp-1')), findsOneWidget);

    // 600 is over the cap, so it waits for a decision.
    await tester.enterText(find.byKey(const Key('cash-expense-amount')), '600');
    await tapKey(tester, 'cash-expense-add');
    expect(repo.expenseRows.last.needsApproval, isTrue);
    expect(find.byKey(const Key('cash-expense-approve-exp-2')), findsOneWidget);

    await tapKey(tester, 'cash-expense-approve-exp-2');
    expect(repo.expenseRows.last.decision, 'approved');
  });

  testWidgets('the receiver counts a slip, gives a reason and sees the variance',
      (tester) async {
    final repo = FakeCashRepository()
      ..pending = [
        const HandoverSlip(
          id: 'slip-1',
          slipNo: 'HS-20260814-C-1-abc',
          counterCode: 'C-1',
          businessDate: '2026-08-14',
          currency: 'PKR',
          openingFloatMinor: 500000,
          cashReceivedMinor: 1250000,
          expensesMinor: 100000,
          totalMinor: 1650000,
          closedBy: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          closedAt: '2026-08-14T18:00:00Z',
        ),
      ];

    await tester.pumpWidget(wrap(HandoverInboxScreen(repository: repo)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cash-inbox-count-slip-1')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('cash-inbox-counted')), '16000');
    await tester.enterText(find.byKey(const Key('cash-inbox-reason')), 'short by 500');
    await tester.enterText(find.byKey(const Key('cash-inbox-code')), 'abcd2345');
    await tester.tap(find.byKey(const Key('cash-inbox-submit')));
    await tester.pumpAndSettle();

    expect(repo.received?.countedMinor, 1600000);
    expect(repo.received?.outcome, CashOutcome.acceptedWithVariance);
    expect(repo.received?.reason, 'short by 500');
    expect(repo.received?.code, 'ABCD2345');
    expect(find.byKey(const Key('cash-inbox-receipt')), findsOneWidget);
    expect(find.byKey(const Key('cash-inbox-variance')), findsOneWidget);
    expect(find.byKey(const Key('cash-inbox-approver')), findsOneWidget);
  });

  testWidgets('the receiver needs a reason for a different count', (tester) async {
    final repo = FakeCashRepository()
      ..pending = [
        const HandoverSlip(
          id: 'slip-1',
          slipNo: 'HS-20260814-C-1-abc',
          counterCode: 'C-1',
          businessDate: '2026-08-14',
          currency: 'PKR',
          openingFloatMinor: 500000,
          cashReceivedMinor: 1250000,
          expensesMinor: 100000,
          totalMinor: 1650000,
          closedBy: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
          closedAt: '2026-08-14T18:00:00Z',
        ),
      ];

    await tester.pumpWidget(wrap(HandoverInboxScreen(repository: repo)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cash-inbox-count-slip-1')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('cash-inbox-counted')), '16000');
    await tester.tap(find.byKey(const Key('cash-inbox-submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cash-inbox-dialog-error')), findsOneWidget);
    expect(repo.received, isNull);
  });

  testWidgets('a photo category needs a photo and sends its file id', (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository();
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
      capturePhoto: () async => CashPhoto(
        bytes: Uint8List.fromList([1, 2, 3]),
        contentType: 'image/jpeg',
      ),
    )));
    await tester.pumpAndSettle();
    await openDay(tester);

    // Repair needs a photo. Add without one is refused on the screen.
    await tapKey(tester, 'cash-expense-category');
    await tester.tap(find.text('Repair').last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('cash-expense-amount')), '600');
    await tapKey(tester, 'cash-expense-add');
    expect(repo.expenseRows, isEmpty);
    expect(
      tester.widget<Text>(find.byKey(const Key('cash-expense-status'))).data,
      'This category needs a photo. Take one before you add the expense.',
    );

    await tapKey(tester, 'cash-expense-photo');
    expect(find.byKey(const Key('cash-expense-photo-ready')), findsOneWidget);
    await tapKey(tester, 'cash-expense-add');

    expect(repo.uploadedType, 'image/jpeg');
    expect(repo.uploadedBytes, 3);
    expect(repo.addedPhotoFileId, 'photo-1');
    expect(repo.expenseRows.single.photoFileId, 'photo-1');
  });

  testWidgets('the supervisor screen approves a branch expense away from the close',
      (tester) async {
    final repo = FakeCashRepository()
      ..expenseRows = [
        const ExpenseEntry(
          id: 'exp-9',
          cashDayId: 'day-1',
          counterCode: 'C-2',
          businessDate: '2026-08-14',
          categoryId: 'cat-repair',
          categoryLabel: 'Repair',
          amountMinor: 90000,
          currency: 'PKR',
          needsApproval: true,
          enteredBy: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        ),
      ];

    await tester.pumpWidget(wrap(CashApprovalScreen(repository: repo)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cash-approval-exp-9')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cash-approve-exp-9')));
    await tester.pumpAndSettle();

    expect(repo.expenseRows.single.decision, 'approved');
    expect(find.byKey(const Key('cash-approvals-empty')), findsOneWidget);
  });

  testWidgets('the history screen shows a closed day, its variance and approver', (tester) async {
    final repo = FakeCashRepository()
      ..historyRows = [
        const CashDayHistory(
          cashDayId: 'day-1',
          counterCode: 'C-1',
          businessDate: '2026-08-14',
          currency: 'PKR',
          state: 'disputed',
          slipNo: 'HS-20260814-C-1-abc',
          totalMinor: 1650000,
          countedMinor: 1600000,
          varianceMinor: -50000,
          outcome: CashOutcome.disputed,
          reason: 'short by 500',
          approverId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
          approverName: 'Sana Principal',
        ),
      ];

    await tester.pumpWidget(wrap(CashDayHistoryScreen(repository: repo)));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('cash-history-day-1')), findsOneWidget);
    expect(find.byKey(const Key('cash-history-approver-day-1')), findsOneWidget);
    // The auditor reads the approver's name, not a shortened user id.
    expect(find.textContaining('Sana Principal'), findsOneWidget);
    expect(find.textContaining('bbbbbbbb'), findsNothing);
    expect(find.textContaining('Disputed'), findsOneWidget);
    expect(find.byKey(const Key('cash-reopen')), findsNothing);
  });

  testWidgets('a reopen with no active approver says so and sends nothing', (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository()..approvers = <CashApprover>[];
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
      permissions: const CashPermissions(reopen: true),
    )));
    await tester.pumpAndSettle();

    await openDay(tester);
    await tapKey(tester, 'cash-close');
    await tapKey(tester, 'cash-reopen');

    // No dialog opens: it could never be submitted.
    expect(find.byKey(const Key('cash-reopen-dialog')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('cash-error'))).data,
      'No active staff member is available to approve. Ask the office to add one.',
    );
    expect(repo.reopenedReason, isNull);
  });

  testWidgets('the supervisor approval screen opens the stored expense photo', (tester) async {
    final repo = FakeCashRepository()
      ..expenseRows = [
        const ExpenseEntry(
          id: 'exp-9',
          cashDayId: 'day-1',
          categoryId: 'cat-repair',
          categoryLabel: 'Repair',
          amountMinor: 90000,
          currency: 'PKR',
          needsApproval: true,
          photoFileId: 'photo-1',
          enteredBy: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        ),
      ];

    await tester.pumpWidget(wrap(CashApprovalScreen(repository: repo)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('cash-approval-photo-exp-9')));
    await tester.pumpAndSettle();

    expect(repo.photoRequested, 'photo-1');
    expect(find.byKey(const Key('cash-photo-dialog')), findsOneWidget);
    expect(find.byKey(const Key('cash-photo-image')), findsOneWidget);
  });

  testWidgets('the history screen opens the day expenses and their photo', (tester) async {
    final repo = FakeCashRepository()
      ..historyRows = [
        const CashDayHistory(
          cashDayId: 'day-1',
          counterCode: 'C-1',
          businessDate: '2026-08-14',
          currency: 'PKR',
          state: 'disputed',
          slipNo: 'HS-20260814-C-1-abc',
          totalMinor: 1650000,
          countedMinor: 1600000,
          varianceMinor: -50000,
          outcome: CashOutcome.disputed,
          reason: 'short by 500',
          approverId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        ),
      ]
      ..expenseRows = [
        const ExpenseEntry(
          id: 'exp-9',
          cashDayId: 'day-1',
          categoryId: 'cat-repair',
          categoryLabel: 'Repair',
          amountMinor: 90000,
          currency: 'PKR',
          note: 'door hinge',
          photoFileId: 'photo-1',
          enteredBy: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        ),
      ];

    await tester.pumpWidget(wrap(CashDayHistoryScreen(repository: repo)));
    await tester.pumpAndSettle();

    await tapKey(tester, 'cash-history-expenses-day-1');
    expect(find.byKey(const Key('cash-history-expense-exp-9')), findsOneWidget);
    expect(find.textContaining('door hinge'), findsOneWidget);

    await tapKey(tester, 'cash-history-photo-exp-9');
    expect(repo.photoRequested, 'photo-1');
    expect(find.byKey(const Key('cash-photo-dialog')), findsOneWidget);
    expect(find.byKey(const Key('cash-photo-image')), findsOneWidget);
  });

  testWidgets('a queued expense lets the cashier close offline and sends the expense before the close',
      (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository()..offlineExpense = true;
    final closeQueue = memoryQueue(repo);
    final expenseQueue = memoryExpenseQueue(repo);
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: closeQueue,
      expenseQueue: expenseQueue,
      now: DateTime.utc(2026, 8, 14),
      capturePhoto: () async => CashPhoto(
        bytes: Uint8List.fromList([1, 2, 3]),
        contentType: 'image/jpeg',
      ),
    )));
    await tester.pumpAndSettle();
    await openDay(tester);

    await tapKey(tester, 'cash-expense-category');
    await tester.tap(find.text('Repair').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('cash-expense-amount')), '600');
    await tapKey(tester, 'cash-expense-photo');
    await tapKey(tester, 'cash-expense-add');

    expect(repo.expenseRows, isEmpty);
    expect(expenseQueue.pending, hasLength(1));
    final queued = expenseQueue.pending.single;
    expect(queued.hasPhotoBytes, isTrue);
    expect(queued.photoBytesBase64, base64Encode([1, 2, 3]));
    expect(queued.photoContentType, 'image/jpeg');
    expect(find.byKey(Key('cash-expense-queue-${queued.idempotencyKey}')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('cash-expense-status'))).data,
      'The server did not answer. The expense and its photo are saved on this device and will send later.',
    );

    // The cashier can still close. The close waits behind the expense.
    expect(find.byKey(const Key('cash-expense-queued-warning')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('cash-close'))).onPressed,
      isNotNull,
    );
    await tapKey(tester, 'cash-close');
    expect(repo.closeKeys, isEmpty);
    expect(closeQueue.pending, hasLength(1));
    expect(find.byKey(const Key('cash-queue-note')), findsOneWidget);

    repo.offlineExpense = false;
    await tapKey(tester, 'cash-queue-send');

    expect(repo.uploadedKey, queued.idempotencyKey);
    expect(repo.addedKey, queued.idempotencyKey);
    expect(repo.addedPhotoFileId, 'photo-1');
    expect(repo.expenseRows.single.photoFileId, 'photo-1');
    expect(expenseQueue.pending, isEmpty);
    expect(closeQueue.pending, isEmpty);
    expect(
      repo.callOrder,
      ['photo', 'expense', 'close'],
      reason: 'the expense reaches the ledger before the slip',
    );
    expect(find.byKey(const Key('cash-slip')), findsOneWidget);
  });

  testWidgets('a waiting expense keeps the queued close unsent until it succeeds', (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository()..offlineExpense = true;
    final closeQueue = memoryQueue(repo);
    final expenseQueue = memoryExpenseQueue(repo);
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: closeQueue,
      expenseQueue: expenseQueue,
      now: DateTime.utc(2026, 8, 14),
    )));
    await tester.pumpAndSettle();
    await openDay(tester);

    await tester.enterText(find.byKey(const Key('cash-expense-amount')), '100');
    await tapKey(tester, 'cash-expense-add');
    await tapKey(tester, 'cash-close');
    expect(closeQueue.pending, hasLength(1));

    // The expense now has a refused reply, so it stays queued. The close must
    // not slip past it.
    repo.offlineExpense = false;
    repo.refuseAdd = true;
    await tapKey(tester, 'cash-queue-send');

    expect(expenseQueue.pending, hasLength(1));
    expect(closeQueue.pending, hasLength(1));
    expect(repo.closeKeys, isEmpty);
    expect(find.byKey(const Key('cash-slip')), findsNothing);
  });

  testWidgets('the summary marks the hand-over incomplete when the expenses did not load',
      (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository()..failExpenses = true;
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      now: DateTime.utc(2026, 8, 14),
    )));
    await tester.pumpAndSettle();
    await openDay(tester);

    expect(find.byKey(const Key('cash-expenses-load-error')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('cash-to-hand-over')),
        matching: find.text('Incomplete'),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('PKR 17,500.00'), findsNothing);
  });

  testWidgets('a photo too large to keep offline is refused with a clear message',
      (tester) async {
    tallWindow(tester);
    final repo = FakeCashRepository()..offlineExpense = true;
    final expenseQueue = memoryExpenseQueue(repo);
    await tester.pumpWidget(wrap(CashCloseScreen(
      repository: repo,
      queue: memoryQueue(repo),
      expenseQueue: expenseQueue,
      now: DateTime.utc(2026, 8, 14),
      capturePhoto: () async => CashPhoto(
        bytes: Uint8List(CashExpenseQueue.maxPhotoBytes + 1),
        contentType: 'image/jpeg',
      ),
    )));
    await tester.pumpAndSettle();
    await openDay(tester);

    await tapKey(tester, 'cash-expense-category');
    await tester.tap(find.text('Repair').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('cash-expense-amount')), '600');
    await tapKey(tester, 'cash-expense-photo');
    await tapKey(tester, 'cash-expense-add');

    expect(expenseQueue.pending, isEmpty);
    expect(
      tester.widget<Text>(find.byKey(const Key('cash-expense-status'))).data,
      'This photo is too large to keep on this device. Add the expense when the connection returns.',
    );
  });

  test('the queue refuses a photo that would pass its total budget', () async {
    final repo = FakeCashRepository();
    final queue = memoryExpenseQueue(repo);
    final big = base64Encode(Uint8List(CashExpenseQueue.maxPhotoBytes));
    final perPhoto = QueuedExpense(
      idempotencyKey: 'probe',
      cashDayId: 'day-1',
      categoryId: 'cat-repair',
      amountMinor: 600,
      photoBytesBase64: big,
    ).photoByteLength;
    final fits = CashExpenseQueue.maxTotalPhotoBytes ~/ perPhoto;
    for (var i = 0; i < fits; i++) {
      await queue.add(QueuedExpense(
        idempotencyKey: 'key-$i',
        cashDayId: 'day-1',
        categoryId: 'cat-repair',
        amountMinor: 600,
        photoBytesBase64: big,
      ));
    }

    await expectLater(
      queue.add(QueuedExpense(
        idempotencyKey: 'key-over',
        cashDayId: 'day-1',
        categoryId: 'cat-repair',
        amountMinor: 600,
        photoBytesBase64: big,
      )),
      throwsA(isA<CashException>().having((e) => e.code, 'code', 'queue_full')),
    );
    expect(queue.pending, hasLength(fits));
  });

  test('a queued expense whose photo stored does not upload the photo again', () async {
    final repo = FakeCashRepository()..offlineAdd = true;
    final queue = memoryExpenseQueue(repo);
    final photoId = await repo.uploadExpensePhoto(
      bytes: Uint8List.fromList([1]),
      contentType: 'image/jpeg',
      idempotencyKey: 'key-1',
    );
    await queue.add(QueuedExpense(
      idempotencyKey: 'key-1',
      cashDayId: 'day-1',
      categoryId: 'cat-repair',
      amountMinor: 600,
      photoFileId: photoId,
    ));
    repo.offlineAdd = false;
    repo.uploadedKey = null;

    final result = await queue.flush();

    expect(result.sent, hasLength(1));
    expect(repo.uploadedKey, isNull, reason: 'the stored photo is reused');
    expect(repo.addedKey, 'key-1');
    expect(result.sent.single.photoFileId, 'photo-1');
    expect(queue.pending, isEmpty);
  });

  testWidgets('the close screen fits 360 px and a desktop width', (tester) async {
    for (final size in const [Size(360, 2600), Size(1440, 2600)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = FakeCashRepository();
      await tester.pumpWidget(wrap(CashCloseScreen(
        repository: repo,
        queue: memoryQueue(repo),
        now: DateTime.utc(2026, 8, 14),
      )));
      await tester.pumpAndSettle();

      await openDay(tester);
      await tapKey(tester, 'cash-close');

      expect(find.byKey(const Key('cash-slip')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'overflow at ${size.width} px');

      // Drop the old tree (and any open dialog) before the next width.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('the handover inbox fits 360 px and a desktop width', (tester) async {
    for (final size in const [Size(360, 2600), Size(1440, 2600)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = FakeCashRepository()
        ..pending = [
          const HandoverSlip(
            id: 'slip-1',
            slipNo: 'HS-20260814-C-1-abc',
            counterCode: 'C-1',
            businessDate: '2026-08-14',
            currency: 'PKR',
            openingFloatMinor: 500000,
            cashReceivedMinor: 1250000,
            expensesMinor: 100000,
            totalMinor: 1650000,
            closedBy: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
            closedAt: '2026-08-14T18:00:00Z',
          ),
        ];

      await tester.pumpWidget(wrap(HandoverInboxScreen(repository: repo)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('cash-inbox-count-slip-1')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('cash-inbox-counted')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'overflow at ${size.width} px');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    }
  });

  test('the queue keeps one key per close and retries with it', () async {
    final repo = FakeCashRepository()..offlineClose = true;
    final queue = memoryQueue(repo);
    await queue.add(QueuedClose(
      idempotencyKey: 'key-1',
      counterCode: 'C-1',
      businessDate: '2026-08-14',
      currency: 'PKR',
      openingFloatMinor: 500000,
    ));

    var result = await queue.flush();
    expect(result.sent, isEmpty);
    expect(result.remaining.single.attempts, 1);
    expect(result.remaining.single.idempotencyKey, 'key-1');

    repo.offlineClose = false;
    result = await queue.flush();
    expect(result.sent, hasLength(1));
    expect(result.remaining, isEmpty);
    expect(repo.closedKey, 'key-1');
  });
}
