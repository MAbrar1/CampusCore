import 'dart:convert';
import 'dart:io';

import 'package:campuscore_app/app.dart';
import 'package:campuscore_app/features/fees/fees_models.dart';
import 'package:campuscore_app/features/fees/fees_repository.dart';
import 'package:campuscore_app/features/fees/quick/quick_collect.dart';
import 'package:campuscore_app/features/fees/quick/quick_counter_screen.dart';
import 'package:campuscore_app/features/fees/quick/void_models.dart';
import 'package:campuscore_app/features/fees/quick/void_repository.dart';
import 'package:campuscore_app/features/fees/quick/void_screens.dart';
import 'package:campuscore_app/shell/session_identity.dart';
import 'package:campuscore_domain/campuscore_domain.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

StudentFees _student() => StudentFees(
      id: 'student-1',
      name: 'Ayesha Khan',
      className: 'Grade 7-B',
      vouchers: [
        DueVoucher(
          id: 'voucher-tuition',
          label: 'Tuition · November',
          dueOn: DateTime.utc(2026, 11, 30),
          outstandingMinor: 950000,
        ),
        DueVoucher(
          id: 'voucher-transport',
          label: 'Transport · November',
          dueOn: DateTime.utc(2026, 11, 30),
          outstandingMinor: 250000,
        ),
      ],
    );

class _FakeFeeRepository implements FeeCounterRepository {
  _FakeFeeRepository(this.students);

  final List<StudentFees> students;
  final List<CollectRequest> collects = <CollectRequest>[];
  final List<ReverseRequest> reverses = <ReverseRequest>[];

  @override
  Future<List<StudentFees>> search(String query) async => query.trim().isEmpty
      ? students
      : students
          .where((s) => s.name.toLowerCase().contains(query.trim().toLowerCase()))
          .toList();

  @override
  Future<Receipt?> findReceipt(String idempotencyKey) async => null;

  @override
  Future<Receipt> collect(CollectRequest request) async {
    collects.add(request);
    final allocation = allocateFees(
      vouchers: request.vouchers,
      amountMinor: request.amountMinor,
      allowAdvance: request.allowAdvance,
    );
    return Receipt(
      reference: 'RC-${collects.length}',
      studentId: request.studentId,
      amountMinor: request.amountMinor,
      currency: request.currency,
      method: request.method,
      lines: allocation.lines,
      advanceMinor: allocation.advanceMinor,
      collectedAt: DateTime.utc(2026, 8, 14, 9),
      idempotencyKey: request.idempotencyKey,
      tenders: request.tenders,
    );
  }

  @override
  Future<ReceiptReversal> reverse(ReverseRequest request) async {
    reverses.add(request);
    return ReceiptReversal(
      reference: 'RV-${request.receipt.reference}',
      receiptReference: request.receipt.reference,
      studentId: request.receipt.studentId,
      amountMinor: -request.receipt.amountMinor,
      currency: request.receipt.currency,
      reason: request.reason,
      approvedBy: request.approvedBy,
      reversedAt: DateTime.utc(2026, 8, 14, 10),
    );
  }
}

class _FixedVoidRepository implements FeeVoidRepository {
  _FixedVoidRepository(this.items, {this.policy = const VoidPolicy()});

  List<VoidRequestModel> items;
  final VoidPolicy policy;
  final List<String> decisions = <String>[];

  @override
  Future<VoidTrail> loadTrail() async => VoidTrail(items: items, policy: policy);

  @override
  Future<VoidRequestModel> requestVoid({
    required Receipt receipt,
    required String reason,
  }) async =>
      throw const FeeCollectException('unused', 'not used');

  @override
  Future<VoidRequestModel> decideVoid({
    required String requestId,
    required bool approve,
    required String reason,
    required String approverId,
  }) async {
    decisions.add('$requestId:$approve:$approverId');
    final updated = items
        .map((item) => item.id == requestId
            ? item.copyWith(
                state: approve ? voidApproved : voidRejected,
                decidedBy: approverId,
                decisionReason: reason,
                decidedAt: DateTime.utc(2026, 8, 14, 10),
                reversalReference: approve ? 'RV-${item.receiptReference}' : '',
              )
            : item)
        .toList();
    items = updated;
    return updated.firstWhere((item) => item.id == requestId);
  }
}

