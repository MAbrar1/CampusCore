import 'package:campuscore_app/features/fees_accounts_and_cash/defaulter_models.dart';
import 'package:campuscore_app/features/fees_accounts_and_cash/defaulter_repository.dart';
import 'package:campuscore_app/features/fees_accounts_and_cash/defaulter_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

DefaulterOverview fixtureOverview({
  bool withPromise = false,
  String currency = 'PKR',
}) => DefaulterOverview(
  asOf: '2027-05-12',
  generatedAt: '2027-05-12T10:00:00Z',
  families: <DefaulterFamily>[
    DefaulterFamily(
      familyId: 'guardian-1',
      guardianName: 'Guardian One',
      currency: currency,
      totalOutstandingMinor: 170000,
      oldestDueOn: '2027-04-01',
      maxDaysOverdue: 41,
      ageingBucket: '31_60',
      students: <DefaulterStudent>[
        DefaulterStudent(
          studentId: 'student-1',
          studentName: 'Alice Example',
          classLabel: 'Grade 5 A',
          amountMinor: 120000,
          daysOverdue: 8,
          ageingBucket: '8_30',
          nextStage: withPromise ? '' : 'reminder',
          openPromise: withPromise
              ? DefaulterPromise(
                  promiseId: 'promise-1',
                  studentId: 'student-1',
                  amountMinor: 60000,
                  currency: currency,
                  promisedOn: '2027-05-20',
                  state: 'open',
                  note: 'Two instalments',
                )
              : null,
        ),
        const DefaulterStudent(
          studentId: 'student-2',
          studentName: 'Bob Example',
          classLabel: 'Grade 7 B',
          amountMinor: 50000,
          daysOverdue: 41,
          ageingBucket: '31_60',
          currentStage: 'call',
          nextStage: 'meeting',
        ),
      ],
      callTasks: const <DefaulterCallTask>[
        DefaulterCallTask(
          taskId: 'task-1',
          studentId: 'student-2',
          studentName: 'Bob Example',
          stage: 'call',
          status: 'open',
        ),
      ],
    ),
  ],
);

class FakeDefaulterDataSource implements DefaulterDataSource {
  FakeDefaulterDataSource({DefaulterOverview? overview})
    : overview = overview ?? fixtureOverview();

  DefaulterOverview overview;
  bool offline = false;
  DefaulterRepositoryException? executeError;
  final List<(String, Map<String, Object?>)> commands =
      <(String, Map<String, Object?>)>[];

