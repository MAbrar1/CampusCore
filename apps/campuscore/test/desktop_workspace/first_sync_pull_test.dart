import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:campuscore_app/features/desktop_workspace/prioritized_pull.dart';
import 'package:campuscore_app/features/desktop_workspace/prioritized_sync.dart';
import 'package:campuscore_sync_client/campuscore_sync_client.dart';
import 'package:flutter_test/flutter_test.dart';

final Uint8List _key = Uint8List.fromList(List<int>.filled(32, 9));

Future<WorkspaceDatabase> _openPlain(Directory root) async {
  final paths = WorkspacePaths(root);
  await paths.ensureLayout();
  return WorkspaceDatabase.open(
    file: paths.databaseFile,
    key: _key,
    requireEncryption: false,
  );
}

PullChange _change({
  required String id,
  required String type,
  required int commitIndex,
}) => PullChange(
  operationId: 'op-$id',
  branchId: 'branch-1',
  entityType: type,
  entityId: id,
  operationType: 'create',
  revision: 1,
  commitIndex: commitIndex,
  payload: <String, Object?>{'id': id},
);

class _ScriptedTransport implements FirstSyncPullTransport {
  _ScriptedTransport(this.handler);

  final Future<FirstSyncServerPage> Function(
    FirstSyncPriority priority,
    int cursor,
    int callNumber,
  )
  handler;
  final List<String> calls = <String>[];

