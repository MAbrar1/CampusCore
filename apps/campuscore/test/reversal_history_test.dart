import 'dart:convert';

import 'package:campuscore_app/features/fees/reversal/reversal_history.dart';
import 'package:campuscore_app/features/fees/reversal/reversal_history_screen.dart';
import 'package:campuscore_l10n/campuscore_l10n.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void _applySchema(Database db) {
  final code = kWorkspaceSchemaSql
      .split('\n')
      .where((line) => !line.trim().startsWith('--'))
      .join('\n');
  for (final chunk in code.split(';')) {
    final statement = chunk.trim();
    if (statement.isEmpty) continue;
    db.execute(statement);
  }
}

const _tenant = 'tenant-1';

Map<String, Object?> _receiptPayload() => <String, Object?>{
      'schemaVersion': 1,
      'kind': 'fee_receipt',
      'reference': 'RC-ABC12345',
      'studentId': 'student-1',
      'amountMinor': 150000,
      'currency': 'PKR',
      'method': 'cash',
      'lines': <Map<String, Object?>>[
        <String, Object?>{'voucherId': 'v-1', 'amountMinor': 150000},
      ],
      'advanceMinor': 0,
      'collectedAt': '2026-08-14T09:00:00Z',
      'idempotencyKey': 'abc12345',
    };

Map<String, Object?> _reversalPayload({String receipt = 'RC-ABC12345'}) =>
    <String, Object?>{
      'schemaVersion': 1,
      'kind': 'receipt_reversal',
      'reference': 'RV-ABC12345',
      'receiptReference': receipt,
      'studentId': 'student-1',
      'amountMinor': -150000,
      'currency': 'PKR',
      'reason': 'wrong class charged',
      'approvedBy': 'manager-1',
      'reversedAt': '2026-08-14T10:00:00Z',
    };

void _insert(Database db, String entityId, Map<String, Object?> payload) {
  db.execute(
    'INSERT INTO local_entities (tenant_id, branch_id, entity_type, entity_id, revision, '
    "payload_json, payload_sha256, updated_at, tombstone) VALUES (?, 'branch-1', "
    "'finance_ledger', ?, 1, ?, ?, ?, 0)",
    [_tenant, entityId, jsonEncode(payload), 'hash', '2026-08-14T10:00:00Z'],
  );
}

Widget _app(ReversalHistory history, {Locale locale = const Locale('en')}) => MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ReversalHistoryScreen(history: history),
    );

void main() {
  test('pairs a reversal with its original receipt from the real schema', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);
    _insert(db, 'fee_receipt_abc12345', _receiptPayload());
    _insert(db, 'fee_reversal_abc12345', _reversalPayload());

    final history = WorkspaceReversalHistory(select: db.select, tenantId: _tenant);
    final entries = await history.list();

    expect(entries, hasLength(1));
    final reversal = entries.single.reversal;
    expect(reversal.reference, 'RV-ABC12345');
    expect(reversal.amountMinor, -150000);
    expect(reversal.reason, 'wrong class charged');
    expect(reversal.approvedBy, 'manager-1');
    final original = entries.single.original;
    expect(original, isNotNull, reason: 'the original receipt stays visible');
    expect(original!.reference, 'RC-ABC12345');
    expect(original.amountMinor, 150000);
  });

  test('a reversal without its receipt row still lists, with no original', () async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);
    _insert(db, 'fee_reversal_abc12345', _reversalPayload());

    final entries = await WorkspaceReversalHistory(select: db.select, tenantId: _tenant).list();

    expect(entries, hasLength(1));
    expect(entries.single.original, isNull);
  });

  testWidgets('shows the reversal and opens the unchanged original receipt', (tester) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);
    _insert(db, 'fee_receipt_abc12345', _receiptPayload());
    _insert(db, 'fee_reversal_abc12345', _reversalPayload());
    final history = WorkspaceReversalHistory(select: db.select, tenantId: _tenant);

    await tester.pumpWidget(_app(history));
    await tester.pumpAndSettle();

    expect(find.text('RV-ABC12345'), findsOneWidget);
    expect(find.textContaining('wrong class charged'), findsOneWidget);
    expect(find.textContaining('Approved by manager-1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('reversal-original-RV-ABC12345')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('reversal-original-dialog')), findsOneWidget);
    expect(find.text('Receipt RC-ABC12345'), findsOneWidget);
    expect(find.textContaining('1,500.00 · Cash'), findsOneWidget);
    expect(find.textContaining('unchanged'), findsOneWidget);
  });

  testWidgets('shows an honest empty state', (tester) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);

    await tester.pumpWidget(_app(WorkspaceReversalHistory(
      select: db.select,
      tenantId: _tenant,
    )));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('reversals-empty')), findsOneWidget);
  });

  testWidgets('reads in Urdu, not only English', (tester) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.close);
    _applySchema(db);

    await tester.pumpWidget(_app(
      WorkspaceReversalHistory(select: db.select, tenantId: _tenant),
      locale: const Locale('ur'),
    ));
    await tester.pumpAndSettle();

    expect(find.text('الٹ اندراجات'), findsOneWidget);
    expect(find.text('ابھی کوئی الٹ اندراج نہیں'), findsOneWidget);
  });
}