  @override
  Future<DefaulterOverview> loadOverview({String? asOf}) async {
    if (offline) {
      throw const DefaulterRepositoryException('offline', 'offline');
    }
    return overview;
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async {
    if (offline) {
      throw const DefaulterRepositoryException('offline', 'offline');
    }
    final error = executeError;
    if (error != null) throw error;
    commands.add((kind, Map<String, Object?>.from(payload)));
    return <String, Object?>{'ok': true};
  }
}

Widget wrap(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  locale: locale,
  localizationsDelegates: appLocalizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('renders family ageing, buckets, open tasks and promises', (
    tester,
  ) async {
    final source = FakeDefaulterDataSource();
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(
        DefaulterScreen(repository: repository, canManage: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('defaulter-family-guardian-1')), findsOneWidget);
    expect(find.textContaining('Guardian One'), findsOneWidget);
    expect(find.textContaining('1,700.00'), findsOneWidget);
    expect(find.textContaining('Alice Example'), findsOneWidget);
    expect(find.textContaining('8 days overdue'), findsOneWidget);
    expect(find.textContaining('41 days overdue'), findsOneWidget);
    expect(find.textContaining('Families: 1'), findsOneWidget);
    expect(find.byKey(const Key('defaulter-task-task-1')), findsOneWidget);
    expect(find.textContaining('Call task for Bob Example'), findsOneWidget);
    expect(find.byKey(const Key('defaulter-read-only')), findsNothing);
    expect(find.byKey(const Key('defaulter-next-stage-student-1')), findsOneWidget);
  });

  testWidgets('read-only access hides actions and shows the note', (
    tester,
  ) async {
    final source = FakeDefaulterDataSource();
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(DefaulterScreen(repository: repository, canManage: false)),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('defaulter-read-only')), findsOneWidget);
    expect(find.byKey(const Key('defaulter-stage-student-1')), findsNothing);
    expect(find.byKey(const Key('defaulter-promise-student-1')), findsNothing);
    expect(find.textContaining('Alice Example'), findsOneWidget);
  });

  testWidgets('reminder dialog sends one stage_record with safe wording', (
    tester,
  ) async {
    final source = FakeDefaulterDataSource();
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(DefaulterScreen(repository: repository, canManage: true)),
    );
    await tester.pumpAndSettle();

    await tapKey(tester, 'defaulter-stage-student-1');
    expect(find.byKey(const Key('defaulter-stage-dialog')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('defaulter-stage-message')),
      'Please pay when you can. Thank you.',
    );
    await tapKey(tester, 'defaulter-stage-save');

    expect(source.commands, hasLength(1));
    final (kind, payload) = source.commands.single;
    expect(kind, 'stage_record');
    expect(payload['studentId'], 'student-1');
    expect(payload['stage'], 'reminder');
    expect(payload['message'], 'Please pay when you can. Thank you.');
    expect('${payload['operationId']}'.isNotEmpty, isTrue);
    expect(find.byKey(const Key('defaulter-notice')), findsOneWidget);
    expect(find.textContaining('Reminder recorded.'), findsOneWidget);
  });

  testWidgets('promise create validates amount and sends integer minor units', (
    tester,
  ) async {
    final source = FakeDefaulterDataSource();
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(DefaulterScreen(repository: repository, canManage: true)),
    );
    await tester.pumpAndSettle();

    await tapKey(tester, 'defaulter-promise-student-1');
    expect(find.byKey(const Key('defaulter-promise-dialog')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('defaulter-promise-amount')),
      '0',
    );
    await tapKey(tester, 'defaulter-promise-save');
    expect(
      find.byKey(const Key('defaulter-promise-validation')),
      findsOneWidget,
    );
    expect(source.commands, isEmpty);

    await tester.enterText(
      find.byKey(const Key('defaulter-promise-amount')),
      '600.00',
    );
    await tester.enterText(
      find.byKey(const Key('defaulter-promise-date')),
      '2027-05-20',
    );
    await tester.enterText(
      find.byKey(const Key('defaulter-promise-note')),
      'Two instalments',
    );
    await tapKey(tester, 'defaulter-promise-save');

    expect(source.commands, hasLength(1));
    final (kind, payload) = source.commands.single;
    expect(kind, 'promise_create');
    expect(payload['studentId'], 'student-1');
    expect(payload['amountMinor'], 60000);
    expect(payload['currency'], 'PKR');
    expect(payload['promisedOn'], '2027-05-20');
    expect(payload['note'], 'Two instalments');
  });

  testWidgets('promise create sends the family currency', (tester) async {
    final source = FakeDefaulterDataSource(
      overview: fixtureOverview(currency: 'USD'),
    );
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(DefaulterScreen(repository: repository, canManage: true)),
    );
    await tester.pumpAndSettle();

    await tapKey(tester, 'defaulter-promise-student-1');
    await tester.enterText(
      find.byKey(const Key('defaulter-promise-amount')),
      '600.00',
    );
    await tester.enterText(
      find.byKey(const Key('defaulter-promise-date')),
      '2027-05-20',
    );
    await tapKey(tester, 'defaulter-promise-save');

    expect(source.commands, hasLength(1));
    final (kind, payload) = source.commands.single;
    expect(kind, 'promise_create');
    expect(payload['currency'], 'USD');
  });

  testWidgets('promise decision requires a note when broken, then sends', (
    tester,
  ) async {
    final source = FakeDefaulterDataSource(overview: fixtureOverview(withPromise: true));
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(DefaulterScreen(repository: repository, canManage: true)),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('defaulter-open-promise-student-1')),
      findsOneWidget,
    );
    await tapKey(tester, 'defaulter-promise-broken-student-1');
    await tapKey(tester, 'defaulter-decision-save');
    expect(find.textContaining('Enter a short reason.'), findsOneWidget);
    expect(source.commands, isEmpty);

    await tester.enterText(
      find.byKey(const Key('defaulter-decision-note')),
      'Missed the agreed date',
    );
    await tapKey(tester, 'defaulter-decision-save');
    expect(source.commands, hasLength(1));
    final (kind, payload) = source.commands.single;
    expect(kind, 'promise_decide');
    expect(payload['promiseId'], 'promise-1');
    expect(payload['decision'], 'broken');
    expect(payload['note'], 'Missed the agreed date');
  });

  testWidgets('offline shows cached list and queues then flushes same operation', (
    tester,
  ) async {
    final source = FakeDefaulterDataSource();
    final outbox = MemoryDefaulterOutboxStore();
    final repository = DefaulterRepository(source: source, outbox: outbox);
    await tester.pumpWidget(
      wrap(DefaulterScreen(repository: repository, canManage: true)),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Alice Example'), findsOneWidget);

    source.offline = true;
    await tapKey(tester, 'defaulter-refresh');
    expect(find.byKey(const Key('defaulter-cached')), findsOneWidget);
    expect(find.textContaining('Alice Example'), findsOneWidget);

    await tapKey(tester, 'defaulter-stage-student-1');
    await tapKey(tester, 'defaulter-stage-save');
    expect(repository.queuedCount, 1);
    expect(find.byKey(const Key('defaulter-queued')), findsOneWidget);
    expect(source.commands, isEmpty);

    final queuedEntries = outbox.read()['entries']! as List;
    final opId = '${(queuedEntries.first as Map)['opId']}';
    expect(opId, isNotEmpty);

    source.offline = false;
    await tapKey(tester, 'defaulter-flush');
    expect(repository.queuedCount, 0);
    expect(source.commands, hasLength(1));
    expect(source.commands.single.$1, 'stage_record');
    expect(source.commands.single.$2['operationId'], opId);
  });

  test('queued command replays with the same operation id after offline', () async {
    final source = FakeDefaulterDataSource()..offline = true;
    final repository = DefaulterRepository(source: source);
    final queued = await repository.recordStage(
      operationId: 'op-offline-1',
      studentId: 'student-1',
      stage: 'reminder',
      message: 'Please pay when you can.',
    );
    expect(queued.queued, isTrue);
    expect(repository.queuedCount, 1);
    expect(source.commands, isEmpty);

    source.offline = false;
    final flushed = await repository.flushQueued();
    expect(flushed.queued, isFalse);
    expect(repository.queuedCount, 0);
    expect(source.commands, hasLength(1));
    expect(source.commands.single.$2['operationId'], 'op-offline-1');
  });

  testWidgets('offline load without cache shows offline state', (tester) async {
    final source = FakeDefaulterDataSource()..offline = true;
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(DefaulterScreen(repository: repository, canManage: true)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('defaulter-offline-empty')), findsOneWidget);
    expect(find.textContaining('cannot reach the server'), findsOneWidget);
  });

  testWidgets('permission refusal shows denied state', (tester) async {
    final source = _DeniedDefaulterDataSource();
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(DefaulterScreen(repository: repository, canManage: true)),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('defaulter-denied')), findsOneWidget);
    expect(
      find.textContaining('do not have permission'),
      findsOneWidget,
    );
  });

  testWidgets('Urdu locale renders right to left', (tester) async {
    final source = FakeDefaulterDataSource();
    final repository = DefaulterRepository(source: source);
    await tester.pumpWidget(
      wrap(
        DefaulterScreen(repository: repository, canManage: true),
        locale: const Locale('ur'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('فیس فالو اپ'), findsWidgets);
    final context = tester.element(find.byType(DefaulterScreen));
    expect(Directionality.of(context), TextDirection.rtl);
    expect(find.textContaining('Alice Example'), findsOneWidget);
  });
}

class _DeniedDefaulterDataSource implements DefaulterDataSource {
  @override
  Future<DefaulterOverview> loadOverview({String? asOf}) async {
    throw const DefaulterRepositoryException(
      'permission_denied',
      'Missing permission',
    );
  }

  @override
  Future<Map<String, Object?>> execute(
    String kind,
    Map<String, Object?> payload,
  ) async => <String, Object?>{};
}
