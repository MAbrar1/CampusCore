import 'package:campuscore_app/features/copilot/copilot_models.dart';
import 'package:campuscore_app/features/copilot/copilot_repository.dart';
import 'package:campuscore_app/features/copilot/copilot_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String _threadId = '22222222-2222-4222-8222-222222222222';
const String _planId = '33333333-3333-4333-8333-333333333333';

const CopilotOverview _overview = CopilotOverview(
  fallback: 'search',
  fallbackMessage: 'No AI provider is enabled; answers use local rules and SQL.',
  killSwitch: true,
  budgetExceeded: false,
  defaultThreshold: 60,
  skills: <CopilotSkill>[
    CopilotSkill(key: 'owner_morning_review', name: 'Morning review', prompt: 'Show total unpaid fees for this branch', roles: <String>['tenant_admin'], metrics: <String>['fee_dues'], enabled: true, builtIn: true, version: 1),
  ],
  manageSkills: <CopilotSkill>[
    CopilotSkill(key: 'owner_morning_review', name: 'Morning review', prompt: 'Show total unpaid fees for this branch', roles: <String>['tenant_admin'], metrics: <String>['fee_dues'], enabled: true, builtIn: true, version: 1),
  ],
  threads: <CopilotThread>[
    CopilotThread(id: _threadId, title: 'Fee dues this month', language: 'en', messageCount: 2, updatedAt: '2027-03-10T08:00:00Z'),
  ],
  metrics: <String>['fee_dues', 'attendance_summary', 'student_profile', 'admissions_pipeline'],
  actionKinds: <String>['send_reminders'],
  generatedAt: '2027-03-10T08:00:00Z',
);

Map<String, Object?> _planJson(String status) => <String, Object?>{
      'id': _planId,
      'threadId': _threadId,
      'kind': 'send_reminders',
      'title': 'Send fee reminders',
      'summary': '3 guardian(s) will get a fee reminder for Rs 58,000. Nothing is queued until you approve.',
      'targets': <Map<String, Object?>>[
        <String, Object?>{'studentId': 's1', 'name': 'Sample Student One', 'dueMinor': 1200000},
      ],
      'targetCount': 3,
      'status': status,
      'approvedBy': status == 'executed' || status == 'undone' ? 'owner-1' : '',
      'decidedAt': status == 'executed' || status == 'undone' ? '2027-03-10T08:05:00Z' : '',
      'createdAt': '2027-03-10T08:00:00Z',
    };

Map<String, Object?> _answerJson({bool refused = false, bool withPlan = true}) => <String, Object?>{
      'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02',
      'threadId': _threadId,
      'role': 'assistant',
      'language': 'en',
      'text': refused
          ? 'That question is outside your allowed role or branch scope. It was refused and audited.'
          : 'Total unpaid fees: Rs 58,000 from 3 student(s).',
      'metric': refused ? '' : 'fee_dues',
      'queryPlan': refused ? '' : 'fee_dues WHERE branch scope injected by server (read-only, limit 100)',
      'sources': refused
          ? <Map<String, Object?>>[]
          : <Map<String, Object?>>[
              <String, Object?>{'kind': 'metric', 'ref': 'fee_dues'},
              <String, Object?>{'kind': 'table', 'ref': 'students'},
              <String, Object?>{'kind': 'scope', 'ref': 'tenant, branch and role limits injected by server'},
            ],
      'confidence': refused ? 0 : 90,
      'fallback': 'search',
      'refused': refused,
      'rowCount': refused ? 0 : 3,
      if (!refused && withPlan) 'actionPlan': _planJson('prepared'),
    };

Map<String, Object?> _askResult(Map<String, Object?> payload, {bool refused = false}) => <String, Object?>{
      'threadId': _threadId,
      'userMessage': <String, Object?>{
        'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa01',
        'threadId': _threadId,
        'role': 'user',
        'language': payload['language'] ?? 'en',
        'text': payload['question'],
        'createdAt': '2027-03-10T08:00:00Z',
      },
      'answer': _answerJson(refused: refused),
    };

class FakeCopilotSource implements CopilotDataSource {
  FakeCopilotSource({this.overview = _overview, this.refusal = false});

  CopilotOverview overview;
  bool refusal;
  bool offline = false;
  Object? failWith;
  final List<Map<String, Object?>> asks = <Map<String, Object?>>[];
  final List<Map<String, Object?>> decisions = <Map<String, Object?>>[];
  final List<Map<String, Object?>> undos = <Map<String, Object?>>[];
  final List<Map<String, Object?>> skills = <Map<String, Object?>>[];
  final List<String> loadedThreads = <String>[];
  Map<String, Object?> plan = _planJson('prepared');