Widget _wrap(Widget child) => MaterialApp(
      theme: CampusCoreTheme.light(),
      home: Scaffold(body: child),
    );

void _tallWindow(WidgetTester tester) {
  tester.view.physicalSize = const Size(1400, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pumpQuick(
  WidgetTester tester,
  _FakeFeeRepository repo, {
  FeeVoidRepository? voids,
  VoidPolicy policy = const VoidPolicy(),
  VoidApproverIdentity approver = const VoidApproverIdentity(userId: 'owner-1', roles: ['tenant_admin']),
}) async {
  _tallWindow(tester);
  await tester.pumpWidget(_wrap(QuickCounterScreen(
    repository: repo,
    voidRepository: voids ?? LocalFeeVoidRepository(ledger: repo, requesterId: 'cashier-1',
        clock: () => DateTime.utc(2026, 8, 14, 9)),
    voidPolicy: policy,
    approver: approver,
    now: DateTime.utc(2026, 8, 14, 9),
  )));
  await tester.pumpAndSettle();
}

void main() {
  group('quick collect model', () {
    test('suggests exact chips and drops duplicate amounts', () {
      final chips = suggestedAmountChips(_student());
      expect(chips.map((chip) => chip.kind).toList(), ['instalment', 'full', 'tuition', 'part']);
      expect(chips[0].amountMinor, 250000, reason: 'transport sorts first on the same due date');
      expect(chips[1].amountMinor, 1200000);
      expect(chips[2].amountMinor, 950000);
      expect(chips[3].amountMinor, 600000);
    });

    test('keeps distinct chips and previews the tuition-only amount', () {
      final student = StudentFees(
        id: 'student-2',
        name: 'Hassan Raza',
        className: 'Grade 6',
        vouchers: [
          DueVoucher(
            id: 'v1',
            label: 'Transport · November',
            dueOn: DateTime.utc(2026, 11, 1),
            outstandingMinor: 200000,
          ),
          DueVoucher(
            id: 'v2',
            label: 'Tuition · November',
            dueOn: DateTime.utc(2026, 11, 2),
            outstandingMinor: 500000,
          ),
        ],
      );
      final chips = suggestedAmountChips(student);
      expect(chips.map((c) => c.amountMinor).toSet().length, chips.length);
      final tuition = chips.firstWhere((c) => c.kind == 'tuition');
      expect(tuition.amountMinor, 500000);
      final part = chips.firstWhere((c) => c.kind == 'part');
      expect(part.amountMinor, 350000);
    });

    test('calculates change and refuses a short tender', () {
      expect(quickChangeMinor(cashDueMinor: 1200000, tenderedMinor: 1500000), 300000);
      expect(quickChangeMinor(cashDueMinor: 1200000, tenderedMinor: 1200000), 0);
      expect(quickChangeMinor(cashDueMinor: 1200000, tenderedMinor: 1000000), isNull);
      expect(parseQuickMinor('5000'), 500000);
      expect(parseQuickMinor('5000.50'), 500050);
      expect(parseQuickMinor('bad'), isNull);
    });
  });

  group('quick collect screen', () {
    testWidgets('F searches, Enter picks the only student and Enter collects', (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      await _pumpQuick(tester, repo);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pump();
      final editable = tester.widget<EditableText>(
        find.descendant(of: find.byKey(const Key('quick-search')), matching: find.byType(EditableText)),
      );
      expect(editable.focusNode.hasFocus, isTrue, reason: 'F focuses the search field');

      await tester.enterText(find.byKey(const Key('quick-search')), 'Ayesha');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quick-panel')), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(repo.collects, hasLength(1));
      expect(repo.collects.single.amountMinor, 1200000);
      expect(find.byKey(const Key('quick-receipt')), findsOneWidget);
      expect(find.byKey(const Key('quick-recent-RC-1')), findsOneWidget);
      expect(find.byKey(const Key('quick-tally-cash')), findsOneWidget);
    });

    testWidgets('a chip fills the amount and tendered cash shows change', (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      await _pumpQuick(tester, repo);
      await tester.tap(find.byKey(const Key('quick-student-student-1')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('quick-chip-part')));
      await tester.tap(find.byKey(const Key('quick-chip-part')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(const Key('quick-amount'))).controller!.text,
        '6000',
      );

      await tester.enterText(find.byKey(const Key('quick-tendered')), '7000');
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('quick-change'))).data,
        contains('PKR 1,000.00'),
      );

      await tester.ensureVisible(find.byKey(const Key('quick-collect')));
      await tester.tap(find.byKey(const Key('quick-collect')));
      await tester.pumpAndSettle();
      expect(repo.collects.single.amountMinor, 600000);
      expect(repo.collects.single.tenders.single.method, PaymentMethod.cash);
    });

    testWidgets('split payment records cash and wallet lines that add up', (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      await _pumpQuick(tester, repo);
      await tester.tap(find.byKey(const Key('quick-student-student-1')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('quick-split-toggle')));
      await tester.tap(find.byKey(const Key('quick-split-toggle')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('quick-split-cash')), '5000');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quick-wallet-easyPaisa')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('quick-split-wallet'))).data,
        contains('PKR 7,000.00'),
      );

      await tester.ensureVisible(find.byKey(const Key('quick-collect')));
      await tester.tap(find.byKey(const Key('quick-collect')));
      await tester.pumpAndSettle();

      expect(repo.collects, hasLength(1));
      final tenders = repo.collects.single.tenders;
      expect(tenders, hasLength(2));
      expect(tenders[0].method, PaymentMethod.cash);
      expect(tenders[0].amountMinor, 500000);
      expect(tenders[1].method, PaymentMethod.easyPaisa);
      expect(tenders[1].amountMinor, 700000);
      expect(find.text('Easypaisa: PKR 7,000.00'), findsOneWidget);
    });

    testWidgets('refuses a cash tender below the amount', (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      await _pumpQuick(tester, repo);
      await tester.tap(find.byKey(const Key('quick-student-student-1')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('quick-tendered')), '100');
      await tester.ensureVisible(find.byKey(const Key('quick-collect')));
      await tester.tap(find.byKey(const Key('quick-collect')));
      await tester.pumpAndSettle();
      expect(repo.collects, isEmpty);
      expect(
        tester.widget<Text>(find.byKey(const Key('quick-error'))).data,
        contains('less than the cash due'),
      );
    });
  });

  group('void http repository and shell wiring', () {
    test('HTTP repository sends the bearer token, request, decision and policy', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);
      final requests = <String>[];
      String? auth;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        requests.add('${request.method} ${request.uri.path}');
        auth = request.headers.value(HttpHeaders.authorizationHeader);
        final text = await utf8.decoder.bind(request).join();
        final body = text.trim().isEmpty
            ? <String, Object?>{}
            : Map<String, Object?>.from(jsonDecode(text) as Map);
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/v1/fees/voids/requests') {
          if (body['reason'] == 'bad reason') {
            request.response.statusCode = HttpStatus.forbidden;
            request.response.write(jsonEncode({
              'code': 'approver_role',
              'detail': 'Only the Owner or Super Admin may approve this void.',
            }));
          } else {
            request.response.statusCode = HttpStatus.created;
            request.response.write(jsonEncode({
              'id': 'void/${body['receiptKey']}',
              'receiptKey': body['receiptKey'],
              'studentId': 'student-1',
              'amountMinor': 950000,
              'currency': 'PKR',
              'reason': body['reason'],
              'requestedBy': 'cashier-1',
              'requestedAt': '2026-08-14T09:00:00Z',
              'state': 'pending',
            }));
          }
        } else if (request.uri.path == '/v1/fees/voids/decisions') {
          request.response.write(jsonEncode({
            'id': body['requestId'],
            'receiptKey': 'receipt-key-1',
            'studentId': 'student-1',
            'amountMinor': 950000,
            'currency': 'PKR',
            'reason': 'wrong class charged',
            'requestedBy': 'cashier-1',
            'requestedAt': '2026-08-14T09:00:00Z',
            'state': body['decision'] == 'approve' ? 'approved' : 'rejected',
            'decidedBy': 'owner-9',
            'decisionReason': body['reason'],
            'decidedAt': '2026-08-14T10:00:00Z',
            'reversalKey': 'reversal/receipt-key-1',
          }));
        } else if (request.uri.path == '/v1/fees/voids') {
          request.response.write(jsonEncode({
            'items': [
              {
                'id': 'void/receipt-key-1',
                'receiptKey': 'receipt-key-1',
                'studentId': 'student-1',
                'amountMinor': 950000,
                'currency': 'PKR',
                'reason': 'wrong class charged',
                'requestedBy': 'cashier-1',
                'requestedAt': '2026-08-14T09:00:00Z',
                'state': 'pending',
              },
            ],
            'report': {
              'total': 1,
              'pending': 1,
              'approved': 0,
              'rejected': 0,
              'voidedMinor': 0,
              'byUser': [],
              'byReason': [],
              'flaggedUsers': [],
              'flagThreshold': 4,
              'windowDays': 30,
              'ownerApprovalOnly': true,
            },
          }));
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
      final feeRepo = _FakeFeeRepository([_student()]);
      final receipt = await feeRepo.collect(CollectRequest(
        studentId: 'student-1',
        amountMinor: 950000,
        method: PaymentMethod.cash,
        idempotencyKey: 'receipt-key-1',
        vouchers: _student().oldestFirst,
      ));
      final repository = HttpFeeVoidRepository(
        baseUrl: Uri.parse('http://${server.address.address}:${server.port}'),
        branchId: 'branch-1',
        token: () => 'token-1',
      );
      final requested = await repository.requestVoid(
        receipt: receipt,
        reason: 'wrong class charged',
      );
      expect(requested.id, 'void/receipt-key-1');
      expect(requested.receiptReference, 'receipt-key-1');
      expect(requested.isPending, isTrue);

      final approved = await repository.decideVoid(
        requestId: requested.id,
        approve: true,
        reason: '',
        approverId: 'owner-9',
      );
      expect(approved.isApproved, isTrue);
      expect(approved.decidedBy, 'owner-9');
      expect(approved.reversalReference, 'reversal/receipt-key-1');

      final trail = await repository.loadTrail();
      expect(trail.items, hasLength(1));
      expect(trail.items.single.receiptReference, 'receipt-key-1');
      expect(trail.policy.ownerApprovalOnly, isTrue);
      expect(trail.policy.flagThreshold, 4);
      expect(auth, 'Bearer token-1');
      expect(requests, containsAll(<String>[
        'POST /v1/fees/voids/requests',
        'POST /v1/fees/voids/decisions',
        'GET /v1/fees/voids',
      ]));

      await expectLater(
        repository.requestVoid(
          receipt: receipt,
          reason: 'bad reason',
        ),
        throwsA(isA<FeeCollectException>().having((e) => e.code, 'code', 'approver_role')),
      );
    });

    testWidgets('the shell passes the real actor and void repository to the quick counter',
        (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      final pending = VoidRequestModel(
        id: 'void/key-0',
        receiptKey: 'key-0',
        receiptReference: 'RC-0',
        studentId: 'student-1',
        amountMinor: 100000,
        currency: 'PKR',
        reason: 'wrong class charged',
        requestedBy: 'cashier-1',
        requestedAt: DateTime.utc(2026, 8, 14, 9),
      );
      final voids = _FixedVoidRepository(
        [pending],
        policy: const VoidPolicy(ownerApprovalOnly: true),
      );
      _tallWindow(tester);
      await tester.pumpWidget(CampusCoreApp(
        initialLocation: '/fees',
        roles: const {TenantRole.tenantAdmin},
        actorId: 'owner-9',
        feeCounterRepository: repo,
        feeVoidRepository: voids,
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fee-quick-open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quick-voids-open')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('void-approve-void/key-0')));
      await tester.pumpAndSettle();
      expect(voids.decisions, ['void/key-0:true:owner-9']);
    });

    test('the session token supplies the real shell roles and fails closed when unreadable', () {
      String token(Map<String, Object?> claims) {
        final body = base64Url.encode(utf8.encode(jsonEncode(claims))).replaceAll('=', '');
        return 'e30.$body.sig';
      }

      final identity = SessionIdentity.fromToken(token({
        'sub': 'accountant-1',
        'roles': ['accountant', 'super_admin', 'unknown_role'],
      }));
      expect(identity.subject, 'accountant-1');
      expect(identity.tenantRoles, {TenantRole.accountant});

      expect(SessionIdentity.fromToken('not-a-jwt').roles, isEmpty);
      expect(SessionIdentity.fromToken('e30.%%%%.sig').tenantRoles, isEmpty);
    });

    testWidgets('the shell roles guard owner-only approval instead of defaulting to Tenant Admin',
        (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      final pending = VoidRequestModel(
        id: 'void/key-0',
        receiptKey: 'key-0',
        receiptReference: 'RC-0',
        studentId: 'student-1',
        amountMinor: 100000,
        currency: 'PKR',
        reason: 'wrong class charged',
        requestedBy: 'cashier-1',
        requestedAt: DateTime.utc(2026, 8, 14, 9),
      );
      final voids = _FixedVoidRepository(
        [pending],
        policy: const VoidPolicy(ownerApprovalOnly: true),
      );
      _tallWindow(tester);
      await tester.pumpWidget(CampusCoreApp(
        initialLocation: '/fees',
        roles: const {TenantRole.accountant},
        actorId: 'accountant-9',
        feeCounterRepository: repo,
        feeVoidRepository: voids,
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('fee-quick-open')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('quick-voids-open')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('void-approve-void/key-0')), findsNothing);
      expect(find.text('Only the Owner or Super Admin may approve this request.'), findsOneWidget);
      expect(voids.decisions, isEmpty);
    });
  });

  group('void requests', () {
    testWidgets('collect, request a void, approve and see the mirrored entry', (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      final voids = LocalFeeVoidRepository(
        ledger: repo,
        requesterId: 'cashier-1',
        clock: () => DateTime.utc(2026, 8, 14, 9),
      );
      await _pumpQuick(tester, repo, voids: voids);
      await tester.tap(find.byKey(const Key('quick-student-student-1')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('quick-collect')));
      await tester.tap(find.byKey(const Key('quick-collect')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('quick-void-request')));
      await tester.tap(find.byKey(const Key('quick-void-request')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('void-reason-field')), 'wrong class charged');
      await tester.tap(find.byKey(const Key('void-reason-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quick-void-status')), findsOneWidget);
      expect(repo.reverses, isEmpty, reason: 'a request alone never posts an entry');

      await tester.tap(find.byKey(const Key('quick-voids-open')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('void-report')), findsOneWidget);
      final request = await voids.listVoids();
      final id = request.single.id;
      expect(request.single.isPending, isTrue);

      await tester.tap(find.byKey(Key('void-approve-$id')));
      await tester.pumpAndSettle();

      expect(repo.reverses, hasLength(1));
      expect(repo.reverses.single.approvedBy, 'owner-1');
      expect(repo.reverses.single.reason, 'wrong class charged');
      expect(request.single.receiptReference, 'RC-1');
      final after = await voids.listVoids();
      expect(after.single.isApproved, isTrue);
      expect(after.single.reversalReference, isNotEmpty);
      expect(find.byKey(Key('void-status')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('void-status'))).data,
        contains('Approved'),
      );
    });

    testWidgets('a second person must approve and owner-only policy hides others', (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      final voids = LocalFeeVoidRepository(ledger: repo, requesterId: 'cashier-1');
      final receipt = await repo.collect(CollectRequest(
        studentId: 'student-1',
        amountMinor: 950000,
        method: PaymentMethod.cash,
        idempotencyKey: 'key-1',
        vouchers: _student().oldestFirst,
      ));
      final request = await voids.requestVoid(
        receipt: receipt,
        reason: 'wrong class charged',
      );

      tester.view.physicalSize = const Size(1400, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: CampusCoreTheme.light(),
        home: VoidRequestsScreen(
          repository: voids,
          policy: const VoidPolicy(ownerApprovalOnly: true),
          approver: const VoidApproverIdentity(userId: 'accountant-1', roles: ['accountant']),
          now: DateTime.utc(2026, 8, 14, 10),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('void-approve-${request.id}')), findsNothing);
      expect(find.byKey(Key('void-waiting-${request.id}')), findsOneWidget);
      expect(find.text(
        'Only the Owner or Super Admin may approve this request.',
      ), findsOneWidget);

      // The requester can never approve their own request, even with the owner role.
      await tester.pumpWidget(MaterialApp(
        theme: CampusCoreTheme.light(),
        home: VoidRequestsScreen(
          repository: voids,
          policy: const VoidPolicy(),
          approver: const VoidApproverIdentity(userId: 'cashier-1', roles: ['tenant_admin']),
          now: DateTime.utc(2026, 8, 14, 10),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('void-approve-${request.id}')), findsNothing);
      expect(find.text('Another person must approve this request.'), findsOneWidget);

      await tester.pumpWidget(MaterialApp(
        theme: CampusCoreTheme.light(),
        home: VoidRequestsScreen(
          repository: voids,
          policy: const VoidPolicy(ownerApprovalOnly: true),
          approver: const VoidApproverIdentity(userId: 'owner-1', roles: ['tenant_admin']),
          now: DateTime.utc(2026, 8, 14, 10),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('void-approve-${request.id}')), findsOneWidget);
      expect(repo.reverses, isEmpty);
    });

    testWidgets('rejecting needs a reason and posts no reversal', (tester) async {
      final repo = _FakeFeeRepository([_student()]);
      final voids = LocalFeeVoidRepository(ledger: repo, requesterId: 'cashier-1');
      final receipt = await repo.collect(CollectRequest(
        studentId: 'student-1',
        amountMinor: 950000,
        method: PaymentMethod.cash,
        idempotencyKey: 'key-1',
        vouchers: _student().oldestFirst,
      ));
      final request = await voids.requestVoid(
        receipt: receipt,
        reason: 'wrong class charged',
      );
      _tallWindow(tester);
      await tester.pumpWidget(MaterialApp(
        theme: CampusCoreTheme.light(),
        home: VoidRequestsScreen(
          repository: voids,
          approver: const VoidApproverIdentity(userId: 'owner-1', roles: ['tenant_admin']),
          now: DateTime.utc(2026, 8, 14, 10),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(Key('void-reject-${request.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('void-reason-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('void-reason-error')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('void-reason-field')), 'receipt was valid');
      await tester.tap(find.byKey(const Key('void-reason-confirm')));
      await tester.pumpAndSettle();
      expect(repo.reverses, isEmpty);
      expect((await voids.listVoids()).single.isRejected, isTrue);
      expect(find.byKey(const Key('void-status')), findsOneWidget);
    });

    test('many voids by one user raise a flag and the reason chart counts them', () {
      final requests = [
        for (var i = 0; i < 3; i++)
          VoidRequestModel(
            id: 'void/key-$i',
            receiptKey: 'key-$i',
            receiptReference: 'RC-$i',
            studentId: 'student-1',
            amountMinor: 100000,
            currency: 'PKR',
            reason: i == 0 ? 'wrong class charged' : 'duplicate payment',
            requestedBy: 'cashier-1',
            requestedAt: DateTime.utc(2026, 8, 14, 9),
            state: voidApproved,
            decidedBy: 'owner-1',
            decidedAt: DateTime.utc(2026, 8, 14, 10),
          ),
      ];
      final report = buildVoidReport(
        requests,
        now: DateTime.utc(2026, 8, 14, 12),
        policy: const VoidPolicy(flagThreshold: 3),
      );
      expect(report.approved, 3);
      expect(report.voidedMinor, 300000);
      expect(report.flaggedUsers, ['cashier-1']);
      expect(report.byReason.first.count, 2);
    });

    testWidgets('the trail screen shows the anomaly flag and exports the trail', (tester) async {
      final items = [
        for (var i = 0; i < 3; i++)
          VoidRequestModel(
            id: 'void/key-$i',
            receiptKey: 'key-$i',
            receiptReference: 'RC-$i',
            studentId: 'student-1',
            amountMinor: 100000,
            currency: 'PKR',
            reason: 'wrong class charged',
            requestedBy: 'cashier-1',
            requestedAt: DateTime.utc(2026, 8, 14, 9),
            state: voidApproved,
            decidedBy: 'owner-1',
            decidedAt: DateTime.utc(2026, 8, 14, 10),
          ),
      ];
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });
      _tallWindow(tester);
      final repository = _FixedVoidRepository(items);
      await tester.pumpWidget(MaterialApp(
        theme: CampusCoreTheme.light(),
        home: VoidRequestsScreen(
          repository: repository,
          approver: const VoidApproverIdentity(userId: 'owner-1', roles: ['tenant_admin']),
          now: DateTime.utc(2026, 8, 14, 12),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('void-flagged-cashier-1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('void-export')));
      await tester.pumpAndSettle();
      expect(copied, isNotNull);
      expect(copied, contains('RC-0'));
      expect(copied, contains('wrong class charged'));
      expect(find.byKey(const Key('void-status')), findsOneWidget);
    });
  });
}
