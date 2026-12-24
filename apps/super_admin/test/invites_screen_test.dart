import 'package:campuscore_super_admin/features/invites/invite_repository.dart';
import 'package:campuscore_super_admin/features/invites/invites_screen.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 12, 11, 9);

Invite _invite({
  String id = '00000000-0000-0000-0000-000000000001',
  String email = 'admin@example.test',
  InviteStatus status = InviteStatus.pending,
  Duration expiresIn = const Duration(hours: 2),
}) {
  return Invite(
    id: id,
    tenantId: '11111111-1111-1111-1111-111111111111',
    email: email,
    roleCode: 'tenant_admin',
    status: status,
    createdAt: _now.subtract(const Duration(hours: 1)),
    expiresAt: _now.add(expiresIn),
  );
}

class _FakeInviteRepository implements InviteRepository {
  _FakeInviteRepository({List<Invite>? items, this.denied = false})
      : items = items ?? const [];

  final List<Invite> items;
  final bool denied;
  final List<String> calls = <String>[];

  void _guard() {
    if (denied) throw const InviteAccessDeniedException();
  }

  @override
  Future<List<Invite>> list(String tenantId) async {
    calls.add('list:$tenantId');
    _guard();
    return items;
  }

  @override
  Future<Invite> create({required String tenantId, required String email}) async {
    calls.add('create:$email');
    _guard();
    return _invite(email: email);
  }

  @override
  Future<Invite> resend({
    required String tenantId,
    required String inviteId,
  }) async {
    calls.add('resend:$inviteId');
    _guard();
    return _invite(id: inviteId);
  }

  @override
  Future<Invite> revoke({
    required String tenantId,
    required String inviteId,
  }) async {
    calls.add('revoke:$inviteId');
    _guard();
    return _invite(id: inviteId, status: InviteStatus.revoked);
  }
}

Widget _app(InviteRepository repository, {bool canInvite = true}) {
  return MaterialApp(
    theme: CampusCoreTheme.light(),
    home: InvitesScreen(
      repository: repository,
      tenantId: '11111111-1111-1111-1111-111111111111',
      canInvite: canInvite,
      now: _now,
    ),
  );
}

void main() {
  testWidgets('empty state invites the first Tenant Admin', (tester) async {
    final repo = _FakeInviteRepository();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('No Tenant Admins yet'), findsOneWidget);
    expect(find.text('Invite Tenant Admin'), findsOneWidget);
  });

  testWidgets('ready state shows lifecycle and only open invites offer actions',
      (tester) async {
    final repo = _FakeInviteRepository(
      items: [
        _invite(),
        _invite(
          id: '00000000-0000-0000-0000-000000000002',
          email: 'second@example.test',
          status: InviteStatus.accepted,
        ),
      ],
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('admin@example.test'), findsOneWidget);
    expect(find.text('Tenant Admin · Expires in 2 h'), findsOneWidget);
    expect(find.text('Accepted'), findsOneWidget);
    // One open invite => one action menu; the accepted row shows a chip instead.
    expect(find.byTooltip('Invitation actions'), findsOneWidget);
  });

  testWidgets('denied state names the required role', (tester) async {
    final repo = _FakeInviteRepository(denied: true);
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('Access denied'), findsOneWidget);
    expect(find.text('Super Admin role required.'), findsOneWidget);
  });

  testWidgets('inviting sends a normalized address', (tester) async {
    final repo = _FakeInviteRepository();
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Invite Tenant Admin'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField),
      '  NewAdmin@Example.test ',
    );
    await tester.tap(find.text('Send invite'));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('create:NewAdmin@Example.test'));
  });

  testWidgets('revoking asks for confirmation before acting', (tester) async {
    final repo = _FakeInviteRepository(items: [_invite()]);
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Invitation actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Revoke invitation'));
    await tester.pumpAndSettle();

    expect(find.text('Revoke invitation?'), findsOneWidget);
    expect(
      repo.calls.where((c) => c.startsWith('revoke:')),
      isEmpty,
      reason: 'nothing is revoked before confirmation',
    );

    await tester.tap(find.text('Revoke'));
    await tester.pumpAndSettle();

    expect(repo.calls, contains('revoke:00000000-0000-0000-0000-000000000001'));
  });
}