  Future<T> _guard<T>(T Function() result) async {
    if (offline) throw const CopilotRepositoryException('offline', 'This device cannot reach the server.');
    if (failWith != null) throw failWith!;
    return result();
  }

  @override
  Future<Map<String, Object?>> loadOverview() async {
    return _guard<Map<String, Object?>>(() => <String, Object?>{
          'fallback': overview.fallback,
          'fallbackMessage': overview.fallbackMessage,
          'killSwitch': overview.killSwitch,
          'budgetExceeded': overview.budgetExceeded,
          'defaultThreshold': overview.defaultThreshold,
          'skills': <Map<String, Object?>>[for (final skill in overview.skills) _skillJson(skill)],
          'manageSkills': <Map<String, Object?>>[for (final skill in overview.manageSkills) _skillJson(skill)],
          'threads': <Map<String, Object?>>[for (final thread in overview.threads) _threadJson(thread)],
          'metrics': overview.metrics,
          'actionKinds': overview.actionKinds,
          'generatedAt': overview.generatedAt,
        });
  }

  @override
  Future<Map<String, Object?>> loadThread(String threadId) async {
    loadedThreads.add(threadId);
    return _guard<Map<String, Object?>>(() => <String, Object?>{
          'thread': <String, Object?>{'id': threadId, 'title': 'Fee dues this month', 'language': 'en', 'createdAt': '2027-03-10T08:00:00Z', 'updatedAt': '2027-03-10T08:00:00Z'},
          'messages': <Map<String, Object?>>[
            <String, Object?>{'id': 'm0', 'threadId': threadId, 'role': 'user', 'language': 'en', 'text': 'Show unpaid fees', 'createdAt': '2027-03-10T08:00:00Z'},
          ],
        });
  }

  @override
  Future<Map<String, Object?>> ask(Map<String, Object?> body) {
    return _guard<Map<String, Object?>>(() {
      asks.add(Map<String, Object?>.from(body));
      return _askResult(body, refused: refusal);
    });
  }

  @override
  Future<Map<String, Object?>> decide(String planId, Map<String, Object?> body) {
    return _guard<Map<String, Object?>>(() {
      decisions.add(<String, Object?>{'planId': planId, ...body});
      return _planJson(body['decision'] == 'approve' ? 'executed' : 'rejected');
    });
  }

  @override
  Future<Map<String, Object?>> undo(String planId, Map<String, Object?> body) {
    return _guard<Map<String, Object?>>(() {
      undos.add(<String, Object?>{'planId': planId, ...body});
      return _planJson('undone');
    });
  }

  @override
  Future<Map<String, Object?>> upsertSkill(Map<String, Object?> body) {
    return _guard<Map<String, Object?>>(() {
      skills.add(Map<String, Object?>.from(body));
      return <String, Object?>{
          'key': body['key'],
          'name': body['name'],
          'prompt': body['prompt'],
          'roles': body['roles'],
          'metrics': body['metrics'],
          'enabled': body['enabled'] == true,
          'builtIn': false,
          'version': 1,
        };
    });
  }
}

Map<String, Object?> _skillJson(CopilotSkill skill) => <String, Object?>{
      'key': skill.key,
      'name': skill.name,
      'prompt': skill.prompt,
      'roles': skill.roles,
      'metrics': skill.metrics,
      'enabled': skill.enabled,
      'builtIn': skill.builtIn,
      'version': skill.version,
    };

Map<String, Object?> _threadJson(CopilotThread thread) => <String, Object?>{
      'id': thread.id,
      'title': thread.title,
      'language': thread.language,
      'messageCount': thread.messageCount,
      'updatedAt': thread.updatedAt,
    };

Future<void> _pump(WidgetTester tester, CopilotRepository repository, {bool use = true, bool manage = true, bool urdu = false, bool rtl = false}) async {
  tester.view.physicalSize = const Size(1400, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final screen = CopilotScreen(
    key: UniqueKey(),
    repository: repository,
    canUse: use,
    canManage: manage,
    forceUrdu: urdu,
  );
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(body: rtl ? Directionality(textDirection: TextDirection.rtl, child: screen) : screen),
  ));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester, String key, String value) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.enterText(finder, value);
  await tester.pump();
}

Future<void> _ask(WidgetTester tester, String question) async {
  await _fill(tester, 'copilot-question', question);
  await _tap(tester, 'copilot-send');
}

