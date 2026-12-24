import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_app/features/fees/print/receipt_document.dart';
import 'package:campuscore_app/features/fees/print/receipt_number.dart';
import 'package:campuscore_app/features/fees/print/receipt_print_queue.dart';
import 'package:campuscore_app/features/fees/print/workspace_receipt_number.dart';
import 'package:campuscore_app/features/fees/print/receipt_printer.dart';
import 'package:campuscore_app/features/fees/print/workspace_receipt_print_queue.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

/// A real ed25519 key and the signature the server would issue for this range.
Future<(String, Uint8List)> _signedBlock(int first, int last) async {
  final pair = await Ed25519().newKeyPair();
  final public = await pair.extractPublicKey();
  final signature = await Ed25519().sign(
    utf8.encode('ccb1|tenant-1|branch-1|device-1|$first|$last|key-1'),
    keyPair: pair,
  );
  return (base64Encode(public.bytes), Uint8List.fromList(signature.bytes));
}

/// A 1x1 PNG. The queue only needs readable pixels.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

final DateTime _now = DateTime.utc(2026, 4, 10, 9);

class _FakeSpooler implements ReceiptSpooler {
  int calls = 0;
  Uint8List? pdf;

  @override
  Future<void> spool(String pdfPath, {String? printerName}) async {
    calls++;
    pdf = File(pdfPath).readAsBytesSync();
  }
}

class _FailingSpooler implements ReceiptSpooler {
  @override
  Future<void> spool(String pdfPath, {String? printerName}) async {
    throw const ReceiptPrintException('spool_failed', 'no printer is connected');
  }
}

/// Statement-level double for the workspace queue and the number store. It records
/// the SQL, returns the seeded rows, and keeps the values a write would change so
/// the guard read can see them.
class _FakeWorkspaceSql {
  _FakeWorkspaceSql({this.rows = const <Map<String, Object?>>[], this.publicKey = ''});

  final List<Map<String, Object?>> rows;

  /// The pinned ed25519 key, base64. A block row in [rows] must carry a real
  /// signature, because the issuer checks it again before it spends a number.
  final String publicKey;
  final List<String> writes = <String>[];
  final List<List<Object?>> parameters = <List<Object?>>[];
  final Map<String, int> numbers = <String, int>{};
  final Map<String, int> blockNext = <String, int>{};

  void execute(String sql, [List<Object?> params = const []]) {
    writes.add(sql);
    parameters.add(params);
    if (sql.startsWith('UPDATE receipt_blocks')) {
      blockNext['${params[1]}'] = (params[0] as num).toInt();
    }
    if (sql.startsWith('INSERT INTO receipt_number_issue')) {
      numbers['${params[0]}'] = (params[1] as num).toInt();
    }
  }

  List<Map<String, Object?>> select(String sql, [List<Object?> params = const []]) {
    if (sql.contains('FROM receipt_number_issue')) {
      final number = numbers['${params[0]}'];
      return number == null ? const <Map<String, Object?>>[] : <Map<String, Object?>>[
        <String, Object?>{'number': number},
      ];
    }
    if (sql.contains('SELECT next_number FROM receipt_blocks')) {
      final next = blockNext['${params[0]}'];
      return next == null ? const <Map<String, Object?>>[] : <Map<String, Object?>>[
        <String, Object?>{'next_number': next},
      ];
    }
    if (sql.contains('FROM workspace_meta')) {
      return <Map<String, Object?>>[
        <String, Object?>{
          'value': params.first == 'receipt_block.key_id' ? 'key-1' : publicKey,
        },
      ];
    }
    if (sql.contains('FROM device_identity')) {
      return <Map<String, Object?>>[
        <String, Object?>{'device_id': 'device-1', 'tenant_id': 'tenant-1'},
      ];
    }
    return rows;
  }
}

