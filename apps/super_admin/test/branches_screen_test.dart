import 'package:campuscore_super_admin/features/branches/branch_repository.dart';
import 'package:campuscore_super_admin/features/branches/branches_screen.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 12, 11, 9);

Branch _branch({
  String id = 'bbbbbbbb-0000-0000-0000-000000000001',
  String code = 'main',
  String name = 'Main Campus',
  BranchStatus status = BranchStatus.provisioning,
}) {
  return Branch(
    id: id,
    tenantId: '11111111-1111-1111-1111-111111111111',
    code: code,
    name: name,
    timezoneId: 'Asia/Karachi',
    status: status,
    createdAt: _now,
  );
}

BranchRequest _request({
  String id = 'cccccccc-0000-0000-0000-000000000001',
  String name = 'North Campus',
  BranchRequestState state = BranchRequestState.pending,
}) {
  return BranchRequest(
    id: id,
    tenantId: '11111111-1111-1111-1111-111111111111',
    requestedBy: 'tenant-admin',
    name: name,
    timezoneId: 'Asia/Karachi',
    rationale: 'Enrolment growth',
    state: state,
    requestedAt: _now,
  );
}

class _FakeBranchRepository implements BranchRepository {
  _FakeBranchRepository({
    List<Branch>? branches,
    List<BranchRequest>? requests,
    this.denied = false,
    this.limitMessage,
  })  : branches = branches ?? const [],
        requests = requests ?? const [];

  final List<Branch> branches;
  List<BranchRequest> requests;
  final bool denied;
  final String? limitMessage;
  final List<String> calls = <String>[];

  void _guard() {
    if (denied) throw const BranchAccessDeniedException();
  }

  @override
  Future<List<Branch>> listBranches(String tenantId) async {
    calls.add('listBranches');
    _guard();
    return branches;
  }

  @override
  Future<Branch> provision({
    required String tenantId,
    required String code,
    required String name,
    required String timezoneId,
  }) async {
    calls.add('provision:$code');
    _guard();
    if (limitMessage != null) throw BranchLimitException(limitMessage!);
    return _branch(code: code, name: name);
  }

  @override
  Future<Branch> retire({
    required String tenantId,
    required String branchId,
  }) async {
    calls.add('retire:$branchId');
    _guard();
    return _branch(id: branchId, status: BranchStatus.retired);
  }

  @override
  Future<List<BranchRequest>> listRequests({
    String? tenantId,
    BranchRequestState? state,
  }) async {
    calls.add('listRequests');
    _guard();
    if (state == null) return requests;
    return requests.where((r) => r.state == state).toList();
  }

  @override
  Future<BranchDecision> decide({
    required String requestId,
    required bool approve,
    required String reason,
  }) async {
    calls.add('decide:$requestId:$approve:$reason');
    _guard();
    if (limitMessage != null && approve) {
      throw BranchLimitException(limitMessage!);
    }
    requests = requests
        .map(
          (r) => r.id == requestId
              ? BranchRequest(
                  id: r.id,
                  tenantId: r.tenantId,
                  requestedBy: r.requestedBy,
                  name: r.name,
                  timezoneId: r.timezoneId,
                  rationale: r.rationale,
                  state: approve
                      ? BranchRequestState.approved
                      : BranchRequestState.rejected,
                  requestedAt: r.requestedAt,
                  decisionReason: reason,
                )
              : r,
        )
        .toList();
    return BranchDecision(
      request: requests.firstWhere((r) => r.id == requestId),
      branch: approve ? _branch(name: 'North Campus') : null,
    );
  }
}

Widget _app(BranchRepository repository, {bool canProvision = true}) {
  return MaterialApp(
    theme: CampusCoreTheme.light(),
    home: BranchesScreen(
      repository: repository,
      tenantId: '11111111-1111-1111-1111-111111111111',
      canProvision: canProvision,
    ),
  );
}

void main() {
  testWidgets('empty state offers provisioning', (tester) async {
    await tester.pumpWidget(_app(_FakeBranchRepository()));
    await tester.pumpAndSettle();

    expect(find.text('No branches yet'), findsOneWidget);
    expect(find.text('Provision branch'), findsOneWidget);
  });

  testWidgets('shows branches and pending requests together', (tester) async {
    final repo = _FakeBranchRepository(
      branches: [_branch()],
      requests: [_request()],
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('Main Campus'), findsOneWidget);
    expect(find.text('Requests awaiting decision'), findsOneWidget);
    expect(find.text('North Campus'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
  });

  testWidgets('over-limit provisioning shows the plan message', (tester) async {
    final repo = _FakeBranchRepository(
      limitMessage: 'branch: plan limit reached: this plan allows 1 active branch(es)',
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Provision branch'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextFormField).at(0), 'north');
    await tester.enterText(find.byType(TextFormField).at(1), 'North Campus');
    await tester.enterText(find.byType(TextFormField).at(2), 'Asia/Karachi');
    await tester.tap(find.text('Provision'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('plan limit reached'),
      findsOneWidget,
      reason: 'the console must name the plan limit instead of a generic error',
    );
  });

  testWidgets('denied state names the required role', (tester) async {
    await tester.pumpWidget(_app(_FakeBranchRepository(denied: true)));
    await tester.pumpAndSettle();

    expect(find.text('Access denied'), findsOneWidget);
    expect(find.text('A platform operator role is required.'), findsOneWidget);
  });

  testWidgets('approving a request records the reason and refreshes',
      (tester) async {
    final repo = _FakeBranchRepository(requests: [_request()]);
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();

    expect(find.text('Approve North Campus?'), findsOneWidget);
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, 'Approve'),
    ));
    await tester.pumpAndSettle();

    expect(
      repo.calls,
      contains('decide:cccccccc-0000-0000-0000-000000000001:true:Approved in the console'),
    );
    expect(find.text('Requests awaiting decision'), findsNothing);
  });
}