  @override
  Future<FirstSyncServerPage> fetch({
    required String branchId,
    required FirstSyncPriority priority,
    required int cursor,
    int limit = 100,
  }) {
    expect(branchId, 'branch-1');
    calls.add('${priority.name}:$cursor');
    return handler(priority, cursor, calls.length);
  }
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('cc_first_sync_pull_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('pulls pages in today, fees, people and history order', () async {
    final root = Directory('${temp.path}/workspace');
    final db = await _openPlain(root);
    try {
      final transport = _ScriptedTransport((priority, cursor, _) async {
        switch (priority) {
          case FirstSyncPriority.today:
            return FirstSyncServerPage(
              priority: priority,
              changes: <PullChange>[
                _change(id: 'class-1', type: 'timetable', commitIndex: 1),
              ],
              nextCursor: 1,
              hasMore: false,
              nextPriority: FirstSyncPriority.fees,
              completed: false,
            );
          case FirstSyncPriority.fees:
            return FirstSyncServerPage(
              priority: priority,
              changes: <PullChange>[
                _change(id: 'voucher-1', type: 'fee_voucher', commitIndex: 4),
              ],
              nextCursor: 4,
              hasMore: false,
              nextPriority: FirstSyncPriority.people,
              completed: false,
            );
          case FirstSyncPriority.people:
            return FirstSyncServerPage(
              priority: priority,
              changes: <PullChange>[
                _change(id: 'student-1', type: 'student', commitIndex: 2),
              ],
              nextCursor: 2,
              hasMore: false,
              nextPriority: FirstSyncPriority.history,
              completed: false,
            );
          case FirstSyncPriority.history:
            return FirstSyncServerPage(
              priority: priority,
              changes: <PullChange>[
                _change(id: 'audit-1', type: 'audit_log', commitIndex: 7),
              ],
              nextCursor: 7,
              hasMore: false,
              completed: true,
            );
        }
      });
      final runner = PrioritizedFirstSyncPull(
        execute: db.execute,
        select: db.select,
        tenantId: 'tenant-1',
        branchId: 'branch-1',
        streamKey: 'tenant-1:branch-1',
        transport: transport,
        clock: () => DateTime.utc(2027, 1, 2, 12),
      );

      final report = await runner.run();

      expect(transport.calls, <String>[
        'today:0',
        'fees:0',
        'people:0',
        'history:0',
      ]);
      expect(report.pages, 4);
      expect(report.applied, 4);
      expect(report.skipped, 0);
      expect(report.progress!.completed, isTrue);
      expect(report.progress!.cursor, 7);
      expect(report.progress!.priority, FirstSyncPriority.history);
      expect(report.progress!.counts[FirstSyncPriority.today], 1);
      expect(report.progress!.counts[FirstSyncPriority.fees], 1);
      expect(report.progress!.counts[FirstSyncPriority.people], 1);
      expect(report.progress!.counts[FirstSyncPriority.history], 1);
      final rows = db.select(
        'SELECT entity_id FROM local_entities ORDER BY entity_id',
      );
      expect(
        rows.map((row) => row['entity_id']),
        <String>['audit-1', 'class-1', 'student-1', 'voucher-1'],
      );
    } finally {
      await db.close();
    }
  });

  test('resumes from the saved priority cursor after a failed page', () async {
    final root = Directory('${temp.path}/workspace');
    final db = await _openPlain(root);
    try {
      var offline = true;
      final transport = _ScriptedTransport((priority, cursor, _) async {
        if (priority == FirstSyncPriority.today && cursor == 0) {
          return FirstSyncServerPage(
            priority: priority,
            changes: <PullChange>[
              _change(id: 'class-1', type: 'timetable', commitIndex: 1),
            ],
            nextCursor: 1,
            hasMore: true,
            completed: false,
          );
        }
        if (priority == FirstSyncPriority.today && cursor == 1) {
          if (offline) {
            throw const FirstSyncPullException('network', 'offline');
          }
          return FirstSyncServerPage(
            priority: priority,
            changes: <PullChange>[
              _change(id: 'class-2', type: 'timetable', commitIndex: 2),
            ],
            nextCursor: 2,
            hasMore: false,
            nextPriority: FirstSyncPriority.fees,
            completed: false,
          );
        }
        if (priority == FirstSyncPriority.fees && cursor == 0) {
          return FirstSyncServerPage(
            priority: priority,
            changes: <PullChange>[
              _change(id: 'voucher-1', type: 'fee_voucher', commitIndex: 1),
            ],
            nextCursor: 1,
            hasMore: false,
            completed: true,
          );
        }
        throw StateError('unexpected fetch ${priority.name}:$cursor');
      });
      PrioritizedFirstSyncPull runner() => PrioritizedFirstSyncPull(
        execute: db.execute,
        select: db.select,
        tenantId: 'tenant-1',
        branchId: 'branch-1',
        streamKey: 'tenant-1:branch-1',
        transport: transport,
        clock: () => DateTime.utc(2027, 1, 2, 12),
      );

      await expectLater(runner().run(), throwsA(isA<FirstSyncPullException>()));
      final saved = PrioritizedFirstSync(
        execute: db.execute,
        select: db.select,
        streamKey: 'tenant-1:branch-1',
      ).readProgress();
      expect(saved, isNotNull);
      expect(saved!.cursor, 1);
      expect(saved.priority, FirstSyncPriority.today);
      expect(saved.hasMore, isTrue);
      expect(saved.applied, 1);

      offline = false;
      final report = await runner().run();
      expect(transport.calls, <String>[
        'today:0',
        'today:1',
        'today:1',
        'fees:0',
      ]);
      expect(report.progress!.completed, isTrue);
      expect(report.progress!.counts[FirstSyncPriority.today], 2);
      expect(report.progress!.counts[FirstSyncPriority.fees], 1);
      expect(report.progress!.applied, 3);
    } finally {
      await db.close();
    }
  });

  test('HTTP transport sends the request and parses a page and a problem error', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async => server.close(force: true));
    final seen = <Map<String, Object?>>[];
    server.listen((request) async {
      seen.add(<String, Object?>{
        'method': request.method,
        'path': request.uri.path,
        'query': request.uri.queryParameters,
        'authorization': request.headers.value(HttpHeaders.authorizationHeader),
      });
      if (seen.length == 1) {
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(<String, Object?>{
            'branchId': 'branch-1',
            'priority': 'today',
            'changes': <Map<String, Object?>>[
              <String, Object?>{
                'operationId': 'op-class-1',
                'branchId': 'branch-1',
                'entityType': 'timetable',
                'entityId': 'class-1',
                'operationType': 'create',
                'revision': 1,
                'commitIndex': 9,
                'payload': <String, Object?>{'className': 'Grade 5 A'},
              },
            ],
            'nextCursor': 9,
            'hasMore': true,
            'completed': false,
            'buckets': const <Object?>[],
            'estimatedBytes': 12,
          }),
        );
      } else {
        request.response.statusCode = 403;
        request.response.headers.contentType = ContentType(
          'application',
          'problem+json',
        );
        request.response.write(
          jsonEncode(<String, Object?>{
            'code': 'feature_disabled',
            'detail': 'The desktop workspace feature is not enabled on this plan.',
          }),
        );
      }
      await request.response.close();
    });
    final transport = HttpFirstSyncPullTransport(
      baseUrl: Uri.parse('http://127.0.0.1:${server.port}/'),
      token: () => 'device-token',
    );

    final page = await transport.fetch(
      branchId: 'branch-1',
      priority: FirstSyncPriority.today,
      cursor: 7,
      limit: 25,
    );
    expect(seen, hasLength(1));
    expect(seen.first['method'], 'GET');
    expect(seen.first['path'], '/v1/desktop-workspace/first-sync');
    expect(seen.first['query'], <String, String>{
      'branchId': 'branch-1',
      'priority': 'today',
      'cursor': '7',
      'limit': '25',
    });
    expect(seen.first['authorization'], 'Bearer device-token');
    expect(page.priority, FirstSyncPriority.today);
    expect(page.nextCursor, 9);
    expect(page.hasMore, isTrue);
    expect(page.nextPriority, isNull);
    expect(page.completed, isFalse);
    expect(page.changes, hasLength(1));
    expect(page.changes.single.entityType, 'timetable');
    expect(page.changes.single.entityId, 'class-1');
    expect(page.changes.single.payload['className'], 'Grade 5 A');

    await expectLater(
      transport.fetch(
        branchId: 'branch-1',
        priority: FirstSyncPriority.fees,
        cursor: 0,
        limit: 5,
      ),
      throwsA(
        isA<FirstSyncPullException>()
            .having((error) => error.code, 'code', 'feature_disabled')
            .having(
              (error) => error.message,
              'message',
              'The desktop workspace feature is not enabled on this plan.',
            ),
      ),
    );
    expect(seen, hasLength(2));
    expect(seen[1]['query'], <String, String>{
      'branchId': 'branch-1',
      'priority': 'fees',
      'cursor': '0',
      'limit': '5',
    });
    expect(seen[1]['authorization'], 'Bearer device-token');
  });

  test('replays a page after a progress write failure without double counting', () async {
    final root = Directory('${temp.path}/workspace');
    final db = await _openPlain(root);
    try {
      var failProgressWrite = false;
      void execute(String sql, [List<Object?> parameters = const <Object?>[]]) {
        if (failProgressWrite &&
            sql.startsWith('INSERT INTO workspace_meta') &&
            parameters.isNotEmpty &&
            '${parameters.first}'.startsWith('desktop_workspace.first_sync.v1.')) {
          failProgressWrite = false;
          throw StateError('process stopped before progress was saved');
        }
        db.execute(sql, parameters);
      }

      final page1 = FirstSyncServerPage(
        priority: FirstSyncPriority.today,
        changes: <PullChange>[
          _change(id: 'class-1', type: 'timetable', commitIndex: 1),
        ],
        nextCursor: 1,
        hasMore: true,
        completed: false,
      );
      final page2 = FirstSyncServerPage(
        priority: FirstSyncPriority.today,
        changes: <PullChange>[
          _change(id: 'class-2', type: 'attendance', commitIndex: 2),
        ],
        nextCursor: 2,
        hasMore: false,
        completed: true,
      );
      var fetches = 0;
      final transport = _ScriptedTransport((priority, cursor, _) async {
        fetches++;
        if (cursor == 0) return page1;
        if (cursor == 1) {
          if (fetches == 2) failProgressWrite = true;
          return page2;
        }
        throw StateError('unexpected cursor $cursor');
      });
      PrioritizedFirstSyncPull runner() => PrioritizedFirstSyncPull(
        execute: execute,
        select: db.select,
        tenantId: 'tenant-1',
        branchId: 'branch-1',
        streamKey: 'tenant-1:branch-1',
        transport: transport,
        clock: () => DateTime.utc(2027, 1, 2, 12),
      );

      await expectLater(runner().run(), throwsA(isA<StateError>()));
      final partial = PrioritizedFirstSync(
        execute: db.execute,
        select: db.select,
        streamKey: 'tenant-1:branch-1',
      ).readProgress()!;
      expect(partial.cursor, 1);
      expect(partial.counts[FirstSyncPriority.today], 1);
      final expectedBytes =
          utf8.encode(canonicalJson(page1.changes.single.payload)).length +
          utf8.encode(canonicalJson(page2.changes.single.payload)).length;

      final report = await runner().run();
      expect(transport.calls, <String>['today:0', 'today:1', 'today:1']);
      expect(report.pages, 1);
      expect(report.applied, 0);
      expect(report.skipped, 1);
      expect(report.progress!.cursor, 2);
      expect(report.progress!.completed, isTrue);
      expect(report.progress!.counts[FirstSyncPriority.today], 2);
      expect(report.progress!.estimatedBytes, expectedBytes);
      expect(
        db.select('SELECT entity_id FROM local_entities ORDER BY entity_id'),
        hasLength(2),
      );
    } finally {
      await db.close();
    }
  });
}
