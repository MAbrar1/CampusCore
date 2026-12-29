import 'package:campuscore_app/features/ai/ai_models.dart';
import 'package:campuscore_app/features/ai/ai_repository.dart';
import 'package:campuscore_app/features/copilot/copilot_models.dart';
import 'package:campuscore_app/features/copilot/copilot_screen.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

const String _threadId = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

CopilotAnswer _answer({String fallback = 'local'}) => CopilotAnswer(
      metric: 'student_count',
      filters: const <String, String>{'class': '7-B', 'branch': 'b1'},
      limit: 200,
      sources: const <String>['school.students'],
      columns: const <String>['class_label', 'section_label', 'students'],
      rows: const <List<Object?>>[
        <Object?>['7', 'B', 12],
      ],
      rowCount: 1,
      confidence: 85,
      why: const <String>['Matched approved metric student_count from the question.'],
      fallback: fallback,
    );

CopilotThread _thread() => CopilotThread(
      id: _threadId,
      title: 'How many students in class 7-B?',
      createdBy: 'teacher-1',
      createdAt: '2027-03-10T08:00:00Z',
      updatedAt: '2027-03-10T08:00:00Z',
      messages: <CopilotMessage>[
        const CopilotMessage(id: 'm1', role: 'user', text: 'How many students in class 7-B?', at: '2027-03-10T08:00:00Z'),
        CopilotMessage(id: 'm2', role: 'assistant', answer: _answer(), at: '2027-03-10T08:00:00Z'),
      ],
    );

class FakeCopilotSource implements AiDataSource {
  FakeCopilotSource({this.answer, this.error, this.threads = const <CopilotThread>[]});

  CopilotAnswer? answer;
  AiRepositoryException? error;
  List<CopilotThread> threads;
  final List<String> asked = <String>[];

  @override
  Future<AiOverview> loadOverview() async => const AiOverview();

  @override
  Future<Map<String, Object?>> execute(String kind, Map<String, Object?> payload) async => const <String, Object?>{};

  @override
  Future<List<CopilotThread>> loadCopilotThreads() async {
    if (error != null) throw error!;
    return threads;
  }

  @override
  Future<CopilotThread> loadCopilotThread(String threadId) async {
    if (error != null) throw error!;
    return _thread();
  }

  @override
  Future<CopilotAskResult> askCopilot({required String threadId, required String question}) async {
    if (error != null) throw error!;
    asked.add(question);
    final answer = this.answer ?? _answer();
    return CopilotAskResult(thread: _thread(), answer: answer);
  }
}

Future<void> _pump(WidgetTester tester, CopilotScreen screen) async {
  tester.view.physicalSize = const Size(1400, 1100);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: screen)));
  await tester.pumpAndSettle();
}

void main() {
  test('repository asks for a thread and keeps a cached thread list offline', () async {
    final source = FakeCopilotSource(threads: <CopilotThread>[_thread()]);
    final repo = AiRepository(source: source);
    final threads = await repo.loadCopilotThreads();
    expect(threads.length, 1);
    source.error = const AiRepositoryException('offline', 'This device cannot reach the server.');
    final cached = await repo.loadCopilotThreads();
    expect(cached.length, 1);
    expect(repo.copilotServedFromCache, true);
  });

  testWidgets('asks a question, shows the plan card, rows and fallback badge', (tester) async {
    final source = FakeCopilotSource(threads: <CopilotThread>[_thread()]);
    final repo = AiRepository(source: source);
    await _pump(tester, CopilotScreen(repository: repo));
    expect(find.byKey(const Key('copilot_fallback')), findsOneWidget);
    expect(find.textContaining('Fallback: local rules'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('copilot_question')), 'How many students in class 7-B?');
    await tester.tap(find.byKey(const Key('copilot_ask')));
    await tester.pumpAndSettle();
    expect(source.asked, <String>['How many students in class 7-B?']);
    expect(find.byKey(const Key('copilot_answer_1')), findsOneWidget);
    expect(find.textContaining('student_count'), findsWidgets);
    expect(find.textContaining('school.students'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
  });

  testWidgets('shows the refusal message and AI off badge without guessing', (tester) async {
    final source = FakeCopilotSource(error: const AiRepositoryException('ai_disabled', 'AI is switched off for this school.'));
    final repo = AiRepository(source: source);
    await _pump(tester, CopilotScreen(repository: repo));
    await tester.enterText(find.byKey(const Key('copilot_question')), 'How many students?');
    await tester.tap(find.byKey(const Key('copilot_ask')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('copilot_error')), findsOneWidget);
    expect(find.textContaining('AI is switched off'), findsWidgets);
  });

  testWidgets('read-only role can see the screen but cannot ask', (tester) async {
    final source = FakeCopilotSource(threads: <CopilotThread>[_thread()]);
    final repo = AiRepository(source: source);
    await _pump(tester, CopilotScreen(repository: repo, canAsk: false));
    expect(find.byKey(const Key('copilot_read_only')), findsOneWidget);
    final button = tester.widget<FilledButton>(find.byKey(const Key('copilot_ask')));
    expect(button.onPressed, isNull);
  });

  test('answer JSON parses rows, filters and fallback', () {
    final parsed = CopilotAnswer.fromJson(<String, Object?>{
      'metric': 'attendance_summary',
      'filters': <String, Object?>{'class': '7-B'},
      'limit': 50,
      'sources': <Object?>['school.attendance_events'],
      'columns': <Object?>['status', 'records'],
      'rows': <Object?>[
        <Object?>['present', 5],
      ],
      'rowCount': 1,
      'confidence': 85,
      'why': <Object?>['Matched approved metric.'],
      'fallback': 'local',
    });
    expect(parsed.filters['class'], '7-B');
    expect(parsed.rows[0][1], 5);
    expect(parsed.fallback, 'local');
  });
}
