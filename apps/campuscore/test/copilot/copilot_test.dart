import 'package:campuscore_app/features/ai/ai_models.dart';
import 'package:campuscore_app/features/ai/ai_repository.dart';
import 'package:campuscore_app/features/copilot/copilot_models.dart';
import 'package:campuscore_app/features/copilot/copilot_screen.dart';
import 'package:campuscore_app/platform/settings_profile.dart';
import 'package:campuscore_app/platform/settings_profile_panel.dart';
import 'package:campuscore_app/platform/settings_profile_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String _threadId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const String _planId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

const CopilotSkill _skill = CopilotSkill(
  key: 'accountant_defaulter_followup',
  name: 'Accountant defaulter follow-up',
  description: 'Prepare fee reminders for unpaid dues.',
  prompt: 'Send fee reminders to defaulters',
  roles: <String>['accountant'],
  metrics: <String>['fee_dues'],
  actions: <String>['send_reminders'],
  enabled: true,
  builtIn: true,
);

CopilotActionPlan _plan(String status) => CopilotActionPlan(
  id: _planId,
  threadId: _threadId,
  kind: 'send_reminders',
  title: 'Send fee reminders',
  summary: '2 guardian(s) will get a fee reminder for Rs 5,000.',
  targets: const <CopilotActionTarget>[
    CopilotActionTarget(studentId: 's1', name: 'Sample One', dueMinor: 5000),
  ],
  targetCount: 2,
  status: status,
  createdAt: '2027-03-10T08:00:00Z',
);

CopilotAnswer _answer({
  String fallback = 'local',
  CopilotActionPlan? plan,
  bool refused = false,
  CopilotTable? table,
}) => CopilotAnswer(
  id: 'm2',
  threadId: _threadId,
  text: refused
      ? 'Refused: the agent never posts money, marks or roles.'
      : 'Total unpaid fees: Rs 5,000 from 1 student(s).',
  metric: refused ? '' : 'fee_dues',
  queryPlan: refused ? '' : 'fee_dues WHERE class=7-B (read-only, limit 100, branch and role scope injected by server)',
  table: refused
      ? null
      : table ??
            const CopilotTable(
              columns: <String>['Student', 'Class', 'Due'],
              rows: <List<String>>[
                <String>['Sample One', '7-B', 'Rs 5,000'],
              ],
            ),
  sources: refused
      ? const <CopilotSource>[
          CopilotSource(kind: 'guard', ref: 'forbidden_action'),
        ]
      : const <CopilotSource>[
          CopilotSource(kind: 'metric', ref: 'fee_dues'),
          CopilotSource(kind: 'table', ref: 'fee_ledger_entries'),
        ],
  confidence: refused ? 0 : 90,
  fallback: fallback,
  refused: refused,
  refusalReason: refused ? 'forbidden_action' : '',
  rowCount: refused ? 0 : 1,
  actionPlan: plan,
);

const CopilotThread _savedThread = CopilotThread(
  id: _threadId,
  title: 'Total dues school-wide',
  language: 'en',
  createdAt: '2027-03-10T08:00:00Z',
  updatedAt: '2027-03-10T08:00:00Z',
);

CopilotOverview _overview({
  String fallback = 'local',
  bool killSwitch = false,
  bool includeManage = true,
}) => CopilotOverview(
  fallback: fallback,
  killSwitch: killSwitch,
  defaultThreshold: 60,
  skills: const <CopilotSkill>[_skill],
  manageSkills: includeManage
      ? const <CopilotSkill>[_skill]
      : const <CopilotSkill>[],
  threads: const <CopilotThread>[_savedThread],
  metrics: const <String>['fee_dues', 'attendance_summary'],
  actionKinds: const <String>['send_reminders'],
);

class FakeGovernedSource implements AiDataSource {
  FakeGovernedSource({this.overview = const CopilotOverview()});

  CopilotOverview overview;
  CopilotAnswer? answer;
  bool offline = false;
  Object? failWith;
  final List<String> askedQuestions = <String>[];
  final List<String> askedSkills = <String>[];
  final List<String> decisions = <String>[];
  final List<String> undos = <String>[];
  final List<CopilotSkill> savedSkills = <CopilotSkill>[];