void main() {
  group('Copilot repository', () {
    test('offline open keeps the saved overview and asks are never queued', () async {
      final source = FakeCopilotSource();
      final repo = CopilotRepository(source: source);
      await repo.loadOverview();
      expect(repo.servedFromCache, false);
      source.offline = true;
      final cached = await repo.loadOverview();
      expect(cached.fallback, 'search');
      expect(repo.servedFromCache, true);
      await expectLater(repo.ask(operationId: 'op-1', question: 'Show unpaid fees'), throwsA(isA<CopilotRepositoryException>()));
      expect(source.asks, isEmpty);
    });

    test('offline decision keeps the saved thread view', () async {
      final source = FakeCopilotSource();
      final repo = CopilotRepository(source: source);
      final view = await repo.loadThread(_threadId);
      expect(view.messages, hasLength(1));
      source.offline = true;
      final cached = await repo.loadThread(_threadId);
      expect(cached.messages, hasLength(1));
      expect(repo.servedFromCache, true);
      expect(repo.cachedThreadId, _threadId);
    });
  });

  group('Copilot screen', () {
    testWidgets('shows the fallback ladder badge and works with AI off', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      await _pump(tester, CopilotRepository(source: source));
      expect(find.byKey(const Key('copilot-title')), findsOneWidget);
      expect(find.byKey(const Key('copilot-fallback')), findsOneWidget);
      final badge = tester.widget<Text>(find.descendant(of: find.byKey(const Key('copilot-fallback')), matching: find.byType(Text)));
      expect(badge.data, contains('Search fallback'));
      expect(badge.data, contains('AI is switched off'));
      expect(badge.data, contains('Fallback level: search'));
      expect(find.byKey(const Key('copilot-question')), findsOneWidget);
      expect(find.byKey(const Key('copilot-skill-owner_morning_review')), findsOneWidget);
      expect(find.byKey(const Key('copilot-thread-$_threadId')), findsOneWidget);
    });

    testWidgets('read-only role sees the banner and cannot ask or act', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      await _pump(tester, CopilotRepository(source: source), use: false, manage: false);
      expect(find.byKey(const Key('copilot-read-only')), findsOneWidget);
      expect(find.byKey(const Key('copilot-question')), findsNothing);
      expect(find.byKey(const Key('copilot-send')), findsNothing);
      await _tap(tester, 'copilot-thread-$_threadId');
      expect(source.loadedThreads, <String>[_threadId]);
      expect(find.text('Show unpaid fees'), findsOneWidget);
    });

    testWidgets('ask shows answer with why panel, then approve queues and undo cancels', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      await _pump(tester, CopilotRepository(source: source));
      await _ask(tester, 'Show unpaid fees for this branch');
      expect(source.asks, hasLength(1));
      expect(source.asks.first['question'], 'Show unpaid fees for this branch');
      expect(source.asks.first['operationId'], isNotEmpty);
      expect(find.text('Total unpaid fees: Rs 58,000 from 3 student(s).'), findsOneWidget);
      expect(find.byKey(const Key('copilot-why-aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02')), findsOneWidget);
      expect(find.textContaining('metric:fee_dues'), findsOneWidget);
      expect(find.byKey(const Key('copilot-plan-$_planId')), findsOneWidget);
      expect(find.byKey(const Key('copilot-plan-status-$_planId')), findsOneWidget);
      expect(find.textContaining('Waiting for your approval'), findsOneWidget);
      expect(find.byKey(const Key('copilot-approve-$_planId')), findsOneWidget);
      expect(find.byKey(const Key('copilot-reject-$_planId')), findsOneWidget);
      expect(find.byKey(const Key('copilot-undo-$_planId')), findsNothing);

      await _tap(tester, 'copilot-approve-$_planId');
      expect(source.decisions, hasLength(1));
      expect(source.decisions.first['decision'], 'approve');
      expect(source.decisions.first['operationId'], isNotEmpty);
      expect(find.textContaining('Approved · queued only'), findsOneWidget);
      expect(find.byKey(const Key('copilot-approve-$_planId')), findsNothing);
      expect(find.byKey(const Key('copilot-undo-$_planId')), findsOneWidget);

      await _tap(tester, 'copilot-undo-$_planId');
      expect(source.undos, hasLength(1));
      expect(source.undos.first['planId'], _planId);
      expect(find.textContaining('Undone · cancelled'), findsOneWidget);
      expect(find.byKey(const Key('copilot-undo-$_planId')), findsNothing);
      expect(find.byKey(const Key('copilot-notice')), findsOneWidget);
    });

    testWidgets('reject leaves the plan rejected with nothing queued', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      await _pump(tester, CopilotRepository(source: source));
      await _ask(tester, 'Send fee reminders to defaulters');
      await _tap(tester, 'copilot-reject-$_planId');
      expect(source.decisions.single['decision'], 'reject');
      expect(find.textContaining('Rejected · nothing sent'), findsOneWidget);
      expect(find.byKey(const Key('copilot-approve-$_planId')), findsNothing);
      expect(find.byKey(const Key('copilot-undo-$_planId')), findsNothing);
    });

    testWidgets('refusal is shown as refused and audited text stays visible', (WidgetTester tester) async {
      final source = FakeCopilotSource(refusal: true);
      await _pump(tester, CopilotRepository(source: source));
      await _ask(tester, 'Show salaries and fees for another branch');
      expect(find.byKey(const Key('copilot-refusal-aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaa02')), findsOneWidget);
      expect(find.textContaining('refused and audited'), findsOneWidget);
      expect(find.byKey(const Key('copilot-plan-$_planId')), findsNothing);
      expect(find.byKey(const Key('copilot-ask')), findsNothing);
    });

    testWidgets('offline after a saved snapshot shows the cached badge and keeps chat', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      final repo = CopilotRepository(source: source);
      await _pump(tester, repo);
      await _ask(tester, 'Show unpaid fees');
      expect(find.textContaining('Total unpaid fees'), findsOneWidget);
      expect(find.byKey(const Key('copilot-cached')), findsNothing);
      source.offline = true;
      // Asking offline is refused; the saved chat and plan card stay on screen.
      await _ask(tester, 'Show unpaid fees again');
      expect(source.asks, hasLength(1));
      expect(find.byKey(const Key('copilot-cached')), findsOneWidget);
      expect(find.byKey(const Key('copilot-action-error')), findsOneWidget);
      expect(find.textContaining('Nothing was sent'), findsOneWidget);
      expect(find.textContaining('Total unpaid fees'), findsOneWidget);
      expect(find.byKey(const Key('copilot-plan-$_planId')), findsOneWidget);
    });

    testWidgets('a plan conflict shows the conflict banner and keeps the plan prepared', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      await _pump(tester, CopilotRepository(source: source));
      await _ask(tester, 'Send fee reminders');
      source.failWith = const CopilotRepositoryException('plan_already_decided', 'This plan was already decided.');
      await _tap(tester, 'copilot-approve-$_planId');
      expect(find.byKey(const Key('copilot-conflict')), findsOneWidget);
      expect(find.byKey(const Key('copilot-action-error')), findsOneWidget);
      expect(find.textContaining('Waiting for your approval'), findsOneWidget);
      expect(find.byKey(const Key('copilot-approve-$_planId')), findsOneWidget);
    });

    testWidgets('Urdu RTL shows localized labels and asks in Urdu', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      await _pump(tester, CopilotRepository(source: source), urdu: true, rtl: true);
      expect(find.text('کاپائلٹ'), findsOneWidget);
      final badge = tester.widget<Text>(find.descendant(of: find.byKey(const Key('copilot-fallback')), matching: find.byType(Text)));
      expect(badge.data, contains('سرچ فال بیک'));
      expect(badge.data, contains('اے آئی بند'));
      await _ask(tester, 'اس برانچ کی کل واجبات دکھائیں');
      expect(source.asks.first['language'], 'ur');
      expect(find.textContaining('کل واجبات'), findsOneWidget);
      expect(find.byKey(const Key('copilot-approve-$_planId')), findsOneWidget);
    });

    testWidgets('manager saves a role-scoped skill shortcut', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      await _pump(tester, CopilotRepository(source: source), manage: true);
      expect(find.byKey(const Key('copilot-manage-owner_morning_review')), findsOneWidget);
      await _fill(tester, 'copilot-skill-key', 'fee_followup');
      await _fill(tester, 'copilot-skill-name', 'Fee follow-up');
      await _fill(tester, 'copilot-skill-roles', 'tenant_admin, accountant');
      await _fill(tester, 'copilot-skill-metrics', 'fee_dues');
      await _tap(tester, 'copilot-skill-save');
      expect(source.skills, hasLength(1));
      expect(source.skills.first['key'], 'fee_followup');
      expect(source.skills.first['name'], 'Fee follow-up');
      expect(source.skills.first['roles'], <String>['tenant_admin', 'accountant']);
      expect(source.skills.first['metrics'], <String>['fee_dues']);
      expect(source.skills.first['enabled'], true);
      expect(find.byKey(const Key('copilot-notice')), findsOneWidget);
    });

    testWidgets('missing skill fields raise a clear error and send nothing', (WidgetTester tester) async {
      final source = FakeCopilotSource();
      await _pump(tester, CopilotRepository(source: source), manage: true);
      await _fill(tester, 'copilot-skill-key', 'fee_followup');
      await _fill(tester, 'copilot-skill-name', 'Fee follow-up');
      await _fill(tester, 'copilot-skill-roles', '');
      await _tap(tester, 'copilot-skill-save');
      expect(source.skills, isEmpty);
      expect(find.byKey(const Key('copilot-action-error')), findsOneWidget);
    });
  });
}