void main() {
  group('in-memory print queue', () {
    test('a queued job keeps its paper, language and page', () async {
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      final job = await queue.add(
        receiptReference: 'Receipt 41',
        paper: ReceiptPaper.thermal80,
        language: ReceiptLanguage.urdu,
        pagePng: _png,
        pixelWidth: 1,
        pixelHeight: 1,
      );

      expect(job.state, ReceiptPrintJobState.queued);
      expect(job.receiptReference, 'Receipt 41');
      expect(job.paper, ReceiptPaper.thermal80);
      expect(job.language, ReceiptLanguage.urdu);
      expect(job.pagePng, _png);
      expect(await queue.list(), hasLength(1));
    });

    test('a failed job stays for a retry and a printed job stops waiting', () async {
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      final job = await queue.add(
        receiptReference: 'Receipt 42',
        paper: ReceiptPaper.a4,
        language: ReceiptLanguage.english,
        pagePng: _png,
        pixelWidth: 1,
        pixelHeight: 1,
      );

      await queue.markFailed(job.id, 'no printer is connected');
      var listed = (await queue.list()).single;
      expect(listed.state, ReceiptPrintJobState.failed);
      expect(listed.attempts, 1);
      expect(listed.lastError, 'no printer is connected');

      await queue.markPrinted(job.id);
      listed = (await queue.list()).single;
      expect(listed.state, ReceiptPrintJobState.printed);
      expect(listed.attempts, 2);
      expect(listed.lastError, isNull);
    });

    test('an empty reference or page is refused', () async {
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      expect(
        () => queue.add(
          receiptReference: ' ',
          paper: ReceiptPaper.a4,
          language: ReceiptLanguage.english,
          pagePng: _png,
          pixelWidth: 1,
          pixelHeight: 1,
        ),
        throwsArgumentError,
      );
      expect(
        () => queue.add(
          receiptReference: 'Receipt 43',
          paper: ReceiptPaper.a4,
          language: ReceiptLanguage.english,
          pagePng: Uint8List(0),
          pixelWidth: 1,
          pixelHeight: 1,
        ),
        throwsArgumentError,
      );
    });

    test('an old printed job is pruned and a queued one is kept', () async {
      var now = _now;
      final queue = InMemoryReceiptPrintQueue(clock: () => now);
      final printed = await queue.add(
        receiptReference: 'Receipt 45',
        paper: ReceiptPaper.a4,
        language: ReceiptLanguage.english,
        pagePng: _png,
        pixelWidth: 1,
        pixelHeight: 1,
      );
      await queue.markPrinted(printed.id);
      await queue.add(
        receiptReference: 'Receipt 46',
        paper: ReceiptPaper.a4,
        language: ReceiptLanguage.english,
        pagePng: _png,
        pixelWidth: 1,
        pixelHeight: 1,
      );

      now = _now.add(const Duration(days: 31));
      await queue.prune();

      expect((await queue.list()).single.receiptReference, 'Receipt 46');
    });

    test('a removed job is gone', () async {
      final queue = InMemoryReceiptPrintQueue(clock: () => _now);
      final job = await queue.add(
        receiptReference: 'Receipt 44',
        paper: ReceiptPaper.a5,
        language: ReceiptLanguage.english,
        pagePng: _png,
        pixelWidth: 1,
        pixelHeight: 1,
      );
      await queue.remove(job.id);
      expect(await queue.list(), isEmpty);
    });
  });

  group('workspace print queue', () {
    test('stores the page as bytes with its paper and language', () async {
      final sql = _FakeWorkspaceSql();
      final queue = WorkspaceReceiptPrintQueue(
        execute: sql.execute,
        select: sql.select,
        clock: () => _now,
        newJobId: () => 'job-1',
      );

      final job = await queue.add(
        receiptReference: 'Receipt 7',
        paper: ReceiptPaper.a5,
        language: ReceiptLanguage.urdu,
        pagePng: _png,
        pixelWidth: 2,
        pixelHeight: 3,
      );

      expect(job.id, 'job-1');
      expect(sql.writes.single, startsWith('INSERT INTO receipt_print_job'));
      final params = sql.parameters.single;
      expect(params[0], 'job-1');
      expect(params[1], 'Receipt 7');
      expect(params[2], 'a5');
      expect(params[3], 'urdu');
      expect(params[4], _png);
      expect(params[5], 2);
      expect(params[6], 3);
      expect(params[7], 'queued');
      expect(params[10], _now.toIso8601String());
    });

    test('reads a saved job back with its state and attempt count', () async {
      final sql = _FakeWorkspaceSql(rows: <Map<String, Object?>>[
        <String, Object?>{
          'job_id': 'job-9',
          'receipt_reference': 'Receipt 9',
          'paper': 'thermal80',
          'language': 'urdu',
          'page_png': _png,
          'pixel_width': 302,
          'pixel_height': 420,
          'state': 'failed',
          'attempts': 2,
          'last_error': 'no printer is connected',
          'created_at': '2026-04-10T09:00:00.000Z',
          'updated_at': '2026-04-10T09:05:00.000Z',
        },
      ]);
      final queue = WorkspaceReceiptPrintQueue(execute: sql.execute, select: sql.select);

      final job = (await queue.list()).single;

      expect(job.id, 'job-9');
      expect(job.paper, ReceiptPaper.thermal80);
      expect(job.language, ReceiptLanguage.urdu);
      expect(job.pagePng, _png);
      expect(job.state, ReceiptPrintJobState.failed);
      expect(job.attempts, 2);
      expect(job.lastError, 'no printer is connected');
      expect(job.createdAt, DateTime.utc(2026, 4, 10, 9));
    });

    test('pruning deletes only printed jobs older than the retention window', () async {
      final sql = _FakeWorkspaceSql();
      final queue = WorkspaceReceiptPrintQueue(
        execute: sql.execute,
        select: sql.select,
        clock: () => _now,
      );

      await queue.prune();

      expect(sql.writes.single, startsWith('DELETE FROM receipt_print_job'));
      expect(sql.writes.single, contains("state = 'printed'"));
      expect(sql.parameters.single.single, DateTime.utc(2026, 3, 11, 9).toIso8601String());
    });

    test('a failure is recorded with its message and a print clears it', () async {
      final sql = _FakeWorkspaceSql();
      final queue = WorkspaceReceiptPrintQueue(
        execute: sql.execute,
        select: sql.select,
        clock: () => _now,
      );

      await queue.markFailed('job-9', 'no printer is connected');
      await queue.markPrinted('job-9');
      await queue.remove('job-9');

      expect(sql.writes[0], contains("state = 'failed'"));
      expect(sql.parameters[0][0], 'no printer is connected');
      expect(sql.writes[1], contains("state = 'printed'"));
      expect(sql.writes[2], startsWith('DELETE FROM receipt_print_job'));
    });
  });

  group('workspace receipt numbers', () {
    test('skips a used-up block and advances the open one', () async {
      final key = await _signedBlock(11, 20);
      final sql = _FakeWorkspaceSql(publicKey: key.$1, rows: <Map<String, Object?>>[
        <String, Object?>{
          'block_id': 'old',
          'first_number': 1,
          'last_number': 10,
          'next_number': 11,
          'signature': Uint8List(64),
        },
        <String, Object?>{
          'block_id': 'new',
          'first_number': 11,
          'last_number': 20,
          'next_number': 11,
          'signature': key.$2,
        },
      ]);
      final issuer = WorkspaceReceiptNumberIssuer(
        execute: sql.execute,
        select: sql.select,
        branchId: 'branch-1',
      );

      expect(await issuer.issue(receiptReference: 'RC-1'), 11);
      expect(sql.writes.first, contains('UPDATE receipt_blocks'));
      expect(sql.parameters.first, <Object?>[12, 'new', 11]);
      expect(sql.writes.last, contains('INSERT INTO receipt_number_issue'));
    });

    test('a branch with only used-up blocks reports the block as used up', () async {
      final sql = _FakeWorkspaceSql(rows: <Map<String, Object?>>[
        <String, Object?>{
          'block_id': 'old',
          'first_number': 1,
          'last_number': 10,
          'next_number': 11,
        },
      ]);
      final issuer = WorkspaceReceiptNumberIssuer(
        execute: sql.execute,
        select: sql.select,
        branchId: 'branch-1',
      );

      await expectLater(
        issuer.issue(receiptReference: 'RC-1'),
        throwsA(isA<ReceiptNumberExhausted>()),
      );
      expect(sql.writes, isEmpty);
    });

    test('no block at all is not a used-up block', () async {
      final sql = _FakeWorkspaceSql();
      final issuer = WorkspaceReceiptNumberIssuer(
        execute: sql.execute,
        select: sql.select,
        branchId: 'branch-1',
      );

      await expectLater(
        issuer.issue(receiptReference: 'RC-1'),
        throwsA(isA<ReceiptNumberUnavailable>()),
      );
    });

    test('the same receipt gets the number stored for it, not a second one', () async {
      final key = await _signedBlock(11, 20);
      final sql = _FakeWorkspaceSql(publicKey: key.$1, rows: <Map<String, Object?>>[
        <String, Object?>{
          'block_id': 'new',
          'first_number': 11,
          'last_number': 20,
          'next_number': 11,
          'signature': key.$2,
        },
      ]);
      final issuer = WorkspaceReceiptNumberIssuer(
        execute: sql.execute,
        select: sql.select,
        branchId: 'branch-1',
      );

      expect(await issuer.issue(receiptReference: 'RC-1'), 11);
      final writesAfterFirst = sql.writes.length;

      expect(await issuer.issue(receiptReference: 'RC-1'), 11);
      expect(sql.writes.length, writesAfterFirst, reason: 'no second block advance');
    });
  });

  group('printing a queued page', () {
    testWidgets('a stored PNG becomes one PDF page for the spooler', (tester) async {
      final spooler = _FakeSpooler();
      final service = ReceiptPrintService(spooler: spooler, pixelRatio: 1);
      late ReceiptPrintResult result;

      await tester.runAsync(() async {
        result = await service.printPng(png: _png, paper: ReceiptPaper.a5);
      });

      expect(spooler.calls, 1);
      expect(result.pageWidth, 1);
      expect(result.pageHeight, 1);
      expect(utf8.decode(spooler.pdf!.sublist(0, 8), allowMalformed: true), '%PDF-1.4');
    });

    testWidgets('a refused page reports the printer error', (tester) async {
      final service = ReceiptPrintService(spooler: _FailingSpooler(), pixelRatio: 1);

      await tester.runAsync(() async {
        await expectLater(
          service.printPng(png: _png, paper: ReceiptPaper.a4),
          throwsA(isA<ReceiptPrintException>()
              .having((e) => e.code, 'code', 'spool_failed')),
        );
      });
    });

    testWidgets('bytes that are not an image are refused', (tester) async {
      final service = ReceiptPrintService(spooler: _FakeSpooler(), pixelRatio: 1);

      await tester.runAsync(() async {
        await expectLater(
          service.printPng(png: Uint8List.fromList(<int>[1, 2, 3]), paper: ReceiptPaper.a4),
          throwsA(isA<ReceiptPrintException>()
              .having((e) => e.code, 'code', 'decode_failed')),
        );
      });
    });
  });
}
