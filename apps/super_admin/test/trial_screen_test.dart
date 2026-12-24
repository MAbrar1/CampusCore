import 'package:campuscore_super_admin/features/trial/trial_repository.dart';
import 'package:campuscore_super_admin/features/trial/trial_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const _tenant = '11111111-1111-1111-1111-111111111111';
final _now = DateTime.utc(2026, 12, 11, 9);

TrialSummary _summary({
  TrialState state = TrialState.active,
  int daysLeft = 9,
  List<String> actions = const ['extend', 'pause', 'end', 'convert'],
  List<TrialEvent> events = const [],
  DateTime? purgeScheduledAt,
}) {
  return TrialSummary(
    trialId: 'dddddddd-0000-0000-0000-000000000001',
    tenantId: _tenant,
    state: state,
    mode: state == TrialState.locked ? TrialMode.readOnly : TrialMode.readWrite,
    endsAt: _now.add(Duration(days: daysLeft)),
    graceDays: 3,
    daysLeft: daysLeft,
    version: 2,
    actions: actions,
    events: events,
    startedAt: _now,
    purgeScheduledAt: purgeScheduledAt,
  );
}

class _FakeTrialRepository implements TrialRepository {
  _FakeTrialRepository({
    this.summary,
    this.notFound = false,
    this.denied = false,
    this.conflict,
    this.replay = false,
    this.result,
  });

  TrialSummary? summary;
  TrialSummary? result;
  final bool notFound;
  final bool denied;
  String? conflict;
  final bool replay;
  final List<TrialChange> changes = <TrialChange>[];
  int fetches = 0;

  @override
  Future<TrialSummary> fetch(String tenantId) async {
    fetches++;
    if (denied) throw const TrialAccessDeniedException();
    if (notFound && summary == null) throw const TrialNotFoundException();
    return summary!;
  }

  @override
  Future<TrialResult> change(String tenantId, TrialChange change) async {
    changes.add(change);
    if (conflict != null) throw TrialConflictException(conflict!);
    return TrialResult(summary: result ?? summary!, replayed: replay);
  }
}

Widget _app(TrialRepository repository, {bool canChange = true}) {
  return MaterialApp(
    home: TrialScreen(
      repository: repository,
      tenantId: _tenant,
      canChange: canChange,
      now: () => _now,
    ),
  );
}

void main() {
  testWidgets('shows the countdown and only the allowed actions', (tester) async {
    final repo = _FakeTrialRepository(
      summary: _summary(
        events: [
          TrialEvent(
            at: _now,
            actor: 'operator-1',
            action: 'start',
            reason: 'partner trial',
            from: TrialState.invited,
            to: TrialState.active,
          ),
        ],
      ),
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('9 days left'), findsOneWidget);
    expect(find.text('Extend'), findsOneWidget);
    expect(find.text('End now'), findsOneWidget);
    expect(find.text('Start trial'), findsNothing);
    expect(find.text('Audit trail'), findsOneWidget);
    expect(find.textContaining('partner trial'), findsOneWidget);
    expect(find.textContaining('invited → active'), findsOneWidget);
  });

  testWidgets('starting a trial sends action, reason, days and a fresh key',
      (tester) async {
    final repo = _FakeTrialRepository(
      notFound: true,
      result: _summary(
        actions: const ['start'],
        state: TrialState.invited,
        daysLeft: 0,
      ),
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('No trial yet'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Start trial'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'partner trial');
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();

    expect(repo.changes, hasLength(1));
    final change = repo.changes.single;
    expect(change.action, 'start');
    expect(change.reason, 'partner trial');
    expect(change.days, 14);
    expect(change.idempotencyKey.length, greaterThanOrEqualTo(16));
  });

  testWidgets('a replayed key is reported, not applied twice', (tester) async {
    final repo = _FakeTrialRepository(summary: _summary(), replay: true);
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Extend'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'extended after request');
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Already applied'), findsOneWidget);
  });

  testWidgets('an invalid transition is surfaced from the server', (tester) async {
    final repo = _FakeTrialRepository(
      summary: _summary(),
      conflict: 'trial: transition not allowed from current state: resume from active',
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'school closure');
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();

    expect(find.textContaining('transition not allowed'), findsOneWidget);
  });

  testWidgets('purge needs an export offer and a retention wait', (tester) async {
    final repo = _FakeTrialRepository(
      summary: _summary(
        state: TrialState.locked,
        daysLeft: 0,
        actions: const ['schedule_purge'],
        purgeScheduledAt: _now,
      ),
    );
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.textContaining('Purge scheduled'), findsOneWidget);
    await tester.tap(find.text('Schedule purge'));
    await tester.pumpAndSettle();

    expect(find.textContaining('An export was offered'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.enterText(find.byType(TextField).first, 'no conversion after grace');
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();

    expect(repo.changes.single.exportOffered, isTrue);
  });

  testWidgets('denied callers see the reason, not an empty screen',
      (tester) async {
    final repo = _FakeTrialRepository(denied: true);
    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('Access denied'), findsOneWidget);
    expect(find.textContaining('trial permission'), findsOneWidget);
  });
}