  Future<T> _guard<T>(T Function() result) async {
    if (offline)
      throw const AiRepositoryException(
        'offline',
        'This device cannot reach the server.',
      );
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<AiOverview> loadOverview() async => _guard(() => const AiOverview());

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => _guard(() => const <String, Object?>{});

  @override
  Future<CopilotOverview> loadCopilotOverview() async => _guard(() => overview);

  @override
  Future<CopilotThreadView> loadCopilotThread(String threadId) async => _guard(
    () => CopilotThreadView(
      thread: _savedThread,
      messages: <CopilotMessage>[
        const CopilotMessage(
          id: 'm1',
          threadId: _threadId,
          role: 'user',
          text: 'Total dues school-wide',
        ),
        CopilotMessage(
          id: 'm2',
          threadId: _threadId,
          role: 'assistant',
          answer: answer ?? _answer(),
        ),
      ],
    ),
  );

  @override
  Future<CopilotAskResult> askCopilot({
    required String question,
    String threadId = '',
    String skill = '',
    String language = '',
  }) async => _guard(() {
    askedQuestions.add(question);
    askedSkills.add(skill);
    return CopilotAskResult(
      threadId: _threadId,
      userMessage: CopilotMessage(
        id: 'm1',
        threadId: _threadId,
        role: 'user',
        text: question,
      ),
      answer: answer ?? _answer(),
    );
  });

  @override
  Future<CopilotActionPlan> decideCopilotPlan({
    required String planId,
    required String decision,
  }) async => _guard(() {
    decisions.add('$planId:$decision');
    return _plan(decision == 'approve' ? 'executed' : 'rejected');
  });

  @override
  Future<CopilotActionPlan> undoPlan(String planId) async => _guard(() {
    undos.add(planId);
    return _plan('undone');
  });

  @override
  Future<CopilotSkill> saveCopilotSkill(CopilotSkill skill) async => _guard(() {
    savedSkills.add(skill);
    overview = _overview(
      fallback: overview.fallback,
      killSwitch: overview.killSwitch,
      includeManage: true,
    );
    return skill;
  });
}

Future<void> _pump(
  WidgetTester tester,
  CopilotScreen screen, {
  SettingsProfileController? profile,
}) async {
  tester.view.physicalSize = const Size(1400, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final app = MaterialApp(home: Scaffold(body: screen));
  await tester.pumpWidget(
    profile == null
        ? app
        : SettingsProfileStoreScope(controller: profile, child: app),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  test('repository keeps the last overview for an offline open', () async {
    final source = FakeGovernedSource(overview: _overview());
    final repo = AiRepository(source: source);
    final first = await repo.loadCopilotOverview();
    expect(first.threads.length, 1);
    source.offline = true;
    final cached = await repo.loadCopilotOverview();
    expect(cached.fallback, 'local');
    expect(repo.copilotServedFromCache, true);
  });

  testWidgets(
    'asks a question and shows the answer card with plan, sources and rows',
    (tester) async {
      final source = FakeGovernedSource(overview: _overview());
      final repo = AiRepository(source: source);
      await _pump(tester, CopilotScreen(repository: repo, canManage: true));
      expect(find.textContaining('Fallback: local rules'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('copilot_question')),
        'Total dues school-wide',
      );
      await _tap(tester, 'copilot_ask');
      expect(source.askedQuestions, <String>['Total dues school-wide']);
      expect(find.byKey(const Key('copilot_answer_1')), findsOneWidget);
      expect(find.textContaining('fee_dues'), findsWidgets);
      expect(find.textContaining('table: fee_ledger_entries'), findsOneWidget);
      expect(
        find.text('Total unpaid fees: Rs 5,000 from 1 student(s).'),
        findsOneWidget,
      );
      expect(find.text('Sample One'), findsOneWidget);
    },
  );

  testWidgets('copilot table rows follow the profile tableRows limit', (
    tester,
  ) async {
    final source = FakeGovernedSource(overview: _overview());
    source.answer = _answer(
      table: CopilotTable(
        columns: const <String>['Student', 'Class', 'Due'],
        rows: <List<String>>[
          for (var i = 1; i <= 12; i++)
            <String>['Student $i', '7-B', 'Rs 1,000'],
        ],
      ),
    );
    final repo = AiRepository(source: source);
    final controller = SettingsProfileController(
      initial: const SettingsProfile(
        layouts: <String, String>{'tableRows': '10'},
      ),
    );
    await _pump(tester, CopilotScreen(repository: repo), profile: controller);
    await tester.enterText(
      find.byKey(const Key('copilot_question')),
      'Total dues school-wide',
    );
    await _tap(tester, 'copilot_ask');

    expect(find.text('Student 1'), findsOneWidget);
    expect(find.text('Student 10'), findsOneWidget);
    expect(find.text('Student 11'), findsNothing);
    expect(find.text('Showing the first rows only.'), findsOneWidget);

    controller.apply(
      const SettingsProfile(layouts: <String, String>{'tableRows': '11'}),
    );
    await tester.pumpAndSettle();
    expect(find.text('Student 11'), findsOneWidget);
    expect(find.text('Student 12'), findsNothing);
    expect(find.text('Showing the first rows only.'), findsOneWidget);
  });

  testWidgets('approve executes a prepared plan and undo cancels it', (
    tester,
  ) async {
    final source = FakeGovernedSource(overview: _overview());
    source.answer = _answer(plan: _plan('prepared'));
    final repo = AiRepository(source: source);
    await _pump(tester, CopilotScreen(repository: repo));
    await tester.enterText(
      find.byKey(const Key('copilot_question')),
      'Send fee reminders to defaulters',
    );
    await _tap(tester, 'copilot_ask');
    expect(
      find.byKey(const Key('copilot_plan_approve_$_planId')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('copilot_plan_reject_$_planId')),
      findsOneWidget,
    );
    await _tap(tester, 'copilot_plan_approve_$_planId');
    expect(source.decisions, <String>['$_planId:approve']);
    expect(find.byKey(const Key('copilot_plan_undo_$_planId')), findsOneWidget);
    await _tap(tester, 'copilot_plan_undo_$_planId');
    expect(source.undos, <String>[_planId]);
    expect(
      find.byKey(const Key('copilot_plan_approve_$_planId')),
      findsNothing,
    );
  });

  testWidgets('shows a refusal without rows and never fakes an answer', (
    tester,
  ) async {
    final source = FakeGovernedSource(overview: _overview());
    source.answer = _answer(refused: true);
    final repo = AiRepository(source: source);
    await _pump(tester, CopilotScreen(repository: repo));
    await tester.enterText(
      find.byKey(const Key('copilot_question')),
      'Post a fee receipt for 5000',
    );
    await _tap(tester, 'copilot_ask');
    expect(
      find.textContaining('Refused: the agent never posts money'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('copilot_answer_1-rows')), findsNothing);
  });

  testWidgets('read-only role sees saved threads but cannot ask or decide', (
    tester,
  ) async {
    final source = FakeGovernedSource(overview: _overview());
    final repo = AiRepository(source: source);
    await _pump(tester, CopilotScreen(repository: repo, canAsk: false));
    expect(find.byKey(const Key('copilot_read_only')), findsOneWidget);
    final button = tester.widget<FilledButton>(
      find.byKey(const Key('copilot_ask')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('skill shortcut asks by skill and the manager can disable it', (
    tester,
  ) async {
    final source = FakeGovernedSource(overview: _overview());
    final repo = AiRepository(source: source);
    await _pump(tester, CopilotScreen(repository: repo, canManage: true));
    await _tap(tester, 'copilot_skill_${_skill.key}');
    expect(source.askedSkills, <String>[_skill.key]);
    expect(source.askedQuestions, <String>[_skill.prompt]);
    final toggle = find.byKey(Key('copilot_skill_toggle_${_skill.key}'));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(source.savedSkills.length, 1);
    expect(source.savedSkills.single.key, _skill.key);
    expect(source.savedSkills.single.enabled, false);
  });

  testWidgets('kill switch shows the off badge and notice', (tester) async {
    final source = FakeGovernedSource(
      overview: _overview(fallback: 'search', killSwitch: true),
    );
    final repo = AiRepository(source: source);
    await _pump(tester, CopilotScreen(repository: repo));
    expect(find.textContaining('AI is off'), findsWidgets);
    expect(find.byKey(const Key('copilot_notice')), findsOneWidget);
  });

  test('parses a governed answer card with its action plan', () {
    final parsed = CopilotAskResult.fromJson(<String, Object?>{
      'threadId': _threadId,
      'userMessage': <String, Object?>{
        'id': 'm1',
        'role': 'user',
        'text': 'Send reminders',
      },
      'answer': <String, Object?>{
        'id': 'm2',
        'role': 'assistant',
        'language': 'en',
        'text': 'I prepared this plan.',
        'metric': 'fee_dues',
        'queryPlan': 'fee_dues (read-only)',
        'sources': <Object?>[
          <String, Object?>{'kind': 'metric', 'ref': 'fee_dues'},
        ],
        'confidence': 92,
        'fallback': 'search',
        'rowCount': 2,
        'actionPlan': <String, Object?>{
          'id': _planId,
          'kind': 'send_reminders',
          'title': 'Send fee reminders',
          'summary': '2 guardians',
          'targets': <Object?>[
            <String, Object?>{
              'studentId': 's1',
              'name': 'Sample One',
              'dueMinor': 5000,
            },
          ],
          'targetCount': 2,
          'status': 'prepared',
        },
      },
    });
    expect(parsed.answer.metric, 'fee_dues');
    expect(parsed.answer.sources.single.ref, 'fee_dues');
    expect(parsed.answer.actionPlan?.status, 'prepared');
    expect(parsed.answer.actionPlan?.targets.single.dueMinor, 5000);
  });
}
