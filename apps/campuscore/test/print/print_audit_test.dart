import 'package:campuscore_app/features/fees/print/print_audit.dart';
import 'package:campuscore_app/features/fees/print/print_audit_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAudit implements PrintAuditRepository {
  _FakeAudit({this.entries = const <PrintAuditEntry>[], this.error});

  final List<PrintAuditEntry> entries;
  final Object? error;
  int calls = 0;

  @override
  Future<List<PrintAuditEntry>> list() async {
    calls++;
    if (error != null) throw error!;
    return entries;
  }
}

Widget _app(PrintAuditRepository repository) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PrintAuditScreen(repository: repository),
    );

void main() {
  testWidgets('lists a spent number and a failed print, newest first', (tester) async {
    final repository = _FakeAudit(entries: [
      PrintAuditEntry(
        kind: PrintAuditKind.printed,
        reference: 'Receipt 1002',
        at: DateTime.utc(2026, 8, 14, 9, 30),
        paper: 'a4',
        language: 'english',
        attempts: 1,
      ),
      PrintAuditEntry(
        kind: PrintAuditKind.failed,
        reference: 'Receipt 1003',
        at: DateTime.utc(2026, 8, 14, 9, 40),
        paper: 'thermal80',
        language: 'urdu',
        attempts: 2,
        detail: 'the printer is offline',
      ),
      PrintAuditEntry(
        kind: PrintAuditKind.numberIssued,
        reference: 'RC-1',
        at: DateTime.utc(2026, 8, 14, 9, 20),
        number: 1001,
      ),
    ]);

    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.text('No. 1001 · RC-1'), findsOneWidget);
    expect(find.text('Receipt 1003'), findsOneWidget);
    expect(find.text('the printer is offline'), findsOneWidget);
    expect(find.text('Failed · thermal80 · urdu · 2 attempts'), findsOneWidget);
    expect(find.text('Printed · a4 · english · 1 attempt'), findsOneWidget);
    expect(find.text('2026-08-14 09:40 UTC'), findsOneWidget);
  });

  testWidgets('shows an honest empty state', (tester) async {
    final repository = _FakeAudit();

    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('audit-empty')), findsOneWidget);
    expect(find.text('No print activity yet'), findsOneWidget);
  });

  testWidgets('a failed read shows an error and a retry reloads', (tester) async {
    final repository = _FakeAudit(error: StateError('the workspace is not open'));

    await tester.pumpWidget(_app(repository));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('audit-error')), findsOneWidget);
    await tester.tap(find.byKey(const Key('audit-retry')));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(repository.calls, 2);
  });
}
