import 'package:campuscore_app/features/sync/late_entries_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:campuscore_ui_kit/campuscore_ui_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeRepository implements LateEntriesRepository {
  _FakeRepository(this.result, {this.failTimes = 0});

  final LateEntryReport result;
  int failTimes;
  int calls = 0;

  @override
  Future<LateEntryReport> report() async {
    calls++;
    if (failTimes > 0) {
      failTimes--;
      throw StateError('local read failed');
    }
    return result;
  }
}

LateEntry _entry({
  String operationId = 'op-1',
  String reason = 'Paper register from the outage',
}) =>
    LateEntry(
      operationId: operationId,
      entityType: 'attendance_event',
      entityId: 'student-1',
      record: BackfillRecord(
        source: BackfillSource.paperRegister,
        originalOccurredAt: DateTime.utc(2026, 4, 9, 8, 15),
        enteredAt: DateTime.utc(2026, 4, 10, 9, 30),
        enteredBy: 'teacher-1',
        reason: reason,
      ),
    );

Future<void> _pump(WidgetTester tester, LateEntriesRepository repository) async {
  tester.view.physicalSize = const Size(1200, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: CampusCoreTheme.light(),
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: LateEntriesScreen(repository: repository)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the empty state when nothing was entered late', (tester) async {
    await _pump(tester, _FakeRepository(const LateEntryReport(<LateEntry>[])));
    expect(find.byKey(const Key('late-empty')), findsOneWidget);
  });

  testWidgets('keeps the original time and the entry time apart', (tester) async {
    await _pump(tester, _FakeRepository(LateEntryReport(<LateEntry>[_entry()])));

    expect(find.byKey(const Key('late-empty')), findsNothing);
    expect(find.byKey(const Key('late-entry-op-1')), findsOneWidget);
    expect(find.text('Paper register from the outage'), findsOneWidget);
    expect(
      find.byKey(const Key('late-original-op-1')),
      findsOneWidget,
    );
    expect(find.textContaining('2026-04-09 08:15 UTC'), findsOneWidget);
    expect(find.textContaining('2026-04-10 09:30 UTC'), findsOneWidget);
    expect(find.textContaining('teacher-1'), findsOneWidget);
  });

  testWidgets('shows an honest error with retry', (tester) async {
    final repository = _FakeRepository(
      LateEntryReport(<LateEntry>[_entry()]),
      failTimes: 1,
    );
    await _pump(tester, repository);

    expect(find.byKey(const Key('late-error')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('late-retry')));
    await tester.tap(find.byKey(const Key('late-retry')));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(repository.calls, 2);
    expect(find.byKey(const Key('late-entry-op-1')), findsOneWidget);
  });
}
